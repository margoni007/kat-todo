import SwiftUI
import AppKit
import ServiceManagement
import UniformTypeIdentifiers

// MARK: - The cat

final class CatModel: ObservableObject {
    @Published var frame = 0
    @Published var flipped = false
    @Published var visible = true
}

/// One pose of the cat, drawn pixel-sharp at 1.5x.
struct CatView: View {
    @ObservedObject var model: CatModel
    var body: some View {
        Group {
            if let img = Assets.frame(model.frame) {
                Image(nsImage: img).interpolation(.none).resizable()
            } else {
                Image(systemName: "pawprint.fill").resizable().scaledToFit().foregroundColor(Kat.ice)
            }
        }
        .frame(width: 160, height: 128)
        .scaleEffect(x: model.flipped ? -1 : 1, y: 1)
        .opacity(model.visible ? 1 : 0)
        .scaleEffect(model.visible ? 1 : 0.3)
        .animation(.easeIn(duration: 0.25), value: model.visible)
    }
}

/// The cat sitting in the main window, licking a paw now and then.
struct IdleCat: View {
    private let loop = [9, 9, 9, 9, 11, 12, 11, 12, 9, 9, 10, 10, 10, 9]
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.45)) { ctx in
            let i = loop[Int(ctx.date.timeIntervalSinceReferenceDate / 0.45) % loop.count]
            if let img = Assets.frame(i) {
                Image(nsImage: img).interpolation(.none).resizable().frame(width: 120, height: 96)
            }
        }
        .frame(width: 120, height: 96)
    }
}

// MARK: - Shared pieces

/// The LED dot image filling its box, darker toward the bottom where text sits.
struct LEDBackground: View {
    var strength: Double = 0.75
    var body: some View {
        ZStack {
            Color.black
            if let led = Assets.led {
                Image(nsImage: led).resizable().scaledToFill()
            }
            LinearGradient(colors: [.black.opacity(strength), .black.opacity(0.15)], startPoint: .bottom, endPoint: .top)
        }
    }
}

struct CheckCircle: View {
    let done: Bool
    var ink: Color = .white
    var body: some View {
        ZStack {
            Circle().strokeBorder(done ? Kat.ice : ink.opacity(0.85), lineWidth: 2)
                .background(Circle().fill(done ? Kat.ice : Color.clear))
            if done {
                Image(systemName: "checkmark").font(.system(size: 10, weight: .heavy)).foregroundColor(.black)
            }
        }
        .frame(width: 20, height: 20)
    }
}

/// Light version of the LED look: soft grey dots on near-white.
struct LightDots: View {
    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(hex: "f6f7f9")))
            let step: CGFloat = 6
            var y: CGFloat = 3
            while y < size.height {
                var x: CGFloat = 3
                while x < size.width {
                    let wave = 0.5 + 0.5 * sin(Double(x) / 37 + Double(y) / 53)
                    ctx.fill(Path(ellipseIn: CGRect(x: x - 1.3, y: y - 1.3, width: 2.6, height: 2.6)),
                             with: .color(Color(hex: "b9c3d0").opacity(0.25 + 0.5 * wave)))
                    x += step
                }
                y += step
            }
        }
    }
}

/// How the pop-up card looks, from the setting and the Mac's light or dark mode.
@MainActor
enum CardStyle {
    case dark, light, image(NSImage)

    var isLight: Bool { if case .light = self { return true } else { return false } }
    var ink: Color { isLight ? Color(hex: "14171c") : .white }
    var softInk: Color { isLight ? Color(hex: "55606e") : .white.opacity(0.78) }
    var rowFill: Color { isLight ? Color.black.opacity(0.05) : Color.black.opacity(0.45) }

    @ViewBuilder var background: some View {
        switch self {
        case .dark: LEDBackground(strength: 0.85)
        case .light: LightDots()
        case .image(let img):
            ZStack {
                Color.black
                Image(nsImage: img).resizable().scaledToFill()
                Color.black.opacity(0.45)
            }
        }
    }

    static func current(_ store: Store, systemIsDark: Bool) -> CardStyle {
        switch store.popBg {
        case "dark": return .dark
        case "light": return .light
        case "image": if let img = store.customImage { return .image(img) } else { return systemIsDark ? .dark : .light }
        default: return systemIsDark ? .dark : .light
        }
    }
}

// MARK: - The card the cat brings

final class CardModel: ObservableObject {
    @Published var deadline = Date().addingTimeInterval(10)
    var duration: Double = 10
    func extend() { deadline = Date().addingTimeInterval(duration) }
}

struct TodoCardView: View {
    @ObservedObject var store = Store.shared
    @ObservedObject var card: CardModel
    let onOpen: () -> Void
    let onClose: () -> Void
    var checkIn: Bool = false
    @Environment(\.colorScheme) private var scheme
    @State private var draft = ""
    @FocusState private var typing: Bool

    private func addDraft() {
        if store.add(draft) { draft = "" }
        card.extend()
        typing = true
    }

    var body: some View {
        let style = CardStyle.current(store, systemIsDark: scheme == .dark)
        let shown = Array(store.items.prefix(6))
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(checkIn ? "Hey!" : (store.open.isEmpty ? "All clear" : "To do · \(store.open.count)"))
                    .font(Assets.pixel(24)).foregroundColor(style.ink)
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundColor(style.softInk)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
                .help("Close")
            }
            if checkIn {
                Text("Anything I should remind you about today?")
                    .font(.system(size: 15, weight: .semibold)).foregroundColor(style.ink)
                    .fixedSize(horizontal: false, vertical: true)
            } else if shown.isEmpty {
                Text("Nothing on your list. Nice work.").font(.system(size: 14)).foregroundColor(style.softInk)
            }
            ForEach(shown) { item in
                Button {
                    store.toggle(item.id)
                    card.extend()
                } label: {
                    HStack(spacing: 10) {
                        CheckCircle(done: item.done, ink: style.ink)
                        Text(item.text)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(style.ink)
                            .strikethrough(item.done, color: style.ink)
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(item.done ? Kat.ice.opacity(style.isLight ? 0.45 : 0.35) : style.rowFill,
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if store.items.count > 6 {
                Text("+ \(store.items.count - 6) more").font(.system(size: 12)).foregroundColor(style.softInk)
            }
            if checkIn {
                HStack(spacing: 8) {
                    TextField("Type a task, press Return", text: $draft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                        .foregroundColor(style.ink)
                        .focused($typing)
                        .padding(.horizontal, 10).frame(height: 36)
                        .background(style.rowFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .onSubmit(addDraft)
                        .onChange(of: draft) { _ in card.extend() }
                    Button(action: addDraft) {
                        Text("Add").font(.system(size: 13, weight: .semibold)).foregroundColor(.black)
                            .padding(.horizontal, 14).frame(height: 36)
                            .background(Kat.ice, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .onAppear {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { typing = true }
                }
            }
            if checkIn {
                HStack {
                    Button("Not today", action: onClose)
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(style.softInk)
                    Spacer()
                    Button("Open KAT-TODO", action: onOpen)
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(style.isLight ? Color(hex: "1f6f99") : Kat.ice)
                }
            } else {
            HStack {
                Text(store.finished.isEmpty ? "Tick what you finished." : "Ticked ones leave on the cat's next visit.")
                    .font(.system(size: 11)).foregroundColor(style.softInk)
                Spacer()
                Button("Open", action: onOpen)
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(style.isLight ? Color(hex: "1f6f99") : Kat.ice)
            }
            }
            TimelineView(.periodic(from: .now, by: 0.1)) { ctx in
                let left = max(0, min(1, card.deadline.timeIntervalSince(ctx.date) / card.duration))
                GeometryReader { g in
                    Capsule().fill(style.isLight ? Color(hex: "1f6f99") : Kat.ice).frame(width: g.size.width * left, height: 3)
                }
                .frame(height: 3)
            }
        }
        .padding(16)
        .frame(width: 300)
        .background(style.background)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(style.isLight ? 0.18 : 0.4), radius: 10, y: 4)
        .padding(14)
    }
}

// MARK: - Main window

struct MainView: View {
    @ObservedObject var store = Store.shared
    @State private var draft = ""
    @State private var openAtLogin = SMAppService.mainApp.status == .enabled
    @State private var note = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                hero
                addRow
                list
                settings
                if !note.isEmpty {
                    Text(note).font(.system(size: 12)).foregroundColor(Kat.soft)
                }
            }
            .padding(.horizontal, 20).padding(.top, 34).padding(.bottom, 22)
        }
        .background(Kat.bg)
        .preferredColorScheme(.dark)
        .frame(minWidth: 380, minHeight: 560)
    }

    private var header: some View {
        HStack {
            Text("KAT-TODO").font(Assets.pixel(18)).foregroundColor(Kat.ink)
            Spacer()
            Text(store.popOn ? "Cat every \(store.everyLabel)" : "Pop-ups off").font(.system(size: 13)).foregroundColor(Kat.soft)
        }
    }

    /// The LED panel: how much is left, with the cat sitting on it.
    private var hero: some View {
        let _ = store.tick
        let n = store.open.count
        return HStack(alignment: .bottom, spacing: 8) {
            VStack(alignment: .leading, spacing: 8) {
                Text(n == 0 ? "All clear" : (n == 1 ? "1 thing to do" : "\(n) things to do"))
                    .font(Assets.pixel(36)).foregroundColor(.white)
                    .fixedSize(horizontal: false, vertical: true)
                Text(store.popOn ? "Next visit in \(store.minutesToNext) min" : "The cat is resting.")
                    .font(.system(size: 14, weight: .medium)).foregroundColor(.white.opacity(0.85))
            }
            Spacer(minLength: 0)
            IdleCat()
        }
        .padding(22)
        .frame(maxWidth: .infinity, minHeight: 190, alignment: .bottomLeading)
        .background(LEDBackground())
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var addRow: some View {
        HStack(spacing: 10) {
            TextField("Add something to do", text: $draft)
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .padding(.horizontal, 14).frame(height: 44)
                .background(Kat.field, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .onSubmit(add)
            Button(action: add) {
                Text("Add").font(.system(size: 15, weight: .semibold)).foregroundColor(.black)
                    .padding(.horizontal, 22).frame(height: 44)
                    .background(Kat.ice, in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    private func chooseImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.message = "Pick a picture for the pop-up background"
        if panel.runModal() == .OK, let url = panel.url {
            if !store.setCustomImage(from: url) { note = "That file couldn't be opened as a picture." }
        }
    }

    private func add() {
        if store.add(draft) { draft = "" }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 8) {
            if store.items.isEmpty {
                Text("Nothing here yet. Type a task above and press Return.")
                    .font(.system(size: 14)).foregroundColor(Kat.soft)
                    .padding(.vertical, 6)
            }
            ForEach(store.items) { item in
                HStack(spacing: 12) {
                    Button { store.toggle(item.id) } label: {
                        HStack(spacing: 12) {
                            CheckCircle(done: item.done)
                            Text(item.text)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundColor(Kat.ink)
                                .strikethrough(item.done, color: Kat.ink)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Button { store.remove(item.id) } label: {
                        Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundColor(Kat.soft)
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                    .help("Delete now")
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(item.done ? Kat.ice.opacity(0.22) : Kat.panel,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            if !store.finished.isEmpty {
                HStack {
                    Text("Ticked tasks leave the next time the cat comes by.")
                        .font(.system(size: 12)).foregroundColor(Kat.soft)
                    Spacer()
                    Button("Clear them now") { store.clearFinished() }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Kat.ice)
                }
                .padding(.top, 2)
            }
        }
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Cat comes every", selection: $store.every) {
                Text("15 min").tag(900.0)
                Text("30 min").tag(1800.0)
                Text("1 hour").tag(3600.0)
                Text("2 hours").tag(7200.0)
                Text("3 hours").tag(10800.0)
            }
            Picker("Pop-up background", selection: Binding(
                get: { store.popBg },
                set: { v in
                    if v == "image" { chooseImage() } else { store.popBg = v }
                })) {
                Text("Match my Mac").tag("auto")
                Text("Dark").tag("dark")
                Text("Light").tag("light")
                Text(store.customImage == nil ? "My own image…" : "My own image").tag("image")
            }
            if store.popBg == "image" {
                HStack(spacing: 10) {
                    if let img = store.customImage {
                        Image(nsImage: img).resizable().scaledToFill()
                            .frame(width: 64, height: 40).clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    Button("Change image…", action: chooseImage)
                        .buttonStyle(.plain).foregroundColor(Kat.ice)
                }
            }
            coatPicker
            Toggle("Pop-ups on", isOn: $store.popOn)
            Toggle("Daily check-in (once a day, after 30 min of use)", isOn: $store.dailyCheckIn)
            Toggle("Open when my Mac starts", isOn: $openAtLogin)
                .onChange(of: openAtLogin) { on in
                    do {
                        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                    } catch {
                        note = "Couldn't change that. Move KAT-TODO to your Applications folder first."
                        openAtLogin = SMAppService.mainApp.status == .enabled
                    }
                }
            HStack(spacing: 10) {
                Button {
                    Overlay.shared.popNow(preview: true)
                } label: {
                    Text("Send the cat now").font(.system(size: 14, weight: .semibold)).foregroundColor(Kat.ink)
                        .padding(.horizontal, 18).frame(height: 38)
                        .background(Kat.field, in: Capsule())
                }
                .buttonStyle(.plain)
                Button {
                    Overlay.shared.popNow(preview: true, checkIn: true)
                } label: {
                    Text("Check in now").font(.system(size: 14, weight: .semibold)).foregroundColor(Kat.ink)
                        .padding(.horizontal, 18).frame(height: 38)
                        .background(Kat.field, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .font(.system(size: 14))
        .padding(18)
        .background(Kat.panel, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var coatPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Cat colour")
                Spacer()
                Text(store.coat.name).foregroundColor(Kat.soft)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(44), spacing: 8), count: 7), alignment: .leading, spacing: 8) {
                ForEach(Coat.presets) { coat in
                    swatch(coat, selected: store.coatID == coat.id) { store.coatID = coat.id }
                }
                swatch(Coat.custom(fur: store.customFur, chest: store.customChest),
                       selected: store.coatID == "custom", label: "Your own colours") { store.coatID = "custom" }
            }
            if store.coatID == "custom" {
                HStack(spacing: 18) {
                    ColorPicker("Fur", selection: Binding(
                        get: { Coat.color(store.customFur) },
                        set: { store.customFur = Coat.value(of: $0) }), supportsOpacity: false)
                    ColorPicker("Chest and paws", selection: Binding(
                        get: { Coat.color(store.customChest) },
                        set: { store.customChest = Coat.value(of: $0) }), supportsOpacity: false)
                    Spacer()
                }
                .foregroundColor(Kat.soft)
            }
        }
    }

    private func swatch(_ coat: Coat, selected: Bool, label: String? = nil, pick: @escaping () -> Void) -> some View {
        Button(action: pick) {
            ZStack(alignment: .bottomTrailing) {
                if let img = Assets.preview(coat) {
                    Image(nsImage: img).interpolation(.none).resizable().frame(width: 40, height: 32)
                }
                if coat.id == "custom" {
                    Image(systemName: "eyedropper").font(.system(size: 9, weight: .bold))
                        .foregroundColor(Kat.ink).padding(3)
                }
            }
            .frame(width: 44, height: 44)
            .background(Kat.field, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(selected ? Kat.ice : Color.clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .help(label ?? coat.name)
        .accessibilityLabel(label ?? coat.name)
    }
}
