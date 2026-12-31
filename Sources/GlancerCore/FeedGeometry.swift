import CoreGraphics
import Foundation

/// How the camera picture is flipped and cropped before it is shown.
///
/// The live preview and Snaps both go through this type, so a Snap always
/// matches what was on screen.
public struct FeedGeometry: Equatable, Sendable {
    public static let zoomRange: ClosedRange<CGFloat> = 1...4

    public var mirrored: Bool
    /// 1 fills the window exactly; larger values crop in.
    public var zoom: CGFloat
    /// Where the crop sits, -1...1 on each axis. (0, 0) is centered; +x is right and +y is down, on screen.
    public var pan: CGPoint

    public init(mirrored: Bool = true, zoom: CGFloat = 1, pan: CGPoint = .zero) {
        self.mirrored = mirrored
        self.zoom = min(max(zoom, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
        self.pan = CGPoint(x: min(max(pan.x, -1), 1), y: min(max(pan.y, -1), 1))
    }

    /// The other way round, still showing the same part of the room.
    public var flipped: FeedGeometry {
        FeedGeometry(mirrored: !mirrored, zoom: zoom, pan: CGPoint(x: -pan.x, y: pan.y))
    }

    /// Size and center of the picture so that it fills `container` (y-down).
    public func layout(source: CGSize, in container: CGSize) -> (size: CGSize, center: CGPoint) {
        guard source.width > 0, source.height > 0 else {
            return (container, CGPoint(x: container.width / 2, y: container.height / 2))
        }
        let scale = max(container.width / source.width, container.height / source.height) * zoom
        let shown = CGSize(width: source.width * scale, height: source.height * scale)
        let slack = slack(source: source, in: container)
        return (shown, CGPoint(x: container.width / 2 - pan.x * slack.width,
                               y: container.height / 2 - pan.y * slack.height))
    }

    /// How far the picture can move each way before its edge shows. Not only when zoomed:
    /// a round window also cuts off the sides of a wide picture.
    public func slack(source: CGSize, in container: CGSize) -> CGSize {
        guard source.width > 0, source.height > 0 else { return .zero }
        let scale = max(container.width / source.width, container.height / source.height) * zoom
        return CGSize(width: max(0, source.width * scale - container.width) / 2,
                      height: max(0, source.height * scale - container.height) / 2)
    }

    /// The same picture, larger or smaller. All the way out it is in the middle again.
    public func zoomed(to zoom: CGFloat) -> FeedGeometry {
        FeedGeometry(mirrored: mirrored, zoom: zoom, pan: zoom > Self.zoomRange.lowerBound ? pan : .zero)
    }

    /// The same picture, moved by a scroll of `delta` points. Nil if there is nowhere to move it.
    public func scrolled(by delta: CGSize, source: CGSize, in container: CGSize) -> FeedGeometry? {
        let slack = slack(source: source, in: container)
        guard slack.width > 0.5 || slack.height > 0.5 else { return nil }
        return FeedGeometry(mirrored: mirrored, zoom: zoom, pan: CGPoint(
            x: slack.width > 0.5 ? pan.x - delta.width / slack.width : pan.x,
            y: slack.height > 0.5 ? pan.y - delta.height / slack.height : pan.y))
    }

    /// The same picture, but exactly in the middle if it is less than `reach` points away from it.
    public func snappedToCenter(within reach: CGFloat, source: CGSize, in container: CGSize) -> FeedGeometry {
        let slack = slack(source: source, in: container)
        return FeedGeometry(mirrored: mirrored, zoom: zoom, pan: CGPoint(x: abs(pan.x * slack.width) < reach ? 0 : pan.x,
                                                                        y: abs(pan.y * slack.height) < reach ? 0 : pan.y))
    }

    /// The horizontal flip, for a layer or context centered on the picture.
    public var flip: CGAffineTransform { CGAffineTransform(scaleX: mirrored ? -1 : 1, y: 1) }

    /// Renders `image` exactly as the preview would show it in a window of the given proportions.
    public func render(_ image: CGImage, aspectRatio: CGFloat) -> CGImage? {
        let source = CGSize(width: image.width, height: image.height)
        guard aspectRatio > 0, source.width > 0, source.height > 0 else { return nil }

        // Largest crop with the window's proportions that fits the picture at this zoom.
        var crop = CGSize(width: source.width, height: source.width / aspectRatio)
        if crop.height > source.height {
            crop = CGSize(width: source.height * aspectRatio, height: source.height)
        }
        let output = CGSize(width: max(1, (crop.width / zoom).rounded()),
                            height: max(1, (crop.height / zoom).rounded()))

        guard let context = CGContext.canvas(size: output) else { return nil }
        context.interpolationQuality = .high
        let placed = layout(source: source, in: output)
        context.translateBy(x: placed.center.x, y: placed.center.y)
        context.concatenate(flip)
        context.drawUpright(image, in: CGRect(x: -placed.size.width / 2, y: -placed.size.height / 2,
                                              width: placed.size.width, height: placed.size.height))
        return context.makeImage()
    }
}

public extension CGContext {
    /// A bitmap context whose origin is the top-left corner, matching SwiftUI and flipped views.
    static func canvas(size: CGSize) -> CGContext? {
        guard let context = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height),
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.translateBy(x: 0, y: CGFloat(Int(size.height)))
        context.scaleBy(x: 1, y: -1)
        return context
    }

    /// Draws an image the right way up in a y-down context.
    func drawUpright(_ image: CGImage, in rect: CGRect) {
        saveGState()
        translateBy(x: rect.minX, y: rect.maxY)
        scaleBy(x: 1, y: -1)
        draw(image, in: CGRect(origin: .zero, size: rect.size))
        restoreGState()
    }
}
