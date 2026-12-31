import AppKit
import AVFoundation
import Combine
import GlancerCore
import SwiftUI

/// Opens and closes the mirror, in either of its two homes, and takes Snaps.
@MainActor
final class MirrorCoordinator: NSObject, ObservableObject {
    let preferences: Preferences
    let camera: CameraController
    let mic: MicMonitor

    /// Which home the mirror is in now; nil while it is closed.
    @Published private(set) var home: Presentation?
    @Published private(set) var countdown: Int?
    @Published private(set) var flash = false
    @Published private(set) var toast: String?
    @Published var showsReactions = false

    /// Supplied by the app: where the popover points when it isn't opened by a click.
    var defaultAnchor: () -> NSView? = { nil }
    /// Supplied by the app: true for clicks on Glancer's own menu bar icon or notch trigger.
    var isOwnControl: (NSPoint) -> Bool = { _ in false }
    var showMenu: () -> Void = {}
    /// Opens a Snap for drawing, with a message if saving it went wrong.
    var showSnap: (CGImage, String?) -> Void = { _, _ in }
    var didUse: (Usage.Action) -> Void = { _ in }

    private var popover: NSPopover?
    private var panel: MirrorPanel?
    private var monitors: [Any] = []
    private var placed: (ScreenSpot, DisplayChoice)?
    private var countdownTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    /// The popover takes half a second to close, and the mirror counts as open until it has.
    private var isClosing = false
    private var reopensAfterClosing = false
    /// macOS sometimes doesn't show a popover on the first try, for example right after launch.
    private var isWaitingForPopover = false
    /// The popover was dragged off the menu bar, so for now the mirror is a window. The next time it is a popover again.
    private(set) var isPulledOff = false
    /// A popover can only be a rectangle. In any other shape the mirror is a window that hangs under the menu bar icon and otherwise acts like the popover.
    private(set) var isHanging = false
    /// Where it was put, to notice when someone drags it away.
    private var hungAt = NSPoint.zero
    private var isResizing = false
    /// The key that holds the picture still for as long as it is down.
    private var freezingKey: UInt16?
    /// Who had the keyboard before the popover took it.
    private var previousApp: NSRunningApplication?
    /// Told by the mirror when a button in it has the keyboard, so Space can press that button.
    var hasFocusedControl = false

    init(preferences: Preferences, isDemo: Bool = DeveloperOptions.isDemo) {
        self.preferences = preferences
        camera = CameraController(preferences: preferences, isDemo: isDemo)
        mic = MicMonitor(preferences: preferences, isDemo: isDemo)
        super.init()
        // Without the keyboard, the mirror isn't told when the key that holds the picture still is released.
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated { if let self, let window = note.object as? NSWindow, window === self.window { self.thaw() } }
        }
        // Never leave the camera on behind a dark, locked or someone else's screen.
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.close() }
            }
        }
    }

    var isOpen: Bool { home != nil }

    /// The window currently holding the mirror.
    var window: NSWindow? {
        switch home {
        case .popover: popover?.contentViewController?.view.window
        case .window: panel
        case nil: nil
        }
    }

    // MARK: Opening and closing

    func toggle(from anchor: NSView? = nil) {
        if isClosing {
            reopensAfterClosing.toggle()
        } else if isOpen {
            close()
        } else {
            open(from: anchor)
        }
    }

    func open(from anchor: NSView? = nil) {
        guard !isOpen else { return }
        if preferences.presentation == .popover, let anchor = anchor ?? defaultAnchor() {
            preferences.shape == .rectangle ? openPopover(from: anchor) : openPanel(hangingFrom: anchor)
        } else {
            openPanel()
        }
        camera.start()
        updateMic()
        startMonitors()
        didUse(.opened)
    }

    func close() {
        reopensAfterClosing = false
        cancelCountdown()
        thaw()
        switch home {
        case .popover:
            if isWaitingForPopover {
                popover?.delegate = nil
                didClose() // a popover that never appeared doesn't say that it closed
            } else {
                isClosing = true
                popover?.close() // finishes in popoverDidClose
            }
        case .window:
            rememberOrigin()
            panel?.orderOut(nil)
            didClose()
        case nil: break
        }
    }

    /// A popover vanishes with the thing it hangs from, without saying that it closed.
    func closeIfVanished() {
        if home == .popover, !isClosing, !isWaitingForPopover, window?.isVisible != true { close() }
    }

    private func didClose() {
        guard let home else { return }
        let tookKeyboard = home == .popover || previousApp != nil
        self.home = nil
        isPulledOff = false
        isHanging = false
        popover = nil
        isClosing = false
        isWaitingForPopover = false
        showsReactions = false
        hasFocusedControl = false
        toast = nil
        camera.stop()
        mic.stop()
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        if reopensAfterClosing {
            reopensAfterClosing = false
            DispatchQueue.main.async { [weak self] in self?.open() }
        } else if tookKeyboard {
            returnKeyboard()
        }
    }

    /// Gives the keyboard back to the app that had it, unless the person has moved on already.
    private func returnKeyboard() {
        defer { previousApp = nil }
        guard NSApp.isActive, let previousApp, !previousApp.isTerminated,
              !NSApp.windows.contains(where: { $0.isVisible && $0.styleMask.contains(.titled) }) else { return }
        NSApp.yieldActivation(to: previousApp)
        previousApp.activate()
    }

    // MARK: Popover

    /// The chosen size, or as much of it as fits on the screen.
    private func popoverSize(on screen: NSScreen?) -> NSSize {
        let size = ScreenSpot.fit(preferences.size(in: .popover), in: largestSize(on: screen ?? targetScreen))
        return NSSize(width: size.width.rounded(), height: size.height.rounded())
    }

    private func openPopover(from anchor: NSView) {
        let popover = NSPopover()
        let controller = NSHostingController(rootView: MirrorView(coordinator: self, home: .popover))
        controller.sizingOptions = []
        popover.contentViewController = controller
        popover.contentSize = popoverSize(on: anchor.window?.screen)
        popover.behavior = .applicationDefined // closing is handled by the click monitors
        popover.hasFullSizeContent = preferences.popoverFillsArrow
        popover.delegate = self
        self.popover = popover
        home = .popover
        if !NSApp.isActive { previousApp = NSWorkspace.shared.frontmostApplication }
        NSApp.activate(ignoringOtherApps: true)
        show(popover, from: anchor, triesLeft: 12)
    }

    /// macOS reports nothing when it can't show a popover. After half a second the mirror opens as a window instead,
    /// because the camera mustn't stay on with nothing to see.
    private func show(_ popover: NSPopover, from anchor: NSView, triesLeft: Int) {
        guard self.popover === popover else { return } // closed or pulled off in the meantime
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        isWaitingForPopover = !popover.isShown
        if popover.isShown {
            popover.contentViewController?.view.window?.makeKey()
        } else if triesLeft > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [weak self] in self?.show(popover, from: anchor, triesLeft: triesLeft - 1) }
        } else {
            isWaitingForPopover = false
            popover.delegate = nil
            self.popover = nil
            openPanel()
        }
    }

    // MARK: Floating window

    private var panelSize: NSSize { preferences.mirrorSize }

    private var targetScreen: NSScreen {
        let fallback = NSScreen.main ?? NSScreen.screens[0]
        switch preferences.display {
        case .withPointer: return NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? fallback
        case .withMenuBar: return NSScreen.screens.first ?? fallback
        case let .display(uuid): return NSScreen.screens.first { $0.uuid == uuid } ?? fallback
        }
    }

    private func openPanel(at frame: NSRect? = nil, hangingFrom anchor: NSView? = nil) {
        let panel = self.panel ?? MirrorPanel()
        if self.panel == nil {
            let view = NSHostingView(rootView: MirrorView(coordinator: self, home: .window))
            view.sizingOptions = []
            panel.contentView = view
            panel.delegate = self
            self.panel = panel
        }
        home = .window
        isHanging = anchor != nil
        style(panel)
        if let anchor { hang(panel, from: anchor) } else { panel.setFrame(frame ?? placementFrame(), display: true) }
        placed = (preferences.placement, preferences.display)
        panel.makeKeyAndOrderFront(nil)
    }

    /// Centers the mirror under the menu bar icon or the notch, as far as the screen allows.
    private func hang(_ panel: MirrorPanel, from anchor: NSView) {
        guard let bar = anchor.window else { return }
        let icon = bar.convertToScreen(anchor.convert(anchor.bounds, to: nil)), screen = bar.screen ?? targetScreen
        let size = ScreenSpot.fit(panelSize, in: largestSize(on: screen)), top = min(icon.minY, screen.visibleFrame.maxY) - 6
        let frame = ScreenSpot.clamp(NSRect(x: icon.midX - size.width / 2, y: top - size.height, width: size.width, height: size.height),
                                     to: screen.visibleFrame.insetBy(dx: 8, dy: 0))
        hungAt = frame.origin
        panel.setFrame(frame, display: true)
        hungAt = panel.frame.origin // macOS rounds it
    }

    /// Continues the drag that pulled the popover off, now with the window, until the button is released.
    func pullOffAndDrag() {
        let start = NSEvent.mouseLocation
        guard let panel = pullOff(at: start) else { return }
        let origin = panel.frame.origin
        while NSEvent.pressedMouseButtons & 1 != 0 {
            // Looks again now and then, in case the release went to another window.
            guard let event = NSApp.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: Date(timeIntervalSinceNow: 0.1),
                                              inMode: .eventTracking, dequeue: true) else { continue }
            if event.type == .leftMouseUp { break }
            let pointer = NSEvent.mouseLocation
            panel.setFrameOrigin(NSPoint(x: origin.x + pointer.x - start.x, y: origin.y + pointer.y - start.y))
        }
    }

    /// Turns the popover into the floating window, held at the same spot. The camera keeps running.
    @discardableResult
    func pullOff(at pointer: NSPoint) -> NSPanel? {
        guard home == .popover, !isClosing, let popover, let old = window?.frame, old.width > 0, old.height > 0 else { return nil }
        let size = ScreenSpot.fit(panelSize, in: largestSize(on: window?.screen ?? targetScreen))
        let grip = CGPoint(x: min(max((pointer.x - old.minX) / old.width, 0.1), 0.9), y: min(max((pointer.y - old.minY) / old.height, 0.1), 0.9))
        popover.delegate = nil
        popover.animates = false
        isPulledOff = true
        self.popover = nil
        openPanel(at: NSRect(x: pointer.x - size.width * grip.x, y: pointer.y - size.height * grip.y, width: size.width, height: size.height))
        popover.close()
        return panel
    }

    private func placementFrame() -> NSRect {
        var origin: CGPoint?
        if let x = preferences.lastOriginX, let y = preferences.lastOriginY { origin = CGPoint(x: x, y: y) }
        var screen = targetScreen
        if preferences.placement == .manual, let origin {
            // Go back to the display it was left on, if that is still connected.
            let center = CGPoint(x: origin.x + panelSize.width / 2, y: origin.y + panelSize.height / 2)
            screen = NSScreen.screens.first { $0.frame.contains(center) } ?? screen
        }
        return preferences.placement.frame(for: panelSize, in: screen.visibleFrame,
                                           cameraX: screen.frame.midX, lastOrigin: origin)
    }

    private func style(_ panel: MirrorPanel) {
        let isOnTop = preferences.alwaysOnTop || isHanging
        panel.level = isHanging ? .statusBar : isOnTop ? .floating : .normal
        panel.collectionBehavior = isOnTop
            ? [.canJoinAllSpaces, .fullScreenAuxiliary] : [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.hasShadow = preferences.windowShadow
        panel.minSize = NSSize(width: preferences.shape.minimumSide, height: preferences.shape.minimumSide)
        if preferences.fixedRatio != nil {
            panel.contentAspectRatio = panelSize
        } else {
            panel.contentResizeIncrements = NSSize(width: 1, height: 1) // clears a previous fixed ratio
        }
        panel.invalidateShadow()
    }

    /// Resizes from the grip, keeping the top-left corner still, or the top middle while it hangs under the icon.
    func resizePanel(from start: NSRect, by delta: NSSize) {
        guard let panel, home == .window else { return }
        isResizing = true
        let bounds = largestSize(on: panel.screen ?? targetScreen)
        let delta = isHanging ? NSSize(width: delta.width * 2, height: delta.height) : delta
        var frame = WindowAspect.resize(start, by: delta, ratio: preferences.fixedRatio.map { CGFloat($0) }, minimumSide: preferences.shape.minimumSide, in: bounds)
        if isHanging { frame.origin.x = start.midX - frame.width / 2 }
        panel.setFrame(frame, display: true)
        hungAt = panel.frame.origin
    }

    func finishResizing() {
        isResizing = false
        guard let panel, home == .window else { return }
        preferences.resized(to: panel.frame.size)
        if isHanging, let anchor = defaultAnchor() { hang(panel, from: anchor) }
    }

    /// The same limit that applies when the window opens.
    private func largestSize(on screen: NSScreen) -> CGSize {
        screen.visibleFrame.insetBy(dx: ScreenSpot.margin, dy: ScreenSpot.margin).size
    }

    /// Always kept, so "Where I leave it" is right even if it is chosen afterwards.
    private func rememberOrigin() {
        guard let panel, home == .window, !isHanging, !isPulledOff else { return }
        guard preferences.lastOriginX != panel.frame.minX || preferences.lastOriginY != panel.frame.minY else { return }
        preferences.lastOriginX = panel.frame.minX
        preferences.lastOriginY = panel.frame.minY
    }

    // MARK: Settings changes, applied while the mirror is open

    func applyPreferences() {
        guard isOpen, !isClosing else { return }
        moveIfNeeded()
        if home == .popover, let popover {
            let size = popoverSize(on: window?.screen)
            if popover.contentSize != size { popover.contentSize = size }
            if popover.hasFullSizeContent != preferences.popoverFillsArrow { popover.hasFullSizeContent = preferences.popoverFillsArrow }
        }
        if home == .window, let panel, !panel.inLiveResize {
            style(panel)
            let screen = panel.screen ?? targetScreen
            let size = ScreenSpot.fit(panelSize, in: largestSize(on: screen)), current = panel.frame
            if isHanging {
                if abs(size.width - current.width) > 2 || abs(size.height - current.height) > 2 {
                    if let anchor = defaultAnchor() { hang(panel, from: anchor) }
                }
            } else if preferences.presentation == .window, let placed, placed != (preferences.placement, preferences.display), preferences.placement != .manual {
                panel.setFrame(placementFrame(), display: true, animate: true)
            } else if abs(size.width - current.width) > 2 || abs(size.height - current.height) > 2 {
                let resized = NSRect(x: current.midX - size.width / 2, y: current.maxY - size.height, width: size.width, height: size.height)
                panel.setFrame(ScreenSpot.clamp(resized, to: screen.visibleFrame), display: true)
            }
            placed = (preferences.placement, preferences.display)
        }
        camera.applyCenterStage()
        updateMic()
        if !preferences.reactionsEnabled { showsReactions = false }
        if !preferences.snapsEnabled { cancelCountdown() }
    }

    /// Moves the open mirror to where the settings now want it: in the popover, hanging under the icon or floating. The camera keeps running.
    private func moveIfNeeded() {
        if preferences.presentation == .window { isPulledOff = false }
        let anchor = defaultAnchor(), isPlain = preferences.shape == .rectangle
        if preferences.presentation == .popover, !isPulledOff {
            guard let anchor else { return } // nothing to hang from: it stays where it is
            guard isPlain ? home != .popover : !isHanging else { return }
            leave()
            isPlain ? openPopover(from: anchor) : openPanel(hangingFrom: anchor)
        } else if home == .popover || isHanging {
            leave()
            openPanel()
        }
    }

    private func leave() {
        thaw()
        rememberOrigin()
        panel?.orderOut(nil)
        isHanging = false
        isWaitingForPopover = false
        guard let old = popover else { return }
        popover = nil
        old.delegate = nil
        old.animates = false
        old.close()
    }

    private func updateMic() {
        isOpen && preferences.micCheck ? mic.start() : mic.stop()
    }

    // MARK: Clicks elsewhere, and keys

    private func startMonitors() {
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: clicks, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.clickedElsewhere() }
        }) { monitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handleKey(event) ?? false } ? nil : event
        }) { monitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyUp, handler: { [weak self] event in
            MainActor.assumeIsolated { if event.keyCode == self?.freezingKey { self?.thaw() } }
            return event
        }) { monitors.append(monitor) }
    }

    private func clickedElsewhere() {
        // A permission prompt belongs to macOS, so answering it looks like a click elsewhere.
        guard camera.state != .askingPermission, mic.state != .askingPermission,
              !isOwnControl(NSEvent.mouseLocation), !SystemControls.contains(NSEvent.mouseLocation) else { return }
        switch home {
        case .popover where preferences.popoverClosing == .clickAway: close()
        case .window where closesPanelOnClickAway: close()
        default: break
        }
    }

    /// Without a menu bar icon or notch to hang from, the popover opens as a window but keeps its own setting.
    /// One that was pulled off was put somewhere on purpose, so it stays.
    var closesPanelOnClickAway: Bool {
        !isPulledOff && (preferences.presentation == .popover ? preferences.popoverClosing == .clickAway : preferences.closeOnClickAway)
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        guard let window, event.window === window,
              event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return false }
        switch event.keyCode {
        case 53: // Escape: cancel the countdown first, then close
            if countdown != nil { cancelCountdown() } else { close() }
            return true
        case 49 where preferences.snapsEnabled && camera.state == .running && !hasFocusedControl: // Space
            if !event.isARepeat { pressShutter() }
            return true
        default: break
        }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "h":
            if !event.isARepeat, countdown == nil {
                freezingKey = event.keyCode
                camera.freeze()
            }
        case "f": preferences.geometry = preferences.geometry.flipped
        case "+", "=": setZoom(preferences.zoom + 0.25)
        case "-": setZoom(preferences.zoom - 0.25)
        case "0": preferences.geometry = FeedGeometry(mirrored: preferences.mirrored)
        default: return false
        }
        return true
    }

    private func thaw() {
        freezingKey = nil
        camera.thaw()
    }

    func setZoom(_ zoom: Double) {
        let now = preferences.geometry
        preferences.geometry = FeedGeometry(mirrored: now.mirrored, zoom: zoom, pan: now.pan)
    }

    func react(with reaction: AVCaptureReactionType) {
        camera.react(with: reaction)
        didUse(.reacted)
    }

    // MARK: Snaps

    /// Takes a Snap, or stops the countdown if one is running.
    func pressShutter() {
        countdown == nil ? takeSnap() : cancelCountdown()
    }

    func takeSnap() {
        guard camera.state == .running, countdown == nil else { return }
        // A frozen picture is what the person wants, so there is nothing to count down to.
        guard preferences.snapCountdown, camera.still == nil else { return capture() }
        countdown = 3 // at once, so a second press in the same moment can't start another
        countdownTask = Task { [weak self] in
            for second in [3, 2, 1] {
                self?.countdown = second
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            self?.countdown = nil
            self?.capture()
        }
    }

    func cancelCountdown() {
        countdownTask?.cancel()
        countdown = nil
    }

    private func capture() {
        guard let size = window?.contentView?.bounds.size, size.height > 0 else { return }
        var geometry = preferences.geometry
        if preferences.snapReadable, geometry.mirrored { geometry = geometry.flipped }
        camera.nextFrame { [weak self] frame in
            guard let self else { return }
            guard let frame, let photo = geometry.render(frame, aspectRatio: size.width / size.height) else {
                return self.show(toast: "That Snap didn't work. Try again.")
            }
            self.didUse(.snapped)
            self.flash = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { self.flash = false }
            guard self.preferences.snapAutoSave else { return self.showSnap(photo, nil) }
            let caption = self.preferences.snapDate ? SnapStore.dateCaption() : ""
            do {
                guard let picture = SnapRenderer.render(photo: photo, frame: self.preferences.snapFrame, caption: caption) else { throw CocoaError(.fileWriteUnknown) }
                let folder = self.preferences.snapFolderURL
                try SnapStore.save(picture, to: folder)
                self.show(toast: "Saved to \(folder.lastPathComponent)")
            } catch {
                self.showSnap(photo, error.localizedDescription) // so the photo isn't lost
            }
        }
    }

    func show(toast text: String) {
        toast = text
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            if !Task.isCancelled { self?.toast = nil }
        }
    }
}

extension MirrorCoordinator: NSPopoverDelegate, NSWindowDelegate {
    func popoverDidClose(_ notification: Notification) {
        if notification.object as? NSPopover === popover { didClose() }
    }

    func windowDidEndLiveResize(_: Notification) { finishResizing() }

    /// Dragging a hanging mirror away is the same as pulling the popover off: it stays there until it is closed.
    func windowDidMove(_: Notification) {
        guard isHanging, !isResizing, let panel, !panel.inLiveResize,
              hypot(panel.frame.minX - hungAt.x, panel.frame.minY - hungAt.y) > 4 else { return }
        isHanging = false
        isPulledOff = true
        style(panel)
    }
}

/// Parts of macOS that people use together with the mirror, such as the Video menu and permission questions.
/// Clicking them isn't clicking away.
@MainActor
enum SystemControls {
    private static let owners: Set = ["com.apple.controlcenter", "com.apple.UserNotificationCenter"]

    static func contains(_ point: NSPoint) -> Bool {
        guard let top = NSScreen.screens.first?.frame.maxY,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] else { return false }
        let point = CGPoint(x: point.x, y: top - point.y)
        for window in windows { // front to back
            guard let bounds = window[kCGWindowBounds] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds), frame.contains(point),
                  (window[kCGWindowAlpha] as? Double ?? 1) > 0, let pid = window[kCGWindowOwnerPID] as? pid_t else { continue }
            return owners.contains(NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "")
        }
        return false
    }
}

/// The floating window: no title bar, cut to any shape, movable by its picture.
final class MirrorPanel: NSPanel {
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 384, height: 216),
                   styleMask: [.borderless, .resizable, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        animationBehavior = .utilityWindow
        title = "Glancer"
    }

    override var canBecomeKey: Bool { true }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    /// Stays the same across restarts and reconnections, unlike the display ID.
    var uuid: String {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() else { return "\(displayID)" }
        return CFUUIDCreateString(nil, uuid) as String
    }
}
