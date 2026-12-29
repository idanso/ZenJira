#if canImport(AppKit)
import AppKit
import Combine
import SwiftUI

@MainActor
enum MacApp {
    private static var delegate: AppDelegate?

    static func start(store: Store) {
        let app = NSApplication.shared
        // From a disk image, or the temporary place macOS runs unmoved downloads from, the path changes
        // every time, which would break Open at login and the connection to coding agents.
        let path = Bundle.main.bundlePath
        if path.hasPrefix("/Volumes/") || path.contains("/AppTranslocation/") {
            app.setActivationPolicy(.regular)
            app.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "Move ZenJira to Applications first"
            alert.informativeText = "In Finder, drag ZenJira into the Applications folder, then open it from there."
            alert.runModal()
            return
        }
        guard store.claimRunning() else {
            NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "").first { $0 != .current }?.activate()
            return
        }
        let delegate = AppDelegate(store: store)
        Self.delegate = delegate
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }
}

/// A window without a frame that can still be typed in.
private final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    private let model: AppModel
    private var window: NSWindow!
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()
    private var popoverClosedAt = Date.distantPast
    private var switcher: NSPanel?
    private var hotKey: HotKey?
    private var settingsWatch: Any?

    init(store: Store) { model = AppModel(store: store) }

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenu()
        buildWindow()
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        model.showWindow = { [weak self] in self?.showWindow() }
        model.needsChanged = { [weak self] n in self?.showCount(n) }
        hotKey = HotKey { [weak self] in self?.toggleSwitcher() }
        model.shortcutChanged = { [weak self] in self?.hotKey?.register() ?? true }
        settingsWatch = model.$state.map(\.settings.menuBar).removeDuplicates().sink { [weak self] on in self?.showIcon(on) }
        model.start()
        showWindow()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { showWindow(); return false }
    /// With the menu bar icon the app stays, so it can still say that something needs the person.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !model.settings.menuBar }
    func application(_ application: NSApplication, open urls: [URL]) { for url in urls { model.handle(url, switcher: { [weak self] in self?.toggleSwitcher() }, menu: { [weak self] in self?.showPanel() }) } }

    // MARK: Window

    private func buildWindow() {
        let main = MainWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 780), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        main.viewer = model.shelf.viewer
        main.escape = { [weak model] in
            guard let model, !model.settingsShown, let key = model.tab else { return false }
            if model.full.remove(key) != nil { return true }
            // A changed text is only thrown away with the Cancel button.
            guard let edit = model.edits[key], !edit.changed else { return false }
            model.edits[key] = nil
            return true
        }
        window = main
        window.title = "ZenJira"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 720, height: 480)
        window.collectionBehavior = .fullScreenPrimary
        let host = NSHostingView(rootView: MainView(model: model) { [weak self] in self?.toggleSwitcher() })
        host.sizingOptions = []
        window.contentView = host
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("main")
        placeButtons()
    }
    /// Puts the close, minimize and zoom buttons on the same line as the tabs. macOS moves them back on every resize.
    private func placeButtons() {
        guard let window, !window.styleMask.contains(.fullScreen), let bar = window.standardWindowButton(.closeButton)?.superview?.superview else { return }
        let height: CGFloat = 48, middle: CGFloat = 29
        bar.frame = NSRect(x: bar.frame.minX, y: window.frame.height - height, width: bar.frame.width, height: height)
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            guard let button = window.standardWindowButton(kind) else { continue }
            button.setFrameOrigin(NSPoint(x: button.frame.minX, y: height - middle - button.frame.height / 2))
        }
    }
    func windowDidResize(_ notification: Notification) { placeButtons() }
    func windowDidExitFullScreen(_ notification: Notification) { placeButtons() }
    func windowDidBecomeKey(_ notification: Notification) { placeButtons() }
    private func showWindow() {
        popover.performClose(nil)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: Menu bar icon

    private func showIcon(_ on: Bool) {
        guard on != (statusItem != nil) else { return }
        guard on else { if let item = statusItem { NSStatusBar.system.removeStatusItem(item) }; statusItem = nil; return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let image = NSImage(systemSymbolName: "checklist", accessibilityDescription: "ZenJira")
        image?.isTemplate = true
        item.button?.image = image
        item.button?.imagePosition = .imageLeading
        item.button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        item.button?.target = self
        item.button?.action = #selector(iconClicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusItem = item
        showCount(model.settings.needsInMenu ? model.needs.count : 0)
    }
    private func showCount(_ n: Int) {
        statusItem?.button?.title = n > 0 ? " \(n)" : ""
        statusItem?.button?.toolTip = n > 0 ? plural(n, "thing") + (n == 1 ? " needs you" : " need you") : "ZenJira"
    }
    @objc private func iconClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            let menu = NSMenu()
            menu.addItem(withTitle: "Open ZenJira", action: #selector(openWindow), keyEquivalent: "").target = self
            menu.addItem(withTitle: "Check Now", action: #selector(refresh), keyEquivalent: "").target = self
            menu.addItem(.separator())
            menu.addItem(withTitle: "Quit ZenJira", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
            statusItem?.menu = menu
            statusItem?.button?.performClick(nil)
            statusItem?.menu = nil
        } else if popover.isShown { popover.performClose(nil) }
        // Otherwise this same click has just closed it.
        else if Date().timeIntervalSince(popoverClosedAt) > 0.25 { showPanel() }
    }
    private func showPanel() {
        guard let button = statusItem?.button else { return }
        let controller = NSHostingController(rootView: MenuPanel(model: model, close: { [weak self] in self?.popover.performClose(nil) }, openApp: { [weak self] in self?.showWindow() }))
        controller.sizingOptions = .preferredContentSize
        popover.contentViewController = controller
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }
    func popoverDidClose(_ notification: Notification) { popoverClosedAt = Date() }

    // MARK: Quick switcher

    @objc private func toggleSwitcher() {
        if let open = switcher { open.close(); switcher = nil; return }
        guard model.connected, !model.guide else { return showWindow() }
        let panel = FloatingPanel(contentRect: NSRect(x: 0, y: 0, width: 680, height: 620), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let host = NSHostingView(rootView: SwitcherView(model: model, close: { [weak self] in self?.switcher?.close(); self?.switcher = nil }, home: { [weak self] in self?.showWindow() }).padding(20))
        host.sizingOptions = []
        panel.contentView = host
        panel.delegate = self
        if let screen = NSScreen.main?.visibleFrame { panel.setFrameOrigin(NSPoint(x: screen.midX - 340, y: screen.maxY - 620 - screen.height * 0.12)) }
        switcher = panel
        panel.makeKeyAndOrderFront(nil)
    }
    func windowDidResignKey(_ notification: Notification) {
        if let panel = notification.object as? NSPanel, panel === switcher { panel.close(); switcher = nil }
    }

    // MARK: Menus

    private func buildMenu() {
        let main = NSMenu()
        func add(_ title: String, _ build: (NSMenu) -> Void) { let item = NSMenuItem(), menu = NSMenu(title: title); build(menu); item.submenu = menu; main.addItem(item) }
        func own(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String, _ flags: NSEvent.ModifierFlags = .command, tag: Int = 0) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            item.target = self; item.keyEquivalentModifierMask = flags; item.tag = tag
        }
        add("ZenJira") { m in
            m.addItem(withTitle: "About ZenJira", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
            m.addItem(.separator())
            own(m, "Settings…", #selector(openSettings), ",")
            m.addItem(.separator())
            m.addItem(withTitle: "Hide ZenJira", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
            m.addItem(withTitle: "Quit ZenJira", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        }
        add("File") { m in
            own(m, "New View…", #selector(newView), "n")
            own(m, "Find an Issue…", #selector(find), "k")
            own(m, "Close Tab", #selector(closeTab), "w")
        }
        add("Edit") { m in
            m.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
            m.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
            m.addItem(.separator())
            m.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
            m.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
            m.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
            m.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        }
        add("Go") { m in
            own(m, "Home", #selector(goTo(_:)), "0")
            for n in 1...9 { own(m, "Tab \(n)", #selector(goTo(_:)), "\(n)", tag: n) }
            m.addItem(.separator())
            own(m, "Check Jira Now", #selector(refresh), "r")
            own(m, "Open in Orca or Start Work", #selector(orca), "o")
        }
        add("Window") { m in
            m.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
            own(m, "ZenJira", #selector(openWindow), "")
            NSApp.windowsMenu = m
        }
        NSApp.mainMenu = main
    }
    @objc private func openWindow() { showWindow() }
    @objc private func openSettings() { if !model.guide { model.settingsShown = true }; showWindow() }
    @objc private func newView() { guard !model.guide else { return }; showWindow(); model.sheet = .view(SavedView(name: "New view", rules: [Rule(.status, not: true, [Rule.done])]), isNew: true) }
    @objc private func find() { toggleSwitcher() }
    @objc private func closeTab() { if model.settingsShown { model.settingsShown = false } else if let tab = model.tab { model.close(tab) } else { window.performClose(nil) } }
    @objc private func goTo(_ item: NSMenuItem) { if !model.guide { model.select(item.tag) } }
    @objc private func refresh() { model.refresh() }
    @objc private func orca() { if let tab = model.tab { model.openSession(tab) } }
}
#endif
