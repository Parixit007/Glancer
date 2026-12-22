import CoreGraphics
import Foundation

/// Where the floating window opens. Screen coordinates are AppKit's: y grows upwards.
public enum ScreenSpot: String, CaseIterable, Codable, Identifiable, Sendable {
    case topLeft, topCenter, topRight
    case middleLeft, center, middleRight
    case bottomLeft, bottomCenter, bottomRight
    /// Wherever the window was last left.
    case manual

    public var id: String { rawValue }

    /// Space kept free around the window.
    public static let margin: CGFloat = 16

    /// The nine fixed positions, in reading order.
    public static let grid: [ScreenSpot] = [
        .topLeft, .topCenter, .topRight,
        .middleLeft, .center, .middleRight,
        .bottomLeft, .bottomCenter, .bottomRight,
    ]

    public var title: String {
        switch self {
        case .topLeft: "Top left"
        case .topCenter: "Under the camera"
        case .topRight: "Top right"
        case .middleLeft: "Left"
        case .center: "Center"
        case .middleRight: "Right"
        case .bottomLeft: "Bottom left"
        case .bottomCenter: "Bottom"
        case .bottomRight: "Bottom right"
        case .manual: "Where I leave it"
        }
    }

    /// - Parameters:
    ///   - area: the screen's visible frame (without menu bar and Dock).
    ///   - cameraX: the middle of the whole display, which a Dock at the side pushes away from the middle of `area`.
    ///   - lastOrigin: used by `.manual`; ignored if it would leave the window off-screen.
    public func frame(for size: CGSize, in area: CGRect, margin: CGFloat = ScreenSpot.margin, cameraX: CGFloat? = nil, lastOrigin: CGPoint? = nil) -> CGRect {
        let size = Self.fit(size, in: area.insetBy(dx: margin, dy: margin).size)
        if self == .manual {
            if let lastOrigin { return Self.clamp(CGRect(origin: lastOrigin, size: size), to: area) }
            return ScreenSpot.topCenter.frame(for: size, in: area, margin: margin, cameraX: cameraX)
        }
        let x: CGFloat = switch self {
        case .topLeft, .middleLeft, .bottomLeft: area.minX + margin
        case .topRight, .middleRight, .bottomRight: area.maxX - margin - size.width
        case .topCenter: (cameraX ?? area.midX) - size.width / 2
        default: area.midX - size.width / 2
        }
        let y: CGFloat = switch self {
        case .topLeft, .topCenter, .topRight: area.maxY - margin - size.height
        case .bottomLeft, .bottomCenter, .bottomRight: area.minY + margin
        default: area.midY - size.height / 2
        }
        return Self.clamp(CGRect(x: x, y: y, width: size.width, height: size.height), to: area)
    }

    /// A place for `size` that doesn't cover `obstacle`: below it, beside it, or wherever it overlaps least.
    public static func frame(for size: CGSize, avoiding obstacle: CGRect, in area: CGRect, gap: CGFloat = 16) -> CGRect {
        let centered = CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height)
        var below = centered, left = centered, right = centered
        below.origin.x = obstacle.midX - size.width / 2
        below.origin.y = obstacle.minY - gap - size.height
        left.origin.x = obstacle.minX - gap - size.width
        right.origin.x = obstacle.maxX + gap
        func overlap(_ rect: CGRect) -> CGFloat {
            let shared = rect.intersection(obstacle)
            return shared.isNull ? 0 : shared.width * shared.height
        }
        // `min` keeps the first of equals, so earlier choices win when several are clear.
        return [centered, below, right, left].map { clamp($0, to: area) }.min { overlap($0) < overlap($1) }!
    }

    /// Shrinks `size`, keeping its proportions, until it fits in `bounds`.
    public static func fit(_ size: CGSize, in bounds: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else { return size }
        let scale = min(1, bounds.width / size.width, bounds.height / size.height)
        return CGSize(width: size.width * scale, height: size.height * scale)
    }

    /// Moves `rect` the shortest distance that puts it fully inside `area`.
    public static func clamp(_ rect: CGRect, to area: CGRect) -> CGRect {
        var result = rect
        result.origin.x = max(area.minX, min(rect.minX, area.maxX - rect.width))
        result.origin.y = max(area.minY, min(rect.minY, area.maxY - rect.height))
        return result
    }
}

/// Proportions for the floating window when its shape doesn't dictate them.
public enum WindowAspect: String, CaseIterable, Codable, Identifiable, Sendable {
    case wide, classic, square, portrait, tall, free

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .wide: "16:9"
        case .classic: "4:3"
        case .square: "1:1"
        case .portrait: "3:4"
        case .tall: "9:16"
        case .free: "Free"
        }
    }

    public var ratio: CGFloat? {
        switch self {
        case .wide: 16.0 / 9
        case .classic: 4.0 / 3
        case .square: 1
        case .portrait: 3.0 / 4
        case .tall: 9.0 / 16
        case .free: nil
        }
    }

    /// Window size that keeps roughly the same visual weight when the shape or proportions change.
    public func size(area: CGFloat, shape: MirrorShape, freeRatio: CGFloat) -> CGSize {
        let ratio = shape.isSquare ? 1 : (self.ratio ?? freeRatio)
        // A small square has less height than a wide window needs, so the area alone isn't enough.
        let short = max((area * min(ratio, 1 / ratio)).squareRoot(), shape.minimumSide)
        return CGSize(width: (short * max(1, ratio)).rounded(), height: (short * max(1, 1 / ratio)).rounded())
    }

    /// The frame after dragging the bottom-right corner by `delta` (y-down). The top-left corner stays put.
    public static func resize(_ start: CGRect, by delta: CGSize, ratio: CGFloat?, minimumSide: CGFloat, in bounds: CGSize) -> CGRect {
        var size = CGSize(width: max(minimumSide, start.width + delta.width), height: max(minimumSide, start.height + delta.height))
        if let ratio {
            let width = max((size.width + size.height * ratio) / 2, minimumSide * max(1, ratio))
            size = CGSize(width: width, height: width / ratio)
        }
        size = ScreenSpot.fit(size, in: bounds)
        return CGRect(x: start.minX, y: start.maxY - size.height, width: size.width, height: size.height)
    }
}
