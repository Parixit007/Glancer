import CoreGraphics
import Foundation

/// The outline the floating window is cut to.
public enum MirrorShape: String, CaseIterable, Codable, Identifiable, Sendable {
    case rectangle, circle, capsule, arch, hexagon, flower, heart, star

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .rectangle: "Rectangle"
        case .circle: "Circle"
        case .capsule: "Pill"
        case .arch: "Arch"
        case .hexagon: "Hexagon"
        case .flower: "Flower"
        case .heart: "Heart"
        case .star: "Star"
        }
    }

    /// Shapes that only look right when they are as wide as they are tall.
    public var isSquare: Bool {
        switch self {
        case .circle, .hexagon, .flower, .heart, .star: true
        case .rectangle, .capsule, .arch: false
        }
    }

    /// The shortest side that still leaves room for the controls.
    public var minimumSide: CGFloat {
        switch self {
        case .rectangle, .capsule, .arch: 130
        case .circle, .hexagon, .flower: 170
        case .heart, .star: 200
        }
    }

    public var usesCornerRadius: Bool { self == .rectangle }

    /// Outline in a y-down coordinate space (SwiftUI, flipped views).
    /// - Parameter cornerRadius: 0...1, as a fraction of half the short side. Rectangle only.
    /// Where a resize handle belongs: just inside the outline, towards the bottom right (y-down).
    public func handle(in rect: CGRect, cornerRadius: CGFloat, inset: CGFloat) -> CGPoint {
        let outline = path(in: rect, cornerRadius: cornerRadius)
        let center = CGPoint(x: rect.midX, y: rect.midY)
        func point(_ t: CGFloat) -> CGPoint { CGPoint(x: center.x + rect.width / 2 * t, y: center.y + rect.height / 2 * t) }
        var t: CGFloat = 1
        while t > 0, !outline.contains(point(t)) { t -= 0.01 }
        let edge = point(t), distance = hypot(edge.x - center.x, edge.y - center.y)
        return distance > inset ? CGPoint(x: edge.x - (edge.x - center.x) / distance * inset, y: edge.y - (edge.y - center.y) / distance * inset) : center
    }

    public func path(in rect: CGRect, cornerRadius: CGFloat = 0) -> CGPath {
        guard rect.width > 0, rect.height > 0 else { return CGPath(rect: .zero, transform: nil) }
        let short = min(rect.width, rect.height)
        switch self {
        case .rectangle:
            let radius = min(max(cornerRadius, 0), 1) * short / 2
            return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        case .circle:
            return CGPath(ellipseIn: rect, transform: nil)
        case .capsule:
            return CGPath(roundedRect: rect, cornerWidth: short / 2, cornerHeight: short / 2, transform: nil)
        case .arch:
            return Self.arch(in: rect)
        case .hexagon:
            let corners = (0..<6).map { i -> CGPoint in
                let angle = CGFloat(i) * .pi / 3 - .pi / 2
                return CGPoint(x: rect.midX + cos(angle) * rect.width / 2,
                               y: rect.midY + sin(angle) * rect.height / 2)
            }
            return Self.roundedPolygon(corners, radius: short * 0.08)
        case .star:
            let corners = (0..<10).map { i -> CGPoint in
                let angle = CGFloat(i) * .pi / 5 - .pi / 2
                let reach: CGFloat = i.isMultiple(of: 2) ? 0.5 : 0.31
                return CGPoint(x: rect.midX + cos(angle) * rect.width * reach,
                               y: rect.midY + sin(angle) * rect.height * reach)
            }
            return Self.roundedPolygon(corners, radius: short * 0.06)
        case .flower:
            return Self.flower(in: rect)
        case .heart:
            return Self.heart(in: rect)
        }
    }

    private static func arch(in rect: CGRect) -> CGPath {
        let radius = min(rect.width / 2, rect.height)
        let foot = min(rect.width, rect.height) * 0.08
        let path = CGMutablePath()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + radius))
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY),
                    tangent2End: CGPoint(x: rect.midX, y: rect.minY), radius: radius)
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY),
                    tangent2End: CGPoint(x: rect.maxX, y: rect.maxY), radius: radius)
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY),
                    tangent2End: CGPoint(x: rect.minX, y: rect.maxY), radius: foot)
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY),
                    tangent2End: CGPoint(x: rect.minX, y: rect.minY), radius: foot)
        path.closeSubpath()
        return path
    }

    private static func flower(in rect: CGRect) -> CGPath {
        let path = CGMutablePath()
        let steps = 240
        let petals: CGFloat = 8
        let depth: CGFloat = 0.06
        for i in 0..<steps {
            let angle = CGFloat(i) / CGFloat(steps) * 2 * .pi
            let reach = (1 - depth) + depth * cos(petals * angle)
            let point = CGPoint(x: rect.midX + cos(angle) * rect.width / 2 * reach,
                                y: rect.midY + sin(angle) * rect.height / 2 * reach)
            i == 0 ? path.move(to: point) : path.addLine(to: point)
        }
        path.closeSubpath()
        return path
    }

    private static func heart(in rect: CGRect) -> CGPath {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
        }
        let path = CGMutablePath()
        path.move(to: p(0.5, 0.17))
        path.addCurve(to: p(1.0, 0.33), control1: p(0.62, -0.02), control2: p(1.0, 0.0))
        path.addCurve(to: p(0.5, 0.98), control1: p(1.0, 0.62), control2: p(0.66, 0.82))
        path.addCurve(to: p(0.0, 0.33), control1: p(0.34, 0.82), control2: p(0.0, 0.62))
        path.addCurve(to: p(0.5, 0.17), control1: p(0.0, 0.0), control2: p(0.38, -0.02))
        path.closeSubpath()
        return path
    }

    private static func roundedPolygon(_ corners: [CGPoint], radius: CGFloat) -> CGPath {
        let path = CGMutablePath()
        guard let first = corners.first, let last = corners.last else { return path }
        path.move(to: CGPoint(x: (last.x + first.x) / 2, y: (last.y + first.y) / 2))
        for (i, corner) in corners.enumerated() {
            path.addArc(tangent1End: corner, tangent2End: corners[(i + 1) % corners.count], radius: radius)
        }
        path.closeSubpath()
        return path
    }
}
