import GlancerCore
import SwiftUI

/// Draw on a Snap, then save, copy or share it.
@MainActor
final class SnapModel: ObservableObject {
    static let inks: [(name: String, color: RGBA)] = [
        ("Black", RGBA(hex: 0x1B1C22)), ("White", RGBA(hex: 0xFFFFFF)), ("Red", RGBA(hex: 0xE5383B)),
        ("Yellow", RGBA(hex: 0xFFC93C)), ("Green", RGBA(hex: 0x2FA66A)), ("Blue", RGBA(hex: 0x2F6FE0)), ("Pink", RGBA(hex: 0xF277A5)),
    ]

    /// Shared with the caption field, so ⌘Z undoes typing and drawing in the order they happened.
    let undoManager = UndoManager()
    @Published var frame: SnapFrame { didSet { if frame != oldValue { redraw() } } }
    @Published var caption: String { didSet { if caption != oldValue { redraw() } } }
    @Published private(set) var strokes: [Stroke] = []
    @Published var ink = SnapModel.inks[0].color
    @Published var thickness = 0.012
    /// The picture without the drawing, which the editor draws on top.
    @Published private(set) var base: CGImage
    @Published var message: String?
    @Published private(set) var hasChanges = false

    private let photo: CGImage
    private let preferences: Preferences

    init(photo: CGImage, preferences: Preferences, message: String? = nil) {
        self.photo = photo
        self.preferences = preferences
        self.message = message
        frame = preferences.snapFrame
        caption = preferences.snapDate ? SnapStore.dateCaption() : ""
        base = photo
        redraw()
        hasChanges = message != nil // it was meant to be saved already, so ask before dropping it
    }

    private func redraw() {
        base = SnapRenderer.render(photo: photo, frame: frame, caption: caption) ?? photo
        hasChanges = true
    }

    /// The whole picture, and where the photo sits in it, in pixels.
    var layout: (canvas: CGSize, photo: CGRect) {
        SnapRenderer.layout(photo: CGSize(width: photo.width, height: photo.height), frame: frame)
    }

    var picture: CGImage { SnapRenderer.render(photo: photo, frame: frame, caption: caption, strokes: strokes) ?? base }

    func draw(_ stroke: Stroke) {
        strokes.append(stroke)
        hasChanges = true
        undoManager.registerUndo(withTarget: self) { model in MainActor.assumeIsolated { model.eraseLast() } }
    }

    private func eraseLast() {
        guard let last = strokes.popLast() else { return }
        hasChanges = true
        undoManager.registerUndo(withTarget: self) { model in MainActor.assumeIsolated { model.draw(last) } }
    }

    /// Saves to the Snaps folder. Returns false, and says why, if that didn't work.
    func save() -> Bool {
        do {
            try SnapStore.save(picture, to: preferences.snapFolderURL)
            hasChanges = false
            return true
        } catch {
            message = error.localizedDescription
            return false
        }
    }

    func copy() {
        let image = picture
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))])
        message = "Copied"
    }

    /// Opens macOS's share menu, which also has Photos in it.
    func share(from view: NSView) {
        do {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Glancer-\(UUID().uuidString)", isDirectory: true)
            let file = try SnapStore.save(picture, to: folder)
            NSSharingServicePicker(items: [file]).show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
        } catch {
            message = error.localizedDescription
        }
    }
}

struct SnapEditorView: View {
    @ObservedObject var model: SnapModel
    let close: () -> Void
    @ViewState private var current: Stroke?
    @ViewState private var shareAnchor = NSView()

    var body: some View {
        VStack(spacing: 0) {
            canvas.padding(28)
            Divider()
            toolbar.padding(14)
        }
        .frame(minWidth: 620, minHeight: 480)
        .background(.background.secondary)
    }

    private var canvas: some View {
        GeometryReader { proxy in
            let layout = model.layout
            let size = ScreenSpot.fit(CGSize(width: layout.canvas.width * 10, height: layout.canvas.height * 10), in: proxy.size)
            let scale = size.width / layout.canvas.width
            let photo = layout.photo.applying(CGAffineTransform(scaleX: scale, y: scale))
            ZStack {
                Image(decorative: model.base, scale: 1).resizable().interpolation(.high)
                Canvas { context, _ in
                    for stroke in model.strokes + (current.map { [$0] } ?? []) {
                        context.stroke(Path(stroke.path(in: photo)), with: .color(Color(cgColor: stroke.color.cgColor)),
                                       style: StrokeStyle(lineWidth: stroke.width * photo.width, lineCap: .round, lineJoin: .round))
                    }
                }
            }
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: 3))
            .shadow(color: .black.opacity(0.28), radius: 14, y: 6)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    let point = CGPoint(x: (drag.location.x - photo.minX) / photo.width, y: (drag.location.y - photo.minY) / photo.height)
                    if current == nil { current = Stroke(points: [], color: model.ink, width: model.thickness) }
                    current?.points.append(point)
                }
                .onEnded { _ in
                    if let current { model.draw(current) }
                    current = nil
                })
            .accessibilityLabel("Your Snap. Drag to draw on it.")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var toolbar: some View {
        VStack(spacing: 12) {
            HStack(spacing: 14) {
                HStack(spacing: 7) {
                    ForEach(SnapModel.inks, id: \.name) { ink in
                        Button { model.ink = ink.color } label: {
                            Circle().fill(Color(cgColor: ink.color.cgColor))
                                .overlay(Circle().strokeBorder(.primary.opacity(0.2)))
                                .frame(width: 20, height: 20)
                                .padding(3)
                                .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: model.ink == ink.color ? 2 : 0))
                        }
                        .buttonStyle(.plain).help(ink.name).accessibilityLabel("\(ink.name) ink")
                        .accessibilityAddTraits(model.ink == ink.color ? .isSelected : [])
                    }
                }
                Slider(value: $model.thickness, in: 0.004...0.04) { Text("Marker size") }.labelsHidden().frame(width: 90).help("Marker size")
                Button { model.undoManager.undo() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                    .help("Undo (⌘Z)").disabled(model.strokes.isEmpty)
                Spacer(minLength: 0)
                Picker("Frame", selection: $model.frame) { ForEach(SnapFrame.allCases) { Text($0.title).tag($0) } }
                    .labelsHidden().fixedSize()
            }
            HStack(spacing: 10) {
                TextField("Caption", text: $model.caption, prompt: Text("Write a caption")).frame(maxWidth: 220)
                if let message = model.message { Text(message).font(.callout).foregroundStyle(.secondary).lineLimit(2) }
                Spacer(minLength: 0)
                Button { model.share(from: shareAnchor) } label: { Image(systemName: "square.and.arrow.up") }
                    .background(Anchor(view: shareAnchor)).help("Share, or add to Photos").accessibilityLabel("Share")
                Button("Copy") { model.copy() }.keyboardShortcut("c", modifiers: [.command, .shift])
                Button("Save") { if model.save() { close() } }.keyboardShortcut("s").buttonStyle(.borderedProminent)
            }
        }
    }
}

/// Puts an AppKit view behind a button, for menus that need one to point at.
private struct Anchor: NSViewRepresentable {
    let view: NSView
    func makeNSView(context _: Context) -> NSView { view }
    func updateNSView(_: NSView, context _: Context) {}
}

/// Opens one editor window per Snap.
@MainActor
final class SnapEditorWindows: NSObject, NSWindowDelegate {
    private(set) var models: [NSWindow: SnapModel] = [:]

    @discardableResult
    func open(_ photo: CGImage, preferences: Preferences, avoiding mirror: NSWindow?, message: String? = nil) -> SnapModel {
        let model = SnapModel(photo: photo, preferences: preferences, message: message)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 640),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Snap"
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SnapEditorView(model: model) { [weak window] in window?.close() })
        window.delegate = self
        window.center()
        // The mirror may float above everything, so don't open underneath it.
        if let mirror, let area = (mirror.screen ?? NSScreen.main)?.visibleFrame {
            window.setFrame(ScreenSpot.frame(for: window.frame.size, avoiding: mirror.frame, in: area), display: false)
        }
        if let origin = models.keys.map(\.frame.origin).min(by: { $0.y < $1.y }), let area = window.screen?.visibleFrame {
            let next = NSRect(origin: NSPoint(x: origin.x + 24, y: origin.y - 24), size: window.frame.size)
            window.setFrame(ScreenSpot.clamp(next, to: area), display: false)
        }
        models[window] = model
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        return model
    }

    /// Asks about every Snap that would be lost. Returns false if the person changed their mind about quitting.
    func canQuit() -> Bool {
        models.keys.filter { models[$0]?.hasChanges == true }.allSatisfy { window in
            window.makeKeyAndOrderFront(nil)
            return windowShouldClose(window)
        }
    }

    func windowShouldClose(_ window: NSWindow) -> Bool {
        guard let model = models[window], model.hasChanges else { return true }
        let alert = NSAlert()
        alert.messageText = "Keep this Snap?"
        alert.informativeText = "Your changes haven't been saved."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Discard").hasDestructiveAction = true
        alert.window.level = .modalPanel // above a mirror that floats
        switch alert.runModal() {
        case .alertFirstButtonReturn: return model.save()
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }

    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? { models[window]?.undoManager }

    func windowWillClose(_ notification: Notification) {
        if let window = notification.object as? NSWindow { models[window] = nil }
    }
}
