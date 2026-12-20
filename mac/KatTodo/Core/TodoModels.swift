import Foundation

enum KatSchema {
    static let version = 2
    static let backupFormat = "kat-todo-backup"
    static let maxIDLength = 128
    static let maxTextLength = 300
    static let maxItems = 500
    static let maxArchive = 500
    static let maxHotkeyLength = 64
    static let maxUpdateRepoLength = 128
    static let validIntervals: [Double] = [900, 1800, 3600, 7200, 10800]
    static let validThemes: Set<String> = ["system", "dark", "light"]
    static let validPopBgs: Set<String> = ["auto", "dark", "light", "image"]
    static let defaultHotkey = "Command+Shift+K"
    static let defaultUpdateRepo = "margoni007/kat-todo"

    static func clampText(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count <= maxTextLength { return trimmed }
        return String(trimmed.prefix(maxTextLength))
    }

    static func clampID(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return UUID().uuidString }
        if trimmed.count <= maxIDLength { return trimmed }
        return String(trimmed.prefix(maxIDLength))
    }

    static func normalizeInterval(_ value: Double) -> Double {
        if validIntervals.contains(value) { return value }
        guard value.isFinite, value > 0 else { return 3600 }
        return validIntervals.min(by: { abs($0 - value) < abs($1 - value) }) ?? 3600
    }

    static func validDue(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let bytes = Array(s.utf8)
        guard bytes.count == 10,
              bytes[4] == UInt8(ascii: "-"),
              bytes[7] == UInt8(ascii: "-") else { return nil }
        let digitIndices = [0, 1, 2, 3, 5, 6, 8, 9]
        for idx in digitIndices {
            if bytes[idx] < UInt8(ascii: "0") || bytes[idx] > UInt8(ascii: "9") {
                return nil
            }
        }
        guard let year = Int(s.prefix(4)),
              let month = Int(s.dropFirst(5).prefix(2)),
              let day = Int(s.suffix(2)),
              (1970...9999).contains(year),
              (1...12).contains(month),
              (1...31).contains(day) else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        var comps = DateComponents()
        comps.year = year
        comps.month = month
        comps.day = day
        guard let date = cal.date(from: comps) else { return nil }
        let back = cal.dateComponents([.year, .month, .day], from: date)
        guard back.year == year, back.month == month, back.day == day else { return nil }
        return s
    }

    static func sanitizeHex(_ raw: String?, fallback: String) -> String {
        guard var s = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {
            return fallback
        }
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6 else { return fallback }
        for ch in s.utf8 {
            let isDigit = ch >= UInt8(ascii: "0") && ch <= UInt8(ascii: "9")
            let isHex = ch >= UInt8(ascii: "a") && ch <= UInt8(ascii: "f")
            if !isDigit && !isHex { return fallback }
        }
        return s
    }

    static func sanitizeCoatID(_ raw: String?) -> String {
        guard let s = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !s.isEmpty, s.count <= 20 else { return "ginger" }
        for ch in s.utf8 {
            if ch < UInt8(ascii: "a") || ch > UInt8(ascii: "z") { return "ginger" }
        }
        return s
    }

    static func normalizeEpochSeconds(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        let clamped = max(0, value)
        return clamped > 1e11 ? clamped / 1000.0 : clamped
    }

    static func sanitizeTimeHHMM(_ raw: String?, fallback: String) -> String {
        guard let raw else { return fallback }
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Scheduler.parseMinutesHHMM(s) != nil else { return fallback }
        return s
    }
}

enum Priority: String, Codable, CaseIterable, Hashable, Identifiable, Sendable {
    case none
    case normal
    case high

    var id: String { rawValue }

    var label: String {
        switch self {
        case .none: return "None"
        case .normal: return "Normal"
        case .high: return "High"
        }
    }

    var rank: Int {
        switch self {
        case .none: return 0
        case .normal: return 1
        case .high: return 2
        }
    }
}

/// One thing to do. `done` means ticked: it stays, highlighted, until the cat's next visit (or archive).
struct TodoItem: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var text: String
    var done: Bool
    var created: Double
    var completedAt: Double?
    var due: String?
    var priority: Priority
    var order: Int

    enum CodingKeys: String, CodingKey {
        case id, text, done, created, completedAt, due, priority, order
    }

    init(
        id: String = UUID().uuidString,
        text: String,
        done: Bool = false,
        created: Double = Date().timeIntervalSince1970,
        completedAt: Double? = nil,
        due: String? = nil,
        priority: Priority = .none,
        order: Int = 0
    ) {
        self.id = id
        self.text = text
        self.done = done
        self.created = created
        self.completedAt = completedAt
        self.due = due
        self.priority = priority
        self.order = max(0, order)
    }

    /// Decodes both v1 items (id, text, done, created) and v2 items cleanly.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawID = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        id = rawID
        text = try c.decode(String.self, forKey: .text)
        done = try c.decodeIfPresent(Bool.self, forKey: .done) ?? false
        created = try c.decodeIfPresent(Double.self, forKey: .created) ?? Date().timeIntervalSince1970
        completedAt = try c.decodeIfPresent(Double.self, forKey: .completedAt)
        due = KatSchema.validDue(try c.decodeIfPresent(String.self, forKey: .due))
        if let rawPriority = try c.decodeIfPresent(String.self, forKey: .priority),
           let parsed = Priority(rawValue: rawPriority.lowercased()) {
            priority = parsed
        } else {
            priority = .none
        }
        order = max(0, try c.decodeIfPresent(Int.self, forKey: .order) ?? 0)
    }

    /// Explicitly encodes nullable fields (`completedAt`, `due`) to match shared/schema-v2.json.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(text, forKey: .text)
        try c.encode(done, forKey: .done)
        try c.encode(created, forKey: .created)
        try c.encode(completedAt, forKey: .completedAt)
        try c.encode(due, forKey: .due)
        try c.encode(priority, forKey: .priority)
        try c.encode(max(0, order), forKey: .order)
    }
}

struct ArchivedItem: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var text: String
    var created: Double
    var completedAt: Double
    var due: String?
    var priority: Priority

    enum CodingKeys: String, CodingKey {
        case id, text, created, completedAt, due, priority
    }

    init(
        id: String,
        text: String,
        created: Double,
        completedAt: Double,
        due: String? = nil,
        priority: Priority = .none
    ) {
        self.id = id
        self.text = text
        self.created = created
        self.completedAt = completedAt
        self.due = due
        self.priority = priority
    }

    init(from item: TodoItem, completedAt: Double) {
        self.id = item.id
        self.text = item.text
        self.created = item.created
        self.completedAt = completedAt
        self.due = item.due
        self.priority = item.priority
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        text = try c.decode(String.self, forKey: .text)
        created = try c.decodeIfPresent(Double.self, forKey: .created) ?? Date().timeIntervalSince1970
        completedAt = try c.decodeIfPresent(Double.self, forKey: .completedAt) ?? Date().timeIntervalSince1970
        due = KatSchema.validDue(try c.decodeIfPresent(String.self, forKey: .due))
        if let rawPriority = try c.decodeIfPresent(String.self, forKey: .priority),
           let parsed = Priority(rawValue: rawPriority.lowercased()) {
            priority = parsed
        } else {
            priority = .none
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(text, forKey: .text)
        try c.encode(created, forKey: .created)
        try c.encode(completedAt, forKey: .completedAt)
        try c.encode(due, forKey: .due)
        try c.encode(priority, forKey: .priority)
    }

    func toTodoItem(order: Int) -> TodoItem {
        TodoItem(
            id: id,
            text: text,
            done: false,
            created: created,
            completedAt: nil,
            due: due,
            priority: priority,
            order: order
        )
    }
}

struct QuietHours: Codable, Equatable, Hashable, Sendable {
    var enabled: Bool
    var start: String
    var end: String

    init(enabled: Bool = false, start: String = "22:00", end: String = "08:00") {
        self.enabled = enabled
        self.start = KatSchema.sanitizeTimeHHMM(start, fallback: "22:00")
        self.end = KatSchema.sanitizeTimeHHMM(end, fallback: "08:00")
    }

    enum CodingKeys: String, CodingKey {
        case enabled, start, end
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        start = KatSchema.sanitizeTimeHHMM(try c.decodeIfPresent(String.self, forKey: .start), fallback: "22:00")
        end = KatSchema.sanitizeTimeHHMM(try c.decodeIfPresent(String.self, forKey: .end), fallback: "08:00")
    }
}

struct AppSettings: Codable, Equatable, Sendable {
    var every: Double
    var popOn: Bool
    var snoozeUntil: Double
    var theme: String
    var popBg: String
    var coat: String
    var customFur: String
    var customChest: String
    var dailyCheckIn: Bool
    var openAtLogin: Bool
    var quietHours: QuietHours
    var pauseInFullscreen: Bool
    var soundEnabled: Bool
    var globalHotkey: String
    var updateRepo: String

    enum CodingKeys: String, CodingKey {
        case every, popOn, snoozeUntil, theme, popBg, coat, customFur, customChest
        case dailyCheckIn, openAtLogin, quietHours, pauseInFullscreen, soundEnabled
        case globalHotkey, updateRepo
    }

    init(
        every: Double = 3600,
        popOn: Bool = true,
        snoozeUntil: Double = 0,
        theme: String = "system",
        popBg: String = "auto",
        coat: String = "ginger",
        customFur: String = "9a6a4a",
        customChest: String = "f6eee4",
        dailyCheckIn: Bool = true,
        openAtLogin: Bool = false,
        quietHours: QuietHours = QuietHours(),
        pauseInFullscreen: Bool = true,
        soundEnabled: Bool = false,
        globalHotkey: String = KatSchema.defaultHotkey,
        updateRepo: String = KatSchema.defaultUpdateRepo
    ) {
        self.every = every
        self.popOn = popOn
        self.snoozeUntil = max(0, snoozeUntil)
        self.theme = theme
        self.popBg = popBg
        self.coat = coat
        self.customFur = customFur
        self.customChest = customChest
        self.dailyCheckIn = dailyCheckIn
        self.openAtLogin = openAtLogin
        self.quietHours = quietHours
        self.pauseInFullscreen = pauseInFullscreen
        self.soundEnabled = soundEnabled
        self.globalHotkey = globalHotkey
        self.updateRepo = updateRepo
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        every = KatSchema.normalizeInterval(try c.decodeIfPresent(Double.self, forKey: .every) ?? 3600)
        popOn = try c.decodeIfPresent(Bool.self, forKey: .popOn) ?? true
        let rawSnooze = try c.decodeIfPresent(Double.self, forKey: .snoozeUntil) ?? 0
        snoozeUntil = KatSchema.normalizeEpochSeconds(rawSnooze)
        let rawTheme = try c.decodeIfPresent(String.self, forKey: .theme) ?? "system"
        theme = KatSchema.validThemes.contains(rawTheme) ? rawTheme : "system"
        let rawPopBg = try c.decodeIfPresent(String.self, forKey: .popBg) ?? "auto"
        popBg = KatSchema.validPopBgs.contains(rawPopBg) ? rawPopBg : "auto"
        coat = KatSchema.sanitizeCoatID(try c.decodeIfPresent(String.self, forKey: .coat))
        customFur = KatSchema.sanitizeHex(try c.decodeIfPresent(String.self, forKey: .customFur), fallback: "9a6a4a")
        customChest = KatSchema.sanitizeHex(try c.decodeIfPresent(String.self, forKey: .customChest), fallback: "f6eee4")
        dailyCheckIn = try c.decodeIfPresent(Bool.self, forKey: .dailyCheckIn) ?? true
        openAtLogin = try c.decodeIfPresent(Bool.self, forKey: .openAtLogin) ?? false
        quietHours = try c.decodeIfPresent(QuietHours.self, forKey: .quietHours) ?? QuietHours()
        pauseInFullscreen = try c.decodeIfPresent(Bool.self, forKey: .pauseInFullscreen) ?? true
        soundEnabled = try c.decodeIfPresent(Bool.self, forKey: .soundEnabled) ?? false
        let hk = try c.decodeIfPresent(String.self, forKey: .globalHotkey) ?? KatSchema.defaultHotkey
        globalHotkey = String(hk.prefix(KatSchema.maxHotkeyLength))
        let repo = try c.decodeIfPresent(String.self, forKey: .updateRepo) ?? KatSchema.defaultUpdateRepo
        updateRepo = String(repo.prefix(KatSchema.maxUpdateRepoLength))
    }
}

struct RuntimeState: Codable, Equatable, Sendable {
    var activeDay: String
    var activeSeconds: Double
    var checkInDay: String
    var firstRunDone: Bool
    var lastSlot: Int?

    enum CodingKeys: String, CodingKey {
        case activeDay, activeSeconds, checkInDay, firstRunDone, lastSlot
    }

    init(
        activeDay: String = "",
        activeSeconds: Double = 0,
        checkInDay: String = "",
        firstRunDone: Bool = false,
        lastSlot: Int? = nil
    ) {
        self.activeDay = activeDay
        self.activeSeconds = max(0, activeSeconds)
        self.checkInDay = checkInDay
        self.firstRunDone = firstRunDone
        self.lastSlot = lastSlot
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        activeDay = try c.decodeIfPresent(String.self, forKey: .activeDay) ?? ""
        let rawSec = try c.decodeIfPresent(Double.self, forKey: .activeSeconds) ?? 0
        activeSeconds = rawSec.isFinite ? max(0, rawSec) : 0
        checkInDay = try c.decodeIfPresent(String.self, forKey: .checkInDay) ?? ""
        firstRunDone = try c.decodeIfPresent(Bool.self, forKey: .firstRunDone) ?? false
        lastSlot = try c.decodeIfPresent(Int.self, forKey: .lastSlot)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(activeDay, forKey: .activeDay)
        try c.encode(activeSeconds.isFinite ? max(0, activeSeconds) : 0, forKey: .activeSeconds)
        try c.encode(checkInDay, forKey: .checkInDay)
        try c.encode(firstRunDone, forKey: .firstRunDone)
        try c.encode(lastSlot, forKey: .lastSlot)
    }
}

struct AppState: Codable, Equatable, Sendable {
    var schemaVersion: Int
    var items: [TodoItem]
    var archive: [ArchivedItem]
    var settings: AppSettings
    var runtime: RuntimeState

    enum CodingKeys: String, CodingKey {
        case schemaVersion, items, archive, settings, runtime
    }

    init(
        schemaVersion: Int = KatSchema.version,
        items: [TodoItem] = [],
        archive: [ArchivedItem] = [],
        settings: AppSettings = AppSettings(),
        runtime: RuntimeState = RuntimeState()
    ) {
        self.schemaVersion = schemaVersion
        self.items = items
        self.archive = archive
        self.settings = settings
        self.runtime = runtime
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? KatSchema.version
        items = try c.decodeIfPresent([TodoItem].self, forKey: .items) ?? []
        archive = try c.decodeIfPresent([ArchivedItem].self, forKey: .archive) ?? []
        settings = try c.decodeIfPresent(AppSettings.self, forKey: .settings) ?? AppSettings()
        runtime = try c.decodeIfPresent(RuntimeState.self, forKey: .runtime) ?? RuntimeState()
    }
}

struct BackupEnvelope: Codable, Equatable, Sendable {
    var format: String
    var schemaVersion: Int
    var exportedAt: Double
    var items: [TodoItem]
    var archive: [ArchivedItem]
    var settings: AppSettings

    enum CodingKeys: String, CodingKey {
        case format, schemaVersion, exportedAt, items, archive, settings
    }

    init(
        format: String = KatSchema.backupFormat,
        schemaVersion: Int = KatSchema.version,
        exportedAt: Double = Date().timeIntervalSince1970,
        items: [TodoItem],
        archive: [ArchivedItem],
        settings: AppSettings
    ) {
        self.format = format
        self.schemaVersion = schemaVersion
        self.exportedAt = exportedAt
        self.items = items
        self.archive = archive
        self.settings = settings
    }

    private static func parseISO8601(_ raw: String) -> Double? {
        let withFrac = ISO8601DateFormatter()
        withFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFrac.date(from: raw), date.timeIntervalSince1970.isFinite {
            return date.timeIntervalSince1970
        }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let date = plain.date(from: raw), date.timeIntervalSince1970.isFinite {
            return date.timeIntervalSince1970
        }
        return nil
    }

    private static func formatISO8601(_ epochSeconds: Double) -> String {
        let safe = epochSeconds.isFinite ? epochSeconds : Date().timeIntervalSince1970
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: Date(timeIntervalSince1970: safe))
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        format = try c.decode(String.self, forKey: .format)
        schemaVersion = try c.decode(Int.self, forKey: .schemaVersion)
        let hasExportedAt: Bool
        if c.contains(.exportedAt) {
            hasExportedAt = !(try c.decodeNil(forKey: .exportedAt))
        } else {
            hasExportedAt = false
        }
        if hasExportedAt {
            if let num = try? c.decode(Double.self, forKey: .exportedAt) {
                guard num.isFinite else {
                    throw DecodingError.dataCorruptedError(
                        forKey: .exportedAt,
                        in: c,
                        debugDescription: "Invalid numeric exportedAt timestamp."
                    )
                }
                exportedAt = num
            } else if let str = try? c.decode(String.self, forKey: .exportedAt) {
                guard let parsed = Self.parseISO8601(str) else {
                    throw DecodingError.dataCorruptedError(
                        forKey: .exportedAt,
                        in: c,
                        debugDescription: "Invalid ISO-8601 exportedAt string: \(str)"
                    )
                }
                exportedAt = parsed
            } else {
                throw DecodingError.dataCorruptedError(
                    forKey: .exportedAt,
                    in: c,
                    debugDescription: "exportedAt must be an ISO-8601 string or numeric timestamp."
                )
            }
        } else {
            exportedAt = Date().timeIntervalSince1970
        }
        items = try c.decodeIfPresent([TodoItem].self, forKey: .items) ?? []
        archive = try c.decodeIfPresent([ArchivedItem].self, forKey: .archive) ?? []
        settings = try c.decodeIfPresent(AppSettings.self, forKey: .settings) ?? AppSettings()
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(format, forKey: .format)
        try c.encode(schemaVersion, forKey: .schemaVersion)
        try c.encode(Self.formatISO8601(exportedAt), forKey: .exportedAt)
        try c.encode(items, forKey: .items)
        try c.encode(archive, forKey: .archive)
        try c.encode(settings, forKey: .settings)
    }
}

enum ImportMode: String, Sendable {
    case merge
    case replace
}

/// Optional snapshot of legacy v1 UserDefaults settings for pure migration without importing AppKit.
struct LegacyDefaultsSnapshot: Sendable {
    var every: Double?
    var popOn: Bool?
    var popBg: String?
    var dailyCheckIn: Bool?
    var coat: String?
    var customFur: String?
    var customChest: String?
    var activeDay: String?
    var activeSeconds: Double?
    var checkInDay: String?

    init(
        every: Double? = nil,
        popOn: Bool? = nil,
        popBg: String? = nil,
        dailyCheckIn: Bool? = nil,
        coat: String? = nil,
        customFur: String? = nil,
        customChest: String? = nil,
        activeDay: String? = nil,
        activeSeconds: Double? = nil,
        checkInDay: String? = nil
    ) {
        self.every = every
        self.popOn = popOn
        self.popBg = popBg
        self.dailyCheckIn = dailyCheckIn
        self.coat = coat
        self.customFur = customFur
        self.customChest = customChest
        self.activeDay = activeDay
        self.activeSeconds = activeSeconds
        self.checkInDay = checkInDay
    }

    var hasAnyValue: Bool {
        every != nil || popOn != nil || popBg != nil || dailyCheckIn != nil ||
        coat != nil || customFur != nil || customChest != nil ||
        activeDay != nil || activeSeconds != nil || checkInDay != nil
    }
}
