import AppKit
import SwiftUI

/// A borderless, see-through window that floats over every app and Space and never steals focus.
final class OverlayPanel: NSPanel {
    /// Only the check-in card takes the keyboard, so you can type a task into it.
    private var keyable = false

    init(size: NSSize, keyable: Bool = false) {
        super.init(contentRect: NSRect(origin: .zero, size: size),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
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
        becomesKeyOnlyIfNeeded = !keyable
    }
    override var canBecomeKey: Bool { keyable }
    override var canBecomeMain: Bool { false }
}

/// The cat: one click anywhere on it catches it, even when the app is in the background.
final class ClickHostingView<Content: View>: NSHostingView<Content> {
    var onClick: (() -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) != nil ? self : nil }
    override func mouseDown(with event: NSEvent) { onClick?() }
}

/// The card: its buttons take the first click too, so ticking works without focusing the app.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class Overlay {
    static let shared = Overlay()

    private enum Mode { case walk, dash, idle, leaving }

    private(set) var busy = false
    private var checkIn = false
    private var area = NSRect.zero

    private var catPanel: OverlayPanel?
    private var cat = CatModel()
    private var timer: Timer?
    private var mode: Mode = .walk
    private var move = CatMove.walk
    private var modeTime: Double = 0
    private var idleLeft: Double = 0
    private var elapsed: Double = 0
    private var pos = CGPoint.zero
    private var target = CGPoint.zero
    private var speed: CGFloat = 160
    private var last = Date()
    private let size = NSSize(width: 160, height: 128)

    private var cardPanel: OverlayPanel?
    private var cardModel = CardModel()
    private var cardWatch: Task<Void, Never>?

    private var screenArea: NSRect {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens.first
        return screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    }

    /// Sends the cat out. Tasks ticked since its last visit are removed first.
    func popNow(preview: Bool, checkIn: Bool = false) {
        guard !busy else { return }
        Store.shared.clearFinished()
        guard preview || checkIn || !Store.shared.open.isEmpty else { return }
        busy = true
        self.checkIn = checkIn
        area = screenArea
        startCat()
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

        switch Int.random(in: 0..<4) {
        case 0: pos = CGPoint(x: area.minX - 170, y: CGFloat.random(in: area.minY...(area.maxY - 140)))
        case 1: pos = CGPoint(x: area.maxX + 10, y: CGFloat.random(in: area.minY...(area.maxY - 140)))
        case 2: pos = CGPoint(x: CGFloat.random(in: area.minX...(area.maxX - 170)), y: area.minY - 140)
        default: pos = CGPoint(x: CGFloat.random(in: area.minX...(area.maxX - 150)), y: area.maxY + 10)
        }
        elapsed = 0
        last = Date()
        startTravel(fast: false)
        panel.setFrameOrigin(pos)
        panel.orderFrontRegardless()

        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.step() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func startTravel(fast: Bool) {
        mode = fast ? .dash : .walk
        move = fast ? .dash : .walk
        modeTime = 0
        target = CGPoint(x: CGFloat.random(in: (area.minX + 10)...max(area.minX + 20, area.maxX - 170)),
                         y: CGFloat.random(in: (area.minY + 10)...max(area.minY + 20, area.maxY - 138)))
        let base = max(150, min(area.width, 1600) / 9)
        speed = fast ? base * CGFloat.random(in: 2.4...3.2) : base * CGFloat.random(in: 0.8...1.2)
    }

    private func startIdle() {
        mode = .idle
        move = CatMove.randomIdle()
        modeTime = 0
        idleLeft = move.duration
    }

    private func step() {
        guard timer != nil else { return }
        let now = Date()
        let dt = min(0.05, now.timeIntervalSince(last))
        last = now
        elapsed += dt
        modeTime += dt

        if mode != .leaving && elapsed > 25 {
            // not caught in time: dash off the nearest edge
            mode = .leaving
            move = .dash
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

        if mode == .idle {
            idleLeft -= dt
            if idleLeft <= 0 { startTravel(fast: Double.random(in: 0..<1) < 0.3) }
        } else {
            let dx = target.x - pos.x, dy = target.y - pos.y
            let dist = hypot(dx, dy)
            let stepLen = speed * CGFloat(dt)
            if dist <= stepLen {
                pos = target
                if mode == .leaving { missed(); return }
                if Double.random(in: 0..<1) < 0.55 { startIdle() } else { startTravel(fast: Double.random(in: 0..<1) < 0.3) }
            } else {
                pos.x += dx / dist * stepLen
                pos.y += dy / dist * stepLen
                if abs(dx) > 2 {
                    let right = dx > 0   // the cat faces left in the sheet; flip it when it goes right
                    if cat.flipped != right { cat.flipped = right }
                }
            }
        }

        let f = move.frame(at: modeTime)
        if cat.frame != f { cat.frame = f }
        catPanel?.setFrameOrigin(NSPoint(x: pos.x.rounded(), y: pos.y.rounded()))
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func caught() {
        guard timer != nil else { return }
        stopTimer()
        cat.visible = false
        let spot = NSEvent.mouseLocation
        let panel = catPanel
        catPanel = nil
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            panel?.orderOut(nil)
        }
        showCard(near: spot)
    }

    private func missed() {
        stopTimer()
        catPanel?.orderOut(nil)
        catPanel = nil
        showCard(near: CGPoint(x: area.maxX - 180, y: area.maxY - 140))
    }

    // MARK: The list card

    private func showCard(near spot: CGPoint) {
        let m = CardModel()
        m.duration = checkIn ? 25 : 10
        m.extend()
        cardModel = m
        let view = FirstMouseHostingView(rootView: TodoCardView(
            card: m,
            onOpen: { [weak self] in self?.endCard(openMain: true) },
            onClose: { [weak self] in self?.endCard(openMain: false) },
            checkIn: checkIn))
        let fit = view.fittingSize
        let panel = OverlayPanel(size: fit, keyable: checkIn)
        panel.contentView = view
        let x = min(max(spot.x - fit.width / 2, area.minX + 4), area.maxX - fit.width - 4)
        let y = min(max(spot.y - fit.height / 2, area.minY + 4), area.maxY - fit.height - 4)
        panel.setFrameOrigin(NSPoint(x: x, y: y))
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        if checkIn { panel.makeKey() }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.3
            panel.animator().alphaValue = 1
        }
        cardPanel = panel

        // Fades 10 seconds after the last tick (25 after the last keystroke on the check-in card).
        cardWatch?.cancel()
        cardWatch = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard let self else { return }
                if Date() >= self.cardModel.deadline { self.endCard(openMain: false); return }
            }
        }
    }

    private func endCard(openMain: Bool) {
        cardWatch?.cancel()
        cardWatch = nil
        guard let panel = cardPanel else { busy = false; return }
        cardPanel = nil
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.8
            panel.animator().alphaValue = 0
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 850_000_000)
            panel.orderOut(nil)
            self?.busy = false
        }
        if openMain { AppDelegate.shared?.showMain() }
    }
}
