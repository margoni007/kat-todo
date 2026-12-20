import AppKit
import SwiftUI
import Combine
import CoreGraphics
import Carbon.HIToolbox

private func hotKeyCallback(
    _ nextHandler: EventHandlerCallRef?,
    _ event: EventRef?,
    _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    Task { @MainActor in
        AppDelegate.shared?.toggleQuickAdd()
    }
    return noErr
}

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    static var shared: AppDelegate?

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        shared = delegate
        app.delegate = delegate
        app.run()
    }

    private var window: NSWindow!
    private var quickAddPanel: NSPanel?
    private var statusItem: NSStatusItem!
    private var timer: Timer?
    private var lastTickDate = Date()
    private var bag = Set<AnyCancellable>()
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Single-instance guard.
        if let bundleID = Bundle.main.bundleIdentifier {
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
            if let existing = others.first {
                if #available(macOS 14.0, *) {
                    existing.activate()
                } else {
                    existing.activate(options: [.activateIgnoringOtherApps])
                }
                NSApp.terminate(nil)
                return
            }
        }

        NSApp.setActivationPolicy(.regular)
        Assets.registerFonts()
        Assets.repaint(Store.shared.coat)
        NSApp.mainMenu = buildMainMenu()

        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.title = "KAT-TODO"
        window.backgroundColor = .black
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: MainView())
        window.center()
        window.setFrameAutosaveName("KatTodoMain")
        showMain()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = Assets.menuIcon()
        statusItem.button?.imagePosition = .imageLeading
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        updateStatus()

        Store.shared.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.updateStatus() }
            }
            .store(in: &bag)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleDidBecomeActive),
            name: NSApplication.didBecomeActiveNotification,
            object: nil
        )

        registerQuickAddHotKey()

        lastTickDate = Date()
        let t = Timer(timeInterval: 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.tick()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        timer = nil
        if let hk = hotKeyRef {
            UnregisterEventHotKey(hk)
            hotKeyRef = nil
        }
        if let eh = eventHandlerRef {
            RemoveEventHandler(eh)
            eventHandlerRef = nil
        }
        Store.shared.save()
    }

    @objc private func handleDidBecomeActive() {
        Store.shared.refreshLoginItemStatus()
        Store.shared.refreshCountdown()
    }

    /// Every 15 seconds: update countdown, count clamped active use, run daily check-in, and pop when due.
    private func tick() {
        let store = Store.shared
        let now = Date()
        let delta = now.timeIntervalSince(lastTickDate)
        lastTickDate = now

        store.refreshCountdown(now: now)

        let anyInput = CGEventType(rawValue: ~0) ?? .null
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
        // Only evaluate foreground fullscreen bounds when an actual pop or check-in is ready to fire.
        let runtime = store.runtimeSnapshot
        let today = Scheduler.dayKey(now)
        let clampedDelta = delta.isFinite ? max(0, min(delta, Scheduler.maxTickDeltaSeconds)) : 0
        let baseActive = runtime.activeDay == today ? max(0, runtime.activeSeconds) : 0
        let activeSeconds = (idle.isFinite && idle < Scheduler.idleCutoffSeconds)
            ? baseActive + clampedDelta
            : baseActive
        let currentSlot = Scheduler.slot(now: now, every: store.every)
        let slotChanged = runtime.lastSlot != nil && runtime.lastSlot != currentSlot
        let checkedInToday = runtime.checkInDay == today
        let readyToFire = (store.popOn && slotChanged)
            || (store.dailyCheckIn && !checkedInToday && activeSeconds >= Scheduler.checkInThresholdSeconds)
        let isFullscreen = (store.pauseInFullscreen && readyToFire)
            ? Self.isFrontmostAppFullscreen()
            : false
        let lookingAtApp = NSApp.isActive && NSApp.keyWindow != nil

        let result = Scheduler.stepTick(
            now: now,
            deltaSeconds: delta,
            idleSeconds: idle,
            state: store.runtimeSnapshot,
            settings: store.settingsSnapshot,
            isBusy: Overlay.shared.busy,
            isFullscreen: isFullscreen,
            isLookingAtApp: lookingAtApp
        )
        store.applyTick(result)

        if result.shouldCheckIn {
            if Overlay.shared.popNow(preview: false, checkIn: true) {
                store.markCheckedIn(now: now)
            }
            return
        }

        if result.shouldPop {
            _ = Overlay.shared.popNow(preview: false)
        }
    }

    /// Checks whether the frontmost application has a normal window covering a display's full bounds.
    /// Zero polling overhead: invoked only when a scheduled pop or check-in is about to fire.
    private static func isFrontmostAppFullscreen() -> Bool {
        guard let frontApp = NSWorkspace.shared.frontmostApplication,
              frontApp.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            return false
        }
        let pid = frontApp.processIdentifier
        guard let infoList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return false
        }

        var displayRects: [CGRect] = []
        var displayCount: UInt32 = 0
        if CGGetActiveDisplayList(0, nil, &displayCount) == .success, displayCount > 0 {
            var ids = [CGDirectDisplayID](repeating: 0, count: Int(displayCount))
            if CGGetActiveDisplayList(displayCount, &ids, &displayCount) == .success {
                displayRects = ids.map { CGDisplayBounds($0) }
            }
        }
        if displayRects.isEmpty { return false }

        for win in infoList {
            guard let ownerPID = win[kCGWindowOwnerPID as String] as? pid_t,
                  ownerPID == pid,
                  let layer = win[kCGWindowLayer as String] as? Int,
                  layer == 0,
                  let boundsDict = win[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) else {
                continue
            }
            for display in displayRects {
                if abs(rect.minX - display.minX) <= 2 &&
                   abs(rect.minY - display.minY) <= 2 &&
                   rect.width >= display.width - 2 &&
                   rect.height >= display.height - 2 {
                    return true
                }
            }
        }
        return false
    }

    // MARK: Global Quick-Add Hotkey (Command+Shift+K via Carbon, works in App Sandbox)

    private func registerQuickAddHotKey() {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        InstallEventHandler(
            GetApplicationEventTarget(),
            hotKeyCallback,
            1,
            &eventType,
            nil,
            &eventHandlerRef
        )
        let hotKeyID = EventHotKeyID(signature: 0x4B54444F, id: 1) // 'KTDO'
        RegisterEventHotKey(
            UInt32(kVK_ANSI_K),
            UInt32(cmdKey | shiftKey),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
    }

    func toggleQuickAdd() {
        if let panel = quickAddPanel, panel.isVisible {
            panel.orderOut(nil)
            return
        }
        showQuickAdd()
    }

    func showQuickAdd() {
        if quickAddPanel == nil {
            let panel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 380, height: 158),
                styleMask: [.titled, .closable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            panel.title = "Quick Add"
            panel.titlebarAppearsTransparent = true
            panel.titleVisibility = .hidden
            panel.level = .floating
            panel.isFloatingPanel = true
            panel.isReleasedWhenClosed = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.contentView = NSHostingView(rootView: QuickAddView { [weak self] in
                self?.quickAddPanel?.orderOut(nil)
            })
            quickAddPanel = panel
        }
        guard let panel = quickAddPanel else { return }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        if let frame = screen?.visibleFrame {
            let x = frame.midX - panel.frame.width / 2
            let y = frame.midY + frame.height * 0.12 - panel.frame.height / 2
            panel.setFrameOrigin(NSPoint(x: x.rounded(), y: y.rounded()))
        }
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        panel.makeKeyAndOrderFront(nil)
    }

    func showMain() {
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        window.makeKeyAndOrderFront(nil)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMain()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // MARK: Menu bar

    private func updateStatus() {
        let n = Store.shared.open.count
        statusItem?.button?.title = n == 0 ? "" : " \(n)"
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let store = Store.shared
        let ordered = store.sortedForCard

        if ordered.isEmpty {
            let empty = NSMenuItem(title: "Nothing to do", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        } else {
            for todo in ordered.prefix(12) {
                let prefix = todo.priority == .high ? "★ " : ""
                let rawTitle = prefix + todo.text
                let text = rawTitle.count > 50 ? String(rawTitle.prefix(49)) + "…" : rawTitle
                let mi = NSMenuItem(title: text, action: #selector(toggleTodo(_:)), keyEquivalent: "")
                mi.target = self
                mi.representedObject = todo.id
                mi.state = todo.done ? .on : .off
                menu.addItem(mi)
            }
            if ordered.count > 12 {
                let more = NSMenuItem(title: "+ \(ordered.count - 12) more", action: #selector(openMain), keyEquivalent: "")
                more.target = self
                menu.addItem(more)
            }
        }

        menu.addItem(.separator())
        menu.addItem(item("Quick add (⌘⇧K)", #selector(quickAddAction)))
        menu.addItem(item("Send the cat now", #selector(sendCat)))
        menu.addItem(item("Daily check-in now", #selector(checkInNow)))

        let snoozeItem = NSMenuItem(title: store.countdown.isSnoozed ? "Snoozed…" : "Snooze", action: nil, keyEquivalent: "")
        let snoozeMenu = NSMenu()
        for preset in SnoozePreset.allCases {
            let mi = NSMenuItem(title: preset.label, action: #selector(snoozePreset(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = preset.rawValue
            snoozeMenu.addItem(mi)
        }
        if store.countdown.isSnoozed {
            snoozeMenu.addItem(.separator())
            snoozeMenu.addItem(item("Resume now", #selector(resumeFromSnooze)))
        }
        snoozeItem.submenu = snoozeMenu
        menu.addItem(snoozeItem)

        let toggle = item("Pop-ups on", #selector(togglePops))
        toggle.state = store.popOn ? .on : .off
        menu.addItem(toggle)

        menu.addItem(.separator())
        menu.addItem(item("Open KAT-TODO", #selector(openMain)))
        menu.addItem(NSMenuItem(title: "Quit KAT-TODO", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
        i.target = self
        return i
    }

    @objc private func toggleTodo(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String {
            Store.shared.toggle(id)
        }
    }

    @objc private func quickAddAction() { showQuickAdd() }
    @objc private func sendCat() { _ = Overlay.shared.popNow(preview: true) }
    @objc private func checkInNow() { _ = Overlay.shared.popNow(preview: true, checkIn: true) }
    @objc private func togglePops() { Store.shared.popOn.toggle() }
    @objc private func openMain() { showMain() }

    @objc private func snoozePreset(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let preset = SnoozePreset(rawValue: raw) else { return }
        Store.shared.snooze(preset: preset)
    }

    @objc private func resumeFromSnooze() {
        Store.shared.clearSnooze()
    }

    // MARK: App menu

    private func buildMainMenu() -> NSMenu {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: "Quick Add", action: #selector(quickAddAction), keyEquivalent: "n"))
        appMenu.items.last?.target = self
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "Hide KAT-TODO", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"))
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "Quit KAT-TODO", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"))
        edit.addItem(NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "Z"))
        edit.addItem(.separator())
        edit.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        edit.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        edit.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        edit.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editItem.submenu = edit
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let win = NSMenu(title: "Window")
        win.addItem(NSMenuItem(title: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        win.addItem(NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"))
        windowItem.submenu = win
        main.addItem(windowItem)
        return main
    }
}
