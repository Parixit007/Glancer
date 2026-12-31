import AVFoundation
import GlancerCore
import SwiftUI

/// The mirror itself: the camera picture plus the controls that appear on hover.
struct MirrorView: View {
    @ObservedObject var coordinator: MirrorCoordinator
    /// Where this view lives. The floating window's view survives while the popover is in use.
    let home: Presentation
    @ObservedObject private var camera: CameraController
    @ObservedObject private var preferences: Preferences
    @ViewState private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @FocusState private var hasFocusedControl: Bool

    /// VoiceOver and the Tab key can't hover, so they always get the controls.
    private var showsControls: Bool { hovering || voiceOver || NSApp.isFullKeyboardAccessEnabled || DeveloperOptions.pinsControls }

    init(coordinator: MirrorCoordinator, home: Presentation) {
        self.coordinator = coordinator
        self.home = home
        camera = coordinator.camera
        preferences = coordinator.preferences
    }

    private var shape: MirrorShape? { home == .window ? preferences.shape : nil }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let compact = hasProblem || size.width < (hasStraightSides ? 236 : 290)
            let grip = outline.shape.handle(in: CGRect(origin: .zero, size: size), cornerRadius: outline.cornerRadius, inset: 14)
            ZStack {
                FeedView(pictureLayer: camera.pictureLayer, filteredLayer: camera.filteredLayer, showsFiltered: camera.showsFiltered, still: camera.still, isShowing: camera.state == .running && coordinator.home == home,
                         sourceSize: camera.sourceSize, geometry: preferences.geometry,
                         shape: shape, cornerRadius: preferences.cornerRadius,
                         onChange: { preferences.geometry = $0 }, onPull: { coordinator.pullOffAndDrag() })
                    .ignoresSafeArea()
                    .accessibilityElement()
                    .accessibilityLabel("Camera picture")

                if coordinator.flash { outline.fill(.white).ignoresSafeArea().allowsHitTesting(false) }

                if camera.state == .starting { ProgressView().controlSize(.small).environment(\.colorScheme, .dark) }

                VStack(spacing: 6) {
                    let isCounting = coordinator.countdown != nil
                    let showsEffects = coordinator.showsEffects && !compact && !hasProblem && !isCounting
                    // On top, where there is room, so that the two rows don't cover the face together.
                    if hasRoomOnTop, !isCounting {
                        messages(size)
                        if showsEffects { reactions(size) }
                    }
                    Spacer(minLength: 0)
                    if let count = coordinator.countdown {
                        Text("\(count)")
                            .font(.system(size: min(size.width, size.height) * 0.4, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .shadow(radius: 8)
                            .contentTransition(.numericText(countsDown: true))
                            .allowsHitTesting(false)
                        Spacer(minLength: 0)
                    }
                    // In the same stack as the controls, so they can't cover its button.
                    if hasProblem {
                        StatusMessage(coordinator: coordinator, state: camera.state, compact: size.width < 230 || size.height < 190 || shape == .star)
                            .frame(maxWidth: size.width * 0.76)
                        Spacer(minLength: 0)
                    }
                    if !hasRoomOnTop, !isCounting, !showsEffects { messages(size) }
                    if showsEffects {
                        if !hasRoomOnTop { reactions(size) }
                        FilterStrip(preferences: preferences, showsNames: hasRoomOnTop).frame(maxWidth: effectsWidth(size))
                    }
                    if showsControls { controls(compact: compact, size: size, grip: grip).focused($hasFocusedControl) }
                }
                .padding(.top, topInset(size))
                .padding(.bottom, bottomInset(size))
                .padding(.horizontal, 8)

                if shape != nil, preferences.borderWidth > 0 {
                    outline.stroke(Color(cgColor: preferences.borderColor.cgColor), lineWidth: preferences.borderWidth * 2)
                        .clipShape(outline).allowsHitTesting(false)
                }

                if shape != nil, showsControls {
                    ResizeGrip(coordinator: coordinator).frame(width: 26, height: 26)
                        .position(grip)
                        .help("Drag to resize")
                }
            }
            .frame(width: size.width, height: size.height)
        }
        .onHover { hovering = $0 }
        .onChange(of: hasFocusedControl) { coordinator.hasFocusedControl = $1 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: showsControls)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: coordinator.showsEffects)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: coordinator.toast)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: coordinator.countdown)
    }

    private var outline: MirrorOutline { MirrorOutline(shape: shape ?? .rectangle, cornerRadius: shape == nil ? 0 : preferences.cornerRadius) }

    private var hasProblem: Bool {
        switch camera.state {
        case .off, .starting, .running: false
        default: true
        }
    }

    private var hasStraightSides: Bool {
        switch shape {
        case nil, .rectangle, .arch, .capsule: true
        default: false
        }
    }

    /// Hearts and stars have nothing at the top middle to write on.
    private var hasRoomOnTop: Bool { shape != .heart && shape != .star }

    private func topInset(_ size: CGSize) -> CGFloat {
        switch shape {
        case nil, .rectangle: 10
        case .hexagon: size.height * 0.16
        case .star where hasProblem: size.height * 0.3
        case .heart where hasProblem: size.height * 0.2
        default: size.height * 0.09
        }
    }

    /// Keeps the controls inside shapes that narrow towards the bottom.
    private func bottomInset(_ size: CGSize) -> CGFloat {
        switch shape {
        case nil, .rectangle, .arch: 12
        case .capsule: size.height > size.width ? size.width * 0.18 : 12
        case .circle, .flower: size.height * 0.11
        case .hexagon: size.height * 0.2
        case .heart: size.height * 0.24
        case .star: size.height * 0.3
        }
    }

    private func effectsWidth(_ size: CGSize) -> CGFloat { size.width * (shape == .capsule ? 0.84 : hasStraightSides ? 0.94 : hasRoomOnTop ? 0.8 : 0.62) }

    @ViewBuilder private func reactions(_ size: CGSize) -> some View {
        if preferences.reactionsEnabled { ReactionTray(coordinator: coordinator, camera: camera).frame(maxWidth: effectsWidth(size) * (hasStraightSides ? 1 : 0.85)) }
    }

    @ViewBuilder private func messages(_ size: CGSize) -> some View {
        if camera.still != nil {
            // Instead of the mic meter: this is a moment for looking closely.
            Label("Frozen", systemImage: "pause.fill").font(.caption.weight(.medium))
                .padding(.horizontal, 10).padding(.vertical, 5).floatingSurface()
        } else if preferences.micCheck, !hasProblem, showsControls || !preferences.micOnHoverOnly {
            MicMeter(mic: coordinator.mic, compact: size.width < (hasStraightSides ? 200 : 250))
        }
        if let toast = coordinator.toast {
            Text(toast).font(.callout.weight(.medium)).lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.center)
                .padding(.horizontal, 12).padding(.vertical, 6).floatingSurface()
        }
    }

    /// The shutter in the middle, like a camera's, with the smaller buttons on either side.
    private func controls(compact: Bool, size: CGSize, grip: CGPoint) -> some View {
        // In a small window the resize handle may need the close button's place. "Close Mirror" is also in the menu.
        let close = CGPoint(x: size.width / 2 + (compact ? 46 : 85), y: size.height - bottomInset(size) - 22)
        let hasRoomToClose = hasProblem || shape == nil || hypot(close.x - grip.x, close.y - grip.y) > 34
        return HStack(spacing: 9) {
            if compact {
                moreButton
            } else {
                RoundButton(preferences.reactionsEnabled ? "Filters and reactions" : "Filters", symbol: "camera.filters", isOn: coordinator.showsEffects) {
                    coordinator.showsEffects.toggle()
                }
                RoundButton(preferences.micCheck ? "Turn off the microphone check" : "Check the microphone",
                            symbol: "mic.fill", isOn: preferences.micCheck) { preferences.micCheck.toggle() }
            }
            if preferences.snapsEnabled, !hasProblem {
                ShutterButton(isCounting: coordinator.countdown != nil) { coordinator.pressShutter() }
                    .disabled(camera.state != .running)
            }
            if !compact { moreButton }
            RoundButton("Close (Esc)", symbol: "xmark") { coordinator.close() }
                .opacity(hasRoomToClose ? 1 : 0).disabled(!hasRoomToClose).accessibilityHidden(!hasRoomToClose)
        }
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }

    private var moreButton: some View {
        RoundButton("More", symbol: "ellipsis") { coordinator.showMenu() }
    }
}

struct MirrorOutline: Shape {
    var shape: MirrorShape
    var cornerRadius: CGFloat = 0
    func path(in rect: CGRect) -> Path { Path(shape.path(in: rect, cornerRadius: cornerRadius)) }
}

private struct ShutterButton: View {
    let isCounting: Bool
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().strokeBorder(.white, lineWidth: 3)
                RoundedRectangle(cornerRadius: isCounting ? 4 : 17).fill(isCounting ? .red : .white)
                    .padding(isCounting ? 14 : 5.5)
            }
            .frame(width: 44, height: 44)
            .shadow(color: .black.opacity(0.35), radius: 3)
            .contentShape(Circle())
            .opacity(isEnabled ? 1 : 0.4)
        }
        .buttonStyle(PressedButtonStyle())
        .help(isCounting ? "Stop the countdown (Esc)" : "Take a Snap (Space)")
        .accessibilityLabel(isCounting ? "Stop the countdown" : "Take a Snap")
    }
}

private struct PressedButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.9 : 1).animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

private struct RoundButton: View {
    let label: String
    let symbol: String
    var isOn = false
    let action: () -> Void
    @ViewState private var hovering = false

    init(_ label: String, symbol: String, isOn: Bool = false, action: @escaping () -> Void) {
        self.label = label
        self.symbol = symbol
        self.isOn = isOn
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(isOn ? .white : .primary)
                .frame(width: 30, height: 30)
                .background(Circle().fill(isOn ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary.opacity(hovering ? 0.14 : 0))))
                .floatingSurface(in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(PressedButtonStyle())
        .onHover { hovering = $0 }
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

extension View {
    func floatingSurface() -> some View { floatingSurface(in: Capsule()) }

    /// Liquid Glass where macOS has it, the older frosted material elsewhere.
    @ViewBuilder
    func floatingSurface(in shape: some InsettableShape) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            glassEffect(.regular, in: shape)
        } else {
            frosted(in: shape)
        }
        #else
        frosted(in: shape)
        #endif
    }

    private func frosted(in shape: some InsettableShape) -> some View {
        background(.regularMaterial, in: shape)
            .overlay(shape.strokeBorder(.white.opacity(0.15)))
            .environment(\.colorScheme, .dark)
    }
}

/// What to say when there is no picture, and how to fix it.
private struct StatusMessage: View {
    let coordinator: MirrorCoordinator
    let state: CameraController.State
    let compact: Bool

    var body: some View {
        switch state {
        case .off, .running, .starting: EmptyView()
        case .askingPermission: message("Allow the camera", "macOS is asking whether Glancer can use it.")
        case .denied:
            message("Camera access is off", "Turn on Glancer in Privacy & Security, then reopen it.", action: "Open Settings") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!)
            }
        case .noCamera: message("No camera found", "Connect one and it will appear here.")
        case let .failed(reason): message("The camera didn't start", reason, action: "Try again") { coordinator.camera.start() }
        }
    }

    private func message(_ title: String, _ detail: String, action: String? = nil, perform: @escaping () -> Void = {}) -> some View {
        VStack(spacing: 5) {
            Text(title).font(.headline).lineLimit(2).minimumScaleFactor(0.7)
            if !compact { Text(detail).font(.callout).foregroundStyle(.secondary) }
            if let action { Button(action, action: perform).controlSize(.small).padding(.top, 4) }
        }
        .multilineTextAlignment(.center)
        .environment(\.colorScheme, .dark)
    }
}

private struct MicMeter: View {
    @ObservedObject var mic: MicMonitor
    let compact: Bool

    private var words: String {
        switch mic.state {
        case .off: "Mic check is off"
        case .askingPermission: "Allow the microphone"
        case .denied: "Microphone access is off"
        case .noMicrophone: "No microphone found"
        case let .failed(reason): reason
        case .running:
            switch mic.reading.verdict {
            case .listening: "Say something"
            case .hearing: "Your mic is working"
            case .silent: "Not hearing you"
            case .tooLoud: "Too loud"
            }
        }
    }

    private var tint: Color {
        switch mic.reading.verdict {
        case .hearing: .green
        case .tooLoud: .orange
        default: .primary.opacity(0.7)
        }
    }

    var body: some View {
        HStack(spacing: 7) {
            HStack(spacing: 2) {
                ForEach(0..<7, id: \.self) { bar in
                    // The middle bar moves first and most, and the others follow outwards.
                    let distance = abs(bar - 3), weight = [1, 0.9, 0.76, 0.62][distance]
                    Capsule().fill(tint)
                        .frame(width: 3, height: 3 + 17 * (mic.state == .running ? mic.reading.bars[distance] * weight : 0))
                }
            }
            .frame(height: 20)
            .animation(.linear(duration: 0.04), value: mic.reading.bars)
            if !compact || mic.state != .running {
                Text(words).font(.caption.weight(.medium)).lineLimit(1)
            }
            if mic.state == .denied {
                Button("Open Settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
                }.controlSize(.mini)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 4)
        .floatingSurface()
        .help(words)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(words)
    }
}

private struct ReactionTray: View {
    let coordinator: MirrorCoordinator
    @ObservedObject var camera: CameraController

    var body: some View {
        if camera.canReact, !camera.reactions.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(camera.reactions, id: \.self) { reaction in
                        Button { coordinator.react(with: reaction) } label: {
                            Image(systemName: reaction.systemImageName).font(.system(size: 13, weight: .semibold))
                                .frame(width: 28, height: 26).contentShape(Rectangle())
                        }
                        .buttonStyle(PressedButtonStyle())
                        .help(reaction.spokenName).accessibilityLabel(reaction.spokenName)
                    }
                }.padding(3)
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .frame(maxWidth: CGFloat(camera.reactions.count) * 30 + 6)
            .fixedSize(horizontal: false, vertical: true)
            .floatingSurface()
        } else {
            HStack(spacing: 8) {
                Text("Reactions are off in macOS").font(.caption.weight(.medium)).lineLimit(1)
                Button("Turn on…") { camera.showSystemVideoEffects() }.controlSize(.mini)
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .floatingSurface()
            .help("Reactions need a camera macOS supports, and to be switched on in the Video menu.")
        }
    }
}

extension AVCaptureReactionType {
    var spokenName: String {
        switch self {
        case .thumbsUp: "Thumbs up"
        case .thumbsDown: "Thumbs down"
        case .balloons: "Balloons"
        case .heart: "Heart"
        case .fireworks: "Fireworks"
        case .rain: "Rain"
        case .confetti: "Confetti"
        case .lasers: "Lasers"
        default: "Reaction"
        }
    }
}

/// An AppKit view, because a SwiftUI drag here would also move the window.
private struct ResizeGrip: NSViewRepresentable {
    let coordinator: MirrorCoordinator
    func makeNSView(context _: Context) -> GripView { GripView(coordinator: coordinator) }
    func updateNSView(_: GripView, context _: Context) {}

    final class GripView: NSView {
        private let coordinator: MirrorCoordinator
        private var start: (mouse: CGPoint, frame: NSRect)?

        /// Screen position from the event, y-down. The window moves under the pointer, so window positions won't do.
        private func position(of event: NSEvent) -> CGPoint {
            event.cgEvent?.location ?? CGPoint(x: NSEvent.mouseLocation.x, y: -NSEvent.mouseLocation.y)
        }

        init(coordinator: MirrorCoordinator) {
            self.coordinator = coordinator
            super.init(frame: .zero)
            setAccessibilityLabel("Resize")
        }

        @available(*, unavailable) required init?(coder _: NSCoder) { fatalError() }

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

        /// A corner bracket, like the one on iPad windows.
        override func draw(_: NSRect) {
            let corner = NSBezierPath()
            corner.appendArc(withCenter: NSPoint(x: 5, y: bounds.maxY - 5), radius: 15, startAngle: -78, endAngle: -12)
            corner.lineWidth = 4
            corner.lineCapStyle = .round
            let shadow = NSShadow()
            shadow.shadowColor = .black.withAlphaComponent(0.45)
            shadow.shadowBlurRadius = 3
            shadow.set()
            NSColor.white.setStroke()
            corner.stroke()
        }

        override func mouseDown(with event: NSEvent) {
            if let window { start = (position(of: event), window.frame) }
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start else { return }
            let now = position(of: event)
            coordinator.resizePanel(from: start.frame, by: NSSize(width: now.x - start.mouse.x, height: now.y - start.mouse.y))
        }

        override func mouseUp(with _: NSEvent) {
            if start != nil { coordinator.finishResizing() }
            start = nil
        }
    }
}
