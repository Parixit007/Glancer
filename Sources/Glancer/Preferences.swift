import Combine
import Foundation
import GlancerCore

/// Where settings live. `GLANCER_DEFAULTS=<name>` keeps development and tests away from the real ones.
enum SettingsStore {
    nonisolated(unsafe) static var defaults: UserDefaults = ProcessInfo.processInfo.environment["GLANCER_DEFAULTS"]
        .flatMap(UserDefaults.init(suiteName:)) ?? .standard
}

/// A setting that saves itself. Declared on `Preferences` with its default value.
@propertyWrapper
struct Stored<Value: Codable> {
    private let key: String
    private var value: Value

    init(wrappedValue: Value, _ key: String) {
        self.key = key
        if let data = SettingsStore.defaults.string(forKey: key)?.data(using: .utf8),
           let saved = try? JSONDecoder().decode(Value.self, from: data) {
            value = saved
        } else {
            value = wrappedValue
        }
    }

    @available(*, unavailable, message: "Only usable inside Preferences")
    var wrappedValue: Value { get { fatalError() } set { fatalError() } }

    static subscript(
        _enclosingInstance owner: Preferences,
        wrapped _: ReferenceWritableKeyPath<Preferences, Value>,
        storage storage: ReferenceWritableKeyPath<Preferences, Stored<Value>>
    ) -> Value {
        get { owner[keyPath: storage].value }
        set {
            owner.objectWillChange.send()
            owner[keyPath: storage].value = newValue
            if let data = try? JSONEncoder().encode(newValue) {
                SettingsStore.defaults.set(String(decoding: data, as: UTF8.self), forKey: owner[keyPath: storage].key)
            }
            owner.didChange.send()
        }
    }
}

enum Presentation: String, CaseIterable, Codable, Identifiable {
    case popover, window
    var id: String { rawValue }
    var title: String { self == .popover ? "Under the menu bar icon" : "Floating window" }
}

enum PopoverSize: String, CaseIterable, Codable, Identifiable {
    case small, medium, large, custom
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    /// nil for a width that the person chose.
    var width: Double? {
        switch self {
        case .small: 360
        case .medium: 520
        case .large: 720
        case .custom: nil
        }
    }

    static let customWidths = 240.0...1200
}

enum PopoverClosing: String, CaseIterable, Codable, Identifiable {
    case clickAway, onlyByHand
    var id: String { rawValue }
    var title: String { self == .clickAway ? "I click somewhere else" : "I close it myself" }
}

/// Which display the floating window opens on.
enum DisplayChoice: Codable, Hashable {
    case withPointer, withMenuBar
    case display(uuid: String)
}

final class Preferences: ObservableObject {
    static let shared = Preferences()

    /// Fires after a value has changed. (`objectWillChange` fires before.)
    let didChange = PassthroughSubject<Void, Never>()

    // General
    @Stored("welcomed") var welcomed = false
    @Stored("presentation") var presentation = Presentation.popover
    @Stored("shortcut") var shortcut: Shortcut? = nil
    @Stored("notchTrigger") var notchTrigger = true
    @Stored("hideMenuBarIcon") var hideMenuBarIcon = false
    @Stored("showInDock") var showInDock = false

    // Camera
    @Stored("cameraID") var cameraID: String? = nil
    @Stored("mirrored") var mirrored = true
    @Stored("zoom") var zoom = 1.0
    @Stored("panX") var panX = 0.0
    @Stored("panY") var panY = 0.0
    @Stored("wasCentered") var wasCentered = false
    @Stored("centerStage") var centerStage = false

    // Filter
    @Stored("filter") var filter = PictureFilter.none

    // Popover
    @Stored("popoverSize") var popoverSize = PopoverSize.medium
    @Stored("popoverCustomWidth") var popoverCustomWidth: Double? = nil
    @Stored("popoverClosing") var popoverClosing = PopoverClosing.clickAway
    @Stored("popoverFillsArrow") var popoverFillsArrow = true

    // Floating window
    @Stored("shape") var shape = MirrorShape.rectangle
    @Stored("cornerRadius") var cornerRadius = 0.2
    @Stored("aspect") var aspect = WindowAspect.wide
    @Stored("windowArea") var windowArea = 152_100.0 // 520 × 292, like the medium popover
    @Stored("freeRatio") var freeRatio = 16.0 / 9
    @Stored("borderWidth") var borderWidth = 0.0
    @Stored("borderColor") var borderColor = RGBA(hex: 0xFFFFFF)
    @Stored("windowShadow") var windowShadow = true
    @Stored("placement") var placement = ScreenSpot.topCenter
    @Stored("lastOriginX") var lastOriginX: Double? = nil
    @Stored("lastOriginY") var lastOriginY: Double? = nil
    @Stored("display") var display = DisplayChoice.withPointer
    @Stored("alwaysOnTop") var alwaysOnTop = true
    @Stored("closeOnClickAway") var closeOnClickAway = false

    // Microphone
    @Stored("micCheck") var micCheck = false
    @Stored("micOnHoverOnly") var micOnHoverOnly = false
    @Stored("microphoneID") var microphoneID: String? = nil

    // Snaps
    @Stored("snapsEnabled") var snapsEnabled = true
    @Stored("snapCountdown") var snapCountdown = false
    @Stored("snapAutoSave") var snapAutoSave = false
    @Stored("snapFrame") var snapFrame = SnapFrame.instant
    @Stored("snapDate") var snapDate = true
    @Stored("snapReadable") var snapReadable = false
    @Stored("snapFolder") var snapFolder: String? = nil

    // Reactions
    @Stored("reactionsEnabled") var reactionsEnabled = true

    // Analytics. nil means the question hasn't been answered, which counts as no.
    @Stored("shareUsage") var shareUsage: Bool? = nil
    @Stored("countedFirstUse") var countedFirstUse = false
    @Stored("usage") var usage: Usage? = nil

    // Updates
    @Stored("looksForUpdates") var looksForUpdates = true
    @Stored("lastUpdateCheck") var lastUpdateCheck: Date? = nil
    @Stored("dismissedUpdate") var dismissedUpdate: String? = nil

    // Icons
    @Stored("appIcon") var appIcon = AppIcon.standard
    @Stored("menuBarIcon") var menuBarIcon = MenuBarIcon.frame

    var geometry: FeedGeometry {
        get { FeedGeometry(mirrored: mirrored, zoom: zoom, pan: CGPoint(x: panX, y: panY)) }
        set {
            mirrored = newValue.mirrored
            zoom = newValue.zoom
            panX = newValue.pan.x
            panY = newValue.pan.y
        }
    }

    /// Up to version 1.2, a swipe always ended at the edge of a round mirror. Brings the picture back, once.
    func centerOnce() {
        guard !wasCentered else { return }
        wasCentered = true
        geometry = geometry.zoomed(to: zoom)
    }

    var popoverWidth: Double {
        let range = PopoverSize.customWidths
        return (popoverSize.width ?? min(max(popoverCustomWidth ?? 620, range.lowerBound), range.upperBound)).rounded()
    }

    /// The first time someone chooses a custom size, it starts from the size they had.
    func choose(_ size: PopoverSize) {
        if size == .custom, popoverCustomWidth == nil { popoverCustomWidth = popoverWidth }
        popoverSize = size
    }

    /// The width-to-height ratio that resizing keeps, or nil if any will do.
    var fixedRatio: Double? {
        shape.isSquare ? 1 : (presentation == .popover ? .wide : aspect).ratio.map { Double($0) }
    }

    /// The size someone gave the mirror by pulling its corner.
    func resized(to size: CGSize) {
        let area = size.width * size.height
        if presentation == .popover {
            popoverCustomWidth = (area * 16 / 9).squareRoot().rounded()
            popoverSize = .custom
        } else {
            windowArea = area
            if !shape.isSquare, aspect == .free { freeRatio = size.width / size.height }
        }
    }

    /// The mirror's size, in whichever home it opens.
    var mirrorSize: CGSize { size(in: presentation) }

    func size(in home: Presentation) -> CGSize {
        switch home {
        // Every shape covers as much of the screen as the plain popover does.
        case .popover: WindowAspect.wide.size(area: popoverWidth * popoverWidth * 9 / 16, shape: shape, freeRatio: 16 / 9)
        case .window: aspect.size(area: windowArea, shape: shape, freeRatio: freeRatio)
        }
    }

    var snapFolderURL: URL {
        if let snapFolder { return URL(fileURLWithPath: snapFolder, isDirectory: true) }
        return FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Glancer Snaps", isDirectory: true)
    }
}
