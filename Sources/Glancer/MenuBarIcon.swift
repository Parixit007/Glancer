import AppKit

/// The picture in the menu bar.
enum MenuBarIcon: String, CaseIterable, Codable, Identifiable {
    case frame, shutter, halo, dawn, wink
    case eye, webcam, camera, video, person, glasses, mustache, sparkles

    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    private var symbol: String? {
        switch self {
        case .frame, .halo, .dawn, .wink: nil
        case .shutter: "camera.aperture"
        case .eye: "eye"
        case .webcam: "web.camera"
        case .camera: "camera"
        case .video: "video"
        case .person: "person.crop.circle"
        case .glasses: "eyeglasses"
        case .mustache: "mustache"
        case .sparkles: "sparkles"
        }
    }

    /// A template image, so macOS tints it for light, dark and highlighted menu bars.
    var image: NSImage {
        if let symbol, let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Glancer") {
            let sized = image.withSymbolConfiguration(.init(pointSize: 14, weight: .medium)) ?? image
            sized.isTemplate = true
            return sized
        }
        let icon = self
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            NSColor.black.set()
            func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
                NSBezierPath(ovalIn: NSRect(x: x - r, y: y - r, width: r * 2, height: r * 2)).fill()
            }
            func line(_ width: CGFloat, _ draw: (NSBezierPath) -> Void) {
                let path = NSBezierPath()
                draw(path)
                path.lineWidth = width
                path.lineCapStyle = .round
                path.lineJoinStyle = .round
                path.stroke()
            }
            switch icon {
            case .halo:
                line(3) { $0.appendOval(in: NSRect(x: 3.5, y: 3.5, width: 11, height: 11)) }
            case .dawn:
                let sun = NSBezierPath()
                sun.appendArc(withCenter: NSPoint(x: 9, y: 9), radius: 5.4, startAngle: 180, endAngle: 360)
                sun.fill()
                line(1.5) { $0.move(to: NSPoint(x: 3, y: 11.4)); $0.line(to: NSPoint(x: 15, y: 11.4)) }
                line(1.5) { $0.move(to: NSPoint(x: 5.6, y: 14.4)); $0.line(to: NSPoint(x: 12.4, y: 14.4)) }
            case .wink:
                line(1.5) { $0.appendOval(in: NSRect(x: 2, y: 2, width: 14, height: 14)) }
                dot(6.5, 7.4, 1.15)
                line(1.4) { $0.move(to: NSPoint(x: 10.3, y: 7.6)); $0.line(to: NSPoint(x: 12.7, y: 7.6)) }
                line(1.4) {
                    $0.move(to: NSPoint(x: 5.9, y: 10.7))
                    $0.curve(to: NSPoint(x: 12.1, y: 10.7), controlPoint1: NSPoint(x: 7.2, y: 13.3), controlPoint2: NSPoint(x: 10.8, y: 13.3))
                }
            default:
                for (x, y, dx, dy) in [(2.5, 2.5, 1.0, 1.0), (15.5, 2.5, -1, 1), (15.5, 15.5, -1, -1), (2.5, 15.5, 1, -1)] {
                    line(1.7) {
                        $0.move(to: NSPoint(x: x, y: y + dy * 4))
                        $0.line(to: NSPoint(x: x, y: y + dy * 2.4))
                        $0.curve(to: NSPoint(x: x + dx * 2.4, y: y), controlPoint1: NSPoint(x: x, y: y + dy), controlPoint2: NSPoint(x: x + dx, y: y))
                        $0.line(to: NSPoint(x: x + dx * 4, y: y))
                    }
                }
                dot(9, 9, 2.7)
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Glancer"
        return image
    }
}
