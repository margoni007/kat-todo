import AppKit
import SwiftUI
import Combine

/// A borderless, see-through panel floating over every Space and fullscreen app.
/// Always uses `becomesKeyOnlyIfNeeded = true` so it never steals focus unsolicited.
final class OverlayPanel: NSPanel {
    private var keyable = false

    init(size: NSSize, keyable: Bool = false) {
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        isMovable = false
        isReleasedWhenClosed = false
        self.keyable = keyable
        becomesKeyOnlyIfNeeded = true
    }

    override var canBecomeKey: Bool { keyable }
    override var canBecomeMain: Bool { false }
}

/// The wandering cat: one click anywhere on it catches it, even while another app is active.
final class ClickHostingView<Content: View>: NSHostingView<Content> {
    var onClick: (() -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) != nil ? self : nil }
    override func mouseDown(with event: NSEvent) { onClick?() }
}

/// The card: its controls accept the first click without forcing app activation.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class Overlay {
    static let shared = Overlay()

    private enum Mode { case walk, dash, idle, leaving, celebrate }

    private(set) var busy = false
    private var checkIn = false
    private var area = NSRect.zero

    private var catPanel: OverlayPanel?
    private var cat = CatModel()
    private var timer: Timer?
    private var mode: Mode = .walk
    private var move: MoveSpec = MovesCore.walk
    private var modeTime: Double = 0
    private var idleLeft: Double = 0
    private var elapsed: Double = 0
    private var pos = CGPoint.zero
    private var target = CGPoint.zero
    private var lastAppliedOrigin: NSPoint?
    private var speed: CGFloat = 160
    private var last = Date()
    private let size = NSSize(width: 160, height: 128)

    private var cardPanel: OverlayPanel?
    private var cardHostingView: FirstMouseHostingView<TodoCardView>?
    private var cardModel = CardModel()
    private var cardWatch: Task<Void, Never>?
    private var itemsWatch: AnyCancellable?
    private var keyMonitor: Any?
    private var closing = false

    private func resolveScreenArea() -> NSRect {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let frame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        // Guard against degenerate virtual displays so frame clamping always stays valid.
        let safeW = max(1, frame.width)
        let safeH = max(1, frame.height)
        return NSRect(x: frame.minX, y: frame.minY, width: safeW, height: safeH)
    }

    private func safeRandom(in low: CGFloat, _ high: CGFloat) -> CGFloat {
        high <= low ? low : CGFloat.random(in: low...high)
    }

    /// Sends the cat out. Returns `true` only if a pop-up actually started.
    @discardableResult
    func popNow(preview: Bool, checkIn: Bool = false) -> Bool {
        guard !busy else { return false }
        guard preview || checkIn || !Store.shared.open.isEmpty else { return false }
        Store.shared.clearFinished()
        busy = true
        closing = false
        self.checkIn = checkIn
        area = resolveScreenArea()

        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            SoundFX.shared.playChime()
            showCard(near: CGPoint(x: area.maxX - 180, y: area.maxY - 140), reducedMotion: true)
        } else {
            startCat()
        }
        return true
    }

    /// Brief celebration animation if the cat is currently visible on screen.
    func celebrate() {
        SoundFX.shared.playCelebrate()
        guard catPanel != nil, timer != nil, mode != .leaving else { return }
        mode = .celebrate
        move = MovesCore.celebrate
        modeTime = 0
        idleLeft = MovesCore.celebrate.duration
    }

    // MARK: The cat wandering

    private func startCat() {
        let m = CatModel()
        cat = m
        let view = ClickHostingView(rootView: CatView(model: m))
        view.onClick = { [weak self] in self?.caught() }
        let panel = OverlayPanel(size: size)
        panel.contentView = view
        catPanel = panel

        let minY = area.minY
        let maxY = max(minY, area.maxY - 140)
        let minX = area.minX
        let maxXLeft = max(minX, area.maxX - 170)
        let maxXTop = max(minX, area.maxX - 150)

        switch Int.random(in: 0..<4) {
        case 0: pos = CGPoint(x: area.minX - 170, y: safeRandom(in: minY, maxY))
        case 1: pos = CGPoint(x: area.maxX + 10, y: safeRandom(in: minY, maxY))
        case 2: pos = CGPoint(x: safeRandom(in: minX, maxXLeft), y: area.minY - 140)
        default: pos = CGPoint(x: safeRandom(in: minX, maxXTop), y: area.maxY + 10)
        }

        elapsed = 0
        last = Date()
        lastAppliedOrigin = nil
        startTravel(fast: false)
        applyCatOriginIfNeeded()
        panel.orderFrontRegardless()
        SoundFX.shared.playChime()

        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.step()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func applyCatOriginIfNeeded() {
        let rounded = NSPoint(x: pos.x.rounded(), y: pos.y.rounded())
        if lastAppliedOrigin != rounded {
            lastAppliedOrigin = rounded
            catPanel?.setFrameOrigin(rounded)
        }
    }

    private func startTravel(fast: Bool) {
        mode = fast ? .dash : .walk
        move = fast ? MovesCore.dash : MovesCore.walk
        modeTime = 0
        let xLow = area.minX + 10
        let xHigh = max(xLow, area.maxX - 170)
        let yLow = area.minY + 10
        let yHigh = max(yLow, area.maxY - 138)
        target = CGPoint(x: safeRandom(in: xLow, xHigh), y: safeRandom(in: yLow, yHigh))
        let base = max(150, min(area.width, 1600) / 9)
        speed = fast ? base * CGFloat.random(in: 2.4...3.2) : base * CGFloat.random(in: 0.8...1.2)
    }

    private func startIdle() {
        mode = .idle
        move = MovesCore.randomIdle()
        modeTime = 0
        idleLeft = move.duration
    }

    private func step() {
        guard timer != nil else { return }
        let now = Date()
        let dt = min(0.05, max(0, now.timeIntervalSince(last)))
        last = now
        elapsed += dt
        modeTime += dt

        if mode != .leaving && mode != .celebrate && elapsed > 25 {
            mode = .leaving
            move = MovesCore.dash
            modeTime = 0
            speed = max(500, area.width / 2.5)
            let d = [pos.x - area.minX, area.maxX - pos.x, pos.y - area.minY, area.maxY - pos.y]
            switch d.firstIndex(of: d.min() ?? 0) ?? 0 {
            case 0: target = CGPoint(x: area.minX - 220, y: pos.y)
            case 1: target = CGPoint(x: area.maxX + 80, y: pos.y)
            case 2: target = CGPoint(x: pos.x, y: area.minY - 220)
            default: target = CGPoint(x: pos.x, y: area.maxY + 80)
            }
        }

        if mode == .idle || mode == .celebrate {
            idleLeft -= dt
            if idleLeft <= 0 {
                startTravel(fast: Double.random(in: 0..<1) < 0.3)
            }
        } else {
            let dx = target.x - pos.x
            let dy = target.y - pos.y
            let dist = hypot(dx, dy)
            let stepLen = speed * CGFloat(dt)
            if dist <= stepLen {
                pos = target
                applyCatOriginIfNeeded()
                if mode == .leaving {
                    missed()
                    return
                }
                if Double.random(in: 0..<1) < 0.55 {
                    startIdle()
                } else {
                    startTravel(fast: Double.random(in: 0..<1) < 0.3)
                }
            } else {
                pos.x += dx / dist * stepLen
                pos.y += dy / dist * stepLen
                if abs(dx) > 2 {
                    let right = dx > 0 // Cat sprite faces left; flip horizontally when moving right.
                    if cat.flipped != right { cat.flipped = right }
                }
                applyCatOriginIfNeeded()
            }
        }

        let f = move.frame(at: modeTime)
        if cat.frame != f { cat.frame = f }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func caught() {
        guard timer != nil else { return }
        stopTimer()
        cat.visible = false
        area = resolveScreenArea()
        let spot = NSEvent.mouseLocation
        let panel = catPanel
        catPanel = nil
        panel?.ignoresMouseEvents = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            panel?.orderOut(nil)
        }
        showCard(near: spot, reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    private func missed() {
        stopTimer()
        catPanel?.ignoresMouseEvents = true
        catPanel?.orderOut(nil)
        catPanel = nil
        area = resolveScreenArea()
        showCard(near: CGPoint(x: area.maxX - 180, y: area.maxY - 140), reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    // MARK: The list card

    private func showCard(near spot: CGPoint, reducedMotion: Bool) {
        area = resolveScreenArea()
        closing = false

        let m = CardModel()
        m.duration = checkIn ? 25 : 10
        m.hovering = false
        m.typingFocused = false
        m.extend()
        cardModel = m

        let view = FirstMouseHostingView(rootView: TodoCardView(
            card: m,
            onOpen: { [weak self] in self?.endCard(openMain: true) },
            onClose: { [weak self] in self?.endCard(openMain: false) },
            onSnooze: { [weak self] in
                Store.shared.snooze(preset: .min15)
                self?.endCard(openMain: false)
            },
            checkIn: checkIn
        ))
        cardHostingView = view
        let fit = clampedCardSize(view.fittingSize)
        let panel = OverlayPanel(size: fit, keyable: checkIn)
        panel.contentView = view
        panel.setFrame(cardFrame(for: fit, near: spot), display: true)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        cardPanel = panel

        // Intentionally do NOT call panel.makeKey() here so check-in never steals focus;
        // clicking the text field activates keyboard input naturally.
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = reducedMotion ? 0.2 : 0.3
            panel.animator().alphaValue = 1
        }

        installKeyMonitor()
        itemsWatch?.cancel()
        itemsWatch = Store.shared.$items
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in
                    self?.resizeCardIfNeeded()
                }
            }

        // Auto-fade countdown, paused while hovering over the card or typing in check-in.
        cardWatch?.cancel()
        cardWatch = Task { @MainActor [weak self] in
            var lastCheck = Date()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard let self, !self.closing else { return }
                let now = Date()
                let elapsed = max(0, now.timeIntervalSince(lastCheck))
                lastCheck = now
                if self.cardModel.hovering || self.cardModel.typingFocused {
                    self.cardModel.pushDeadline(by: elapsed)
                } else if now >= self.cardModel.deadline {
                    self.endCard(openMain: false)
                    return
                }
            }
        }
    }

    private func clampedCardSize(_ fit: NSSize) -> NSSize {
        NSSize(
            width: min(max(240, fit.width), max(240, area.width - 16)),
            height: min(max(120, fit.height), max(120, area.height - 16))
        )
    }

    private func cardFrame(for fit: NSSize, near spot: CGPoint) -> NSRect {
        let minX = area.minX + 4
        let maxX = max(minX, area.maxX - fit.width - 4)
        let minY = area.minY + 4
        let maxY = max(minY, area.maxY - fit.height - 4)
        let x = min(max(spot.x - fit.width / 2, minX), maxX)
        let y = min(max(spot.y - fit.height / 2, minY), maxY)
        return NSRect(x: x.rounded(), y: y.rounded(), width: fit.width, height: fit.height)
    }

    private func resizeCardIfNeeded() {
        guard !closing, let panel = cardPanel, let view = cardHostingView else { return }
        area = resolveScreenArea()
        view.layoutSubtreeIfNeeded()
        let newSize = clampedCardSize(view.fittingSize)
        guard abs(newSize.height - panel.frame.height) > 2 || abs(newSize.width - panel.frame.width) > 2 else { return }
        // Preserve top edge when items are added/removed inside the check-in card.
        let topY = panel.frame.maxY
        let minX = area.minX + 4
        let maxX = max(minX, area.maxX - newSize.width - 4)
        let x = min(max(panel.frame.minX, minX), maxX)
        let minY = area.minY + 4
        let maxY = max(minY, area.maxY - newSize.height - 4)
        let y = min(max(topY - newSize.height, minY), maxY)
        panel.setFrame(NSRect(x: x.rounded(), y: y.rounded(), width: newSize.width, height: newSize.height), display: true, animate: true)
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // Escape
                Task { @MainActor in self?.endCard(openMain: false) }
                return nil
            }
            return event
        }
    }

    private func removeKeyMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }

    private func endCard(openMain: Bool) {
        guard !closing else { return }
        closing = true
        cardWatch?.cancel()
        cardWatch = nil
        itemsWatch?.cancel()
        itemsWatch = nil
        removeKeyMonitor()
        cardHostingView = nil

        guard let panel = cardPanel else {
            closing = false
            busy = false
            if openMain { AppDelegate.shared?.showMain() }
            return
        }
        cardPanel = nil
        panel.ignoresMouseEvents = true

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.8
            panel.animator().alphaValue = 0
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 850_000_000)
            panel.orderOut(nil)
            self?.closing = false
            self?.busy = false
        }
        if openMain { AppDelegate.shared?.showMain() }
    }
}
