import Foundation
import SwiftUI
import AppKit
import CoreText
import ImageIO
import UniformTypeIdentifiers
import ServiceManagement

/// Separate observable countdown so 15-second heartbeat ticks never re-render MainView or Cat Studio swatches.
@MainActor
final class CountdownModel: ObservableObject {
    @Published var now = Date()
    @Published var minutesToNext: Int = 60
    @Published var isSnoozed = false
    @Published var snoozeLabel: String?

    func refresh(now: Date = Date(), every: Double, snoozeUntil: Double) {
        self.now = now
        let remaining = Scheduler.minutesToNext(now: now, every: every, snoozeUntil: snoozeUntil)
        if minutesToNext != remaining { minutesToNext = remaining }
        let active = snoozeUntil > now.timeIntervalSince1970
        if isSnoozed != active { isSnoozed = active }
        let label: String?
        if active {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeStyle = .short
            f.dateStyle = .none
            label = "Snoozed until \(f.string(from: Date(timeIntervalSince1970: snoozeUntil)))"
        } else {
            label = nil
        }
        if snoozeLabel != label { snoozeLabel = label }
    }
}

enum TaskFilter: String, CaseIterable, Identifiable {
    case all
    case today
    case scheduled

    var id: String { rawValue }
    var label: String {
        switch self {
        case .all: return "All"
        case .today: return "Today"
        case .scheduled: return "Scheduled"
        }
    }
}

enum ImageImportError: Error, LocalizedError {
    case tooLarge
    case unreadable
    case encodeFailed
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .tooLarge: return "That image is larger than 15 MB. Please pick a smaller file."
        case .unreadable: return "That file couldn't be opened as a picture."
        case .encodeFailed: return "Couldn't convert that picture."
        case .writeFailed(let msg): return "Couldn't save that picture: \(msg)"
        }
    }
}

private struct UndoSnapshot {
    let label: String
    let items: [TodoItem]
    let archive: [ArchivedItem]
}

@MainActor
final class Store: ObservableObject {
    static let shared = Store()
    static let maxUndoSnapshots = 20
    static let maxImageBytes = 15 * 1024 * 1024
    static let maxBackupBytes = 5 * 1024 * 1024
    static let maxImageEdgePixels = 1280

    let countdown = CountdownModel()
    let appSupportDirectory: URL
    private let fileURL: URL
    private let legacyV1URL: URL
    private let imageURL: URL
    private let legacyImageURL: URL

    @Published private(set) var items: [TodoItem] = []
    @Published private(set) var archive: [ArchivedItem] = []
    @Published private(set) var customImage: NSImage?
    @Published private(set) var coatRevision: Int = 0
    @Published private(set) var undoLabel: String?
    @Published var statusNotice: String?
    @Published var loginItemStatus: SMAppService.Status = SMAppService.mainApp.status
    @Published private var settings: AppSettings
    private var runtime: RuntimeState
    private var undoStack: [UndoSnapshot] = []
    private var repaintTask: Task<Void, Never>?
    private var activePersistCounter = 0

    // MARK: Settings accessors

    var every: Double {
        get { settings.every }
        set {
            let normalized = KatSchema.normalizeInterval(newValue)
            guard settings.every != normalized else { return }
            objectWillChange.send()
            settings.every = normalized
            runtime.lastSlot = Scheduler.slot(now: Date(), every: normalized)
            save()
            refreshCountdown()
        }
    }

    var popOn: Bool {
        get { settings.popOn }
        set {
            guard settings.popOn != newValue else { return }
            objectWillChange.send()
            settings.popOn = newValue
            save()
        }
    }

    var snoozeUntil: Double { settings.snoozeUntil }

    var theme: String {
        get { settings.theme }
        set {
            guard KatSchema.validThemes.contains(newValue), settings.theme != newValue else { return }
            objectWillChange.send()
            settings.theme = newValue
            save()
        }
    }

    var popBg: String {
        get { settings.popBg }
        set {
            guard KatSchema.validPopBgs.contains(newValue), settings.popBg != newValue else { return }
            objectWillChange.send()
            settings.popBg = newValue
            save()
        }
    }

    var coatID: String {
        get { settings.coat }
        set {
            let sanitized = KatSchema.sanitizeCoatID(newValue)
            guard settings.coat != sanitized else { return }
            objectWillChange.send()
            settings.coat = sanitized
            save()
            scheduleCoatRepaint()
        }
    }

    var customFur: UInt32 {
        get { Coat.parse(settings.customFur) ?? 0x9a6a4a }
        set {
            let hex = Coat.hex(newValue)
            guard settings.customFur != hex else { return }
            objectWillChange.send()
            settings.customFur = hex
            save()
            if settings.coat == "custom" { scheduleCoatRepaint() }
        }
    }

    var customChest: UInt32 {
        get { Coat.parse(settings.customChest) ?? 0xf6eee4 }
        set {
            let hex = Coat.hex(newValue)
            guard settings.customChest != hex else { return }
            objectWillChange.send()
            settings.customChest = hex
            save()
            if settings.coat == "custom" { scheduleCoatRepaint() }
        }
    }

    var dailyCheckIn: Bool {
        get { settings.dailyCheckIn }
        set {
            guard settings.dailyCheckIn != newValue else { return }
            objectWillChange.send()
            settings.dailyCheckIn = newValue
            save()
        }
    }

    var quietHours: QuietHours {
        get { settings.quietHours }
        set {
            guard settings.quietHours != newValue else { return }
            objectWillChange.send()
            settings.quietHours = newValue
            save()
        }
    }

    var pauseInFullscreen: Bool {
        get { settings.pauseInFullscreen }
        set {
            guard settings.pauseInFullscreen != newValue else { return }
            objectWillChange.send()
            settings.pauseInFullscreen = newValue
            save()
        }
    }

    var soundEnabled: Bool {
        get { settings.soundEnabled }
        set {
            guard settings.soundEnabled != newValue else { return }
            objectWillChange.send()
            settings.soundEnabled = newValue
            save()
        }
    }

    var globalHotkey: String { settings.globalHotkey }
    var updateRepo: String { settings.updateRepo }

    var coat: Coat {
        CoatCore.resolve(coatID: settings.coat, customFur: customFur, customChest: customChest)
    }

    var preferredColorScheme: ColorScheme? {
        switch settings.theme {
        case "dark": return .dark
        case "light": return .light
        default: return nil
        }
    }

    var releasesURL: URL {
        URL(string: "https://github.com/margoni007/kat-todo/releases/latest")!
    }

    var canUndo: Bool { !undoStack.isEmpty }
    var open: [TodoItem] { items.filter { !$0.done } }
    var finished: [TodoItem] { items.filter { $0.done } }
    var sortedForCard: [TodoItem] { Persistence.sortForCard(items) }

    var runtimeSnapshot: RuntimeState { runtime }
    var settingsSnapshot: AppSettings { settings }

    var stateSnapshot: AppState {
        AppState(
            schemaVersion: KatSchema.version,
            items: items,
            archive: archive,
            settings: settings,
            runtime: runtime
        )
    }

    // MARK: Init & Migration

    private static func readLegacyDefaults() -> LegacyDefaultsSnapshot? {
        let ud = UserDefaults.standard
        let snap = LegacyDefaultsSnapshot(
            every: ud.object(forKey: "every") as? Double,
            popOn: ud.object(forKey: "popOn") as? Bool,
            popBg: ud.string(forKey: "popBg"),
            dailyCheckIn: ud.object(forKey: "dailyCheckIn") as? Bool,
            coat: ud.string(forKey: "coat"),
            customFur: ud.string(forKey: "customFur"),
            customChest: ud.string(forKey: "customChest"),
            activeDay: ud.string(forKey: "activeDay"),
            activeSeconds: ud.object(forKey: "activeSeconds") as? Double,
            checkInDay: ud.string(forKey: "checkInDay")
        )
        return snap.hasAnyValue ? snap : nil
    }

    init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("KAT-TODO", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        appSupportDirectory = dir
        fileURL = dir.appendingPathComponent("kattodo.json")
        legacyV1URL = dir.appendingPathComponent("todos.json")
        imageURL = dir.appendingPathComponent("popup-background.jpg")
        legacyImageURL = dir.appendingPathComponent("popup-background")

        let loadResult = Persistence.load(
            from: fileURL,
            legacyV1URL: legacyV1URL,
            legacyDefaults: Self.readLegacyDefaults()
        )
        items = loadResult.state.items
        archive = loadResult.state.archive
        settings = loadResult.state.settings
        runtime = loadResult.state.runtime

        if let img = NSImage(contentsOf: imageURL) {
            customImage = img
        } else if let legacyImg = NSImage(contentsOf: legacyImageURL) {
            customImage = legacyImg
        }
        if settings.popBg == "image" && customImage == nil {
            settings.popBg = "auto"
        }

        if !loadResult.warnings.isEmpty {
            statusNotice = loadResult.warnings.joined(separator: " ")
        }

        if loadResult.migratedFromV1 {
            // Preserve the legacy v1 todos.json as todos.v1.bak before writing v2 kattodo.json.
            let v1Backup = dir.appendingPathComponent("todos.v1.bak")
            if FileManager.default.fileExists(atPath: legacyV1URL.path),
               !FileManager.default.fileExists(atPath: v1Backup.path) {
                try? FileManager.default.copyItem(at: legacyV1URL, to: v1Backup)
            }
            save()
        }

        refreshLoginItemStatus()
        refreshCountdown()
    }

    func save() {
        do {
            try Persistence.save(stateSnapshot, to: fileURL)
        } catch {
            statusNotice = error.localizedDescription
        }
    }

    func refreshCountdown(now: Date = Date()) {
        countdown.refresh(now: now, every: settings.every, snoozeUntil: settings.snoozeUntil)
    }

    func refreshLoginItemStatus() {
        let status = SMAppService.mainApp.status
        loginItemStatus = status
        settings.openAtLogin = (status == .enabled)
    }

    func setOpenAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            statusNotice = "Couldn't change Open at Login. Move KAT-TODO to your Applications folder first."
        }
        refreshLoginItemStatus()
        if loginItemStatus == .requiresApproval {
            statusNotice = "Open System Settings → General → Login Items to approve KAT-TODO."
        }
        save()
    }

    // MARK: Debounced off-main coat repaint

    private func scheduleCoatRepaint() {
        repaintTask?.cancel()
        let target = coat
        repaintTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 80_000_000)
            guard !Task.isCancelled else { return }
            await Assets.repaintAsync(target)
            guard !Task.isCancelled else { return }
            self?.coatRevision &+= 1
        }
    }

    // MARK: Custom background image (<=15MB, <=1280px JPEG 0.85, atomic write BEFORE swap)

    func setCustomImage(from url: URL) -> Result<Void, ImageImportError> {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        if let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
           let size = values.fileSize, size > Self.maxImageBytes {
            return .failure(.tooLarge)
        }

        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) else {
            return .failure(.unreadable)
        }

        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: Self.maxImageEdgePixels,
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
            return .failure(.unreadable)
        }

        let outData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            outData,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            return .failure(.encodeFailed)
        }
        let destProps: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.85]
        CGImageDestinationAddImage(destination, thumbnail, destProps as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            return .failure(.encodeFailed)
        }

        let jpegData = outData as Data
        if jpegData.count > Self.maxImageBytes {
            return .failure(.tooLarge)
        }
        guard let nsImage = NSImage(data: jpegData) else {
            return .failure(.unreadable)
        }

        do {
            try jpegData.write(to: imageURL, options: .atomic)
        } catch {
            return .failure(.writeFailed(error.localizedDescription))
        }

        customImage = nsImage
        objectWillChange.send()
        settings.popBg = "image"
        save()
        return .success(())
    }

    func removeCustomImage() {
        try? FileManager.default.removeItem(at: imageURL)
        try? FileManager.default.removeItem(at: legacyImageURL)
        customImage = nil
        if settings.popBg == "image" {
            objectWillChange.send()
            settings.popBg = "auto"
            save()
        }
    }

    // MARK: Runtime & Scheduler integration

    func applyTick(_ result: TickResult) {
        let dayChanged = runtime.activeDay != result.activeDay
        let slotChanged = runtime.lastSlot != result.newLastSlot
        runtime.activeDay = result.activeDay
        runtime.activeSeconds = result.activeSeconds
        runtime.lastSlot = result.newLastSlot
        activePersistCounter += 1
        if dayChanged || slotChanged || activePersistCounter >= 4 {
            activePersistCounter = 0
            save()
        }
    }

    func markCheckedIn(now: Date = Date()) {
        runtime.checkInDay = Scheduler.dayKey(now)
        save()
    }

    func snooze(preset: SnoozePreset, now: Date = Date()) {
        objectWillChange.send()
        settings.snoozeUntil = Scheduler.computeSnoozeUntil(now: now, preset: preset)
        save()
        refreshCountdown(now: now)
    }

    func clearSnooze(now: Date = Date()) {
        guard settings.snoozeUntil > 0 else { return }
        objectWillChange.send()
        settings.snoozeUntil = 0
        runtime.lastSlot = Scheduler.slot(now: now, every: settings.every)
        save()
        refreshCountdown(now: now)
    }

    // MARK: Undo

    private func pushUndo(label: String) {
        undoStack.append(UndoSnapshot(label: label, items: items, archive: archive))
        if undoStack.count > Self.maxUndoSnapshots {
            undoStack.removeFirst(undoStack.count - Self.maxUndoSnapshots)
        }
        undoLabel = label
    }

    func dismissUndoToast() {
        undoLabel = nil
    }

    func undo() {
        guard let snap = undoStack.popLast() else { return }
        items = snap.items
        archive = snap.archive
        undoLabel = undoStack.last?.label
        save()
    }

    // MARK: Task CRUD

    @discardableResult
    func add(_ text: String, due: String? = nil, priority: Priority = .none) -> Bool {
        let clamped = KatSchema.clampText(text)
        guard !clamped.isEmpty else { return false }
        guard items.count < KatSchema.maxItems else {
            statusNotice = "Task list is full (500 tasks max). Archive or remove a few first."
            return false
        }
        pushUndo(label: "Added task")
        let nextOrder = (items.map(\.order).max() ?? -1) + 1
        let item = TodoItem(
            id: UUID().uuidString,
            text: clamped,
            done: false,
            created: Date().timeIntervalSince1970,
            completedAt: nil,
            due: KatSchema.validDue(due),
            priority: priority,
            order: nextOrder
        )
        items.append(item)
        items = Persistence.normalizeOrders(items)
        save()
        return true
    }

    @discardableResult
    func update(_ id: String, text: String? = nil, due: String?? = nil, priority: Priority? = nil) -> Bool {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return false }
        var updated = items[idx]
        if let text {
            let clamped = KatSchema.clampText(text)
            guard !clamped.isEmpty else { return false }
            updated.text = clamped
        }
        if let due {
            updated.due = KatSchema.validDue(due)
        }
        if let priority {
            updated.priority = priority
        }
        guard updated != items[idx] else { return true }
        pushUndo(label: "Edited task")
        items[idx] = updated
        save()
        return true
    }

    func toggle(_ id: String) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        pushUndo(label: items[idx].done ? "Reopened task" : "Completed task")
        let wasOpen = !items[idx].done
        items[idx].done.toggle()
        items[idx].completedAt = items[idx].done ? Date().timeIntervalSince1970 : nil
        save()
        if wasOpen {
            if open.isEmpty && !items.isEmpty {
                SoundFX.shared.playCelebrate()
            } else {
                SoundFX.shared.playChime()
            }
        }
    }

    func remove(_ id: String) {
        guard items.contains(where: { $0.id == id }) else { return }
        pushUndo(label: "Deleted task")
        items.removeAll { $0.id == id }
        items = Persistence.normalizeOrders(items)
        save()
    }

    func moveItems(from offsets: IndexSet, to destination: Int) {
        pushUndo(label: "Reordered tasks")
        items.move(fromOffsets: offsets, toOffset: destination)
        items = Persistence.normalizeOrders(items)
        save()
    }

    func moveItem(id: String, direction: Int) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        let target = idx + direction
        guard items.indices.contains(target) else { return }
        pushUndo(label: "Reordered tasks")
        items.swapAt(idx, target)
        items = Persistence.normalizeOrders(items)
        save()
    }

    /// Moves ticked tasks into the Archive (capped at 500). Runs on the cat's next visit or from the UI.
    func clearFinished() {
        let doneItems = items.filter { $0.done }
        guard !doneItems.isEmpty else { return }
        pushUndo(label: "Archived \(doneItems.count) done")
        let nowSec = Date().timeIntervalSince1970
        let newlyArchived = doneItems.map { ArchivedItem(from: $0, completedAt: $0.completedAt ?? nowSec) }
        items.removeAll { $0.done }
        items = Persistence.normalizeOrders(items)
        let existingIDs = Set(newlyArchived.map(\.id))
        archive = newlyArchived + archive.filter { !existingIDs.contains($0.id) }
        archive.sort { $0.completedAt > $1.completedAt }
        if archive.count > KatSchema.maxArchive {
            archive = Array(archive.prefix(KatSchema.maxArchive))
        }
        save()
    }

    // MARK: Archive CRUD

    @discardableResult
    func restoreArchived(_ id: String) -> Bool {
        guard let idx = archive.firstIndex(where: { $0.id == id }) else { return false }
        guard items.count < KatSchema.maxItems else {
            statusNotice = "Task list is full (500 tasks max)."
            return false
        }
        pushUndo(label: "Restored task")
        let entry = archive.remove(at: idx)
        let nextOrder = (items.map(\.order).max() ?? -1) + 1
        items.append(entry.toTodoItem(order: nextOrder))
        items = Persistence.normalizeOrders(items)
        save()
        return true
    }

    func removeArchived(_ id: String) {
        guard archive.contains(where: { $0.id == id }) else { return }
        pushUndo(label: "Deleted archived task")
        archive.removeAll { $0.id == id }
        save()
    }

    func clearArchive() {
        guard !archive.isEmpty else { return }
        pushUndo(label: "Cleared archive")
        archive.removeAll()
        save()
    }

    func filteredItems(filter: TaskFilter, search: String) -> [TodoItem] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let now = Date()
        return items.filter { item in
            switch filter {
            case .all:
                break
            case .today:
                if !Scheduler.isDueTodayOrOverdue(item.due, now: now) { return false }
            case .scheduled:
                if item.due == nil { return false }
            }
            if !q.isEmpty && !item.text.lowercased().contains(q) { return false }
            return true
        }
    }

    // MARK: Backup Export / Import

    func exportBackup(to url: URL) -> Result<Void, Error> {
        do {
            let data = try Persistence.exportBackup(state: stateSnapshot)
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            try data.write(to: url, options: .atomic)
            statusNotice = "Exported backup to \(url.lastPathComponent)."
            return .success(())
        } catch {
            let msg = "Couldn't export backup: \(error.localizedDescription)"
            statusNotice = msg
            return .failure(error)
        }
    }

    func importBackup(from url: URL, mode: ImportMode) -> Result<Void, Error> {
        do {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
               let size = values.fileSize,
               size > Self.maxBackupBytes {
                throw PersistenceError.decodeFailed("Backup file is larger than 5 MB.")
            }
            let data = try Data(contentsOf: url)
            guard data.count <= Self.maxBackupBytes else {
                throw PersistenceError.decodeFailed("Backup file is larger than 5 MB.")
            }
            let next = try Persistence.importBackup(data: data, into: stateSnapshot, mode: mode)
            pushUndo(label: "Imported backup")
            items = next.items
            archive = next.archive
            if mode == .replace {
                settings = next.settings
                if settings.popBg == "image" && customImage == nil {
                    settings.popBg = "auto"
                }
                scheduleCoatRepaint()
                refreshCountdown()
            }
            save()
            statusNotice = mode == .replace ? "Replaced tasks from \(url.lastPathComponent)." : "Merged tasks from \(url.lastPathComponent)."
            return .success(())
        } catch {
            statusNotice = error.localizedDescription
            return .failure(error)
        }
    }

    var everyLabel: String {
        switch settings.every {
        case ..<1800: return "15 minutes"
        case ..<3600: return "30 minutes"
        case ..<7200: return "hour"
        case ..<10800: return "2 hours"
        default: return "3 hours"
        }
    }
}

/// Core palette matching Mon Français / KAT-TODO aesthetic in both dark and light modes.
enum Kat {
    static let bg = Color.black
    static let panel = Color(hex: "0d1015")
    static let field = Color(hex: "161a21")
    static let ink = Color(hex: "f2f4f7")
    static let soft = Color(hex: "9aa3b2")
    static let ice = Color(hex: "7cc4e8")
    static let iceDark = Color(hex: "1f6f99")
    static let danger = Color(hex: "e86c6c")
    static let amber = Color(hex: "f2b43c")
}

struct KatPalette {
    let isDark: Bool
    var bg: Color { isDark ? Color.black : Color(hex: "f4f6f9") }
    var panel: Color { isDark ? Color(hex: "0d1015") : Color.white }
    var field: Color { isDark ? Color(hex: "161a21") : Color(hex: "ebeff4") }
    var border: Color { isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.08) }
    var ink: Color { isDark ? Color(hex: "f2f4f7") : Color(hex: "14171c") }
    var soft: Color { isDark ? Color(hex: "9aa3b2") : Color(hex: "55606e") }
    var accent: Color { isDark ? Kat.ice : Kat.iceDark }
    var accentText: Color { isDark ? Color.black : Color.white }
    var doneFill: Color { isDark ? Kat.ice.opacity(0.22) : Kat.ice.opacity(0.28) }
}

extension Color {
    init(hex: String) {
        let v = UInt64(hex, radix: 16) ?? 0
        self.init(
            red: Double((v >> 16) & 0xff) / 255,
            green: Double((v >> 8) & 0xff) / 255,
            blue: Double(v & 0xff) / 255
        )
    }
}

@MainActor
enum Assets {
    /// The 24 poses of the cat, each 40 x 32 pixels, facing left, painted in the chosen coat.
    private static let sheet: CGImage? = Bundle.main.image(forResource: "cat")?
        .cgImage(forProposedRect: nil, context: nil, hints: nil)
    private(set) static var frames: [NSImage] = slice(sheet)
    private static var previews: [String: NSImage] = [:]

    static func slice(_ cg: CGImage?) -> [NSImage] {
        guard let cg, cg.width >= 24 else { return [] }
        let count = 24
        let w = cg.width / count
        return (0..<count).compactMap { i in
            cg.cropping(to: CGRect(x: i * w, y: 0, width: w, height: cg.height))
                .map { NSImage(cgImage: $0, size: NSSize(width: w, height: cg.height)) }
        }
    }

    /// Synchronous initial paint at launch.
    static func repaint(_ coat: Coat) {
        let painted = sheet.flatMap { coat.paint($0) }
        frames = slice(painted)
        NSApp?.applicationIconImage = appIcon()
    }

    /// Off-main-thread coat repaint used by the debounced Cat Studio picker.
    static func repaintAsync(_ coat: Coat) async {
        guard let baseSheet = sheet else { return }
        let painted: CGImage? = await Task.detached(priority: .userInitiated) {
            coat.paint(baseSheet)
        }.value
        guard !Task.isCancelled else { return }
        frames = slice(painted)
        NSApp?.applicationIconImage = appIcon()
    }

    /// The sitting cat in any coat, for the colour swatches.
    static func preview(_ coat: Coat) -> NSImage? {
        let key = [coat.fur, coat.chest, coat.stripe, coat.outline, coat.eye].map(Coat.hex).joined()
        if let hit = previews[key] { return hit }
        guard let sit = sheet?.cropping(to: CGRect(x: 9 * 40, y: 0, width: 40, height: 32)),
              let cg = coat.paint(sit) else { return nil }
        let img = NSImage(cgImage: cg, size: NSSize(width: 40, height: 32))
        previews[key] = img
        return img
    }

    static func frame(_ i: Int) -> NSImage? {
        frames.indices.contains(i) ? frames[i] : nil
    }

    static func registerFonts() {
        if let url = Bundle.main.url(forResource: "PixelifySans-SemiBold", withExtension: "ttf") {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }

    static func pixel(_ size: CGFloat) -> Font {
        NSFont(name: "PixelifySans-SemiBold", size: size) != nil
            ? .custom("PixelifySans-SemiBold", size: size)
            : .system(size: size, weight: .bold, design: .rounded)
    }

    static let led: NSImage? = Bundle.main.image(forResource: "led")

    /// Dock icon: the sitting cat on a black tile.
    static func appIcon() -> NSImage {
        let cat = frame(9)
        return NSImage(size: NSSize(width: 256, height: 256), flipped: false) { _ in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: NSRect(x: 8, y: 8, width: 240, height: 240), xRadius: 56, yRadius: 56).fill()
            if let cat {
                NSGraphicsContext.current?.imageInterpolation = .none
                cat.draw(in: NSRect(x: 18, y: 30, width: 220, height: 176))
            }
            return true
        }
    }

    /// Menu bar icon: the standing cat drawn proportionally centered at true 40:32 aspect ratio inside 18x18.
    static func menuIcon() -> NSImage? {
        guard let cat = frame(0) else { return nil }
        let canvas = NSSize(width: 18, height: 18)
        let drawW: CGFloat = 18
        let drawH: CGFloat = 18 * (32.0 / 40.0)
        let drawRect = NSRect(x: 0, y: (canvas.height - drawH) / 2.0, width: drawW, height: drawH)
        let img = NSImage(size: canvas, flipped: false) { rect in
            NSGraphicsContext.current?.imageInterpolation = .none
            cat.draw(in: drawRect)
            NSColor.black.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        img.isTemplate = true
        return img
    }
}
