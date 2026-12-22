import CoreGraphics
import CoreText
import Foundation

/// One marker line. Points are fractions of the photo, so they stay put when the window or the frame around it changes.
/// Below 0 or above 1 is on the frame.
public struct Stroke: Equatable, Sendable {
    public var points: [CGPoint]
    public var color: RGBA
    /// Fraction of the photo's width.
    public var width: CGFloat

    public init(points: [CGPoint], color: RGBA, width: CGFloat) {
        self.points = points
        self.color = color
        self.width = width
    }

    /// A smooth line through the points, for a photo that fills `photo`.
    public func path(in photo: CGRect) -> CGPath {
        let scaled = points.map { CGPoint(x: photo.minX + $0.x * photo.width, y: photo.minY + $0.y * photo.height) }
        let path = CGMutablePath()
        guard let first = scaled.first else { return path }
        path.move(to: first)
        if scaled.count == 1 {
            path.addLine(to: CGPoint(x: first.x + 0.01, y: first.y)) // a dot, thanks to the round cap
            return path
        }
        for i in 1..<scaled.count {
            let previous = scaled[i - 1], current = scaled[i]
            path.addQuadCurve(to: CGPoint(x: (previous.x + current.x) / 2, y: (previous.y + current.y) / 2),
                              control: previous)
        }
        path.addLine(to: scaled[scaled.count - 1])
        return path
    }
}

public struct RGBA: Codable, Hashable, Sendable {
    public var red, green, blue, alpha: Double
    public init(_ red: Double, _ green: Double, _ blue: Double, _ alpha: Double = 1) {
        self.red = red; self.green = green; self.blue = blue; self.alpha = alpha
    }
    public init(hex: UInt32) {
        self.init(Double((hex >> 16) & 0xFF) / 255, Double((hex >> 8) & 0xFF) / 255, Double(hex & 0xFF) / 255)
    }
    public var cgColor: CGColor { CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
}

public enum SnapFrame: String, CaseIterable, Codable, Identifiable, Sendable {
    case instant, plain
    public var id: String { rawValue }
    public var title: String { self == .instant ? "Instant photo" : "No frame" }
}

public enum SnapRenderer {
    /// Border widths of the instant-photo frame, as fractions of the photo's width.
    static let side: CGFloat = 0.06, bottom: CGFloat = 0.22

    /// The finished picture's size, and where the photo sits in it, for a photo of `photo` size.
    public static func layout(photo: CGSize, frame: SnapFrame) -> (canvas: CGSize, photo: CGRect) {
        switch frame {
        case .plain:
            return (photo, CGRect(origin: .zero, size: photo))
        case .instant:
            let edge = (photo.width * side).rounded(), foot = (photo.width * bottom).rounded()
            return (CGSize(width: photo.width + edge * 2, height: photo.height + edge + foot),
                    CGRect(origin: CGPoint(x: edge, y: edge), size: photo))
        }
    }

    public static func render(photo: CGImage, frame: SnapFrame, caption: String = "", strokes: [Stroke] = []) -> CGImage? {
        let (size, photoRect) = layout(photo: CGSize(width: photo.width, height: photo.height), frame: frame)
        guard let context = CGContext.canvas(size: size) else { return nil }
        if frame == .instant {
            context.setFillColor(RGBA(hex: 0xFBFAF6).cgColor)
            context.fill(CGRect(origin: .zero, size: size))
        }
        context.drawUpright(photo, in: photoRect)
        draw(caption, in: context, canvas: size, photo: photoRect, frame: frame)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        for stroke in strokes where !stroke.points.isEmpty {
            context.setStrokeColor(stroke.color.cgColor)
            context.setLineWidth(stroke.width * photoRect.width)
            context.addPath(stroke.path(in: photoRect))
            context.strokePath()
        }
        return context.makeImage()
    }

    /// Handwriting: centered on the instant photo's foot, or in the corner of an unframed photo.
    private static func draw(_ caption: String, in context: CGContext, canvas: CGSize, photo: CGRect, frame: SnapFrame) {
        let text = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let ink = frame == .instant ? RGBA(hex: 0x23252B) : RGBA(hex: 0xFFFFFF)
        let room = photo.width * (frame == .instant ? 0.92 : 0.6)
        func line(_ size: CGFloat) -> CTLine {
            let font = CTFontCreateWithName("BradleyHandITCTT-Bold" as CFString, size, nil)
            return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): ink.cgColor,
            ]))
        }
        var size = photo.width * (frame == .instant ? 0.1 : 0.06)
        let natural = CTLineGetTypographicBounds(line(size), nil, nil, nil)
        if natural > room { size *= room / natural }
        let final = line(size)
        let box = CTLineGetBoundsWithOptions(final, .useGlyphPathBounds)

        let origin: CGPoint
        if frame == .instant {
            let middle = (photo.maxY + canvas.height) / 2
            origin = CGPoint(x: canvas.width / 2 - box.midX, y: middle + box.midY)
        } else {
            let margin = photo.width * 0.04
            origin = CGPoint(x: canvas.width - margin - box.maxX, y: canvas.height - margin + box.minY)
        }
        context.saveGState()
        if frame == .plain {
            context.setShadow(offset: .zero, blur: size * 0.25, color: RGBA(0, 0, 0, 0.7).cgColor)
        }
        // Text is drawn y-up, so flip around the baseline.
        context.translateBy(x: origin.x, y: origin.y)
        context.scaleBy(x: 1, y: -1)
        context.textMatrix = .identity
        context.textPosition = .zero
        CTLineDraw(final, context)
        context.restoreGState()
    }

    public static func fileName(for date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return "Snap \(formatter.string(from: date)).png"
    }
}
