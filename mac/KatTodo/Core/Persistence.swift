import Foundation

enum PersistenceError: Error, LocalizedError, Sendable, Equatable {
    case invalidBackupFormat
    case unsupportedSchemaVersion(Int)
    case decodeFailed(String)
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidBackupFormat:
            return "That file isn't a KAT-TODO backup."
        case .unsupportedSchemaVersion(let v):
            return "Unsupported backup schema version (\(v))."
        case .decodeFailed(let reason):
            return "Couldn't read that file: \(reason)"
        case .writeFailed(let reason):
            return "Couldn't save changes: \(reason)"
        }
    }
}

struct LoadResult: Sendable {
    var state: AppState
    var migratedFromV1: Bool
    var recoveredFromBackup: Bool
    var corruptBackupURL: URL?
    var warnings: [String]
}

enum Persistence {
    private static let stampLock = NSLock()
    private static let stampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f
    }()

    static func backupURL(for url: URL) -> URL {
        url.appendingPathExtension("bak")
    }

    static func tempURL(for url: URL) -> URL {
        url.appendingPathExtension("tmp")
    }

    /// Open items first ordered by `order` (then `created`), followed by ticked items.
    static func sortForCard(_ items: [TodoItem]) -> [TodoItem] {
        items.sorted { lhs, rhs in
            if lhs.done != rhs.done { return !lhs.done }
            if lhs.order != rhs.order { return lhs.order < rhs.order }
            return lhs.created < rhs.created
        }
    }

    static func normalizeOrders(_ items: [TodoItem]) -> [TodoItem] {
        items.enumerated().map { idx, item in
            var copy = item
            copy.order = idx
            return copy
        }
    }

    static func sanitize(_ raw: AppState) -> AppState {
        var state = raw
        state.schemaVersion = KatSchema.version

        var seenItemIDs = Set<String>()
        var cleanItems: [TodoItem] = []
        cleanItems.reserveCapacity(min(raw.items.count, KatSchema.maxItems))
        for item in raw.items {
            let text = KatSchema.clampText(item.text)
            guard !text.isEmpty else { continue }
            var id = KatSchema.clampID(item.id)
            if seenItemIDs.contains(id) { id = UUID().uuidString }
            seenItemIDs.insert(id)
            var copy = item
            copy.id = id
            copy.text = text
            copy.due = KatSchema.validDue(item.due)
            copy.created = item.created.isFinite ? item.created : Date().timeIntervalSince1970
            if let doneAt = item.completedAt {
                copy.completedAt = doneAt.isFinite ? doneAt : nil
            }
            copy.order = max(0, item.order)
            cleanItems.append(copy)
        }
        if cleanItems.count > KatSchema.maxItems {
            // Preserve open items first if over the cap.
            let openItems = cleanItems.filter { !$0.done }
            let doneItems = cleanItems.filter { $0.done }
            let keptOpen = Array(openItems.prefix(KatSchema.maxItems))
            let remaining = KatSchema.maxItems - keptOpen.count
            let keptDone = remaining > 0 ? Array(doneItems.prefix(remaining)) : []
            let keptIDs = Set((keptOpen + keptDone).map(\.id))
            cleanItems = cleanItems.filter { keptIDs.contains($0.id) }
        }
        state.items = normalizeOrders(cleanItems)

        var seenArchiveIDs = Set<String>()
        var cleanArchive: [ArchivedItem] = []
        cleanArchive.reserveCapacity(min(raw.archive.count, KatSchema.maxArchive))
        for item in raw.archive {
            let text = KatSchema.clampText(item.text)
            guard !text.isEmpty else { continue }
            var id = KatSchema.clampID(item.id)
            if seenArchiveIDs.contains(id) { id = UUID().uuidString }
            seenArchiveIDs.insert(id)
            var copy = item
            copy.id = id
            copy.text = text
            copy.due = KatSchema.validDue(item.due)
            copy.created = item.created.isFinite ? item.created : Date().timeIntervalSince1970
            copy.completedAt = item.completedAt.isFinite ? item.completedAt : copy.created
            cleanArchive.append(copy)
        }
        cleanArchive.sort { $0.completedAt > $1.completedAt }
        if cleanArchive.count > KatSchema.maxArchive {
            cleanArchive = Array(cleanArchive.prefix(KatSchema.maxArchive))
        }
        state.archive = cleanArchive

        var s = raw.settings
        s.every = KatSchema.normalizeInterval(s.every)
        s.snoozeUntil = KatSchema.normalizeEpochSeconds(s.snoozeUntil)
        s.theme = KatSchema.validThemes.contains(s.theme) ? s.theme : "system"
        s.popBg = KatSchema.validPopBgs.contains(s.popBg) ? s.popBg : "auto"
        s.coat = KatSchema.sanitizeCoatID(s.coat)
        s.customFur = KatSchema.sanitizeHex(s.customFur, fallback: "9a6a4a")
        s.customChest = KatSchema.sanitizeHex(s.customChest, fallback: "f6eee4")
        s.quietHours = QuietHours(
            enabled: s.quietHours.enabled,
            start: s.quietHours.start,
            end: s.quietHours.end
        )
        s.globalHotkey = String(s.globalHotkey.prefix(KatSchema.maxHotkeyLength))
        s.updateRepo = String(s.updateRepo.prefix(KatSchema.maxUpdateRepoLength))
        state.settings = s

        var r = raw.runtime
        r.activeSeconds = r.activeSeconds.isFinite ? max(0, r.activeSeconds) : 0
        state.runtime = r

        return state
    }

    static func decodeStrictV2(_ data: Data) -> AppState? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let version = obj["schemaVersion"] as? Int,
              version == KatSchema.version,
              let decoded = try? JSONDecoder().decode(AppState.self, from: data) else {
            return nil
        }
        return decoded
    }

    static func decodeV1Items(_ data: Data) -> [TodoItem]? {
        guard let array = try? JSONDecoder().decode([TodoItem].self, from: data) else {
            return nil
        }
        return array.enumerated().map { idx, item in
            var copy = item
            copy.order = idx
            return copy
        }
    }

    static func applyLegacyDefaults(_ defaults: LegacyDefaultsSnapshot?, to state: inout AppState) {
        guard let d = defaults else { return }
        if let every = d.every { state.settings.every = KatSchema.normalizeInterval(every) }
        if let popOn = d.popOn { state.settings.popOn = popOn }
        if let popBg = d.popBg, KatSchema.validPopBgs.contains(popBg) { state.settings.popBg = popBg }
        if let daily = d.dailyCheckIn { state.settings.dailyCheckIn = daily }
        if let coat = d.coat { state.settings.coat = KatSchema.sanitizeCoatID(coat) }
        if let fur = d.customFur { state.settings.customFur = KatSchema.sanitizeHex(fur, fallback: "9a6a4a") }
        if let chest = d.customChest { state.settings.customChest = KatSchema.sanitizeHex(chest, fallback: "f6eee4") }
        if let day = d.activeDay { state.runtime.activeDay = day }
        if let sec = d.activeSeconds, sec.isFinite { state.runtime.activeSeconds = max(0, sec) }
        if let checkDay = d.checkInDay { state.runtime.checkInDay = checkDay }
    }

    static func load(
        from v2URL: URL,
        legacyV1URL: URL? = nil,
        legacyDefaults: LegacyDefaultsSnapshot? = nil,
        now: Date = Date(),
        fileManager: FileManager = .default
    ) -> LoadResult {
        var warnings: [String] = []
        var corruptURL: URL?
        let bakURL = backupURL(for: v2URL)

        if fileManager.fileExists(atPath: v2URL.path) {
            if let data = try? Data(contentsOf: v2URL) {
                if let valid = decodeStrictV2(data) {
                    return LoadResult(
                        state: sanitize(valid),
                        migratedFromV1: false,
                        recoveredFromBackup: false,
                        corruptBackupURL: nil,
                        warnings: []
                    )
                }
                if let v1Items = decodeV1Items(data) {
                    var migrated = AppState(items: v1Items)
                    applyLegacyDefaults(legacyDefaults, to: &migrated)
                    return LoadResult(
                        state: sanitize(migrated),
                        migratedFromV1: true,
                        recoveredFromBackup: false,
                        corruptBackupURL: nil,
                        warnings: ["Migrated v1 task list from \(v2URL.lastPathComponent)."]
                    )
                }
            }
            // File exists but couldn't be decoded as valid v2 or v1: preserve it before falling back.
            corruptURL = preserveCorruptFile(at: v2URL, now: now, fileManager: fileManager)
            warnings.append("Saved file looked damaged; kept a copy at \(corruptURL?.lastPathComponent ?? "corrupt backup").")

            if fileManager.fileExists(atPath: bakURL.path),
               let bakData = try? Data(contentsOf: bakURL),
               let recovered = decodeStrictV2(bakData) {
                return LoadResult(
                    state: sanitize(recovered),
                    migratedFromV1: false,
                    recoveredFromBackup: true,
                    corruptBackupURL: corruptURL,
                    warnings: warnings + ["Recovered from backup file."]
                )
            }
        } else if fileManager.fileExists(atPath: bakURL.path),
                  let bakData = try? Data(contentsOf: bakURL),
                  let recovered = decodeStrictV2(bakData) {
            return LoadResult(
                state: sanitize(recovered),
                migratedFromV1: false,
                recoveredFromBackup: true,
                corruptBackupURL: nil,
                warnings: ["Recovered from backup file."]
            )
        }

        // Legacy v1 migration path (todos.json + optional UserDefaults snapshot).
        if let legacyV1URL, fileManager.fileExists(atPath: legacyV1URL.path) {
            if let data = try? Data(contentsOf: legacyV1URL),
               let v1Items = decodeV1Items(data) {
                var migrated = AppState(items: v1Items)
                applyLegacyDefaults(legacyDefaults, to: &migrated)
                return LoadResult(
                    state: sanitize(migrated),
                    migratedFromV1: true,
                    recoveredFromBackup: false,
                    corruptBackupURL: corruptURL,
                    warnings: warnings
                )
            } else {
                let savedCorrupt = preserveCorruptFile(at: legacyV1URL, now: now, fileManager: fileManager)
                corruptURL = corruptURL ?? savedCorrupt
                warnings.append("Legacy v1 file looked damaged; kept a copy at \(savedCorrupt?.lastPathComponent ?? "corrupt backup").")
            }
        }

        if let legacyDefaults, legacyDefaults.hasAnyValue {
            var migrated = AppState()
            applyLegacyDefaults(legacyDefaults, to: &migrated)
            return LoadResult(
                state: sanitize(migrated),
                migratedFromV1: true,
                recoveredFromBackup: false,
                corruptBackupURL: corruptURL,
                warnings: warnings
            )
        }

        return LoadResult(
            state: AppState(),
            migratedFromV1: false,
            recoveredFromBackup: false,
            corruptBackupURL: corruptURL,
            warnings: warnings
        )
    }

    /// Writes atomically via `.tmp`, rotating the previous valid file to `.bak` first.
    static func save(_ raw: AppState, to url: URL, fileManager: FileManager = .default) throws {
        let state = sanitize(raw)
        let dir = url.deletingLastPathComponent()
        do {
            try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            throw PersistenceError.writeFailed(error.localizedDescription)
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data: Data
        do {
            data = try encoder.encode(state)
        } catch {
            throw PersistenceError.writeFailed(error.localizedDescription)
        }

        let tmpURL = tempURL(for: url)
        do {
            try data.write(to: tmpURL, options: .atomic)
        } catch {
            throw PersistenceError.writeFailed(error.localizedDescription)
        }

        // Only rotate existing file to .bak if it is valid schema v2 JSON.
        if fileManager.fileExists(atPath: url.path),
           let existing = try? Data(contentsOf: url),
           decodeStrictV2(existing) != nil {
            let bakURL = backupURL(for: url)
            let bakTmp = tempURL(for: bakURL)
            do {
                try existing.write(to: bakTmp, options: .atomic)
                if fileManager.fileExists(atPath: bakURL.path) {
                    _ = try fileManager.replaceItemAt(bakURL, withItemAt: bakTmp)
                } else {
                    try fileManager.moveItem(at: bakTmp, to: bakURL)
                }
            } catch {
                try? fileManager.removeItem(at: bakTmp)
            }
        }

        do {
            if fileManager.fileExists(atPath: url.path) {
                _ = try fileManager.replaceItemAt(url, withItemAt: tmpURL)
            } else {
                try fileManager.moveItem(at: tmpURL, to: url)
            }
        } catch {
            try? fileManager.removeItem(at: tmpURL)
            throw PersistenceError.writeFailed(error.localizedDescription)
        }
    }

    static func preserveCorruptFile(at url: URL, now: Date = Date(), fileManager: FileManager = .default) -> URL? {
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        let stem = url.deletingPathExtension().lastPathComponent
        let dir = url.deletingLastPathComponent()
        stampLock.lock()
        let stamp = stampFormatter.string(from: now)
        stampLock.unlock()

        var candidate = dir.appendingPathComponent("\(stem).corrupt-\(stamp).json")
        var suffix = 1
        while fileManager.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(stem).corrupt-\(stamp)-\(suffix).json")
            suffix += 1
        }
        do {
            try fileManager.copyItem(at: url, to: candidate)
            return candidate
        } catch {
            return nil
        }
    }

    static func exportBackup(state raw: AppState, now: Date = Date()) throws -> Data {
        let state = sanitize(raw)
        let envelope = BackupEnvelope(
            format: KatSchema.backupFormat,
            schemaVersion: KatSchema.version,
            exportedAt: now.timeIntervalSince1970,
            items: state.items,
            archive: state.archive,
            settings: state.settings
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            return try encoder.encode(envelope)
        } catch {
            throw PersistenceError.writeFailed(error.localizedDescription)
        }
    }

    static func importBackup(data: Data, into current: AppState, mode: ImportMode) throws -> AppState {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PersistenceError.invalidBackupFormat
        }

        let importedItems: [TodoItem]
        let importedArchive: [ArchivedItem]
        let importedSettings: AppSettings

        if let format = obj["format"] as? String {
            guard format == KatSchema.backupFormat else {
                throw PersistenceError.invalidBackupFormat
            }
            guard let version = obj["schemaVersion"] as? Int else {
                throw PersistenceError.invalidBackupFormat
            }
            guard version == KatSchema.version else {
                throw PersistenceError.unsupportedSchemaVersion(version)
            }
            do {
                let envelope = try JSONDecoder().decode(BackupEnvelope.self, from: data)
                importedItems = envelope.items
                importedArchive = envelope.archive
                importedSettings = envelope.settings
            } catch {
                throw PersistenceError.decodeFailed(error.localizedDescription)
            }
        } else if let version = obj["schemaVersion"] as? Int {
            guard version == KatSchema.version else {
                throw PersistenceError.unsupportedSchemaVersion(version)
            }
            do {
                let rawState = try JSONDecoder().decode(AppState.self, from: data)
                importedItems = rawState.items
                importedArchive = rawState.archive
                importedSettings = rawState.settings
            } catch {
                throw PersistenceError.decodeFailed(error.localizedDescription)
            }
        } else {
            throw PersistenceError.invalidBackupFormat
        }

        var next = current
        switch mode {
        case .replace:
            next.items = importedItems
            next.archive = importedArchive
            var mergedSettings = importedSettings
            mergedSettings.updateRepo = current.settings.updateRepo
            next.settings = mergedSettings
        case .merge:
            var existingItemIDs = Set(current.items.map(\.id))
            var mergedItems = current.items
            for item in importedItems where !existingItemIDs.contains(item.id) {
                existingItemIDs.insert(item.id)
                mergedItems.append(item)
            }
            next.items = mergedItems

            var existingArchiveIDs = Set(current.archive.map(\.id))
            var mergedArchive = current.archive
            for item in importedArchive where !existingArchiveIDs.contains(item.id) {
                existingArchiveIDs.insert(item.id)
                mergedArchive.append(item)
            }
            next.archive = mergedArchive
        }
        return sanitize(next)
    }
}
