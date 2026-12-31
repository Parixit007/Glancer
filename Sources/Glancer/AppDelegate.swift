import AppKit
import Combine
import GlancerCore
import SwiftUI

/// Facts about the running app that Settings shows.
@MainActor
final class AppStatus: ObservableObject {
    @Published var shortcutRefused = false
    @Published var canHideMenuBarIcon = false
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let preferences: Preferences
    let status = AppStatus()
    private(set) lazy var coordinator = MirrorCoordinator(preferences: preferences)
    let notch = NotchTrigger()
    private let hotKey = HotKey.shared
    private lazy var analytics = Analytics(preferences: preferences)
    private(set) lazy var updater = Updater(preferences: preferences)
    let snapEditors = SnapEditorWindows()
    private(set) var statusItem: NSStatusItem!
    private var settingsWindow: SettingsWindow?
    private var welcomeWindow: NSWindow?
    private(set) var updateWindow: NSWindow?
    private var announcement: AnyCancellable?
    private var isUpdating = false
    private var changes: AnyCancellable?
    private var shownIcons: (MenuBarIcon, AppIcon)?

    init(preferences: Preferences = .shared) {
        self.preferences = preferences
        super.init()
    }

    func applicationDidFinishLaunching(_: Notification) {
        NSApp.mainMenu = makeMainMenu()
        preferences.centerOnce()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(statusItemClicked)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusItem.button?.toolTip = "Glancer"

        coordinator.defaultAnchor = { [weak self] in self?.visibleAnchor }
        coordinator.isOwnControl = { [weak self] point in
            guard let self else { return false }
            // NSMouseInRect includes the very top edge of the screen, where people push the pointer.
            return NSMouseInRect(point, self.statusItem.button?.window?.frame ?? .zero, false) || self.notch.contains(point)
        }
        coordinator.showMenu = { [weak self] in self?.popUpMenu() }
        coordinator.showSnap = { [weak self] photo, message in
            guard let self else { return }
            self.snapEditors.open(photo, preferences: self.preferences, avoiding: self.coordinator.window, message: message)
        }
        coordinator.didUse = { [weak self] in self?.analytics.count($0) }
        notch.onClick = { [weak self] in self?.coordinator.toggle(from: $0) }
        notch.onRightClick = { [weak self] _ in self?.popUpMenu() }
        hotKey.action = { [weak self] in self?.coordinator.toggle() }

        applyPreferences()
        // Coalesces a burst of changes, such as dragging a slider, into one update per run-loop turn.
        changes = preferences.didChange
            .merge(with: NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification).map { _ in })
            .debounce(for: .milliseconds(10), scheduler: RunLoop.main)
            .sink { [weak self] in self?.applyPreferences() }

        updater.announce = { [weak self] _ in self?.announceUpdate() }
        updater.mayQuit = { [weak self] in self?.snapEditors.canQuit() ?? true }
        updater.quit = { [weak self] in
            self?.isUpdating = true // unsaved Snaps were asked about already
            NSApp.terminate(nil)
        }
        updater.start()
        analytics.started()
        if !preferences.welcomed { openWelcome() }
        DeveloperOptions.run(coordinator: coordinator, updater: updater, openSettings: { [weak self] in self?.openSettings($0) },
                             openUpdate: { [weak self] in self?.openUpdate(takingKeyboard: false) })
    }

    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        // With a Dock icon, clicking it opens the mirror. Without one, opening the app again
        // is the way back in when the menu bar icon is hidden.
        preferences.showInDock ? coordinator.open() : openSettings()
        return false
    }

    func applicationWillTerminate(_: Notification) { coordinator.close() }

    /// Hiding Glancer (⌘H) must not leave the camera on.
    func applicationDidHide(_: Notification) { coordinator.close() }

    func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply {
        isUpdating || snapEditors.canQuit() ? .terminateNow : .terminateCancel
    }

    private func applyPreferences() {
        if shownIcons?.0 != preferences.menuBarIcon { statusItem.button?.image = preferences.menuBarIcon.image }
        if shownIcons?.1 != preferences.appIcon { NSApp.applicationIconImage = preferences.appIcon.nsImage(size: 512) }
        shownIcons = (preferences.menuBarIcon, preferences.appIcon)

        let policy: NSApplication.ActivationPolicy = preferences.showInDock ? .regular : .accessory
        if NSApp.activationPolicy() != policy {
            NSApp.setActivationPolicy(policy)
            // macOS sends the app to the back when it leaves the Dock.
            if settingsWindow?.isVisible == true { DispatchQueue.main.async { NSApp.activate(ignoringOtherApps: true) } }
        }

        let refused = !hotKey.register(preferences.shortcut)
        if status.shortcutRefused != refused { status.shortcutRefused = refused }

        notch.update(enabled: preferences.notchTrigger)
        let canHide = notch.anchor != nil || (preferences.shortcut != nil && !refused)
        if status.canHideMenuBarIcon != canHide { status.canHideMenuBarIcon = canHide }
        let showsItem = !(preferences.hideMenuBarIcon && canHide)
        if statusItem.isVisible != showsItem { statusItem.isVisible = showsItem }

        coordinator.closeIfVanished()
        coordinator.applyPreferences()
    }

    // MARK: Menu bar icon

    /// The menu bar icon if it can be seen, or else the notch.
    private var visibleAnchor: NSView? {
        // Right after launch the icon exists before it is on screen, and a popover can't hang from it yet.
        if statusItem.isVisible, let button = statusItem.button, let window = button.window, window.isVisible,
           let screen = window.screen, screen.frame.intersects(window.frame),
           NSScreen.screens.compactMap(NotchTrigger.notch).allSatisfy({ !$0.intersects(window.frame) }) {
            return button
        }
        return notch.anchor
    }

    @objc private func statusItemClicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            statusItem.menu = makeMenu()
            statusItem.button?.performClick(nil)
            statusItem.menu = nil // so the next left click reaches this method again
        } else {
            coordinator.toggle(from: statusItem.button)
        }
    }

    private func popUpMenu() {
        // A little below the pointer, so that a double click doesn't choose the first item.
        let pointer = NSEvent.mouseLocation
        makeMenu().popUp(positioning: nil, at: NSPoint(x: pointer.x - 14, y: pointer.y - 20), in: nil)
    }

    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        if updater.available != nil {
            menu.add("A New Version Is Available…", symbol: "arrow.down.circle") { [weak self] in self?.openUpdate(takingKeyboard: true) }
            menu.addItem(.separator())
        }
        menu.add(coordinator.isOpen ? "Close Mirror" : "Open Mirror", symbol: coordinator.isOpen ? "xmark" : "macwindow") { [coordinator] in coordinator.toggle() }
        if coordinator.isOpen, preferences.snapsEnabled {
            menu.add("Take a Snap", symbol: "camera", enabled: coordinator.camera.state == .running) { [coordinator] in coordinator.takeSnap() }
        }
        menu.addItem(.separator())

        let cameras = NSMenu()
        cameras.autoenablesItems = false
        for camera in coordinator.camera.cameras {
            cameras.add(camera.name, on: camera.id == (coordinator.camera.activeCameraID ?? preferences.cameraID)) { [coordinator] in coordinator.camera.select(camera.id) }
        }
        if cameras.items.isEmpty { cameras.add("No cameras found", enabled: false) {} }
        menu.add("Camera", symbol: "web.camera", submenu: cameras)

        let microphones = NSMenu()
        microphones.autoenablesItems = false
        microphones.add("Check Microphone", on: preferences.micCheck) { [preferences] in preferences.micCheck.toggle() }
        microphones.addItem(.separator())
        for microphone in coordinator.mic.microphones {
            microphones.add(microphone.name, on: microphone.id == (coordinator.mic.activeMicrophoneID ?? preferences.microphoneID)) { [coordinator] in coordinator.mic.select(microphone.id) }
        }
        menu.add("Microphone", symbol: "mic", submenu: microphones)

        let shapes = NSMenu()
        shapes.autoenablesItems = false
        for shape in MirrorShape.allCases {
            shapes.add(shape.title, on: preferences.shape == shape) { [preferences] in preferences.shape = shape }
        }
        menu.add("Shape", symbol: "seal", submenu: shapes)

        let filters = NSMenu()
        filters.autoenablesItems = false
        for filter in PictureFilter.allCases {
            filters.add(filter.fullTitle, on: preferences.filter == filter) { [preferences] in preferences.filter = filter }
            if filter == .none { filters.addItem(.separator()) }
        }
        menu.add("Filter", symbol: "camera.filters", submenu: filters)
        menu.addItem(.separator())

        menu.add("Mirror Picture", on: preferences.mirrored) { [preferences] in preferences.geometry = preferences.geometry.flipped }
        if coordinator.camera.supportsCenterStage {
            menu.add("Center Stage", on: preferences.centerStage) { [preferences] in preferences.centerStage.toggle() }
        }
        menu.add("Floating Window", on: preferences.presentation == .window) { [preferences] in
            preferences.presentation = preferences.presentation == .window ? .popover : .window
        }
        menu.addItem(.separator())
        menu.add("Settings…", symbol: "gearshape", key: ",") { [weak self] in self?.openSettings() }
        menu.add("Quit Glancer", symbol: "xmark.rectangle", key: "q") { NSApp.terminate(nil) }
        return menu
    }

    /// Not visible for a menu bar app, but it makes ⌘C, ⌘W and friends work in Glancer's windows.
    private func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        let app = NSMenu()
        app.add("Settings…", key: ",") { [weak self] in self?.openSettings() }
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Glancer", action: #selector(NSApplication.hide), keyEquivalent: "h")
        app.addItem(withTitle: "Quit Glancer", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll), keyEquivalent: "a")
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose), keyEquivalent: "w")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize), keyEquivalent: "m")
        for menu in [app, edit, window] { main.add(menu.title, submenu: menu) }
        return main
    }

    // MARK: Windows

    func openSettings(_ pane: SettingsPane? = nil) {
        let window = settingsWindow ?? SettingsWindow(coordinator: coordinator, status: status, analytics: analytics, updater: updater)
        settingsWindow = window
        window.show(pane, avoiding: coordinator.window)
    }

    /// Waits for the mirror to close: whoever is looking at themselves is about to join a call.
    private func announceUpdate() {
        announcement = coordinator.$home.filter { $0 == nil }.first().receive(on: RunLoop.main).sink { [weak self] _ in
            self?.openUpdate(takingKeyboard: false)
        }
    }

    func openUpdate(takingKeyboard: Bool) {
        if updateWindow == nil {
            let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.title = "Glancer Update"
            window.contentViewController = NSHostingController(rootView: UpdateView(updater: updater, icon: preferences.appIcon.nsImage(size: 64)) { [weak self] in
                self?.updateWindow?.close()
            })
            window.center()
            updateWindow = window
        }
        if takingKeyboard {
            NSApp.activate(ignoringOtherApps: true)
            updateWindow?.makeKeyAndOrderFront(nil)
        } else {
            updateWindow?.orderFrontRegardless() // it must not swallow what someone is typing in another app
        }
    }

    private func openWelcome() {
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = true
        window.title = "Welcome to Glancer"
        window.titleVisibility = .hidden
        window.contentViewController = NSHostingController(rootView: WelcomeView(preferences: preferences, analytics: analytics) { [weak self] in
            self?.welcomeWindow?.close()
            self?.welcomeWindow = nil
            self?.coordinator.open()
        })
        window.center()
        welcomeWindow = window
        preferences.welcomed = true
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}

/// A menu item that runs a closure.
private final class ActionItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, key: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: key)
        target = self
    }

    @available(*, unavailable) required init(coder _: NSCoder) { fatalError() }
    @objc private func run() { handler() }
}

private extension NSMenu {
    func add(_ title: String, symbol: String? = nil, key: String = "", on: Bool = false, enabled: Bool = true, _ handler: @escaping () -> Void) {
        let item = ActionItem(title, key: key, handler: handler)
        item.state = on ? .on : .off
        item.isEnabled = enabled
        item.image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        addItem(item)
    }

    func add(_ title: String, symbol: String? = nil, submenu: NSMenu) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        item.submenu = submenu
        addItem(item)
    }
}
