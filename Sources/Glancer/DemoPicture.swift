import CoreImage
import GlancerCore
import QuartzCore

/// A drawn stand-in for the camera picture. Used by `GLANCER_DEMO=1` and by the previews in Settings,
/// so neither ever needs a photo of a real person.
enum DemoPicture {
    static let image: CGImage = {
        let size = CGSize(width: 1280, height: 720)
        let c = CGContext.canvas(size: size)!
        func fill(_ hex: UInt32, _ path: CGPath) {
            c.setFillColor(RGBA(hex: hex).cgColor)
            c.addPath(path)
            c.fillPath()
        }
        func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGPath {
            CGPath(ellipseIn: CGRect(x: x - w / 2, y: y - h / 2, width: w, height: h), transform: nil)
        }
        func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat = 0) -> CGPath {
            CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil)
        }

        // Room: wall, window, shelf, plant.
        let wall = CGGradient(colorsSpace: nil, colors: [RGBA(hex: 0xF6D9B8).cgColor, RGBA(hex: 0xE3A98B).cgColor] as CFArray, locations: nil)!
        c.drawLinearGradient(wall, start: .zero, end: CGPoint(x: 1280, y: 720), options: [])
        fill(0xFFF4E2, box(90, 70, 280, 360, 18))
        fill(0x9CCBE0, box(110, 90, 240, 320, 8))
        fill(0xE8F4F7, oval(200, 210, 120, 50))
        fill(0xE8F4F7, oval(255, 190, 110, 60))
        fill(0xFFF4E2, box(224, 90, 12, 320))
        fill(0x8A5A44, box(930, 250, 290, 18, 4))
        for (i, hex) in [0x2F5D62, 0xD96C4F, 0xF0B94D, 0x51427A, 0x7FA88B].enumerated() {
            fill(UInt32(hex), box(950 + CGFloat(i) * 34, 130 + CGFloat(i % 3) * 14, 28, 120 - CGFloat(i % 3) * 14, 3))
        }
        fill(0xC4694D, box(1140, 200, 56, 50, 6))
        for (dx, dy) in [(-26.0, -34.0), (0.0, -52.0), (26.0, -34.0)] { fill(0x4C8055, oval(1168 + dx, 200 + dy, 34, 68)) }

        // Person.
        fill(0x3A2A33, oval(640, 300, 330, 350))
        fill(0x3A2A33, box(475, 300, 330, 220, 60))
        fill(0x2F5D62, box(400, 560, 480, 300, 130))
        fill(0xC98762, box(585, 470, 110, 140, 50))
        fill(0xDB9A73, oval(640, 350, 250, 300))
        fill(0x3A2A33, oval(595, 218, 220, 110))
        fill(0x3A2A33, oval(715, 222, 130, 90))
        for x in [588.0, 692.0] {
            fill(0xFFFFFF, oval(x, 345, 46, 34))
            fill(0x2B2024, oval(x + 5, 343, 22, 24))
            fill(0xFFFFFF, oval(x + 10, 337, 7, 7))
            fill(0xE58A73, oval(x + (x < 640 ? -16 : 16), 400, 44, 26))
        }
        c.setStrokeColor(RGBA(hex: 0x2B2024).cgColor)
        c.setLineCap(.round)
        c.setLineWidth(9)
        for (a, b) in [(562.0, 612.0), (668.0, 718.0)] {
            c.move(to: CGPoint(x: a, y: 306))
            c.addQuadCurve(to: CGPoint(x: b, y: 306), control: CGPoint(x: (a + b) / 2, y: 290))
            c.strokePath()
        }
        c.setStrokeColor(RGBA(hex: 0x9C4A3C).cgColor)
        c.move(to: CGPoint(x: 592, y: 428))
        c.addQuadCurve(to: CGPoint(x: 690, y: 422), control: CGPoint(x: 646, y: 470))
        c.strokePath()
        // A badge on one side only, so mirroring is visible.
        fill(0xF0B94D, oval(760, 640, 54, 54))
        fill(0x2F5D62, box(756, 620, 8, 40, 3))
        fill(0x2F5D62, box(756, 620, 22, 8, 3))
        return c.makeImage()!
    }()

    private static var latest: (filter: PictureFilter, image: CGImage)?

    static func filtered(_ filter: PictureFilter) -> CGImage {
        guard filter != .none else { return image }
        if let latest, latest.filter == filter { return latest.image }
        let picture = filter.apply(to: CIImage(cgImage: image))
        let result = CIContext().createCGImage(picture, from: picture.extent) ?? image
        latest = (filter, result)
        return result
    }
}

/// Moves the drawing from side to side and hands it over as camera frames, in the format cameras use.
final class DemoCamera {
    private let timer: DispatchSourceTimer

    init(queue: DispatchQueue, preview: CALayer, deliver: @escaping (CVPixelBuffer) -> Void) {
        let context = CIContext(), drawing = CIImage(cgImage: DemoPicture.image), start = CACurrentMediaTime()
        timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: 1.0 / 30)
        timer.setEventHandler {
            let sway = sin((CACurrentMediaTime() - start) * 2) * 90
            let picture = drawing.clampedToExtent().transformed(by: CGAffineTransform(translationX: sway, y: 0)).cropped(to: drawing.extent)
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, Int(drawing.extent.width), Int(drawing.extent.height), kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                                [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary, &buffer)
            guard let buffer else { return }
            context.render(picture, to: buffer)
            // What the camera's own preview would show.
            let plain = context.createCGImage(picture, from: picture.extent)
            DispatchQueue.main.async { preview.contents = plain }
            deliver(buffer)
        }
        timer.resume()
    }

    deinit { timer.cancel() }
}
