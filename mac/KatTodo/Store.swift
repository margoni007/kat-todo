import Foundation
import SwiftUI
import AppKit
import CoreText

/// One thing to do. `done` means ticked: it stays, highlighted, until the cat's next visit.
struct TodoItem: Codable, Identifiable, Hashable {
    var id: String
    var text: String
    var done: Bool
    var created: Double
}

@MainActor
final class Store: ObservableObject {
    static let shared = Store()

    @Published private(set) var items: [TodoItem] = []
    @Published var tick = Date()
    @Published var every: Double {
        didSet { UserDefaults.standard.set(every, forKey: "every") }
    }
    @Published var popOn: Bool {
        didSet { UserDefaults.standard.set(popOn, forKey: "popOn") }
    }
    /// Pop-up background: "auto" (follows the Mac's light or dark mode), "dark", "light" or "image".
    @Published var popBg: String {
        didSet { UserDefaults.standard.set(popBg, forKey: "popBg") }
    }
    @Published private(set) var customImage: NSImage?
    /// Once a day, after 30 minutes of real use, the cat asks what to remind you about.
    @Published var dailyCheckIn: Bool {
        didSet { UserDefaults.standard.set(dailyCheckIn, forKey: "dailyCheckIn") }
    }
    /// The cat's colour: a preset id, or "custom" for the two picked colours.
    @Published var coatID: String {
        didSet { UserDefaults.standard.set(coatID, forKey: "coat"); Assets.repaint(coat) }
    }
    @Published var customFur: UInt32 {
        didSet { UserDefaults.standard.set(Coat.hex(customFur), forKey: "customFur"); if coatID == "custom" { Assets.repaint(coat) } }
    }
    @Published var customChest: UInt32 {
        didSet { UserDefaults.standard.set(Coat.hex(customChest), forKey: "customChest"); if coatID == "custom" { Assets.repaint(coat) } }
    }
    var coat: Coat {
        coatID == "custom" ? Coat.custom(fur: customFur, chest: customChest)
            : (Coat.presets.first { $0.id == coatID } ?? Coat.base)
    }

    /// A day runs from 4 am to 4 am, so late nights still count as the same day.
    static func dayKey(_ date: Date = Date()) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date.addingTimeInterval(-4 * 3600))
    }

    /// Adds `seconds` of active use to today's total and returns the total.
    func addActiveTime(_ seconds: Double) -> Double {
        let ud = UserDefaults.standard
        let today = Store.dayKey()
        var total = ud.string(forKey: "activeDay") == today ? ud.double(forKey: "activeSeconds") : 0
        total += seconds
        ud.set(today, forKey: "activeDay")
        ud.set(total, forKey: "activeSeconds")
        return total
    }

    var checkedInToday: Bool { UserDefaults.standard.string(forKey: "checkInDay") == Store.dayKey() }
    func markCheckedIn() { UserDefaults.standard.set(Store.dayKey(), forKey: "checkInDay") }

    private let fileURL: URL
    private let imageURL: URL

    /// Keeps a private copy of the picture, so it still works if the original is moved or deleted.
    func setCustomImage(from url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url), let img = NSImage(data: data) else { return false }
        try? data.write(to: imageURL, options: .atomic)
        customImage = img
        popBg = "image"
        return true
    }

    init() {
        let ud = UserDefaults.standard
        every = (ud.object(forKey: "every") as? Double) ?? 3600
        popOn = (ud.object(forKey: "popOn") as? Bool) ?? true
        popBg = ud.string(forKey: "popBg") ?? "auto"
        dailyCheckIn = (ud.object(forKey: "dailyCheckIn") as? Bool) ?? true
        coatID = ud.string(forKey: "coat") ?? "ginger"
        customFur = Coat.parse(ud.string(forKey: "customFur")) ?? 0x9a6a4a
        customChest = Coat.parse(ud.string(forKey: "customChest")) ?? 0xf6eee4
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("KAT-TODO", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("todos.json")
        imageURL = dir.appendingPathComponent("popup-background")
        customImage = NSImage(contentsOf: imageURL)
        if popBg == "image" && customImage == nil { popBg = "auto" }
        if let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode([TodoItem].self, from: data) {
            items = saved
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    var open: [TodoItem] { items.filter { !$0.done } }
    var finished: [TodoItem] { items.filter { $0.done } }

    @discardableResult
    func add(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return false }
        items.append(TodoItem(id: UUID().uuidString, text: t, done: false, created: Date().timeIntervalSince1970))
        save()
        return true
    }

    func toggle(_ id: String) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].done.toggle()
        save()
    }

    func remove(_ id: String) {
        items.removeAll { $0.id == id }
        save()
    }

    /// Ticked tasks leave for good. Runs when the cat comes back, or from "Clear them now".
    func clearFinished() {
        guard items.contains(where: { $0.done }) else { return }
        items.removeAll { $0.done }
        save()
    }

    var slot: Int { Int(Date().timeIntervalSince1970 / max(every, 60)) }

    var minutesToNext: Int {
        let next = Double(slot + 1) * max(every, 60)
        return max(1, Int(ceil((next - Date().timeIntervalSince1970) / 60)))
    }

    var everyLabel: String {
        switch every {
        case ..<1800: return "15 minutes"
        case ..<3600: return "30 minutes"
        case ..<7200: return "hour"
        case ..<10800: return "2 hours"
        default: return "3 hours"
        }
    }
}

/// Same look as Mon Français: real black, the LED dot image, one accent taken from the cat's icy blue.
enum Kat {
    static let bg = Color.black
    static let panel = Color(hex: "0d1015")
    static let field = Color(hex: "161a21")
    static let ink = Color(hex: "f2f4f7")
    static let soft = Color(hex: "9aa3b2")
    static let ice = Color(hex: "7cc4e8")
}

extension Color {
    init(hex: String) {
        let v = UInt64(hex, radix: 16) ?? 0
        self.init(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }
}

@MainActor
enum Assets {
    /// The 24 poses of the cat, each 40 x 32 pixels, facing left, painted in the chosen coat.
    private static let sheet: CGImage? = Bundle.main.image(forResource: "cat")?
        .cgImage(forProposedRect: nil, context: nil, hints: nil)
    private(set) static var frames: [NSImage] = slice(sheet)

    static func slice(_ cg: CGImage?) -> [NSImage] {
        guard let cg else { return [] }
        let count = 24
        let w = cg.width / count
        return (0..<count).compactMap { i in
            cg.cropping(to: CGRect(x: i * w, y: 0, width: w, height: cg.height))
                .map { NSImage(cgImage: $0, size: NSSize(width: w, height: cg.height)) }
        }
    }

    static func repaint(_ coat: Coat) {
        frames = slice(sheet.flatMap { coat.paint($0) })
        NSApp?.applicationIconImage = appIcon()
    }

    /// The sitting cat in any coat, for the colour swatches.
    private static var previews: [String: NSImage] = [:]
    static func preview(_ coat: Coat) -> NSImage? {
        let key = [coat.fur, coat.chest, coat.stripe, coat.outline, coat.eye].map(Coat.hex).joined()
        if let hit = previews[key] { return hit }
        guard let sit = sheet?.cropping(to: CGRect(x: 9 * 40, y: 0, width: 40, height: 32)),
              let cg = coat.paint(sit) else { return nil }
        let img = NSImage(cgImage: cg, size: NSSize(width: 40, height: 32))
        previews[key] = img
        return img
    }

    static func frame(_ i: Int) -> NSImage? { frames.indices.contains(i) ? frames[i] : nil }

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

    /// Menu bar icon: the standing cat's outline, drawn in the menu bar's own colour.
    static func menuIcon() -> NSImage? {
        guard let cat = frame(0) else { return nil }
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            NSGraphicsContext.current?.imageInterpolation = .none
            cat.draw(in: rect.insetBy(dx: -2, dy: -2))
            NSColor.black.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        img.isTemplate = true
        return img
    }
}

/// The cat's moves, as frame numbers in cat.png:
/// 0 stand, 1-4 walk, 5-8 dash, 9 sit, 10 sit facing you, 11-12 lick paw, 13 groom, 14 loaf,
/// 15 nap, 16 roll over, 17 arch, 18 hiss, 19 stand up, 20 back turned, 21 hop, 22-23 sniff.
struct CatMove {
    let frames: [Int]
    let fps: Double
    let duration: Double
    let weight: Int

    static let walk = CatMove(frames: [1, 2, 3, 4], fps: 8, duration: 0, weight: 0)
    static let dash = CatMove(frames: [5, 6, 7, 8], fps: 9, duration: 0, weight: 0)

    /// What it does when it stops.
    static let idles: [CatMove] = [
        CatMove(frames: [0], fps: 1, duration: 1.0, weight: 3),            // stands
        CatMove(frames: [9], fps: 1, duration: 2.2, weight: 3),            // sits
        CatMove(frames: [10], fps: 1, duration: 1.8, weight: 2),           // sits facing you
        CatMove(frames: [14], fps: 1, duration: 2.5, weight: 2),           // loafs
        CatMove(frames: [15], fps: 1, duration: 3.5, weight: 1),           // naps
        CatMove(frames: [16, 14], fps: 1.5, duration: 2.0, weight: 1),     // rolls over
        CatMove(frames: [11, 12], fps: 3, duration: 2.2, weight: 2),       // licks a paw
        CatMove(frames: [13, 9], fps: 2.5, duration: 2.2, weight: 2),      // grooms
        CatMove(frames: [17], fps: 1, duration: 1.2, weight: 2),           // arches its back
        CatMove(frames: [19], fps: 1, duration: 1.2, weight: 1),           // stands up tall
        CatMove(frames: [20], fps: 1, duration: 1.8, weight: 1),           // turns its back
        CatMove(frames: [21, 0], fps: 3, duration: 1.0, weight: 2),        // hops
        CatMove(frames: [22, 23], fps: 2, duration: 1.6, weight: 2),       // sniffs around
        CatMove(frames: [18], fps: 1, duration: 1.0, weight: 1)            // hisses
    ]

    static func randomIdle() -> CatMove {
        let total = idles.reduce(0) { $0 + $1.weight }
        var r = Int.random(in: 0..<total)
        for m in idles {
            if r < m.weight { return m }
            r -= m.weight
        }
        return idles[0]
    }

    func frame(at t: Double) -> Int {
        frames[Int(t * fps) % frames.count]
    }
}
