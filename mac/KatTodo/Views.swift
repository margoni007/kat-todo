import SwiftUI
import AppKit
import ServiceManagement
import UniformTypeIdentifiers

// MARK: - macOS 13 / 14+ compatibility helpers

extension View {
    @ViewBuilder
    func katOnChange<V: Equatable>(of value: V, perform action: @escaping (V) -> Void) -> some View {
        if #available(macOS 14.0, *) {
            self.onChange(of: value) { _, newValue in
                action(newValue)
            }
        } else {
            self.onChange(of: value, perform: action)
        }
    }
}

// MARK: - The cat

final class CatModel: ObservableObject {
    @Published var frame = 0
    @Published var flipped = false
    @Published var visible = true
}

/// One pose of the cat, drawn pixel-sharp.
struct CatView: View {
    @ObservedObject var model: CatModel
    @ObservedObject private var store = Store.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let _ = store.coatRevision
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
        .scaleEffect(reduceMotion ? 1 : (model.visible ? 1 : 0.3))
        .animation(reduceMotion ? nil : .easeIn(duration: 0.25), value: model.visible)
        .accessibilityLabel("KAT-TODO cat")
        .accessibilityHint("Click to catch the cat and view your tasks.")
    }
}

/// The cat sitting in the hero / Cat Studio preview. Clicking pets it (plays pet animation & optional purr).
struct IdleCat: View {
    var width: CGFloat = 120
    var height: CGFloat = 96
    @ObservedObject private var store = Store.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var petUntil: Date = .distantPast
    @State private var heartVisible = false
    @State private var petStartedAt: Date = .now

    var body: some View {
        let _ = store.coatRevision
        let loop = MovesCore.idleLoop
        let petMove = MovesCore.pet
        ZStack(alignment: .topTrailing) {
            TimelineView(.periodic(from: .now, by: reduceMotion ? 1.5 : loop.intervalSeconds)) { ctx in
                let isPetting = ctx.date < petUntil
                let frameIndex: Int = {
                    if reduceMotion { return isPetting ? 10 : 9 }
                    if isPetting {
                        return petMove.frame(at: ctx.date.timeIntervalSince(petStartedAt))
                    }
                    return loop.frame(at: ctx.date.timeIntervalSinceReferenceDate)
                }()
                if let img = Assets.frame(frameIndex) {
                    Image(nsImage: img).interpolation(.none).resizable().frame(width: width, height: height)
                } else {
                    Image(systemName: "pawprint.fill").resizable().scaledToFit()
                        .foregroundColor(Kat.ice)
                        .frame(width: width * 0.5, height: height * 0.5)
                }
            }
            if heartVisible {
                Image(systemName: "heart.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(Kat.ice)
                    .offset(x: -6, y: -4)
                    .transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))
            }
        }
        .frame(width: width, height: height)
        .contentShape(Rectangle())
        .onTapGesture {
            let now = Date()
            petStartedAt = now
            petUntil = now.addingTimeInterval(petMove.duration)
            SoundFX.shared.playPurr()
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                heartVisible = true
            }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(petMove.duration * 1_000_000_000))
                if Date() >= petUntil {
                    withAnimation(reduceMotion ? nil : .easeIn(duration: 0.25)) {
                        heartVisible = false
                    }
                }
            }
        }
        .help("Pet the cat")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sitting cat")
        .accessibilityHint("Activate to pet the cat.")
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - Shared visual pieces

/// LED dot halftone background with protective scrim so white foreground copy stays legible.
struct LEDBackground: View {
    var strength: Double = 0.82
    var body: some View {
        // The LED image is tall (640×1137) and scaledToFill overflows its container by hundreds of
        // points. `clipShape` on the parent only clips drawing, not hit testing, so the invisible
        // overflow used to sit on top of the tab bar and swallow clicks. Size the image to the
        // container via overlay, clip it here, and make the whole background ignore the mouse.
        Color.black
            .overlay {
                if let led = Assets.led {
                    Image(nsImage: led).resizable().scaledToFill()
                }
            }
            .overlay {
                LinearGradient(
                    colors: [.black.opacity(strength), .black.opacity(0.45), .black.opacity(0.22)],
                    startPoint: .bottomLeading,
                    endPoint: .topTrailing
                )
            }
            .clipped()
            .allowsHitTesting(false)
    }
}

struct CheckCircle: View {
    let done: Bool
    var ink: Color = .white
    var accent: Color = Kat.ice
    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(done ? accent : ink.opacity(0.85), lineWidth: 2)
                .background(Circle().fill(done ? accent : Color.clear))
            if done {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundColor(accent == Kat.ice ? .black : .white)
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
                    ctx.fill(
                        Path(ellipseIn: CGRect(x: x - 1.3, y: y - 1.3, width: 2.6, height: 2.6)),
                        with: .color(Color(hex: "b9c3d0").opacity(0.25 + 0.5 * wave))
                    )
                    x += step
                }
                y += step
            }
        }
    }
}

/// Pop-up card style derived from settings and active appearance.
@MainActor
enum CardStyle {
    case dark, light, image(NSImage)

    var isLight: Bool {
        if case .light = self { return true }
        return false
    }

    var ink: Color { isLight ? Color(hex: "14171c") : .white }
    var softInk: Color { isLight ? Color(hex: "4a5563") : .white.opacity(0.82) }
    var rowFill: Color { isLight ? Color.black.opacity(0.06) : Color.black.opacity(0.50) }
    var accent: Color { isLight ? Kat.iceDark : Kat.ice }

    @ViewBuilder var background: some View {
        switch self {
        case .dark:
            LEDBackground(strength: 0.88)
        case .light:
            LightDots()
                .allowsHitTesting(false)
        case .image(let img):
            // Same overflow fix as LEDBackground: a custom image can be any shape.
            Color.black
                .overlay {
                    Image(nsImage: img).resizable().scaledToFill()
                }
                .overlay {
                    // Adaptive dual-layer dark scrim keeps white text legible even over bright images.
                    LinearGradient(
                        colors: [.black.opacity(0.72), .black.opacity(0.48), .black.opacity(0.62)],
                        startPoint: .bottom,
                        endPoint: .top
                    )
                }
                .clipped()
                .allowsHitTesting(false)
        }
    }

    static func current(_ store: Store, systemIsDark: Bool) -> CardStyle {
        switch store.popBg {
        case "dark": return .dark
        case "light": return .light
        case "image":
            if let img = store.customImage { return .image(img) }
            return systemIsDark ? .dark : .light
        default:
            return systemIsDark ? .dark : .light
        }
    }
}

// MARK: - Priority & Due badges

private struct PriorityBadge: View {
    let priority: Priority
    var compact: Bool = false

    var body: some View {
        if priority != .none {
            let color: Color = priority == .high ? Kat.danger : Kat.ice
            HStack(spacing: 3) {
                Circle().fill(color).frame(width: compact ? 5 : 6, height: compact ? 5 : 6)
                if !compact {
                    Text(priority.label)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(color)
                }
            }
            .padding(.horizontal, compact ? 4 : 6)
            .padding(.vertical, compact ? 2 : 2)
            .background(color.opacity(0.16), in: Capsule())
            .accessibilityLabel("Priority \(priority.label)")
        }
    }
}

private struct DueBadge: View {
    let due: String?
    var compact: Bool = false

    var body: some View {
        if let label = Scheduler.dueDisplayLabel(due) {
            let isOverdue = label.hasPrefix("Overdue")
            let tint: Color = isOverdue ? Kat.danger : (label == "Today" ? Kat.amber : Kat.soft)
            Text(compact && isOverdue ? "Overdue" : label)
                .font(.system(size: compact ? 9.5 : 10.5, weight: .semibold))
                .foregroundColor(tint)
                .padding(.horizontal, compact ? 5 : 6)
                .padding(.vertical, 2)
                .background(tint.opacity(0.15), in: Capsule())
                .accessibilityLabel("Due \(label)")
        }
    }
}

// MARK: - The floating card the cat brings

final class CardModel: ObservableObject {
    @Published var deadline = Date().addingTimeInterval(10)
    @Published var hovering = false
    @Published var typingFocused = false
    var duration: Double = 10

    func extend() {
        deadline = Date().addingTimeInterval(duration)
    }

    func pushDeadline(by seconds: TimeInterval) {
        deadline = deadline.addingTimeInterval(seconds)
    }
}

struct TodoCardView: View {
    @ObservedObject private var store = Store.shared
    @ObservedObject var card: CardModel
    let onOpen: () -> Void
    let onClose: () -> Void
    let onSnooze: () -> Void
    var checkIn: Bool = false
    @Environment(\.colorScheme) private var systemScheme
    @State private var draft = ""
    @FocusState private var typing: Bool

    private func addDraft() {
        if store.add(draft) { draft = "" }
        card.extend()
    }

    var body: some View {
        let _ = store.coatRevision
        let effectiveDark = store.theme == "dark" || (store.theme != "light" && systemScheme == .dark)
        let style = CardStyle.current(store, systemIsDark: effectiveDark)
        let ordered = store.sortedForCard
        let shown = Array(ordered.prefix(6))

        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(checkIn ? "Hey!" : (store.open.isEmpty ? "All clear" : "To do · \(store.open.count)"))
                    .font(Assets.pixel(24))
                    .foregroundColor(style.ink)
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(style.softInk)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.escape, modifiers: [])
                .help("Close (Esc)")
                .accessibilityLabel("Close pop-up card")
            }

            if checkIn {
                Text("Anything I should remind you about today?")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(style.ink)
                    .fixedSize(horizontal: false, vertical: true)
            } else if shown.isEmpty {
                Text("Nothing on your list. Nice work.")
                    .font(.system(size: 14))
                    .foregroundColor(style.softInk)
            }

            ForEach(shown) { item in
                Button {
                    store.toggle(item.id)
                    card.extend()
                } label: {
                    HStack(spacing: 10) {
                        CheckCircle(done: item.done, ink: style.ink, accent: style.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.text)
                                .font(.system(size: 14, weight: .medium))
                                .foregroundColor(style.ink)
                                .strikethrough(item.done, color: style.ink)
                                .lineLimit(2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if item.priority != .none || item.due != nil {
                                HStack(spacing: 4) {
                                    PriorityBadge(priority: item.priority, compact: true)
                                    DueBadge(due: item.due, compact: true)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(
                        item.done ? Kat.ice.opacity(style.isLight ? 0.35 : 0.32) : style.rowFill,
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(item.done ? "Completed" : "Open") task: \(item.text)")
                .accessibilityHint("Click to toggle completion.")
            }

            if ordered.count > 6 {
                Text("+ \(ordered.count - 6) more")
                    .font(.system(size: 12))
                    .foregroundColor(style.softInk)
            }

            if checkIn {
                HStack(spacing: 8) {
                    TextField("Click to add a task", text: $draft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                        .foregroundColor(style.ink)
                        .focused($typing)
                        .padding(.horizontal, 10)
                        .frame(height: 36)
                        .background(style.rowFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .onSubmit(addDraft)
                        .katOnChange(of: draft) { _ in card.extend() }
                        .katOnChange(of: typing) { focused in card.typingFocused = focused }
                    Button(action: addDraft) {
                        Text("Add")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.black)
                            .padding(.horizontal, 14)
                            .frame(height: 36)
                            .background(Kat.ice, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Add task")
                }
            }

            HStack(spacing: 10) {
                if card.hovering || card.typingFocused {
                    Label("Paused", systemImage: "pause.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(style.softInk)
                } else {
                    Text(checkIn ? "Click field to type" : (store.finished.isEmpty ? "Tick what you finished." : "Ticked ones archive next visit."))
                        .font(.system(size: 11))
                        .foregroundColor(style.softInk)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Button("Snooze 15m", action: onSnooze)
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(style.softInk)
                    .accessibilityLabel("Snooze pop-ups for 15 minutes")
                Button("Open", action: onOpen)
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(style.accent)
                    .accessibilityLabel("Open KAT-TODO window")
            }

            TimelineView(.periodic(from: .now, by: 0.1)) { ctx in
                let left = max(0, min(1, card.deadline.timeIntervalSince(ctx.date) / max(1, card.duration)))
                GeometryReader { g in
                    Capsule()
                        .fill((card.hovering || card.typingFocused) ? style.softInk.opacity(0.6) : style.accent)
                        .frame(width: g.size.width * left, height: 3)
                }
                .frame(height: 3)
            }
        }
        .padding(16)
        .frame(width: 312)
        .background(style.background)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(style.isLight ? 0.18 : 0.45), radius: 12, y: 4)
        .padding(14)
        .onHover { inside in
            card.hovering = inside
        }
    }
}

// MARK: - Global Quick Add panel (⌘⇧K)

struct QuickAddView: View {
    @ObservedObject private var store = Store.shared
    @Environment(\.colorScheme) private var scheme
    let onDismiss: () -> Void
    @State private var draft = ""
    @State private var priority: Priority = .none
    @State private var dueMode = 0 // 0 = none, 1 = today, 2 = tomorrow
    @FocusState private var focused: Bool

    private func selectedDue() -> String? {
        if dueMode == 1 { return Scheduler.dueKey(Date()) }
        if dueMode == 2 {
            let tomorrow = Calendar(identifier: .gregorian).date(byAdding: .day, value: 1, to: Date()) ?? Date().addingTimeInterval(86400)
            return Scheduler.dueKey(tomorrow)
        }
        return nil
    }

    private func submit() {
        if store.add(draft, due: selectedDue(), priority: priority) {
            draft = ""
            priority = .none
            dueMode = 0
            onDismiss()
        }
    }

    private var effectiveDark: Bool {
        switch store.theme {
        case "dark": return true
        case "light": return false
        default: return scheme == .dark
        }
    }

    var body: some View {
        let p = KatPalette(isDark: effectiveDark)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Quick Add")
                    .font(Assets.pixel(18))
                    .foregroundColor(p.ink)
                Spacer()
                Text("⌘⇧K")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundColor(p.soft)
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(p.soft)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.escape, modifiers: [])
                .accessibilityLabel("Close Quick Add")
            }

            HStack(spacing: 8) {
                TextField("What needs doing?", text: $draft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .foregroundColor(p.ink)
                    .focused($focused)
                    .padding(.horizontal, 12)
                    .frame(height: 38)
                    .background(p.field, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .onSubmit(submit)
                Button(action: submit) {
                    Text("Add")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(p.accentText)
                        .padding(.horizontal, 16)
                        .frame(height: 38)
                        .background(p.accent, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            HStack(spacing: 8) {
                Picker("Due", selection: $dueMode) {
                    Text("No due").tag(0)
                    Text("Today").tag(1)
                    Text("Tomorrow").tag(2)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 205)

                Spacer()

                Picker("Priority", selection: $priority) {
                    ForEach(Priority.allCases) { pr in
                        Text(pr.label).tag(pr)
                    }
                }
                .labelsHidden()
                .frame(width: 96)
            }
        }
        .padding(16)
        .padding(.top, 14)
        .background(p.panel)
        .preferredColorScheme(store.preferredColorScheme)
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                focused = true
            }
        }
    }
}

// MARK: - Countdown observer (isolated so 15s ticks don't re-render MainView)

private struct HeroCountdownText: View {
    @ObservedObject var countdown: CountdownModel
    let popOn: Bool

    var body: some View {
        let text: String = {
            if !popOn { return "The cat is resting." }
            if let snooze = countdown.snoozeLabel { return snooze }
            return "Next visit in \(countdown.minutesToNext) min"
        }()
        Text(text)
            .font(.system(size: 14, weight: .medium))
            .foregroundColor(.white.opacity(0.88))
    }
}

// MARK: - Main 4-tab window

enum MainTab: String, CaseIterable, Identifiable {
    case tasks
    case archive
    case studio
    case settings

    var id: String { rawValue }
    var label: String {
        switch self {
        case .tasks: return "Tasks"
        case .archive: return "Archive"
        case .studio: return "Cat Studio"
        case .settings: return "Settings"
        }
    }
    var icon: String {
        switch self {
        case .tasks: return "checklist"
        case .archive: return "archivebox"
        case .studio: return "paintpalette"
        case .settings: return "gearshape"
        }
    }
}

struct MainView: View {
    @ObservedObject private var store = Store.shared
    @Environment(\.colorScheme) private var systemScheme
    @State private var tab: MainTab = .tasks
    @State private var draft = ""
    @State private var draftPriority: Priority = .none
    @State private var draftDue: Date? = nil
    @State private var filter: TaskFilter = .all
    @State private var search = ""
    @State private var archiveSearch = ""
    @State private var showClearArchiveConfirm = false
    @State private var pendingImportURL: URL?
    @State private var showImportModeDialog = false

    private var effectiveDark: Bool {
        switch store.theme {
        case "dark": return true
        case "light": return false
        default: return systemScheme == .dark
        }
    }

    private var palette: KatPalette {
        KatPalette(isDark: effectiveDark)
    }

    var body: some View {
        let p = palette
        VStack(spacing: 0) {
            topChrome(p)

            if let notice = store.statusNotice, !notice.isEmpty {
                noticeBanner(notice, palette: p)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
            }

            Group {
                switch tab {
                case .tasks:
                    tasksTab(p)
                case .archive:
                    archiveTab(p)
                case .studio:
                    studioTab(p)
                case .settings:
                    settingsTab(p)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let undoLabel = store.undoLabel, store.canUndo {
                undoToast(label: undoLabel, palette: p)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
            }
        }
        .background(p.bg)
        .preferredColorScheme(store.preferredColorScheme)
        .frame(minWidth: 420, minHeight: 600)
        .alert("Clear archive?", isPresented: $showClearArchiveConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Clear archive", role: .destructive) { store.clearArchive() }
        } message: {
            Text("This removes all archived tasks. You can still Undo right after.")
        }
        .confirmationDialog(
            "Import KAT-TODO backup",
            isPresented: $showImportModeDialog,
            titleVisibility: .visible
        ) {
            Button("Merge into existing tasks") {
                if let url = pendingImportURL {
                    _ = store.importBackup(from: url, mode: .merge)
                }
                pendingImportURL = nil
            }
            Button("Replace tasks & settings", role: .destructive) {
                if let url = pendingImportURL {
                    _ = store.importBackup(from: url, mode: .replace)
                }
                pendingImportURL = nil
            }
            Button("Cancel", role: .cancel) {
                pendingImportURL = nil
            }
        } message: {
            Text("Merge keeps your current tasks and settings. Replace overwrites them with the backup.")
        }
    }

    private func topChrome(_ p: KatPalette) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("KAT-TODO")
                    .font(Assets.pixel(18))
                    .foregroundColor(p.ink)
                Spacer()
                Text(store.popOn ? "Cat every \(store.everyLabel)" : "Pop-ups off")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(p.soft)
            }

            HStack(spacing: 6) {
                ForEach(MainTab.allCases) { item in
                    let active = tab == item
                    Button {
                        tab = item
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: item.icon)
                                .font(.system(size: 11, weight: .semibold))
                            Text(item.label)
                                .font(.system(size: 12, weight: .semibold))
                                .lineLimit(1)
                        }
                        .foregroundColor(active ? p.accentText : p.soft)
                        .frame(maxWidth: .infinity)
                        .frame(height: 32)
                        .background(
                            active ? p.accent : p.field,
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.label)
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 32)
        .padding(.bottom, 12)
    }

    private func noticeBanner(_ text: String, palette p: KatPalette) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "info.circle.fill")
                .foregroundColor(p.accent)
            Text(text)
                .font(.system(size: 12))
                .foregroundColor(p.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button {
                store.statusNotice = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(p.soft)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss notice")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(p.panel, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(p.border, lineWidth: 1))
    }

    private func undoToast(label: String, palette p: KatPalette) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(p.ink)
            Spacer()
            Button("Undo") { store.undo() }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(p.accent)
                .accessibilityLabel("Undo \(label)")
            Button {
                store.dismissUndoToast()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(p.soft)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss undo notification")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(p.panel, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(p.border, lineWidth: 1))
    }

    // MARK: Tab 1 — Tasks

    private func tasksTab(_ p: KatPalette) -> some View {
        let canDragReorder = filter == .all && search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let displayed = store.filteredItems(filter: filter, search: search)

        return VStack(alignment: .leading, spacing: 12) {
            hero(p)
                .padding(.horizontal, 20)

            addRow(p)
                .padding(.horizontal, 20)

            filterBar(p)
                .padding(.horizontal, 20)

            if displayed.isEmpty {
                VStack(spacing: 8) {
                    Text(store.items.isEmpty ? "Nothing here yet. Type a task above and press Return." : "No matching tasks.")
                        .font(.system(size: 14))
                        .foregroundColor(p.soft)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 20)
            } else {
                List {
                    ForEach(displayed) { item in
                        TaskRowView(
                            item: item,
                            palette: p,
                            canMove: canDragReorder,
                            isFirst: item.id == store.items.first?.id,
                            isLast: item.id == store.items.last?.id
                        )
                        .listRowInsets(EdgeInsets(top: 4, leading: 20, bottom: 4, trailing: 20))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    }
                    .onMove(perform: canDragReorder ? { offsets, dest in
                        store.moveItems(from: offsets, to: dest)
                    } : nil)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }

            if !store.finished.isEmpty {
                HStack {
                    Text("Ticked tasks archive on the cat's next visit.")
                        .font(.system(size: 12))
                        .foregroundColor(p.soft)
                    Spacer()
                    Button("Archive done now") { store.clearFinished() }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(p.accent)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
            }
        }
    }

    private func hero(_ p: KatPalette) -> some View {
        let n = store.open.count
        return HStack(alignment: .bottom, spacing: 8) {
            VStack(alignment: .leading, spacing: 6) {
                Text(n == 0 ? "All clear" : (n == 1 ? "1 thing to do" : "\(n) things to do"))
                    .font(Assets.pixel(34))
                    .foregroundColor(.white)
                    .fixedSize(horizontal: false, vertical: true)
                HeroCountdownText(countdown: store.countdown, popOn: store.popOn)
            }
            Spacer(minLength: 0)
            IdleCat(width: 112, height: 90)
        }
        .padding(20)
        .frame(maxWidth: .infinity, minHeight: 158, alignment: .bottomLeading)
        .background(LEDBackground(strength: 0.85))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func addRow(_ p: KatPalette) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TextField("Add something to do", text: $draft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .foregroundColor(p.ink)
                    .padding(.horizontal, 12)
                    .frame(height: 40)
                    .background(p.field, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .onSubmit(addDraft)
                    .accessibilityLabel("New task text")
                Button(action: addDraft) {
                    Text("Add")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(p.accentText)
                        .padding(.horizontal, 18)
                        .frame(height: 40)
                        .background(p.accent, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add task")
            }

            HStack(spacing: 8) {
                Menu {
                    Button("No due date") { draftDue = nil }
                    Button("Today") { draftDue = Date() }
                    Button("Tomorrow") {
                        draftDue = Calendar(identifier: .gregorian).date(byAdding: .day, value: 1, to: Date())
                    }
                } label: {
                    Label(
                        draftDue.map { Scheduler.dueDisplayLabel(Scheduler.dueKey($0)) ?? Scheduler.dueKey($0) } ?? "Due",
                        systemImage: "calendar"
                    )
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(draftDue == nil ? p.soft : p.accent)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(p.field, in: Capsule())
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityLabel("Set due date for new task")

                Menu {
                    ForEach(Priority.allCases) { pr in
                        Button(pr.label) { draftPriority = pr }
                    }
                } label: {
                    Label(
                        draftPriority == .none ? "Priority" : draftPriority.label,
                        systemImage: draftPriority == .high ? "flag.fill" : "flag"
                    )
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(draftPriority == .high ? Kat.danger : (draftPriority == .normal ? p.accent : p.soft))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(p.field, in: Capsule())
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityLabel("Set priority for new task")

                Spacer()
                if draft.count > 260 {
                    Text("\(draft.count)/\(KatSchema.maxTextLength)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(draft.count > KatSchema.maxTextLength ? Kat.danger : p.soft)
                }
            }
        }
    }

    private func filterBar(_ p: KatPalette) -> some View {
        HStack(spacing: 8) {
            ForEach(TaskFilter.allCases) { item in
                let selected = filter == item
                Button {
                    filter = item
                } label: {
                    Text(item.label)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(selected ? p.accentText : p.soft)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(selected ? p.accent : p.field, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }

            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundColor(p.soft)
                TextField("Search", text: $search)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundColor(p.ink)
                if !search.isEmpty {
                    Button { search = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundColor(p.soft)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 9)
            .frame(height: 26)
            .background(p.field, in: Capsule())
        }
    }

    private func addDraft() {
        let dueKey = draftDue.map { Scheduler.dueKey($0) }
        if store.add(draft, due: dueKey, priority: draftPriority) {
            draft = ""
            draftDue = nil
            draftPriority = .none
        }
    }

    // MARK: Tab 2 — Archive

    private func archiveTab(_ p: KatPalette) -> some View {
        let q = archiveSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let entries = store.archive.filter { q.isEmpty || $0.text.lowercased().contains(q) }

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Archive · \(store.archive.count)")
                    .font(Assets.pixel(22))
                    .foregroundColor(p.ink)
                Spacer()
                if !store.archive.isEmpty {
                    Button("Clear archive") {
                        showClearArchiveConfirm = true
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Kat.danger)
                }
            }
            .padding(.horizontal, 20)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundColor(p.soft)
                TextField("Search completed tasks", text: $archiveSearch)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundColor(p.ink)
                if !archiveSearch.isEmpty {
                    Button { archiveSearch = "" } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundColor(p.soft)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear archive search")
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(p.field, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(.horizontal, 20)

            if entries.isEmpty {
                VStack(spacing: 12) {
                    IdleCat(width: 96, height: 76)
                    Text(store.archive.isEmpty ? "Finished tasks will rest here after the cat's next visit." : "No archived tasks match your search.")
                        .font(.system(size: 13))
                        .foregroundColor(p.soft)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 24)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(entries) { entry in
                            ArchiveRowView(entry: entry, palette: p)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 16)
                }
            }
        }
    }

    // MARK: Tab 3 — Cat Studio

    private func studioTab(_ p: KatPalette) -> some View {
        let _ = store.coatRevision
        let previewStyle = CardStyle.current(store, systemIsDark: systemScheme == .dark)

        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Live pop-up & coat preview stage
                ZStack(alignment: .bottomLeading) {
                    previewStyle.background
                    HStack(alignment: .bottom) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(store.coat.name)
                                .font(Assets.pixel(28))
                                .foregroundColor(previewStyle.ink)
                            Text("Tap the cat to hear a purr (when sound is on).")
                                .font(.system(size: 12))
                                .foregroundColor(previewStyle.softInk)
                        }
                        Spacer()
                        IdleCat(width: 120, height: 96)
                    }
                    .padding(18)
                }
                .frame(maxWidth: .infinity, minHeight: 168)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(p.border, lineWidth: 1))

                // Coat swatches
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Cat colour")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(p.ink)
                        Spacer()
                        Text(store.coat.name)
                            .font(.system(size: 13))
                            .foregroundColor(p.soft)
                    }

                    LazyVGrid(
                        columns: Array(repeating: GridItem(.flexible(minimum: 44), spacing: 8), count: 7),
                        spacing: 8
                    ) {
                        ForEach(Coat.presets) { coat in
                            swatch(coat, selected: store.coatID == coat.id, palette: p) {
                                store.coatID = coat.id
                            }
                        }
                        swatch(
                            Coat.custom(fur: store.customFur, chest: store.customChest),
                            selected: store.coatID == "custom",
                            label: "Custom colours",
                            palette: p
                        ) {
                            store.coatID = "custom"
                        }
                    }

                    if store.coatID == "custom" {
                        HStack(spacing: 18) {
                            ColorPicker(
                                "Fur",
                                selection: Binding(
                                    get: { Coat.color(store.customFur) },
                                    set: { store.customFur = Coat.value(of: $0) }
                                ),
                                supportsOpacity: false
                            )
                            ColorPicker(
                                "Chest & paws",
                                selection: Binding(
                                    get: { Coat.color(store.customChest) },
                                    set: { store.customChest = Coat.value(of: $0) }
                                ),
                                supportsOpacity: false
                            )
                            Spacer()
                        }
                        .font(.system(size: 13))
                        .foregroundColor(p.soft)
                    }
                }
                .padding(16)
                .background(p.panel, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(p.border, lineWidth: 1))

                // Pop-up background picker (fixing dead-end: preserves existing custom image)
                VStack(alignment: .leading, spacing: 12) {
                    Text("Pop-up background")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(p.ink)

                    Picker("Pop-up background", selection: Binding(
                        get: { store.popBg },
                        set: { value in
                            if value == "image" {
                                if store.customImage != nil {
                                    store.popBg = "image"
                                } else {
                                    chooseImage()
                                }
                            } else {
                                store.popBg = value
                            }
                        }
                    )) {
                        Text("Match Mac").tag("auto")
                        Text("Dark").tag("dark")
                        Text("Light").tag("light")
                        Text("My own image").tag("image")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    if store.popBg == "image" || store.customImage != nil {
                        HStack(spacing: 12) {
                            if let img = store.customImage {
                                Image(nsImage: img)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 72, height: 44)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                            Button("Change image…", action: chooseImage)
                                .buttonStyle(.plain)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(p.accent)
                            if store.customImage != nil {
                                Button("Remove") { store.removeCustomImage() }
                                    .buttonStyle(.plain)
                                    .font(.system(size: 13))
                                    .foregroundColor(p.soft)
                            }
                            Spacer()
                        }
                    }
                }
                .padding(16)
                .background(p.panel, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(p.border, lineWidth: 1))

                HStack(spacing: 10) {
                    Button {
                        _ = Overlay.shared.popNow(preview: true)
                    } label: {
                        Text("Send the cat now")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(p.ink)
                            .frame(maxWidth: .infinity)
                            .frame(height: 38)
                            .background(p.field, in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        _ = Overlay.shared.popNow(preview: true, checkIn: true)
                    } label: {
                        Text("Check in now")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(p.ink)
                            .frame(maxWidth: .infinity)
                            .frame(height: 38)
                            .background(p.field, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
        }
    }

    private func swatch(_ coat: Coat, selected: Bool, label: String? = nil, palette p: KatPalette, pick: @escaping () -> Void) -> some View {
        Button(action: pick) {
            ZStack(alignment: .bottomTrailing) {
                if let img = Assets.preview(coat) {
                    Image(nsImage: img).interpolation(.none).resizable().frame(width: 40, height: 32)
                }
                if coat.id == "custom" {
                    Image(systemName: "eyedropper")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(p.ink)
                        .padding(3)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(p.field, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? p.accent : Color.clear, lineWidth: 2)
            )
        }
        .buttonStyle(.plain)
        .help(label ?? coat.name)
        .accessibilityLabel(label ?? coat.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: Tab 4 — Settings

    private func settingsTab(_ p: KatPalette) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                settingsCard("Appearance & Schedule", palette: p) {
                    Picker("App theme", selection: Binding(
                        get: { store.theme },
                        set: { store.theme = $0 }
                    )) {
                        Text("System").tag("system")
                        Text("Dark").tag("dark")
                        Text("Light").tag("light")
                    }
                    .pickerStyle(.segmented)

                    Picker("Cat comes every", selection: Binding(
                        get: { store.every },
                        set: { store.every = $0 }
                    )) {
                        Text("15 min").tag(900.0)
                        Text("30 min").tag(1800.0)
                        Text("1 hour").tag(3600.0)
                        Text("2 hours").tag(7200.0)
                        Text("3 hours").tag(10800.0)
                    }

                    Toggle("Pop-ups on", isOn: Binding(
                        get: { store.popOn },
                        set: { store.popOn = $0 }
                    ))
                    Toggle("Daily check-in (after 30 min active)", isOn: Binding(
                        get: { store.dailyCheckIn },
                        set: { store.dailyCheckIn = $0 }
                    ))

                    HStack(spacing: 6) {
                        Text("Snooze:")
                            .font(.system(size: 13))
                            .foregroundColor(p.soft)
                        ForEach(SnoozePreset.allCases) { preset in
                            Button(preset == .tomorrow ? "Tomorrow" : preset.label.replacingOccurrences(of: " minutes", with: "m").replacingOccurrences(of: " hour", with: "h")) {
                                store.snooze(preset: preset)
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(p.ink)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(p.field, in: Capsule())
                        }
                        if store.countdown.isSnoozed {
                            Button("Resume") { store.clearSnooze() }
                                .buttonStyle(.plain)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundColor(p.accent)
                        }
                    }
                }

                settingsCard("Focus & Quiet Hours", palette: p) {
                    Toggle("Pause during fullscreen apps", isOn: Binding(
                        get: { store.pauseInFullscreen },
                        set: { store.pauseInFullscreen = $0 }
                    ))
                    Toggle("Quiet hours", isOn: Binding(
                        get: { store.quietHours.enabled },
                        set: { on in
                            var qh = store.quietHours
                            qh.enabled = on
                            store.quietHours = qh
                        }
                    ))
                    if store.quietHours.enabled {
                        HStack(spacing: 14) {
                            DatePicker(
                                "From",
                                selection: Binding(
                                    get: { Self.dateFromHHMM(store.quietHours.start) },
                                    set: {
                                        var qh = store.quietHours
                                        qh.start = Self.hhmmFromDate($0)
                                        store.quietHours = qh
                                    }
                                ),
                                displayedComponents: .hourAndMinute
                            )
                            DatePicker(
                                "To",
                                selection: Binding(
                                    get: { Self.dateFromHHMM(store.quietHours.end) },
                                    set: {
                                        var qh = store.quietHours
                                        qh.end = Self.hhmmFromDate($0)
                                        store.quietHours = qh
                                    }
                                ),
                                displayedComponents: .hourAndMinute
                            )
                        }
                        .font(.system(size: 13))
                    }
                }

                settingsCard("Sound, Shortcut & Startup", palette: p) {
                    Toggle("Sound effects (chime & purr)", isOn: Binding(
                        get: { store.soundEnabled },
                        set: { store.soundEnabled = $0 }
                    ))

                    HStack {
                        Text("Global Quick Add shortcut")
                            .font(.system(size: 13))
                            .foregroundColor(p.ink)
                        Spacer()
                        Text("⌘⇧K")
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundColor(p.accent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(p.field, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }

                    Toggle("Open when my Mac starts", isOn: Binding(
                        get: { store.loginItemStatus == .enabled },
                        set: { store.setOpenAtLogin($0) }
                    ))

                    if store.loginItemStatus == .requiresApproval {
                        HStack {
                            Text("Waiting for approval in System Settings.")
                                .font(.system(size: 12))
                                .foregroundColor(Kat.amber)
                            Spacer()
                            Button("Open Login Items…") {
                                if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(p.accent)
                        }
                    }
                }

                settingsCard("Data & Backup", palette: p) {
                    HStack(spacing: 8) {
                        Button("Export JSON…", action: exportJSON)
                            .buttonStyle(.plain)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(p.ink)
                            .padding(.horizontal, 12)
                            .frame(height: 32)
                            .background(p.field, in: Capsule())

                        Button("Import JSON…", action: importJSON)
                            .buttonStyle(.plain)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(p.ink)
                            .padding(.horizontal, 12)
                            .frame(height: 32)
                            .background(p.field, in: Capsule())

                        Button("Open Folder") {
                            NSWorkspace.shared.open(store.appSupportDirectory)
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(p.accent)
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .background(p.field, in: Capsule())
                    }
                }

                settingsCard("Updates & Privacy", palette: p) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("KAT-TODO \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "2.0.2")")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(p.ink)
                            Text("Sandboxed with zero network access inside the app.")
                                .font(.system(size: 11.5))
                                .foregroundColor(p.soft)
                        }
                        Spacer()
                        Button("Open Releases Page") {
                            NSWorkspace.shared.open(store.releasesURL)
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(p.accentText)
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .background(p.accent, in: Capsule())
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
        }
    }

    private func settingsCard<Content: View>(_ title: String, palette p: KatPalette, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(p.soft)
            content()
        }
        .font(.system(size: 13))
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(p.panel, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(p.border, lineWidth: 1))
    }

    // MARK: File panels

    private func chooseImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.message = "Pick a picture for the pop-up background (up to 15 MB)"
        if panel.runModal() == .OK, let url = panel.url {
            if case .failure(let error) = store.setCustomImage(from: url) {
                store.statusNotice = error.localizedDescription
            }
        }
    }

    private func exportJSON() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "kat-todo-backup-\(Scheduler.dueKey(Date())).json"
        if panel.runModal() == .OK, let url = panel.url {
            _ = store.exportBackup(to: url)
        }
    }

    private func importJSON() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.message = "Choose a KAT-TODO backup JSON file"
        if panel.runModal() == .OK, let url = panel.url {
            pendingImportURL = url
            showImportModeDialog = true
        }
    }

    private static func dateFromHHMM(_ hhmm: String) -> Date {
        let mins = Scheduler.parseMinutesHHMM(hhmm) ?? 0
        var cal = Calendar(identifier: .gregorian)
        cal.locale = Locale(identifier: "en_US_POSIX")
        return cal.date(bySettingHour: mins / 60, minute: mins % 60, second: 0, of: Date()) ?? Date()
    }

    private static func hhmmFromDate(_ date: Date) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.locale = Locale(identifier: "en_US_POSIX")
        let comps = cal.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", comps.hour ?? 0, comps.minute ?? 0)
    }
}

// MARK: - Task row with inline editing, badges, and keyboard reorder buttons

private struct TaskRowView: View {
    @ObservedObject private var store = Store.shared
    let item: TodoItem
    let palette: KatPalette
    let canMove: Bool
    let isFirst: Bool
    let isLast: Bool

    @State private var editing = false
    @State private var editDraft = ""
    @FocusState private var editFocused: Bool

    private func beginEdit() {
        editDraft = item.text
        editing = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            editFocused = true
        }
    }

    private func commitEdit() {
        if store.update(item.id, text: editDraft) {
            editing = false
        } else {
            cancelEdit()
        }
    }

    private func cancelEdit() {
        editing = false
        editDraft = item.text
    }

    var body: some View {
        HStack(spacing: 10) {
            Button {
                store.toggle(item.id)
            } label: {
                CheckCircle(done: item.done, ink: palette.ink, accent: palette.accent)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(item.done ? "Mark \(item.text) incomplete" : "Complete \(item.text)")

            if editing {
                HStack(spacing: 6) {
                    TextField("Task text", text: $editDraft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(palette.ink)
                        .focused($editFocused)
                        .onSubmit(commitEdit)
                    Button("Save", action: commitEdit)
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(palette.accent)
                    Button("Cancel", action: cancelEdit)
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5))
                        .foregroundColor(palette.soft)
                        .keyboardShortcut(.escape, modifiers: [])
                }
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.text)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(palette.ink)
                        .strikethrough(item.done, color: palette.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { beginEdit() }

                    if item.priority != .none || item.due != nil {
                        HStack(spacing: 6) {
                            PriorityBadge(priority: item.priority)
                            DueBadge(due: item.due)
                        }
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(item.done ? "Completed" : "Open"): \(item.text)")
                .accessibilityHint("Double-click or press Edit to rename.")

                HStack(spacing: 2) {
                    if canMove {
                        Button { store.moveItem(id: item.id, direction: -1) } label: {
                            Image(systemName: "chevron.up")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(isFirst ? palette.soft.opacity(0.3) : palette.soft)
                                .frame(width: 22, height: 24)
                        }
                        .buttonStyle(.plain)
                        .disabled(isFirst)
                        .accessibilityLabel("Move \(item.text) up")

                        Button { store.moveItem(id: item.id, direction: 1) } label: {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(isLast ? palette.soft.opacity(0.3) : palette.soft)
                                .frame(width: 22, height: 24)
                        }
                        .buttonStyle(.plain)
                        .disabled(isLast)
                        .accessibilityLabel("Move \(item.text) down")
                    }

                    Menu {
                        Button("Edit text") { beginEdit() }
                        Divider()
                        Button("Priority: High") { _ = store.update(item.id, priority: .high) }
                        Button("Priority: Normal") { _ = store.update(item.id, priority: .normal) }
                        Button("Priority: None") { _ = store.update(item.id, priority: Priority.none) }
                        Divider()
                        Button("Due: Today") { _ = store.update(item.id, due: .some(Scheduler.dueKey(Date()))) }
                        Button("Due: Tomorrow") {
                            let tomorrow = Calendar(identifier: .gregorian).date(byAdding: .day, value: 1, to: Date()) ?? Date().addingTimeInterval(86400)
                            _ = store.update(item.id, due: .some(Scheduler.dueKey(tomorrow)))
                        }
                        Button("Clear due date") { _ = store.update(item.id, due: .some(nil)) }
                    } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(palette.soft)
                            .frame(width: 24, height: 24)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("Edit task")
                    .accessibilityLabel("Edit \(item.text)")

                    Button { store.remove(item.id) } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(palette.soft)
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.plain)
                    .help("Delete task")
                    .accessibilityLabel("Delete \(item.text)")
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            item.done ? palette.doneFill : palette.panel,
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(palette.border, lineWidth: 1)
        )
    }
}

// MARK: - Archive row

private struct ArchiveRowView: View {
    @ObservedObject private var store = Store.shared
    let entry: ArchivedItem
    let palette: KatPalette

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.text)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundColor(palette.ink)
                    .strikethrough(true, color: palette.soft)
                HStack(spacing: 6) {
                    Text(Self.dateFormatter.string(from: Date(timeIntervalSince1970: entry.completedAt)))
                        .font(.system(size: 11))
                        .foregroundColor(palette.soft)
                    PriorityBadge(priority: entry.priority, compact: true)
                    if let due = entry.due {
                        Text("Due \(due)")
                            .font(.system(size: 10.5))
                            .foregroundColor(palette.soft)
                    }
                }
            }
            Spacer(minLength: 8)
            Button("Restore") {
                _ = store.restoreArchived(entry.id)
            }
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: .semibold))
            .foregroundColor(palette.accent)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(palette.field, in: Capsule())
            .accessibilityLabel("Restore \(entry.text)")

            Button {
                store.removeArchived(entry.id)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 11))
                    .foregroundColor(palette.soft)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Delete archived task \(entry.text)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(palette.panel, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.border, lineWidth: 1))
    }
}
