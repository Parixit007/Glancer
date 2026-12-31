import AppKit
import GlancerCore
import SwiftUI

/// Shows the camera layer, flipped, zoomed and cut to shape.
struct FeedView: NSViewRepresentable {
    let pictureLayer: CALayer
    /// Covers the live picture while a filter is on.
    let filteredLayer: CALayer
    let showsFiltered: Bool
    /// A frame to show instead of the live picture.
    let still: CGImage?
    let isShowing: Bool
    let sourceSize: CGSize
    let geometry: FeedGeometry
    /// nil fills the whole view.
    let shape: MirrorShape?
    let cornerRadius: CGFloat
    let onChange: (FeedGeometry) -> Void
    /// Called when someone drags a picture that can't move its window: the popover's.
    let onPull: () -> Void

    func makeNSView(context _: Context) -> FeedNSView { FeedNSView() }

    func updateNSView(_ view: FeedNSView, context _: Context) {
        view.sourceSize = sourceSize
        view.geometry = geometry
        view.shape = shape
        view.cornerRadius = cornerRadius
        view.onChange = onChange
        view.onPull = onPull
        view.show(pictureLayer, filtered: filteredLayer, showsFiltered: showsFiltered, still: still, visible: isShowing)
        view.needsLayout = true
    }
}

final class FeedNSView: NSView {
    var sourceSize = CGSize(width: 16, height: 9)
    var geometry = FeedGeometry()
    var shape: MirrorShape?
    var cornerRadius: CGFloat = 0
    var onChange: (FeedGeometry) -> Void = { _ in }
    var onPull: () -> Void = {}
    private var pullStart: NSPoint?

    private weak var picture: CALayer?
    private weak var filtered: CALayer?
    private let stillPicture = CALayer()
    private let outline = CAShapeLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = RGBA(hex: 0x17181C).cgColor
        layer?.masksToBounds = true
        stillPicture.contentsGravity = .resize
        stillPicture.zPosition = 1 // above the live picture, which keeps running underneath
        stillPicture.isHidden = true
        layer?.addSublayer(stillPicture)
    }

    @available(*, unavailable) required init?(coder _: NSCoder) { fatalError() }

    // Dragging anywhere on the picture moves the window...
    override var mouseDownCanMoveWindow: Bool { shape != nil }
    override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }

    // ...or pulls the popover off the menu bar.
    override func mouseDown(with event: NSEvent) {
        pullStart = shape == nil ? event.locationInWindow : nil
        if shape != nil { super.mouseDown(with: event) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = pullStart else { return super.mouseDragged(with: event) }
        guard hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) > 6 else { return }
        pullStart = nil
        onPull()
    }

    func show(_ layer: CALayer, filtered: CALayer, showsFiltered: Bool, still: CGImage?, visible: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // The one camera layer moves between the popover and the floating window.
        for (layer, isWanted) in [(layer, visible), (filtered, visible && showsFiltered)] {
            if isWanted, layer.superlayer !== self.layer { self.layer?.addSublayer(layer) }
            if isWanted || layer.superlayer === self.layer { layer.isHidden = !isWanted }
        }
        picture = layer
        self.filtered = filtered
        stillPicture.contents = visible ? still : nil
        stillPicture.isHidden = !visible || still == nil
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let picture, picture.superlayer === layer {
            // FeedGeometry works y-down; this view's layer is y-up.
            let placed = geometry.layout(source: sourceSize, in: bounds.size)
            for picture in [picture, filtered, stillPicture].compactMap({ $0 }) where picture.superlayer === layer {
                picture.setAffineTransform(.identity)
                picture.bounds = CGRect(origin: .zero, size: placed.size)
                picture.position = CGPoint(x: placed.center.x, y: bounds.height - placed.center.y)
                picture.setAffineTransform(geometry.flip)
            }
        }
        if let shape {
            var toLayer = CGAffineTransform(translationX: 0, y: bounds.height).scaledBy(x: 1, y: -1)
            outline.frame = bounds
            outline.path = shape.path(in: bounds, cornerRadius: cornerRadius).copy(using: &toLayer)
            layer?.mask = outline
        } else {
            layer?.mask = nil
        }
        CATransaction.commit()
        if shape != nil { DispatchQueue.main.async { [weak self] in self?.window?.invalidateShadow() } }
    }

    // MARK: Pinch to zoom, scroll to move the crop

    override func magnify(with event: NSEvent) {
        change(to: FeedGeometry(mirrored: geometry.mirrored, zoom: geometry.zoom * (1 + event.magnification), pan: geometry.pan))
    }

    override func scrollWheel(with event: NSEvent) {
        let delta = CGSize(width: event.scrollingDeltaX, height: event.scrollingDeltaY)
        guard let next = geometry.scrolled(by: delta, source: sourceSize, in: bounds.size) else { return super.scrollWheel(with: event) }
        change(to: next)
    }

    private func change(to next: FeedGeometry) {
        guard next != geometry else { return }
        geometry = next
        needsLayout = true
        onChange(next)
    }
}
