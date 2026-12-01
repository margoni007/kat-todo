import AppKit
import SwiftUI
import Combine
import CoreGraphics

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
    private var statusItem: NSStatusItem!
    private var timer: Timer?
    private var lastSlot = 0
    private var bag = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        Assets.registerFonts()
        Assets.repaint(Store.shared.coat)
        NSApp.mainMenu = buildMainMenu()

        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 760),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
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
            .sink { [weak self] _ in Task { @MainActor in self?.updateStatus() } }
            .store(in: &bag)

        lastSlot = Store.shared.slot
        let t = Timer(timeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// Every 15 seconds: count active use, run the daily check-in, and send the cat when it's time.
    private func tick() {
        let store = Store.shared
        store.tick = Date()

        // Active use = someone touched the mouse or keyboard in the last 5 minutes.
        // While the Mac sleeps this timer doesn't run, so sleep never counts.
        let anyInput = CGEventType(rawValue: ~0) ?? .null
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
        let activeToday = idle < 300 ? store.addActiveTime(15) : store.addActiveTime(0)
        if store.dailyCheckIn && !store.checkedInToday && activeToday >= 30 * 60 && !Overlay.shared.busy {
            store.markCheckedIn()
            Overlay.shared.popNow(preview: false, checkIn: true)
            lastSlot = store.slot
            return
        }

        guard store.slot != lastSlot else { return }
        lastSlot = store.slot
        let lookingAtApp = NSApp.isActive && window.isKeyWindow
        if store.popOn && !lookingAtApp { Overlay.shared.popNow(preview: false) }
    }

    func showMain() {
        NSApp.activate(ignoringOtherApps: true)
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
        if store.items.isEmpty {
            menu.addItem(NSMenuItem(title: "Nothing to do", action: nil, keyEquivalent: ""))
        }
        for todo in store.items.prefix(12) {
            let text = todo.text.count > 50 ? String(todo.text.prefix(49)) + "…" : todo.text
            let mi = NSMenuItem(title: text, action: #selector(toggleTodo(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = todo.id
            mi.state = todo.done ? .on : .off
            menu.addItem(mi)
        }
        menu.addItem(.separator())
        menu.addItem(item("Send the cat now", #selector(sendCat)))
        menu.addItem(item("Daily check-in now", #selector(checkInNow)))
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
        if let id = sender.representedObject as? String { Store.shared.toggle(id) }
    }
    @objc private func sendCat() { Overlay.shared.popNow(preview: true) }
    @objc private func checkInNow() { Overlay.shared.popNow(preview: true, checkIn: true) }
    @objc private func togglePops() { Store.shared.popOn.toggle() }
    @objc private func openMain() { showMain() }

    // MARK: App menu (needed for copy and paste in the text field)

    private func buildMainMenu() -> NSMenu {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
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
