import AppKit
import Carbon.HIToolbox
@testable import Glancer
import GlancerCore
import Testing

/// Settings only for tests. Always the same name, because macOS keeps an empty file for every name ever used.
@MainActor
func useEmptySettings() {
    SettingsStore.defaults = UserDefaults(suiteName: "glancer.tests")!
    SettingsStore.defaults.removePersistentDomain(forName: "glancer.tests")
}

/// These tests open real windows, with a drawing instead of the camera and settings of their own.
@MainActor
final class TestApp {
    let preferences: Preferences
    let delegate: AppDelegate
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("GlancerTests-\(UUID().uuidString)")
    var coordinator: MirrorCoordinator { delegate.coordinator }

    init(_ change: (Preferences) -> Void = { _ in }) async {
        setenv("GLANCER_DEMO", "1", 1)
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        useEmptySettings()
        preferences = Preferences()
        preferences.welcomed = true
        preferences.snapFolder = folder.path
        change(preferences)
        delegate = AppDelegate(preferences: preferences)
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        precondition(coordinator.camera.isDemo, "Tests must never use the camera")
        await iconSettles()
        await settle()
    }

    /// A new menu bar icon moves around, partly off screen, before macOS gives it its place. Nobody can click it before that.
    private func iconSettles() async {
        var last = NSRect.zero, calm = 0
        _ = await until {
            guard let window = delegate.statusItem.button?.window, window.isVisible, let screen = window.screen,
                  abs(window.frame.maxY - screen.frame.maxY) < 12, window.frame == last else {
                last = delegate.statusItem.button?.window?.frame ?? .zero
                calm = 0
                return false
            }
            calm += 1
            return calm >= 5
        }
    }

    /// Lets the app react to what just happened.
    func settle(_ seconds: Double = 0.08) async { try? await Task.sleep(for: .seconds(seconds)) }

    func until(_ limit: Double = 3, _ condition: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(limit)
        while !condition() {
            if Date() > end { return false }
            await settle(0.02)
        }
        return true
    }

    /// Everything that must be off whenever no mirror is on screen.
    var isFullyOff: Bool {
        !coordinator.isOpen && coordinator.camera.state == .off && coordinator.mic.state == .off
            && coordinator.countdown == nil && !coordinator.showsEffects && coordinator.window == nil
    }

    var savedFiles: [URL] { (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] }

    func finish() async {
        coordinator.close()
        _ = await until { self.isFullyOff }
        delegate.snapEditors.models.keys.forEach { $0.close() }
        delegate.notch.update(enabled: false)
        NSStatusBar.system.removeStatusItem(delegate.statusItem)
        _ = HotKey.shared.register(nil)
        useEmptySettings()
        try? FileManager.default.removeItem(at: folder)
    }
}

@MainActor
private func size(of file: URL) -> CGSize? {
    guard let image = NSBitmapImageRep(data: (try? Data(contentsOf: file)) ?? Data()) else { return nil }
    return CGSize(width: image.pixelsWide, height: image.pixelsHigh)
}

@Suite(.serialized) @MainActor
struct AppTests {
    // MARK: Each feature alone

    @Test func opensAndClosesBothWays() async {
        for home in Presentation.allCases {
            let app = await TestApp { $0.presentation = home }
            #expect(app.isFullyOff)
            app.coordinator.toggle()
            _ = await app.until { app.coordinator.window?.isVisible == true }
            let icon = app.delegate.statusItem.button?.window
            #expect(app.coordinator.home == home, "icon: visible \(icon?.isVisible as Any), frame \(icon?.frame as Any), screen \(icon?.screen?.frame as Any)")
            #expect(app.coordinator.window?.isVisible == true)
            #expect(app.coordinator.camera.state == .running)
            app.coordinator.toggle()
            #expect(await app.until { app.isFullyOff })
            await app.finish()
        }
    }

    @Test func everyPopoverSizeShowsAndCustomStartsFromTheLastOne() async {
        let app = await TestApp { $0.presentation = .popover }
        app.coordinator.open()
        func width() -> CGFloat { app.coordinator.window?.contentView?.bounds.width ?? 0 }
        let limit = (app.coordinator.window?.screen ?? NSScreen.main!).visibleFrame.width - 32
        for (size, expected) in [(PopoverSize.small, 360.0), (.medium, 520), (.large, 720), (.custom, 720)] {
            app.preferences.choose(size)
            #expect(await app.until { abs(width() - min(expected, limit)) < 2 }, "\(size): \(width())")
        }
        app.preferences.popoverCustomWidth = 433
        #expect(await app.until { abs(width() - 433) < 2 }, "\(width())")
        app.preferences.choose(.small)
        app.preferences.choose(.custom)
        #expect(app.preferences.popoverWidth == 433, "a custom size is remembered")
        app.preferences.popoverCustomWidth = 99_999
        #expect(await app.until { app.preferences.popoverWidth == 1200 && abs(width() - min(1200, limit)) < 2 }, "\(width())")
        await app.finish()
    }

    @Test func everyShapeAndProportionFitsItsWindow() async {
        let app = await TestApp { $0.presentation = .window }
        app.coordinator.open()
        for shape in MirrorShape.allCases {
            for aspect in shape.isSquare ? [WindowAspect.wide] : WindowAspect.allCases {
                app.preferences.shape = shape
                app.preferences.aspect = aspect
                await app.settle(0.04)
                let ratio = shape.isSquare ? 1 : aspect.ratio ?? app.preferences.freeRatio, window = app.coordinator.window!
                #expect(await app.until { abs(window.frame.width / window.frame.height - ratio) < 0.02 }, "\(shape) \(aspect): \(window.frame.size)")
            }
        }
        await app.finish()
    }

    @Test func everyPlacementStaysOnScreen() async {
        let app = await TestApp { $0.presentation = .window }
        for spot in ScreenSpot.allCases {
            app.preferences.placement = spot
            app.coordinator.open()
            let window = app.coordinator.window!
            #expect(window.screen?.visibleFrame.insetBy(dx: -1, dy: -1).contains(window.frame) == true, "\(spot)")
            app.coordinator.close()
        }
        await app.finish()
    }

    @Test func opensWhereItWasLeftEvenIfThatIsChosenAfterwards() async {
        let app = await TestApp { $0.presentation = .window }
        app.coordinator.open()
        let left = NSPoint(x: app.coordinator.window!.frame.minX - 170, y: app.coordinator.window!.frame.minY - 210)
        app.coordinator.window!.setFrameOrigin(left)
        app.preferences.placement = .manual
        await app.settle()
        #expect(app.coordinator.window!.frame.origin == left)
        app.coordinator.close()
        app.coordinator.open()
        #expect(app.coordinator.window!.frame.origin == left)
        await app.finish()
    }

    @Test func snapSavesWithTheWindowsProportions() async throws {
        let app = await TestApp { $0.presentation = .window; $0.shape = .heart; $0.snapAutoSave = true; $0.snapFrame = .plain }
        app.coordinator.open()
        app.coordinator.takeSnap()
        #expect(await app.until { app.savedFiles.count == 1 })
        let picture = try #require(size(of: app.savedFiles[0]))
        #expect(abs(picture.width / picture.height - 1) < 0.01)
        #expect(app.coordinator.toast?.hasPrefix("Saved to") == true)
        await app.finish()
    }

    @Test func snapOpensTheEditorOtherwise() async {
        let app = await TestApp()
        app.coordinator.open()
        app.coordinator.takeSnap()
        #expect(await app.until { app.delegate.snapEditors.models.count == 1 })
        #expect(app.savedFiles.isEmpty)
        #expect(app.delegate.snapEditors.models.values.first?.hasChanges == false)
        await app.finish()
    }

    @Test func countdownCanBeStopped() async {
        let app = await TestApp { $0.presentation = .window; $0.snapCountdown = true; $0.snapAutoSave = true }
        app.coordinator.open()
        app.coordinator.pressShutter()
        #expect(await app.until { app.coordinator.countdown == 3 })
        app.coordinator.pressShutter()
        #expect(app.coordinator.countdown == nil)
        await app.settle(3.3)
        #expect(app.savedFiles.isEmpty)
        await app.finish()
    }

    @Test func micCheckFollowsItsSwitchAndTheMirror() async {
        let app = await TestApp { $0.presentation = .window }
        app.preferences.micCheck = true
        await app.settle()
        #expect(app.coordinator.mic.state == .off) // nothing listens while the mirror is closed
        app.coordinator.open()
        #expect(app.coordinator.mic.state == .running)
        app.preferences.micCheck = false
        #expect(await app.until { app.coordinator.mic.state == .off })
        #expect(app.coordinator.isOpen)
        await app.finish()
    }

    /// Sends a key to the mirror, the way macOS does.
    private func key(_ letter: String, code: UInt16, _ type: NSEvent.EventType, to app: TestApp, repeats: Bool = false) {
        guard let window = app.coordinator.window, let event = NSEvent.keyEvent(
            with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: letter, charactersIgnoringModifiers: letter, isARepeat: repeats, keyCode: code) else { return }
        NSApp.sendEvent(event)
    }

    @Test(arguments: Presentation.allCases) func holdingHFreezesThePicture(home: Presentation) async throws {
        let app = await TestApp { $0.presentation = home; $0.micCheck = true }
        app.coordinator.open()
        #expect(await app.until { app.coordinator.camera.state == .running && app.coordinator.window?.isVisible == true })
        let camera = app.coordinator.camera
        #expect(camera.still == nil)
        key("h", code: 4, .keyDown, to: app)
        let still = try #require(camera.still)
        for _ in 0..<3 { key("h", code: 4, .keyDown, to: app, repeats: true) }
        #expect(camera.still === still, "holding the key keeps the same picture")
        await app.settle()
        // Shown on top of the live picture, in the same place and flipped the same way.
        let live = camera.pictureLayer, shown = try #require(live.superlayer?.sublayers?.first { $0 !== live && $0.contents != nil })
        #expect(!shown.isHidden && shown.zPosition > live.zPosition && shown.frame == live.frame)
        #expect(CATransform3DEqualToTransform(shown.transform, live.transform))

        // Looking closer still works.
        key("+", code: 24, .keyDown, to: app)
        await app.settle()
        #expect(app.preferences.zoom == 1.25 && camera.still === still && shown.frame == live.frame)

        key("j", code: 38, .keyUp, to: app)
        #expect(camera.still != nil, "another key doesn't matter")
        key("h", code: 4, .keyUp, to: app)
        await app.settle()
        #expect(camera.still == nil && shown.isHidden)
        await app.finish()
    }

    @Test func aSnapOfAFrozenPictureIsTakenAtOnce() async {
        let app = await TestApp { $0.presentation = .window; $0.snapCountdown = true; $0.snapAutoSave = true }
        app.coordinator.open()
        _ = await app.until { app.coordinator.camera.state == .running }
        key("h", code: 4, .keyDown, to: app)
        app.coordinator.takeSnap()
        #expect(app.coordinator.countdown == nil && app.coordinator.camera.still != nil)
        #expect(await app.until(0.8) { app.savedFiles.count == 1 })
        key("h", code: 4, .keyUp, to: app)
        app.coordinator.takeSnap()
        #expect(app.coordinator.countdown == 3, "the countdown is back afterwards")
        key("h", code: 4, .keyDown, to: app)
        #expect(app.coordinator.camera.still == nil, "a countdown shows the live picture")
        await app.finish()
    }

    @Test func nothingStaysFrozen() async {
        let app = await TestApp { $0.presentation = .window }
        let camera = app.coordinator.camera
        app.coordinator.open()
        _ = await app.until { camera.state == .running }
        key("h", code: 4, .keyDown, to: app)
        #expect(camera.still != nil)
        // The key is released in another window, so the mirror never hears of it.
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: app.coordinator.window)
        #expect(camera.still == nil)
        key("h", code: 4, .keyDown, to: app)
        #expect(camera.still != nil)
        app.coordinator.close()
        #expect(camera.still == nil && app.isFullyOff)
        app.coordinator.open()
        await app.settle()
        #expect(camera.still == nil)
        await app.finish()
    }

    // MARK: Filters

    @Test func filtersAreInTheMenuAndRemembered() async throws {
        let app = await TestApp { $0.presentation = .popover }
        for filter in [PictureFilter.cartoon, .blackAndWhite, .none] {
            let item = try #require(app.delegate.makeMenu().items.first { $0.title == "Filter" }?.submenu?.items.first { $0.title == filter.fullTitle })
            _ = item.target?.perform(item.action)
            #expect(app.preferences.filter == filter && Preferences().filter == filter)
        }
        SettingsStore.defaults.set("\"fromTheFuture\"", forKey: "filter")
        #expect(Preferences().filter == .none, "an unknown filter is no filter")
        await app.finish()
    }

    /// With frames that take the same way as a camera's.
    @Test(arguments: [Presentation.popover, .window]) func filtersCoverTheLivePicture(home: Presentation) async throws {
        let app = await TestApp { $0.presentation = home; $0.filter = .noir }
        let camera = app.coordinator.camera
        camera.demoMoves = true
        app.coordinator.open()
        #expect(await app.until { camera.state == .running })
        #expect(camera.showsFiltered, "the plain picture isn't shown first")
        await app.settle(0.15)
        let live = camera.pictureLayer, filtered = camera.filteredLayer
        #expect(filtered.superlayer === live.superlayer && !filtered.isHidden && filtered.zPosition > live.zPosition)
        #expect(filtered.frame == live.frame && CATransform3DEqualToTransform(filtered.transform, live.transform))

        app.preferences.filter = .none
        #expect(await app.until { !camera.showsFiltered && filtered.isHidden && !live.isHidden })
        app.preferences.filter = .cartoon
        #expect(await app.until { camera.showsFiltered && !filtered.isHidden })
        app.preferences.shape = .circle // the picture moves to another window, and so must the filtered one
        #expect(await app.until { (filtered.superlayer?.delegate as? NSView)?.window === app.coordinator.window && app.coordinator.window?.isVisible == true })
        await app.settle(0.2)
        #expect(filtered.frame == live.frame && camera.showsFiltered)

        app.coordinator.close()
        #expect(await app.until { app.isFullyOff })
        #expect(!camera.showsFiltered)
        app.preferences.filter = .none
        app.coordinator.open()
        #expect(await app.until { camera.state == .running })
        await app.settle(0.15)
        #expect(!camera.showsFiltered && !live.isHidden)
        await app.finish()
    }

    /// On a slow Mac, the first filtered frames are drawn long before the mirror gets to show them.
    @Test func aBusyMacDoesNotStallTheFilteredPicture() async {
        let app = await TestApp { $0.presentation = .window; $0.filter = .warm }
        let camera = app.coordinator.camera
        camera.demoMoves = true
        app.coordinator.open()
        Thread.sleep(forTimeInterval: 0.7) // nothing on screen can change in the meantime
        #expect(await app.until { camera.state == .running && camera.showsFiltered })
        var frames = 0
        let start = Date()
        for _ in 0..<5 {
            var arrived = false
            camera.nextFrame { if $0 != nil { arrived = true; frames += 1 } }
            _ = await app.until(2) { arrived }
        }
        #expect(frames == 5 && Date().timeIntervalSince(start) < 0.8, "\(frames) frames took \(Date().timeIntervalSince(start)) s")
        await app.finish()
    }

    /// Whether a picture has no colors in it.
    private func isGray(_ image: CGImage) -> Bool {
        let bitmap = NSBitmapImageRep(cgImage: image)
        return stride(from: 0, to: image.width, by: 97).allSatisfy { x in
            stride(from: 0, to: image.height, by: 61).allSatisfy { y in
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return true }
                return max(abs(color.redComponent - color.greenComponent), abs(color.greenComponent - color.blueComponent)) < 0.03
            }
        }
    }

    @Test(arguments: [false, true]) func snapsAndFrozenPicturesHaveTheFilter(moving: Bool) async throws {
        let app = await TestApp { $0.presentation = .window; $0.filter = .blackAndWhite; $0.snapAutoSave = true; $0.snapFrame = .plain; $0.snapDate = false }
        let camera = app.coordinator.camera
        camera.demoMoves = moving
        app.coordinator.open()
        #expect(await app.until { camera.state == .running })
        app.coordinator.takeSnap()
        #expect(await app.until { app.savedFiles.count == 1 })
        let photo = try #require(NSBitmapImageRep(data: Data(contentsOf: app.savedFiles[0]))?.cgImage)
        #expect(isGray(photo))

        camera.freeze()
        #expect(await app.until { camera.still != nil })
        #expect(isGray(try #require(camera.still)))
        app.preferences.filter = .vivid
        #expect(await app.until { camera.still == nil }, "another filter needs a new picture")
        app.coordinator.takeSnap()
        #expect(await app.until { app.savedFiles.count == 2 })
        let colorful = try app.savedFiles.compactMap { NSBitmapImageRep(data: try Data(contentsOf: $0))?.cgImage }.filter { !isGray($0) }
        #expect(colorful.count == 1)
        await app.finish()
    }

    /// A trackpad event, as macOS sends it. Phases: 1 began, 2 changed, 4 ended; `glide` for what follows after the fingers are gone.
    private func swipe(_ x: Double, _ y: Double = 0, phase: Int64 = 0, glide: Int64 = 0) throws -> NSEvent {
        let event = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(y), wheel2: Int32(x), wheel3: 0))
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: glide)
        return try #require(NSEvent(cgEvent: event))
    }

    @Test(arguments: [(Presentation.popover, MirrorShape.circle), (.window, .circle), (.popover, .heart), (.window, .star)])
    func twoFingersMoveThePictureInsideItsShape(home: Presentation, shape: MirrorShape) async throws {
        let app = await TestApp { $0.presentation = home; $0.shape = shape }
        app.coordinator.open()
        await app.settle(0.3)
        let window = try #require(app.coordinator.window), content = try #require(window.contentView)
        // The picture itself must be what lies under the pointer, or it never hears of the swipe.
        let middle = NSPoint(x: content.bounds.midX, y: content.bounds.midY)
        let picture = try #require(content.hitTest(middle) as? FeedNSView, "\(String(describing: content.hitTest(middle)))")
        let place = window.frame, live = app.coordinator.camera.pictureLayer, start = live.frame.midX
        let room = app.preferences.geometry.slack(source: app.coordinator.camera.sourceSize, in: content.bounds.size).width
        #expect(room > 60)

        picture.scrollWheel(with: try swipe(0, phase: 1))
        for _ in 0..<10 { picture.scrollWheel(with: try swipe(3, phase: 2)) }
        await app.settle()
        #expect(abs(live.frame.midX - start - 30) < 1, "it moves exactly as far as the fingers: \(live.frame.midX - start)")
        #expect(abs(app.preferences.panX + 30 / room) < 0.02 && window.frame == place, "and the window stays where it is")

        // The fingers are gone, but macOS goes on scrolling.
        picture.scrollWheel(with: try swipe(0, phase: 4))
        for step in 0..<40 { picture.scrollWheel(with: try swipe(30, glide: step == 0 ? 1 : 2)) }
        await app.settle()
        #expect(abs(live.frame.midX - start - 30) < 1, "the glide doesn't throw it to the edge")

        // Slowly back: it stops exactly in the middle, and slowly on: it leaves the middle again.
        picture.scrollWheel(with: try swipe(0, phase: 1))
        for _ in 0..<26 { picture.scrollWheel(with: try swipe(-1, phase: 2)) }
        #expect(picture.geometry.pan == .zero)
        for _ in 0..<20 { picture.scrollWheel(with: try swipe(-1, phase: 2)) }
        #expect(abs(picture.geometry.pan.x - 16 / room) < 0.02)
        await app.settle()

        // It is still there the next time.
        let kept = app.preferences.panX
        app.coordinator.close()
        _ = await app.until { app.isFullyOff }
        app.coordinator.open()
        await app.settle(0.2)
        #expect(app.preferences.panX == kept)
        await app.finish()
    }

    @Test func tappingTwiceWithTwoFingersBringsItBack() async throws {
        let app = await TestApp { $0.presentation = .popover; $0.shape = .circle }
        app.coordinator.open()
        await app.settle(0.3)
        let content = try #require(app.coordinator.window?.contentView)
        let picture = try #require(content.hitTest(NSPoint(x: content.bounds.midX, y: content.bounds.midY)) as? FeedNSView)
        picture.scrollWheel(with: try swipe(80, phase: 1))
        #expect(picture.geometry.pan.x < 0)
        picture.smartMagnify(with: try swipe(0))
        #expect(picture.geometry == FeedGeometry())
        picture.smartMagnify(with: try swipe(0))
        #expect(picture.geometry.zoom == 2)
        await app.finish()
    }

    @Test func aPictureStuckAtTheSideIsCenteredOnce() async {
        let stuck = await TestApp { $0.shape = .circle; $0.geometry = FeedGeometry(mirrored: true, zoom: 1, pan: CGPoint(x: -1, y: 0)) }
        #expect(stuck.preferences.geometry == FeedGeometry(mirrored: true))
        stuck.preferences.panX = 0.3 // chosen in Settings, so it stays the next time
        stuck.preferences.centerOnce()
        #expect(stuck.preferences.panX == 0.3)
        await stuck.finish()

        let zoomed = await TestApp { $0.geometry = FeedGeometry(zoom: 2, pan: CGPoint(x: 0.5, y: 0.5)) }
        #expect(zoomed.preferences.panX == 0.5, "someone who zoomed in meant it")
        await zoomed.finish()
    }

    @Test func zoomingWithTheKeysAndBackCentersThePicture() async {
        let app = await TestApp { $0.presentation = .popover; $0.shape = .circle }
        app.coordinator.open()
        await app.settle(0.2)
        key("+", code: 24, .keyDown, to: app)
        app.preferences.panX = 0.8
        key("+", code: 24, .keyDown, to: app)
        #expect(app.preferences.zoom == 1.5 && app.preferences.panX == 0.8)
        key("-", code: 27, .keyDown, to: app)
        key("-", code: 27, .keyDown, to: app)
        #expect(app.preferences.geometry == FeedGeometry())
        await app.finish()
    }

    @Test func undoCoversDrawing() async {
        let app = await TestApp()
        let model = app.delegate.snapEditors.open(DemoPicture.image, preferences: app.preferences, avoiding: nil)
        model.draw(Stroke(points: [CGPoint(x: 0.2, y: 0.2)], color: RGBA(hex: 0), width: 0.02))
        await app.settle()
        #expect(model.hasChanges)
        model.undoManager.undo()
        #expect(model.strokes.isEmpty)
        model.undoManager.redo()
        #expect(model.strokes.count == 1)
        #expect(model.save())
        #expect(!model.hasChanges)
        #expect(app.savedFiles.count == 1)
        await app.finish()
    }

    @Test func damagedSettingsFallBackToDefaults() async {
        let app = await TestApp()
        for key in ["shape", "zoom", "placement", "appIcon", "shortcut"] { SettingsStore.defaults.set("{{not json", forKey: key) }
        SettingsStore.defaults.set("\"dusk\"", forKey: "appIcon") // an icon from an older version
        let read = Preferences()
        #expect(read.shape == .rectangle && read.zoom == 1 && read.placement == .topCenter && read.appIcon == .standard && read.shortcut == nil)
        await app.finish()
    }

    // MARK: Features overlapping

    @Test(arguments: [Presentation.popover, .window])
    func switchesHomesWhileOpen(from first: Presentation) async {
        let app = await TestApp { $0.presentation = first; $0.micCheck = true }
        app.coordinator.open()
        await app.settle(0.3)
        let second: Presentation = first == .popover ? .window : .popover
        app.preferences.presentation = second
        #expect(await app.until { app.coordinator.home == second && app.coordinator.window?.isVisible == true })
        #expect(app.coordinator.camera.state == .running)
        #expect(app.coordinator.mic.state == .running)
        await app.finish()
    }

    @Test func pictureFollowsTheMirrorFromWindowToPopover() async {
        let app = await TestApp { $0.presentation = .window }
        for home in [Presentation.window, .popover, .window, .popover] {
            app.preferences.presentation = home
            await app.settle()
            app.coordinator.open()
            await app.settle(0.3)
            let picture = app.coordinator.camera.pictureLayer
            for _ in 0..<4 { // each change redraws the floating window's view too, even while it is hidden
                #expect(!picture.isHidden)
                let view = picture.superlayer?.delegate as? NSView
                #expect(view?.window != nil && view?.window === app.coordinator.window, "\(home)")
                app.preferences.geometry = app.preferences.geometry.flipped
                await app.settle()
            }
            app.coordinator.close()
            #expect(await app.until { app.isFullyOff })
        }
        await app.finish()
    }

    @Test func quickClicksNeverGetStuck() async {
        let app = await TestApp { $0.presentation = .popover }
        app.coordinator.toggle()
        await app.settle(0.2)
        app.coordinator.toggle() // closing, which takes a moment
        app.coordinator.toggle() // changed my mind
        await app.settle(1.2)
        #expect(app.coordinator.isOpen && app.coordinator.window?.isVisible == true)
        app.coordinator.toggle()
        app.coordinator.toggle()
        app.coordinator.toggle()
        await app.settle(1.2)
        #expect(app.isFullyOff)
        await app.finish()
    }

    @Test func closingDuringTheCountdownTakesNoSnap() async {
        for home in Presentation.allCases {
            let app = await TestApp { $0.presentation = home; $0.snapCountdown = true; $0.snapAutoSave = true }
            app.coordinator.open()
            app.coordinator.takeSnap()
            #expect(await app.until { app.coordinator.countdown == 1 })
            app.coordinator.close()
            await app.settle(1.3)
            #expect(app.isFullyOff && app.savedFiles.isEmpty)
            await app.finish()
        }
    }

    @Test func turningSnapsOffStopsTheCountdown() async {
        let app = await TestApp { $0.presentation = .window; $0.snapCountdown = true }
        app.coordinator.open()
        app.coordinator.takeSnap()
        #expect(await app.until { app.coordinator.countdown != nil })
        app.preferences.snapsEnabled = false
        #expect(await app.until(0.5) { app.coordinator.countdown == nil }) // well before it would end by itself
        await app.finish()
    }

    @Test func changingShapeDuringTheCountdownUsesTheNewShape() async throws {
        let app = await TestApp { $0.presentation = .window; $0.snapCountdown = true; $0.snapAutoSave = true; $0.snapFrame = .plain }
        app.coordinator.open()
        app.coordinator.takeSnap()
        await app.settle(0.3)
        app.preferences.aspect = .tall
        #expect(await app.until(5) { app.savedFiles.count == 1 })
        let picture = try #require(size(of: app.savedFiles[0]))
        #expect(abs(picture.width / picture.height - 9.0 / 16) < 0.01)
        await app.finish()
    }

    @Test func aFailedAutomaticSaveKeepsThePhoto() async {
        let app = await TestApp { $0.snapAutoSave = true; $0.snapFolder = "/dev/null/nowhere" }
        app.coordinator.open()
        app.coordinator.takeSnap()
        #expect(await app.until { app.delegate.snapEditors.models.count == 1 })
        let model = app.delegate.snapEditors.models.values.first
        #expect(model?.message != nil && model?.hasChanges == true)
        await app.finish()
    }

    @Test(.enabled("needs a display with a notch") { await MainActor.run { NotchTrigger.isAvailable } })
    func turningTheNotchOffClosesThePopoverHangingFromIt() async {
        let app = await TestApp { $0.presentation = .popover }
        app.coordinator.open(from: app.delegate.notch.anchor)
        await app.settle(0.3)
        #expect(app.coordinator.window?.isVisible == true)
        app.preferences.notchTrigger = false
        #expect(await app.until { app.isFullyOff })
        await app.finish()
    }

    @Test func hidingTheAppTurnsTheCameraOff() async {
        for home in Presentation.allCases {
            let app = await TestApp { $0.presentation = home; $0.micCheck = true }
            app.coordinator.open()
            await app.settle(0.3)
            app.delegate.applicationDidHide(Notification(name: NSApplication.didHideNotification))
            #expect(await app.until { app.isFullyOff })
            await app.finish()
        }
    }

    @Test func aHugeWindowFitsAndStaysPutWhenSomethingElseChanges() async {
        for aspect in [WindowAspect.wide, .tall] {
            let app = await TestApp { $0.presentation = .window; $0.windowArea = 9_000_000; $0.aspect = aspect }
            app.coordinator.open()
            let window = app.coordinator.window!, frame = window.frame
            #expect(window.screen!.visibleFrame.contains(frame))
            app.preferences.mirrored.toggle()
            await app.settle()
            #expect(window.frame == frame)
            await app.finish()
        }
    }

    @Test func thePopoversFallbackWindowKeepsThePopoversClosing() async {
        let app = await TestApp { $0.presentation = .popover; $0.popoverClosing = .clickAway; $0.closeOnClickAway = false }
        app.coordinator.defaultAnchor = { nil }
        app.coordinator.open()
        #expect(app.coordinator.home == .window)
        #expect(app.coordinator.closesPanelOnClickAway)
        app.preferences.popoverClosing = .onlyByHand
        #expect(!app.coordinator.closesPanelOnClickAway)
        await app.finish()
    }

    @Test func pullingThePopoverOffMakesItAWindowUntilItCloses() async throws {
        let app = await TestApp { $0.presentation = .popover; $0.popoverClosing = .clickAway; $0.micCheck = true; $0.snapCountdown = true }
        app.coordinator.open()
        #expect(await app.until { app.coordinator.camera.state == .running && app.coordinator.window?.isVisible == true })
        app.coordinator.takeSnap()
        let old = try #require(app.coordinator.window)
        let pointer = NSPoint(x: old.frame.midX, y: old.frame.midY - 40)
        #expect(app.coordinator.pullOff(at: pointer) != nil)
        #expect(app.coordinator.window?.frame.insetBy(dx: 20, dy: 20).contains(pointer) == true, "it stays under the pointer")
        #expect(app.coordinator.home == .window && app.coordinator.camera.state == .running && app.coordinator.mic.state != .off)
        #expect(app.coordinator.countdown != nil, "a countdown goes on")
        #expect(app.coordinator.closesPanelOnClickAway == false)
        #expect(await app.until { !old.isVisible })
        #expect(await app.until { (app.coordinator.camera.pictureLayer.superlayer?.delegate as? NSView)?.window === app.coordinator.window })

        app.preferences.borderWidth = 4 // any other setting must not put it back
        await app.settle(0.7)
        #expect(app.coordinator.home == .window && app.coordinator.window?.isVisible == true)

        app.coordinator.close()
        #expect(await app.until { app.isFullyOff })
        app.coordinator.open()
        #expect(app.coordinator.home == .popover && !app.coordinator.isPulledOff)
        await app.finish()
    }

    // MARK: Shapes without a floating window

    /// Where the menu bar icon is, on screen.
    private func icon(of app: TestApp) -> NSRect { app.delegate.statusItem.button?.window?.frame ?? .zero }

    @Test(arguments: MirrorShape.allCases) func everyShapeOpensUnderTheIcon(shape: MirrorShape) async throws {
        let app = await TestApp { $0.presentation = .popover; $0.shape = shape; $0.popoverClosing = .clickAway }
        app.coordinator.open()
        #expect(await app.until { app.coordinator.window?.isVisible == true && app.coordinator.camera.state == .running })
        let window = try #require(app.coordinator.window), screen = try #require(window.screen), icon = icon(of: app)
        #expect(app.preferences.presentation == .popover, "a shape doesn't turn the setting to Floating Window")
        #expect(abs(window.frame.maxY - icon.minY) < 24, "right under the menu bar: \(window.frame) \(icon)")
        let isAtTheEdge = window.frame.maxX > screen.visibleFrame.maxX - 12 || window.frame.minX < screen.visibleFrame.minX + 12
        #expect(abs(window.frame.midX - icon.midX) < 3 || isAtTheEdge, "in the middle under the icon: \(window.frame) \(icon)")
        #expect(app.coordinator.isHanging == (shape != .rectangle))
        if shape != .rectangle { #expect(app.coordinator.closesPanelOnClickAway, "it closes like the popover") }
        app.coordinator.toggle()
        #expect(await app.until { app.isFullyOff })
        await app.finish()
    }

    @Test func choosingAShapeFromTheMenuKeepsThePopover() async throws {
        let app = await TestApp { $0.presentation = .popover }
        app.coordinator.open()
        #expect(await app.until { app.coordinator.window?.isVisible == true })
        for shape in [MirrorShape.circle, .heart, .rectangle, .star, .rectangle] {
            let menu = app.delegate.makeMenu(), item = try #require(menu.items.first { $0.title == "Shape" }?.submenu?.items.first { $0.title == shape.title })
            _ = item.target?.perform(item.action)
            #expect(await app.until { app.coordinator.window?.isVisible == true && app.coordinator.isHanging == (shape != .rectangle) }, "\(shape)")
            #expect(app.preferences.presentation == .popover && app.preferences.shape == shape)
            #expect(app.coordinator.camera.state == .running, "the camera doesn't restart")
            #expect(await app.until { (app.coordinator.camera.pictureLayer.superlayer?.delegate as? NSView)?.window === app.coordinator.window }, "\(shape)")
            #expect(abs((app.coordinator.window?.frame.maxY ?? 0) - icon(of: app).minY) < 24, "\(shape)")
        }
        await app.finish()
    }

    @Test func draggingAHangingMirrorAwayKeepsItOpen() async throws {
        let app = await TestApp { $0.presentation = .popover; $0.shape = .heart; $0.popoverClosing = .clickAway }
        app.coordinator.open()
        await app.settle(0.2)
        let window = try #require(app.coordinator.window), size = window.frame.size
        window.setFrameOrigin(NSPoint(x: window.frame.minX - 200, y: window.frame.minY - 150))
        await app.settle()
        #expect(app.coordinator.isPulledOff && !app.coordinator.isHanging && !app.coordinator.closesPanelOnClickAway)
        let place = window.frame.origin
        app.preferences.borderWidth = 5 // any other setting must leave it where it is
        await app.settle(0.2)
        #expect(window.frame.origin == place && window.frame.size == size)
        app.coordinator.close()
        app.coordinator.open()
        #expect(app.coordinator.isHanging, "next time it is under the icon again")
        await app.finish()
    }

    @Test func resizingAHangingMirrorKeepsItUnderTheIcon() async throws {
        let app = await TestApp { $0.presentation = .popover; $0.shape = .circle; $0.popoverSize = .small }
        app.coordinator.open()
        await app.settle(0.2)
        let window = try #require(app.coordinator.window), start = window.frame
        app.coordinator.resizePanel(from: start, by: NSSize(width: 30, height: 60))
        #expect(app.coordinator.isHanging && abs(window.frame.midX - start.midX) < 2 && window.frame.maxY == start.maxY)
        app.coordinator.finishResizing()
        await app.settle()
        #expect(app.preferences.popoverSize == .custom && window.frame.width > start.width + 40)
        #expect(app.coordinator.isHanging && abs(window.frame.width - window.frame.height) < 1)
        let size = window.frame.size
        app.coordinator.close()
        app.coordinator.open()
        await app.settle(0.2)
        #expect(abs((app.coordinator.window?.frame.width ?? 0) - size.width) < 2, "the size is remembered")
        await app.finish()
    }

    @Test func movingBetweenAllPlacesKeepsTheCameraOn() async {
        let app = await TestApp { $0.presentation = .popover }
        app.coordinator.open()
        for (presentation, shape) in [(Presentation.popover, MirrorShape.star), (.window, .star), (.popover, .rectangle), (.window, .rectangle), (.popover, .arch), (.popover, .rectangle)] {
            app.preferences.presentation = presentation
            app.preferences.shape = shape
            #expect(await app.until {
                app.coordinator.window?.isVisible == true && app.coordinator.isHanging == (presentation == .popover && shape != .rectangle)
                    && app.coordinator.home == (presentation == .popover && shape == .rectangle ? .popover : .window)
            }, "\(presentation) \(shape)")
            #expect(app.coordinator.camera.state == .running)
            await app.settle(0.15)
            #expect((app.coordinator.camera.pictureLayer.superlayer?.delegate as? NSView)?.window === app.coordinator.window, "\(presentation) \(shape)")
        }
        app.coordinator.close()
        #expect(await app.until { app.isFullyOff })
        await app.finish()
    }

    @Test func choosingAWindowWhilePulledOffKeepsIt() async {
        let app = await TestApp { $0.presentation = .popover; $0.closeOnClickAway = true }
        app.coordinator.open()
        #expect(await app.until { app.coordinator.window?.isVisible == true })
        app.coordinator.pullOff(at: NSPoint(x: 500, y: 500))
        app.preferences.presentation = .window
        await app.settle(0.7)
        #expect(app.coordinator.home == .window && !app.coordinator.isPulledOff && app.coordinator.closesPanelOnClickAway)
        app.preferences.presentation = .popover
        #expect(await app.until { app.coordinator.home == .popover })
        await app.finish()
    }

    @Test func aPopoverThatCannotBeShownOpensAsAWindow() async {
        let app = await TestApp { $0.presentation = .popover }
        let hidden = NSPanel(contentRect: NSRect(x: 100, y: 100, width: 40, height: 20), styleMask: .borderless, backing: .buffered, defer: false)
        hidden.isReleasedWhenClosed = false
        app.coordinator.open(from: hidden.contentView)
        #expect(await app.until { app.coordinator.window?.isVisible == true && app.coordinator.camera.state == .running })
        #expect(app.coordinator.home == .window)
        app.coordinator.close()
        #expect(await app.until { app.isFullyOff })
        await app.finish()
    }

    @Test func closingBeforeThePopoverAppearsTurnsEverythingOff() async {
        let app = await TestApp { $0.presentation = .popover; $0.micCheck = true }
        let hidden = NSPanel(contentRect: NSRect(x: 100, y: 100, width: 40, height: 20), styleMask: .borderless, backing: .buffered, defer: false)
        hidden.isReleasedWhenClosed = false
        app.coordinator.open(from: hidden.contentView)
        #expect(app.coordinator.isOpen)
        app.preferences.borderWidth = 2 // a changed setting must not close it while it waits
        await app.settle(0.1)
        #expect(app.coordinator.isOpen)
        app.coordinator.toggle()
        #expect(app.isFullyOff)
        await app.settle(0.8)
        #expect(app.isFullyOff, "it must not appear afterwards")
        app.coordinator.toggle()
        #expect(await app.until { app.coordinator.home == .popover && app.coordinator.window?.isVisible == true })
        await app.finish()
    }

    @Test(.enabled("needs a display with a notch") { await MainActor.run { NotchTrigger.isAvailable } })
    func hidingTheAppKeepsTheNotchWorking() async {
        let app = await TestApp()
        app.delegate.notch.update(enabled: true)
        NSApp.hide(nil)
        await app.settle(0.4)
        #expect(app.delegate.notch.anchor?.window?.isVisible == true)
        NSApp.unhideWithoutActivation()
        await app.finish()
    }

    @Test func aShortcutHeldBySomeoneElseIsRefusedUntilItIsFree() async {
        let app = await TestApp()
        let modifiers = UInt32(controlKey | optionKey | shiftKey)
        var other: EventHotKeyRef?
        RegisterEventHotKey(79, modifiers, EventHotKeyID(signature: 1, id: 9), GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &other)
        let shortcut = Shortcut(keyCode: 79 /* F18 */, modifiers: [.control, .option, .shift], characters: "")
        #expect(!HotKey.shared.register(shortcut))
        UnregisterEventHotKey(other)
        #expect(HotKey.shared.register(shortcut), "asking again works once it is free")
        await app.finish()
    }

    @Test func everySettingsPageFitsASmallScreen() async {
        let app = await TestApp()
        let analytics = Analytics(preferences: app.preferences, key: "A-EU-1234567890", send: { _ in }) // with the usage question, the taller case
        let window = SettingsWindow(coordinator: app.coordinator, status: app.delegate.status, analytics: analytics, updater: app.delegate.updater)
        for pane in SettingsPane.allCases {
            window.show(pane, avoiding: nil)
            await app.settle(0.1)
            #expect(window.frame.height > 150 && window.frame.height <= 800, "\(pane): \(window.frame.height)") // a 13-inch MacBook Air has about 800
        }
        window.close()
        await app.finish()
    }

    @Test func hidingTheIconNeedsAnotherWayIn() async {
        let app = await TestApp { $0.hideMenuBarIcon = true; $0.notchTrigger = false }
        #expect(app.delegate.statusItem.isVisible)
        app.preferences.shortcut = Shortcut(keyCode: 105, modifiers: [.control, .option, .shift, .command], characters: nil) // F13
        #expect(await app.until { !app.delegate.statusItem.isVisible })
        app.preferences.shortcut = nil
        #expect(await app.until { app.delegate.statusItem.isVisible })
        await app.finish()
    }

    /// Every pair of these settings meets at least once, opened, used and closed.
    @Test func pairsOfFeaturesWorkTogether() async throws {
        let homes = Presentation.allCases, shapes = MirrorShape.allCases, aspects = WindowAspect.allCases
        for n in 0..<32 {
            let zoom = [1.0, 2.5, 4][n % 3], mirrored = n % 2 == 0, readable = (n / 2) % 2 == 0
            let app = await TestApp {
                $0.presentation = homes[n % 4 == 3 ? 0 : 1]
                $0.shape = shapes[n % 8]
                $0.aspect = aspects[(n + n / 8) % 6]
                $0.placement = ScreenSpot.allCases[(n * 3) % 10]
                $0.geometry = FeedGeometry(mirrored: mirrored, zoom: zoom, pan: CGPoint(x: 0.6, y: -0.4))
                $0.micCheck = (n / 4) % 2 == 0
                $0.micOnHoverOnly = n % 5 == 0
                $0.alwaysOnTop = n % 3 != 0
                $0.borderWidth = Double(n % 4) * 3
                $0.snapFrame = n % 3 == 0 ? .instant : .plain
                $0.snapDate = n % 5 != 0
                $0.snapReadable = readable
                $0.snapAutoSave = true
                $0.filter = PictureFilter.allCases[(n * 5) % 12]
            }
            app.coordinator.camera.demoMoves = n % 3 == 2
            app.coordinator.open()
            app.coordinator.showsEffects = n % 2 == 1
            #expect(await app.until { app.coordinator.camera.state == .running }, "combination \(n)") // the shutter does nothing before that
            await app.settle(0.05)
            let window = try #require(app.coordinator.window)
            let content = try #require(window.contentView?.bounds.size)
            #expect(window.isVisible)
            #expect((app.coordinator.mic.state == .running) == app.preferences.micCheck)
            app.coordinator.takeSnap()
            #expect(await app.until { app.savedFiles.count == 1 }, "combination \(n)")

            // The saved photo must be exactly what the mirror showed, flipped back if asked.
            var shown = app.preferences.geometry
            if readable, mirrored { shown = shown.flipped }
            let photo = try #require(shown.render(DemoPicture.image, aspectRatio: content.width / content.height))
            let expected = SnapRenderer.layout(photo: CGSize(width: photo.width, height: photo.height), frame: app.preferences.snapFrame).canvas
            if let file = app.savedFiles.first { #expect(size(of: file) == expected, "combination \(n)") }

            app.coordinator.close()
            #expect(await app.until { app.isFullyOff }, "combination \(n)")
            await app.finish()
        }
    }
}

// Inside AppTests, so that they take turns: the settings are shared.
extension AppTests { @MainActor struct AnalyticsTests {
    private final class Outbox { var requests: [URLRequest] = [] }

    private func make(key: String = "A-EU-1234567890", day: @escaping () -> Date = Date.init) -> (Analytics, Preferences, Outbox) {
        useEmptySettings()
        let preferences = Preferences(), outbox = Outbox()
        return (Analytics(preferences: preferences, key: key, now: day) { outbox.requests.append($0) }, preferences, outbox)
    }

    private func events(_ outbox: Outbox) throws -> [[String: Any]] {
        try outbox.requests.flatMap { try #require(JSONSerialization.jsonObject(with: $0.httpBody!) as? [[String: Any]]) }
    }

    @Test func sendsNothingUntilAsked() {
        let (analytics, preferences, outbox) = make()
        analytics.started()
        analytics.count(.opened)
        #expect(outbox.requests.isEmpty && preferences.usage == nil)
        analytics.setSharing(false)
        analytics.count(.opened)
        #expect(outbox.requests.isEmpty && preferences.usage == nil)
    }

    @Test(arguments: ["", "nonsense", "A-XX-1", "A-EU-"])
    func sendsNothingWithoutAWorkingKey(key: String) {
        let (analytics, _, outbox) = make(key: key)
        #expect(!analytics.isAvailable)
        analytics.setSharing(true)
        analytics.started()
        analytics.count(.opened)
        #expect(outbox.requests.isEmpty)
    }

    @Test func countsADayAndReportsItOnTheNext() throws {
        var now = Date(timeIntervalSince1970: 1_790_000_000)
        let (analytics, preferences, outbox) = make { now }
        analytics.setSharing(true)
        analytics.setSharing(false)
        analytics.setSharing(true)
        #expect(try events(outbox).map { $0["eventName"] as? String } == ["first_use"]) // once per person, not per change of mind
        analytics.count(.opened)
        analytics.count(.opened)
        analytics.count(.snapped)
        #expect(outbox.requests.count == 1)
        now += 86_400
        analytics.count(.opened)
        let day = try #require(try events(outbox).last)
        #expect(day["eventName"] as? String == "daily_use")
        let props = try #require(day["props"] as? [String: Any])
        #expect(props["opened"] as? Int == 2 && props["snaps"] as? Int == 1 && props["reactions"] as? Int == 0)
        #expect(preferences.usage?.opened == 1)
        analytics.setSharing(false)
        #expect(preferences.usage == nil)
    }

    @Test func sendsOnlyWhatItSays() throws {
        let (analytics, _, outbox) = make()
        analytics.setSharing(true)
        analytics.started()
        #expect(outbox.requests.allSatisfy { $0.url?.absoluteString == "https://eu.aptabase.com/api/v0/events" && $0.httpMethod == "POST" })
        let known: Set = ["timestamp", "sessionId", "eventName", "systemProps", "props"]
        let system: Set = ["osName", "osVersion", "locale", "appVersion", "deviceModel", "isDebug", "sdkVersion"]
        let personal = [NSUserName(), NSFullUserName(), Host.current().localizedName ?? "?"].filter { $0.count > 2 }
        for event in try events(outbox) {
            #expect(Set(event.keys) == known)
            #expect(Set((event["systemProps"] as? [String: Any] ?? [:]).keys) == system)
        }
        for request in outbox.requests {
            let text = String(decoding: request.httpBody!, as: UTF8.self) + "\(request.allHTTPHeaderFields ?? [:])"
            #expect(personal.allSatisfy { !text.contains($0) })
        }
        #expect(analytics.example.contains("daily_use"))
    }
}}
