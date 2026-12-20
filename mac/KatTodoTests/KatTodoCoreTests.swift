import XCTest
import Foundation
@testable import KatTodoCore

final class KatTodoCoreTests: XCTestCase {
    private var tempDir: URL!
    private let utc = TimeZone(secondsFromGMT: 0)!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("kat-todo-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    private func makeDate(year: Int, month: Int, day: Int, hour: Int, minute: Int = 0) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.locale = Locale(identifier: "en_US_POSIX")
        cal.timeZone = utc
        var comps = DateComponents()
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = hour
        comps.minute = minute
        comps.second = 0
        return cal.date(from: comps)!
    }

    // MARK: Schema v1 -> v2 Migration

    func testDecodeV1TodoItemAndEncodeStrictV2() throws {
        let v1JSON = """
        [
          {"id":"a1","text":"Buy catnip","done":false,"created":1700000000},
          {"id":"a2","text":"Brush cat","done":true,"created":1700000100}
        ]
        """.data(using: .utf8)!

        let v1URL = tempDir.appendingPathComponent("todos.json")
        let v2URL = tempDir.appendingPathComponent("kattodo.json")
        try v1JSON.write(to: v1URL)

        let defaults = LegacyDefaultsSnapshot(
            every: 1800,
            popOn: false,
            popBg: "dark",
            dailyCheckIn: true,
            coat: "tuxedo",
            customFur: "112233",
            customChest: "ddeeff",
            activeDay: "2026-12-19",
            activeSeconds: 420,
            checkInDay: "2026-12-18"
        )

        let result = Persistence.load(from: v2URL, legacyV1URL: v1URL, legacyDefaults: defaults)
        XCTAssertTrue(result.migratedFromV1)
        XCTAssertFalse(result.recoveredFromBackup)
        XCTAssertEqual(result.state.schemaVersion, 2)
        XCTAssertEqual(result.state.items.count, 2)
        XCTAssertEqual(result.state.items[0].order, 0)
        XCTAssertEqual(result.state.items[1].order, 1)
        XCTAssertEqual(result.state.items[0].priority, .none)
        XCTAssertNil(result.state.items[0].due)
        XCTAssertNil(result.state.items[0].completedAt)
        XCTAssertEqual(result.state.settings.every, 1800)
        XCTAssertFalse(result.state.settings.popOn)
        XCTAssertEqual(result.state.settings.popBg, "dark")
        XCTAssertEqual(result.state.settings.coat, "tuxedo")
        XCTAssertEqual(result.state.runtime.activeSeconds, 420)
        XCTAssertEqual(result.state.runtime.checkInDay, "2026-12-18")

        // Verify required nullable keys are explicitly encoded as null per shared/schema-v2.json.
        try Persistence.save(result.state, to: v2URL)
        let savedData = try Data(contentsOf: v2URL)
        let raw = try XCTUnwrap(JSONSerialization.jsonObject(with: savedData) as? [String: Any])
        let items = try XCTUnwrap(raw["items"] as? [[String: Any]])
        XCTAssertTrue(items[0].keys.contains("completedAt"))
        XCTAssertTrue(items[0].keys.contains("due"))
        XCTAssertTrue(items[0]["completedAt"] is NSNull)
        XCTAssertTrue(items[0]["due"] is NSNull)
    }

    // MARK: Corrupt JSON preservation & .bak fallback

    func testCorruptPrimaryPreservesCopyAndRecoversFromBackup() throws {
        let v2URL = tempDir.appendingPathComponent("kattodo.json")
        var good = AppState(items: [TodoItem(id: "ok-1", text: "Feed ginger cat", order: 0)])
        good.settings.coat = "lilac"
        try Persistence.save(good, to: v2URL)

        // Second save rotates the first valid file into .bak.
        good.items.append(TodoItem(id: "ok-2", text: "Water plant", order: 1))
        try Persistence.save(good, to: v2URL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: Persistence.backupURL(for: v2URL).path))

        // Corrupt the primary file.
        try Data("{ broken json".utf8).write(to: v2URL)

        let fixedNow = makeDate(year: 2026, month: 12, day: 20, hour: 10, minute: 30)
        let loaded = Persistence.load(from: v2URL, now: fixedNow)
        XCTAssertTrue(loaded.recoveredFromBackup)
        XCTAssertNotNil(loaded.corruptBackupURL)
        XCTAssertTrue(loaded.corruptBackupURL!.lastPathComponent.hasPrefix("kattodo.corrupt-20261220-103000"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: loaded.corruptBackupURL!.path))
        XCTAssertEqual(loaded.state.items.first?.text, "Feed ginger cat")
        XCTAssertEqual(loaded.state.settings.coat, "lilac")
    }

    func testSavingDoesNotOverwriteValidBackupWithCorruptPrimary() throws {
        let v2URL = tempDir.appendingPathComponent("kattodo.json")
        let bakURL = Persistence.backupURL(for: v2URL)
        let v1 = AppState(items: [TodoItem(id: "v1", text: "Valid task", order: 0)])
        try Persistence.save(v1, to: v2URL)
        let v2 = AppState(items: [TodoItem(id: "v2", text: "Second valid task", order: 0)])
        try Persistence.save(v2, to: v2URL)

        let bakBefore = try Data(contentsOf: bakURL)
        try Data("not-json".utf8).write(to: v2URL)
        let v3 = AppState(items: [TodoItem(id: "v3", text: "Third valid task", order: 0)])
        try Persistence.save(v3, to: v2URL)
        let bakAfter = try Data(contentsOf: bakURL)
        XCTAssertEqual(bakBefore, bakAfter)
    }

    // MARK: Caps, Sanitization, Sort & Backup Export/Import

    func testSanitizeEnforcesCapsAndValidDueDates() {
        let longText = String(repeating: "a", count: 450)
        var rawItems = (0..<520).map { i in
            TodoItem(
                id: "id-\(i)",
                text: i == 0 ? longText : "Task \(i)",
                done: i < 30,
                due: i == 1 ? "2026-02-30" : (i == 2 ? "2026-12-25" : nil),
                priority: i == 2 ? .high : .none,
                order: 999 - i
            )
        }
        rawItems.append(TodoItem(id: "blank", text: "   \n  ", done: false))

        let rawArchive = (0..<530).map { i in
            ArchivedItem(id: "ar-\(i)", text: "Done \(i)", created: Double(i), completedAt: Double(i))
        }

        let sanitized = Persistence.sanitize(AppState(items: rawItems, archive: rawArchive))
        XCTAssertEqual(sanitized.items.count, KatSchema.maxItems)
        XCTAssertEqual(sanitized.archive.count, KatSchema.maxArchive)
        // Open items prioritized when trimming over the 500 cap.
        XCTAssertEqual(sanitized.items.filter { !$0.done }.count, 490)
        // Invalid Feb 30 due dropped; valid Dec 25 preserved.
        let task1 = sanitized.items.first { $0.id == "id-1" }
        let task2 = sanitized.items.first { $0.id == "id-2" }
        XCTAssertNil(task1?.due)
        XCTAssertEqual(task2?.due, "2026-12-25")
        // Most recent archive items preserved first.
        XCTAssertEqual(sanitized.archive.first?.completedAt, 529)
        // Text clamped to 300 chars if retained.
        let clampedCheck = Persistence.sanitize(AppState(items: [TodoItem(id: "long", text: longText)]))
        XCTAssertEqual(clampedCheck.items[0].text.count, KatSchema.maxTextLength)
    }

    func testSortForCardPlacesOpenItemsFirstByOrder() {
        let items = [
            TodoItem(id: "d1", text: "Done 1", done: true, order: 0),
            TodoItem(id: "o2", text: "Open 2", done: false, order: 2),
            TodoItem(id: "o1", text: "Open 1", done: false, order: 1),
            TodoItem(id: "d2", text: "Done 2", done: true, order: 1),
        ]
        let sorted = Persistence.sortForCard(items)
        XCTAssertEqual(sorted.map(\.id), ["o1", "o2", "d1", "d2"])
    }

    func testArchiveAndRestoreRoundTrip() {
        let item = TodoItem(id: "task-1", text: "Ship v2", done: true, created: 100, completedAt: 250, due: "2026-12-20", priority: .high, order: 0)
        let archived = ArchivedItem(from: item, completedAt: 250)
        let restored = archived.toTodoItem(order: 3)
        XCTAssertEqual(restored.id, "task-1")
        XCTAssertFalse(restored.done)
        XCTAssertNil(restored.completedAt)
        XCTAssertEqual(restored.due, "2026-12-20")
        XCTAssertEqual(restored.priority, .high)
        XCTAssertEqual(restored.order, 3)
    }

    func testBackupExportImportMergeReplaceAndRejectBadFormat() throws {
        var current = AppState(
            items: [TodoItem(id: "a", text: "Existing", order: 0)],
            archive: [ArchivedItem(id: "ar1", text: "Old done", created: 10, completedAt: 20)],
            settings: AppSettings(every: 3600, coat: "ginger")
        )
        let incoming = AppState(
            items: [
                TodoItem(id: "a", text: "Duplicate id", order: 0),
                TodoItem(id: "b", text: "New imported", order: 1),
            ],
            archive: [ArchivedItem(id: "ar2", text: "Imported done", created: 30, completedAt: 40)],
            settings: AppSettings(every: 900, coat: "sakura")
        )

        let backupData = try Persistence.exportBackup(state: incoming)
        let envelope = try JSONDecoder().decode(BackupEnvelope.self, from: backupData)
        XCTAssertEqual(envelope.format, "kat-todo-backup")
        XCTAssertEqual(envelope.schemaVersion, 2)

        let merged = try Persistence.importBackup(data: backupData, into: current, mode: .merge)
        XCTAssertEqual(merged.items.map(\.id), ["a", "b"])
        XCTAssertEqual(merged.archive.count, 2)
        XCTAssertEqual(merged.settings.coat, "ginger") // Merge preserves existing settings.

        current.runtime.activeSeconds = 999
        let replaced = try Persistence.importBackup(data: backupData, into: current, mode: .replace)
        XCTAssertEqual(replaced.items.map(\.id), ["a", "b"])
        XCTAssertEqual(replaced.items[0].text, "Duplicate id")
        XCTAssertEqual(replaced.settings.coat, "sakura")
        XCTAssertEqual(replaced.runtime.activeSeconds, 999) // Replace keeps local runtime.

        let badFormat = Data(#"{"format":"other-app","schemaVersion":2}"#.utf8)
        XCTAssertThrowsError(try Persistence.importBackup(data: badFormat, into: current, mode: .merge)) { error in
            XCTAssertEqual(error as? PersistenceError, .invalidBackupFormat)
        }

        let badVersion = Data(#"{"format":"kat-todo-backup","schemaVersion":99}"#.utf8)
        XCTAssertThrowsError(try Persistence.importBackup(data: badVersion, into: current, mode: .merge)) { error in
            XCTAssertEqual(error as? PersistenceError, .unsupportedSchemaVersion(99))
        }

        // Encoded exportedAt is ISO-8601 string matching Windows format.
        let rawExport = try XCTUnwrap(JSONSerialization.jsonObject(with: backupData) as? [String: Any])
        XCTAssertTrue(rawExport["exportedAt"] is String)
    }

    func testWindowsISO8601ExportedAtSnoozeNormalizationAndUpdateRepoPreserved() throws {
        var current = AppState(
            items: [TodoItem(id: "cur", text: "Current", order: 0)],
            settings: AppSettings(every: 3600, coat: "ginger", updateRepo: "margoni007/kat-todo")
        )

        // Windows-shaped backup: ISO-8601 exportedAt with fractional seconds, ms snoozeUntil, untrusted updateRepo.
        let winFracJSON = Data(#"""
        {
          "format": "kat-todo-backup",
          "schemaVersion": 2,
          "exportedAt": "2026-12-20T10:15:30.456Z",
          "items": [{"id": "w1", "text": "From Windows", "done": false, "created": 1700000000, "completedAt": null, "due": null, "priority": "high", "order": 0}],
          "archive": [],
          "settings": {
            "every": 1800,
            "popOn": true,
            "snoozeUntil": 1800000000000,
            "theme": "dark",
            "popBg": "dark",
            "coat": "blue",
            "updateRepo": "evil/hijack-repo"
          }
        }
        """#.utf8)

        let envFrac = try JSONDecoder().decode(BackupEnvelope.self, from: winFracJSON)
        XCTAssertEqual(envFrac.exportedAt, 1_797_761_730.456, accuracy: 0.01)

        let replaced = try Persistence.importBackup(data: winFracJSON, into: current, mode: .replace)
        XCTAssertEqual(replaced.items.map(\.id), ["w1"])
        XCTAssertEqual(replaced.settings.snoozeUntil, 1_800_000_000, accuracy: 0.001)
        XCTAssertEqual(replaced.settings.updateRepo, "margoni007/kat-todo")

        // Also accept ISO-8601 without fractional seconds, null, omitted, and numeric Double.
        let winPlainJSON = Data(#"{"format":"kat-todo-backup","schemaVersion":2,"exportedAt":"2026-12-20T10:15:30Z","items":[],"archive":[],"settings":{}}"#.utf8)
        let envPlain = try JSONDecoder().decode(BackupEnvelope.self, from: winPlainJSON)
        XCTAssertEqual(envPlain.exportedAt, 1_797_761_730.0, accuracy: 0.01)

        let nullExportedJSON = Data(#"{"format":"kat-todo-backup","schemaVersion":2,"exportedAt":null,"items":[],"archive":[],"settings":{}}"#.utf8)
        let envNull = try JSONDecoder().decode(BackupEnvelope.self, from: nullExportedJSON)
        XCTAssertGreaterThan(envNull.exportedAt, 0)

        let omittedExportedJSON = Data(#"{"format":"kat-todo-backup","schemaVersion":2,"items":[],"archive":[],"settings":{}}"#.utf8)
        let envOmitted = try JSONDecoder().decode(BackupEnvelope.self, from: omittedExportedJSON)
        XCTAssertGreaterThan(envOmitted.exportedAt, 0)

        let numExportedJSON = Data(#"{"format":"kat-todo-backup","schemaVersion":2,"exportedAt":1700000000.5,"items":[],"archive":[],"settings":{}}"#.utf8)
        let envNum = try JSONDecoder().decode(BackupEnvelope.self, from: numExportedJSON)
        XCTAssertEqual(envNum.exportedAt, 1_700_000_000.5, accuracy: 0.001)

        let badExportedJSON = Data(#"{"format":"kat-todo-backup","schemaVersion":2,"exportedAt":"not-a-date","items":[],"archive":[],"settings":{}}"#.utf8)
        XCTAssertThrowsError(try Persistence.importBackup(data: badExportedJSON, into: current, mode: .merge))

        // Direct sanitize check for ms -> s conversion vs values already in seconds (<= 1e11).
        current.settings.snoozeUntil = 1_800_000_000_000
        XCTAssertEqual(Persistence.sanitize(current).settings.snoozeUntil, 1_800_000_000, accuracy: 0.001)
        current.settings.snoozeUntil = 1_800_000_000
        XCTAssertEqual(Persistence.sanitize(current).settings.snoozeUntil, 1_800_000_000, accuracy: 0.001)
        current.settings.snoozeUntil = 100_000_000_000
        XCTAssertEqual(Persistence.sanitize(current).settings.snoozeUntil, 100_000_000_000, accuracy: 0.001)
    }

    func testCorruptPrimaryMissingBackupColdFallback() throws {
        let v2URL = tempDir.appendingPathComponent("kattodo.json")
        try Data("{ completely broken".utf8).write(to: v2URL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: Persistence.backupURL(for: v2URL).path))

        let fixedNow = makeDate(year: 2026, month: 12, day: 20, hour: 11, minute: 0)
        let loaded = Persistence.load(from: v2URL, now: fixedNow)
        XCTAssertFalse(loaded.recoveredFromBackup)
        XCTAssertFalse(loaded.migratedFromV1)
        XCTAssertNotNil(loaded.corruptBackupURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: loaded.corruptBackupURL!.path))
        XCTAssertEqual(loaded.state.schemaVersion, KatSchema.version)
        XCTAssertTrue(loaded.state.items.isEmpty)
        XCTAssertFalse(loaded.warnings.isEmpty)
    }

    func testLeapYearDateValidation() {
        XCTAssertEqual(KatSchema.validDue("2024-02-29"), "2024-02-29")
        XCTAssertNil(KatSchema.validDue("2025-02-29"))
    }

    // MARK: Scheduler (4am dayKey, Quiet Hours, Snooze, Delta Clamp, Non-Premature Check-In)

    func testDayKeyUsesFourAMBoundary() {
        let before4 = makeDate(year: 2026, month: 12, day: 20, hour: 3, minute: 59)
        let at4 = makeDate(year: 2026, month: 12, day: 20, hour: 4, minute: 0)
        XCTAssertEqual(Scheduler.dayKey(before4, timeZone: utc), "2026-12-19")
        XCTAssertEqual(Scheduler.dayKey(at4, timeZone: utc), "2026-12-20")
    }

    func testQuietHoursOvernightAndSameDay() {
        let overnight = QuietHours(enabled: true, start: "22:00", end: "08:00")
        XCTAssertTrue(Scheduler.isInQuietHours(makeDate(year: 2026, month: 12, day: 20, hour: 23, minute: 0), quietHours: overnight, timeZone: utc))
        XCTAssertTrue(Scheduler.isInQuietHours(makeDate(year: 2026, month: 12, day: 20, hour: 7, minute: 59), quietHours: overnight, timeZone: utc))
        XCTAssertFalse(Scheduler.isInQuietHours(makeDate(year: 2026, month: 12, day: 20, hour: 8, minute: 0), quietHours: overnight, timeZone: utc))
        XCTAssertFalse(Scheduler.isInQuietHours(makeDate(year: 2026, month: 12, day: 20, hour: 14, minute: 0), quietHours: overnight, timeZone: utc))

        let daytime = QuietHours(enabled: true, start: "09:00", end: "12:30")
        XCTAssertTrue(Scheduler.isInQuietHours(makeDate(year: 2026, month: 12, day: 20, hour: 10, minute: 0), quietHours: daytime, timeZone: utc))
        XCTAssertFalse(Scheduler.isInQuietHours(makeDate(year: 2026, month: 12, day: 20, hour: 12, minute: 30), quietHours: daytime, timeZone: utc))

        let disabled = QuietHours(enabled: false, start: "00:00", end: "23:59")
        XCTAssertFalse(Scheduler.isInQuietHours(makeDate(year: 2026, month: 12, day: 20, hour: 10, minute: 0), quietHours: disabled, timeZone: utc))

        // Exact start boundary (22:00) is inside quiet hours; 21:59 is outside.
        XCTAssertFalse(Scheduler.isInQuietHours(makeDate(year: 2026, month: 12, day: 20, hour: 21, minute: 59), quietHours: overnight, timeZone: utc))
        XCTAssertTrue(Scheduler.isInQuietHours(makeDate(year: 2026, month: 12, day: 20, hour: 22, minute: 0), quietHours: overnight, timeZone: utc))

        // start == end disables quiet window.
        let equalBounds = QuietHours(enabled: true, start: "09:00", end: "09:00")
        XCTAssertFalse(Scheduler.isInQuietHours(makeDate(year: 2026, month: 12, day: 20, hour: 9, minute: 0), quietHours: equalBounds, timeZone: utc))
        XCTAssertFalse(Scheduler.isInQuietHours(makeDate(year: 2026, month: 12, day: 20, hour: 12, minute: 0), quietHours: equalBounds, timeZone: utc))
    }

    func testSnoozePresets() {
        let now = makeDate(year: 2026, month: 12, day: 20, hour: 15, minute: 0)
        XCTAssertEqual(Scheduler.computeSnoozeUntil(now: now, preset: .min15, timeZone: utc), now.timeIntervalSince1970 + 900)
        XCTAssertEqual(Scheduler.computeSnoozeUntil(now: now, preset: .min30, timeZone: utc), now.timeIntervalSince1970 + 1800)
        XCTAssertEqual(Scheduler.computeSnoozeUntil(now: now, preset: .hour1, timeZone: utc), now.timeIntervalSince1970 + 3600)
        let tomorrow9 = makeDate(year: 2026, month: 12, day: 21, hour: 9, minute: 0)
        XCTAssertEqual(Scheduler.computeSnoozeUntil(now: now, preset: .tomorrow, timeZone: utc), tomorrow9.timeIntervalSince1970)
    }

    func testStepTickClampsDeltaAndDoesNotMarkCheckInPrematurely() {
        let now = makeDate(year: 2026, month: 12, day: 20, hour: 14, minute: 0)
        let today = Scheduler.dayKey(now, timeZone: utc)
        var runtime = RuntimeState(activeDay: today, activeSeconds: 1790, checkInDay: "", lastSlot: Scheduler.slot(now: now, every: 3600))
        let settings = AppSettings(every: 3600, popOn: true, dailyCheckIn: true)

        // Large wake-from-sleep delta (3600s) is clamped to 15s -> 1790 + 15 = 1805 >= 1800.
        let result = Scheduler.stepTick(
            now: now,
            deltaSeconds: 3600,
            idleSeconds: 5,
            state: runtime,
            settings: settings,
            isBusy: false,
            isFullscreen: false,
            isLookingAtApp: false,
            timeZone: utc
        )
        XCTAssertEqual(result.activeSeconds, 1805)
        XCTAssertTrue(result.shouldCheckIn)
        // Runtime state passed in is not mutated; caller marks checkedIn only after presentation.
        XCTAssertEqual(runtime.checkInDay, "")

        // Even with huge delta starting from 0 active seconds, clamping keeps it at 15s (no premature check-in).
        runtime.activeSeconds = 0
        let wakeResult = Scheduler.stepTick(
            now: now,
            deltaSeconds: 7200,
            idleSeconds: 0,
            state: runtime,
            settings: settings,
            isBusy: false,
            isFullscreen: false,
            isLookingAtApp: false,
            timeZone: utc
        )
        XCTAssertEqual(wakeResult.activeSeconds, 15)
        XCTAssertFalse(wakeResult.shouldCheckIn)
    }

    func testStepTickDelaysScheduledPopDuringGates() {
        let now = makeDate(year: 2026, month: 12, day: 20, hour: 23, minute: 0)
        let oldSlot = Scheduler.slot(now: now, every: 3600) - 1
        let runtime = RuntimeState(activeDay: Scheduler.dayKey(now, timeZone: utc), activeSeconds: 0, checkInDay: Scheduler.dayKey(now, timeZone: utc), lastSlot: oldSlot)

        let fsResult = Scheduler.stepTick(
            now: now, deltaSeconds: 15, idleSeconds: 1, state: runtime,
            settings: AppSettings(every: 3600, popOn: true, pauseInFullscreen: true),
            isBusy: false, isFullscreen: true, isLookingAtApp: false, timeZone: utc
        )
        XCTAssertFalse(fsResult.shouldPop)
        XCTAssertTrue(fsResult.delayedByGate)
        XCTAssertEqual(fsResult.newLastSlot, oldSlot)

        let qhResult = Scheduler.stepTick(
            now: now, deltaSeconds: 15, idleSeconds: 1, state: runtime,
            settings: AppSettings(every: 3600, popOn: true, quietHours: QuietHours(enabled: true, start: "22:00", end: "08:00")),
            isBusy: false, isFullscreen: false, isLookingAtApp: false, timeZone: utc
        )
        XCTAssertFalse(qhResult.shouldPop)
        XCTAssertTrue(qhResult.delayedByGate)
        XCTAssertEqual(qhResult.newLastSlot, oldSlot)

        let snoozeResult = Scheduler.stepTick(
            now: now, deltaSeconds: 15, idleSeconds: 1, state: runtime,
            settings: AppSettings(every: 3600, popOn: true, snoozeUntil: now.timeIntervalSince1970 + 600),
            isBusy: false, isFullscreen: false, isLookingAtApp: false, timeZone: utc
        )
        XCTAssertFalse(snoozeResult.shouldPop)
        XCTAssertTrue(snoozeResult.delayedByGate)
        XCTAssertEqual(snoozeResult.newLastSlot, oldSlot)

        let lookingResult = Scheduler.stepTick(
            now: now, deltaSeconds: 15, idleSeconds: 1, state: runtime,
            settings: AppSettings(every: 3600, popOn: true),
            isBusy: false, isFullscreen: false, isLookingAtApp: true, timeZone: utc
        )
        XCTAssertFalse(lookingResult.shouldPop)
        XCTAssertTrue(lookingResult.delayedByGate)
        XCTAssertEqual(lookingResult.newLastSlot, oldSlot)

        let openResult = Scheduler.stepTick(
            now: now, deltaSeconds: 15, idleSeconds: 1, state: runtime,
            settings: AppSettings(every: 3600, popOn: true),
            isBusy: false, isFullscreen: false, isLookingAtApp: false, timeZone: utc
        )
        XCTAssertTrue(openResult.shouldPop)
        XCTAssertFalse(openResult.delayedByGate)
        XCTAssertEqual(openResult.newLastSlot, oldSlot + 1)

        let busyPop = Scheduler.stepTick(
            now: now, deltaSeconds: 15, idleSeconds: 1, state: runtime,
            settings: AppSettings(every: 3600, popOn: true),
            isBusy: true, isFullscreen: false, isLookingAtApp: false, timeZone: utc
        )
        XCTAssertFalse(busyPop.shouldPop)
        XCTAssertTrue(busyPop.delayedByGate)
        XCTAssertEqual(busyPop.newLastSlot, oldSlot)

        let popOff = Scheduler.stepTick(
            now: now, deltaSeconds: 15, idleSeconds: 1, state: runtime,
            settings: AppSettings(every: 3600, popOn: false),
            isBusy: false, isFullscreen: false, isLookingAtApp: false, timeZone: utc
        )
        XCTAssertFalse(popOff.shouldPop)
        XCTAssertFalse(popOff.delayedByGate)
        XCTAssertEqual(popOff.newLastSlot, oldSlot + 1)

        let fsUnpaused = Scheduler.stepTick(
            now: now, deltaSeconds: 15, idleSeconds: 1, state: runtime,
            settings: AppSettings(every: 3600, popOn: true, pauseInFullscreen: false),
            isBusy: false, isFullscreen: true, isLookingAtApp: false, timeZone: utc
        )
        XCTAssertTrue(fsUnpaused.shouldPop)
        XCTAssertFalse(fsUnpaused.delayedByGate)
        XCTAssertEqual(fsUnpaused.newLastSlot, oldSlot + 1)
    }

    func testStepTickRolloverIdleBusyAndDailyCheckInOff() {
        let before4 = makeDate(year: 2026, month: 12, day: 20, hour: 3, minute: 59)
        let at4 = makeDate(year: 2026, month: 12, day: 20, hour: 4, minute: 0)
        let slotAt4 = Scheduler.slot(now: at4, every: 3600)

        // 4 AM day rollover resets activeSeconds inside stepTick.
        let prevRuntime = RuntimeState(activeDay: "2026-12-19", activeSeconds: 1795, checkInDay: "2026-12-19", lastSlot: slotAt4)
        let beforeRollover = Scheduler.stepTick(
            now: before4, deltaSeconds: 15, idleSeconds: 5, state: prevRuntime,
            settings: AppSettings(every: 3600, popOn: true, dailyCheckIn: true),
            isBusy: false, isFullscreen: false, isLookingAtApp: false, timeZone: utc
        )
        XCTAssertEqual(beforeRollover.activeDay, "2026-12-19")
        XCTAssertEqual(beforeRollover.activeSeconds, 1810)
        XCTAssertFalse(beforeRollover.shouldCheckIn)

        let afterRollover = Scheduler.stepTick(
            now: at4, deltaSeconds: 15, idleSeconds: 5, state: prevRuntime,
            settings: AppSettings(every: 3600, popOn: true, dailyCheckIn: true),
            isBusy: false, isFullscreen: false, isLookingAtApp: false, timeZone: utc
        )
        XCTAssertEqual(afterRollover.activeDay, "2026-12-20")
        XCTAssertEqual(afterRollover.activeSeconds, 15)
        XCTAssertFalse(afterRollover.shouldCheckIn)

        // idleSeconds >= 300 pauses active-time accumulation.
        let midRuntime = RuntimeState(activeDay: "2026-12-20", activeSeconds: 100, checkInDay: "", lastSlot: slotAt4)
        let idleResult = Scheduler.stepTick(
            now: at4, deltaSeconds: 15, idleSeconds: 300, state: midRuntime,
            settings: AppSettings(every: 3600, popOn: true, dailyCheckIn: true),
            isBusy: false, isFullscreen: false, isLookingAtApp: false, timeZone: utc
        )
        XCTAssertEqual(idleResult.activeSeconds, 100)

        let activeResult = Scheduler.stepTick(
            now: at4, deltaSeconds: 15, idleSeconds: 299, state: midRuntime,
            settings: AppSettings(every: 3600, popOn: true, dailyCheckIn: true),
            isBusy: false, isFullscreen: false, isLookingAtApp: false, timeZone: utc
        )
        XCTAssertEqual(activeResult.activeSeconds, 115)

        // isBusy delays daily check-in; dailyCheckIn: false skips it even when threshold reached.
        let readyRuntime = RuntimeState(activeDay: "2026-12-20", activeSeconds: 1800, checkInDay: "", lastSlot: slotAt4)
        let busyCheckIn = Scheduler.stepTick(
            now: at4, deltaSeconds: 15, idleSeconds: 5, state: readyRuntime,
            settings: AppSettings(every: 3600, popOn: true, dailyCheckIn: true),
            isBusy: true, isFullscreen: false, isLookingAtApp: false, timeZone: utc
        )
        XCTAssertFalse(busyCheckIn.shouldCheckIn)
        XCTAssertTrue(busyCheckIn.delayedByGate)

        let checkInOff = Scheduler.stepTick(
            now: at4, deltaSeconds: 15, idleSeconds: 5, state: readyRuntime,
            settings: AppSettings(every: 3600, popOn: true, dailyCheckIn: false),
            isBusy: false, isFullscreen: false, isLookingAtApp: false, timeZone: utc
        )
        XCTAssertFalse(checkInOff.shouldCheckIn)
        XCTAssertFalse(checkInOff.delayedByGate)
    }

    // MARK: CoatCore & MovesCore

    func testCoatCoreDarkOutlineFloorAndPixelRemap() {
        let midnight = CoatCore.custom(fur: 0x000000, chest: 0x202020)
        let (r, g, b) = CoatCore.rgb(midnight.outline)
        XCTAssertGreaterThanOrEqual(r, 0x12)
        XCTAssertGreaterThanOrEqual(g, 0x12)
        XCTAssertGreaterThanOrEqual(b, 0x14)
        XCTAssertEqual(midnight.eye, 0xf2d65c)

        let white = CoatCore.custom(fur: 0xffffff, chest: 0xffffff)
        XCTAssertEqual(white.eye, 0x22140c)

        let base = CoatCore.base
        let target = CoatCore.preset(id: "tuxedo")!
        var pixels: [UInt8] = [
            // Opaque fur pixel -> remapped
            UInt8((base.fur >> 16) & 0xff), UInt8((base.fur >> 8) & 0xff), UInt8(base.fur & 0xff), 255,
            // Transparent fur pixel -> untouched
            UInt8((base.fur >> 16) & 0xff), UInt8((base.fur >> 8) & 0xff), UInt8(base.fur & 0xff), 0,
            // Opaque chest pixel -> remapped
            UInt8((base.chest >> 16) & 0xff), UInt8((base.chest >> 8) & 0xff), UInt8(base.chest & 0xff), 255,
            // Unrelated opaque pixel -> untouched
            0x11, 0x22, 0x33, 255,
        ]
        CoatCore.remapRGBA(&pixels, width: 4, height: 1, from: base, to: target)
        XCTAssertEqual(Array(pixels[0...3]), [0x34, 0x34, 0x3a, 255])
        XCTAssertEqual(Array(pixels[4...7]), [UInt8((base.fur >> 16) & 0xff), UInt8((base.fur >> 8) & 0xff), UInt8(base.fur & 0xff), 0])
        XCTAssertEqual(Array(pixels[8...11]), [0xf4, 0xf4, 0xf0, 255])
        XCTAssertEqual(Array(pixels[12...15]), [0x11, 0x22, 0x33, 255])
    }

    func testCoatCoreInvalidHexFallback() {
        XCTAssertNil(CoatCore.parse(nil))
        XCTAssertNil(CoatCore.parse(""))
        XCTAssertNil(CoatCore.parse("#12345"))
        XCTAssertNil(CoatCore.parse("zzzzzz"))
        XCTAssertEqual(CoatCore.parse("#AbCdEf"), 0xabcdef)
        XCTAssertEqual(KatSchema.sanitizeHex("not-hex", fallback: "9a6a4a"), "9a6a4a")
        XCTAssertEqual(KatSchema.sanitizeHex("#ABC123", fallback: "9a6a4a"), "abc123")
        XCTAssertEqual(CoatCore.resolve(coatID: "unknown", customFur: 0x112233, customChest: 0x445566), CoatCore.base)

        let badCatalog = Data(#"{"base":{"id":"bad","name":"Bad","fur":"zzzzzz","stripe":"000000","chest":"ffffff","outline":"111111","eye":"222222"},"presets":[]}"#.utf8)
        XCTAssertNil(CoatCore.loadCatalog(from: badCatalog))
    }

    func testMovesCoreWeightedSelectionAndBundledJSONParity() throws {
        let idles = MovesCore.embeddedCatalog.idles
        XCTAssertEqual(idles.count, 14)
        XCTAssertEqual(MovesCore.totalWeight(of: idles), 25)
        XCTAssertEqual(MovesCore.selectIdle(from: idles, roll: 0).label, "stands")
        XCTAssertEqual(MovesCore.selectIdle(from: idles, roll: 2).label, "stands")
        XCTAssertEqual(MovesCore.selectIdle(from: idles, roll: 3).label, "sits")
        XCTAssertEqual(MovesCore.selectIdle(from: idles, roll: 24).label, "hisses")

        // Confirm embedded catalogs stay strictly in sync with bundled mac/KatTodo/*.json.
        let macRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let coatsData = try Data(contentsOf: macRoot.appendingPathComponent("KatTodo/coats.json"))
        let movesData = try Data(contentsOf: macRoot.appendingPathComponent("KatTodo/moves.json"))
        XCTAssertEqual(CoatCore.loadCatalog(from: coatsData), CoatCore.embeddedCatalog)
        XCTAssertEqual(MovesCore.loadCatalog(from: movesData), MovesCore.embeddedCatalog)
    }
}
