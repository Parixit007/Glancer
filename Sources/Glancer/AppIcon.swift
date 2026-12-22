import AppKit
import GlancerCore

/// App icons, drawn in code so there are no image files to license or lose.
///
/// All ten share Apple's 1024-point grid, one light from above, and a single bold shape that
/// still reads at 16 points.
enum AppIcon: String, CaseIterable, Codable, Identifiable {
    case bubble, halo, dawn, portrait, island, eclipse, wink, prism, frame, ribbon

    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    func image(size: Int) -> CGImage {
        let c = CGContext.canvas(size: CGSize(width: size, height: size))!
        let scale = CGFloat(size) / 1024
        c.scaleBy(x: scale, y: scale)
        c.interpolationQuality = .high
        let art = IconArt(c: c, scale: scale)
        art.plate(shadowOnly: true)
        c.saveGState()
        c.addPath(IconArt.platePath)
        c.clip()
        switch self {
        case .halo: art.halo()
        case .dawn: art.dawn()
        case .bubble: art.bubble()
        case .portrait: art.portrait()
        case .island: art.island()
        case .eclipse: art.eclipse()
        case .wink: art.wink()
        case .prism: art.prism()
        case .frame: art.frame()
        case .ribbon: art.ribbon()
        }
        c.restoreGState()
        art.rim()
        return c.makeImage()!
    }

    func nsImage(size: CGFloat) -> NSImage {
        NSImage(cgImage: image(size: Int(size * 2)), size: NSSize(width: size, height: size))
    }

    /// Writes an `.iconset` folder for `iconutil`. Used by scripts/build-app.sh.
    static func writeIconset(to folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for points in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
                try standard.image(size: points * scale).pngData().write(to: folder.appendingPathComponent(name))
            }
        }
    }

    /// The icon Finder shows.
    static let standard = AppIcon.bubble

    /// All icons on one picture, large and at Dock size. `Glancer --write-icon-sheet <file.png>`.
    static func sheet() -> CGImage {
        let cell: CGFloat = 300, small: CGFloat = 64
        let size = CGSize(width: cell * 5, height: (cell + small + 24) * 2)
        let c = CGContext.canvas(size: size)!
        c.setFillColor(RGBA(hex: 0xF2F2F5).cgColor)
        c.fill(CGRect(origin: .zero, size: size))
        for (i, icon) in allCases.enumerated() {
            let x = CGFloat(i % 5) * cell, y = CGFloat(i / 5) * (cell + small + 24)
            c.drawUpright(icon.image(size: 600), in: CGRect(x: x, y: y, width: cell, height: cell))
            c.drawUpright(icon.image(size: 128), in: CGRect(x: x + 70, y: y + cell, width: small, height: small))
            c.drawUpright(icon.image(size: 32), in: CGRect(x: x + 160, y: y + cell + 16, width: 32, height: 32))
            c.drawUpright(icon.image(size: 16), in: CGRect(x: x + 214, y: y + cell + 24, width: 16, height: 16))
        }
        return c.makeImage()!
    }
}

extension CGImage {
    func pngData() throws -> Data {
        guard let data = NSBitmapImageRep(cgImage: self).representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return data
    }
}

private struct IconArt {
    let c: CGContext
    /// Shadows ignore the context's scale, so they need it by hand.
    let scale: CGFloat

    static let plateRect = CGRect(x: 100, y: 100, width: 824, height: 824)
    static let middle = CGPoint(x: 512, y: 512)

    /// A continuous-corner square, like the system's own icons.
    static let platePath: CGPath = {
        let path = CGMutablePath(), half = plateRect.width / 2, power: CGFloat = 5.2
        for i in 0..<360 {
            let t = CGFloat(i) / 360 * 2 * .pi
            let x = pow(abs(cos(t)), 2 / power) * half * (cos(t) < 0 ? -1 : 1)
            let y = pow(abs(sin(t)), 2 / power) * half * (sin(t) < 0 ? -1 : 1)
            let point = CGPoint(x: middle.x + x, y: middle.y + y)
            i == 0 ? path.move(to: point) : path.addLine(to: point)
        }
        path.closeSubpath()
        return path
    }()

    // MARK: Tools

    func disc(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> CGRect { CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2) }

    func color(_ hex: UInt32, _ alpha: Double = 1) -> CGColor {
        var rgba = RGBA(hex: hex)
        rgba.alpha = alpha
        return rgba.cgColor
    }

    func gradient(_ stops: [(UInt32, Double, CGFloat)]) -> CGGradient {
        CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: stops.map { color($0.0, $0.1) } as CFArray, locations: stops.map(\.2))!
    }

    func linear(_ stops: [UInt32], from: CGPoint = CGPoint(x: 512, y: 100), to: CGPoint = CGPoint(x: 512, y: 924)) {
        let last = CGFloat(max(stops.count - 1, 1))
        c.drawLinearGradient(gradient(stops.enumerated().map { ($1, 1, CGFloat($0) / last) }), start: from, end: to,
                             options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    func radial(_ stops: [(UInt32, Double, CGFloat)], at center: CGPoint, radius: CGFloat) {
        c.drawRadialGradient(gradient(stops), startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
    }

    func clipped(to path: CGPath, evenOdd: Bool = false, _ draw: () -> Void) {
        c.saveGState()
        c.addPath(path)
        c.clip(using: evenOdd ? .evenOdd : .winding)
        draw()
        c.restoreGState()
    }

    func shadowed(_ hex: UInt32, _ alpha: Double, blur: CGFloat, y: CGFloat = 0, _ draw: () -> Void) {
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -y * scale), blur: blur * scale, color: color(hex, alpha))
        draw()
        c.restoreGState()
    }

    func fill(_ path: CGPath, _ hex: UInt32, _ alpha: Double = 1) {
        c.setFillColor(color(hex, alpha))
        c.addPath(path)
        c.fillPath()
    }

    func stroke(_ path: CGPath, _ hex: UInt32, _ width: CGFloat, _ alpha: Double = 1) {
        c.setStrokeColor(color(hex, alpha))
        c.setLineWidth(width)
        c.setLineCap(.round)
        c.setLineJoin(.round)
        c.addPath(path)
        c.strokePath()
    }

    func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> CGPath { CGPath(ellipseIn: disc(x, y, r), transform: nil) }

    func plate(shadowOnly _: Bool) {
        shadowed(0x000000, 0.32, blur: 26, y: 12) { fill(Self.platePath, 0x808080) }
    }

    /// The thin bright edge along the top that makes the plate look like glass.
    func rim() {
        let edge = Self.platePath.copy(strokingWithWidth: 7, lineCap: .butt, lineJoin: .round, miterLimit: 10)
        clipped(to: Self.platePath) {
            clipped(to: edge) {
                c.drawLinearGradient(gradient([(0xFFFFFF, 0.65, 0), (0xFFFFFF, 0.12, 0.45), (0xFFFFFF, 0.22, 1)]),
                                     start: CGPoint(x: 512, y: 100), end: CGPoint(x: 512, y: 924), options: [])
            }
        }
    }

    // MARK: Icons

    /// A ring light, switched on.
    func halo() {
        linear([0x4A2C8F, 0x1C1246, 0x0C0820])
        radial([(0xFF9EC4, 0.55, 0), (0xB07BFF, 0.22, 0.55), (0xB07BFF, 0, 1)], at: Self.middle, radius: 440)
        let ring = CGPath(ellipseIn: disc(512, 512, 226), transform: nil).copy(strokingWithWidth: 88, lineCap: .round, lineJoin: .round, miterLimit: 1)
        shadowed(0xFFB1D2, 0.95, blur: 110) { fill(ring, 0xFFD9E6) }
        clipped(to: ring) { linear([0xFFFDF5, 0xFFE3DC, 0xFFA9CE, 0xC79BFF], from: CGPoint(x: 360, y: 250), to: CGPoint(x: 680, y: 790)) }
        clipped(to: circle(512, 512, 182)) {
            radial([(0x1A0F3D, 0.75, 0), (0x1A0F3D, 0.25, 0.8), (0x1A0F3D, 0, 1)], at: Self.middle, radius: 182)
        }
    }

    /// The sun and its reflection.
    func dawn() {
        linear([0x3B3FA8, 0xB455B8, 0xFF7E79, 0xFFC27A], to: CGPoint(x: 512, y: 600))
        clipped(to: CGPath(rect: CGRect(x: 100, y: 100, width: 824, height: 488), transform: nil)) {
            shadowed(0xFFF0B8, 0.9, blur: 120) { fill(circle(512, 588, 214), 0xFFF3CF) }
            clipped(to: circle(512, 588, 214)) { linear([0xFFFBEA, 0xFFD98A], from: CGPoint(x: 512, y: 374), to: CGPoint(x: 512, y: 588)) }
        }
        clipped(to: CGPath(rect: CGRect(x: 100, y: 588, width: 824, height: 336), transform: nil)) {
            linear([0x7A3E9E, 0x2C2470], from: CGPoint(x: 512, y: 588), to: CGPoint(x: 512, y: 924))
        }
        for (i, width) in [404.0, 330, 236, 132].enumerated() {
            let bar = CGRect(x: 512 - width / 2, y: 616 + Double(i) * 62, width: width, height: 34)
            fill(CGPath(roundedRect: bar, cornerWidth: 17, cornerHeight: 17, transform: nil), 0xFFD9A0, 0.95 - Double(i) * 0.17)
        }
    }

    /// A soap bubble, the lightest mirror there is.
    func bubble() {
        linear([0xDDF1FF, 0xA9CDFB, 0x7FA7F2])
        shadowed(0x2C4FA8, 0.35, blur: 60, y: 34) { fill(circle(512, 512, 274), 0xBFD9FF) }
        clipped(to: circle(512, 512, 274)) {
            linear([0xF4FBFF, 0xCFE3FF, 0xB4C8FF], from: CGPoint(x: 330, y: 260), to: CGPoint(x: 690, y: 780))
            for (x, y, hex, alpha) in [(300.0, 640.0, UInt32(0xFF8AC5), 0.75), (690.0, 720.0, 0xFFD27A, 0.7), (760.0, 420.0, 0x7CF0D8, 0.7), (420.0, 250.0, 0xB79BFF, 0.6)] {
                radial([(hex, alpha, 0), (hex, alpha * 0.45, 0.5), (hex, 0, 1)], at: CGPoint(x: x, y: y), radius: 270)
            }
            radial([(0xFFFFFF, 0.8, 0), (0xFFFFFF, 0.35, 0.6), (0xFFFFFF, 0, 1)], at: CGPoint(x: 512, y: 520), radius: 216)
        }
        stroke(circle(512, 512, 270), 0xFFFFFF, 9, 0.9)
        let shine = CGMutablePath()
        shine.addArc(center: Self.middle, radius: 206, startAngle: .pi * 1.08, endAngle: .pi * 1.38, clockwise: false)
        stroke(shine, 0xFFFFFF, 40)
        fill(circle(650, 664, 21), 0xFFFFFF, 0.95)
    }

    /// You, in the picture.
    func portrait() {
        linear([0x63D2FF, 0x2C8DFF, 0x1650E0])
        shadowed(0x07256E, 0.4, blur: 50, y: 26) { fill(circle(512, 512, 286), 0xFFFFFF) }
        clipped(to: circle(512, 512, 286)) {
            linear([0xFFFFFF, 0xDCEBFF], from: CGPoint(x: 512, y: 226), to: CGPoint(x: 512, y: 798))
            let body = CGMutablePath()
            body.addEllipse(in: CGRect(x: 512 - 196, y: 612, width: 392, height: 380))
            clipped(to: body) { linear([0x3F9BFF, 0x1650E0], from: CGPoint(x: 512, y: 612), to: CGPoint(x: 512, y: 800)) }
            clipped(to: circle(512, 452, 112)) { linear([0x57B4FF, 0x2470F5], from: CGPoint(x: 512, y: 340), to: CGPoint(x: 512, y: 564)) }
        }
    }

    /// A mirror dropping out of the notch.
    func island() {
        linear([0xC9F2E4, 0x7FD6CF, 0x3FA3BE])
        let notch = CGMutablePath()
        notch.addRoundedRect(in: CGRect(x: 332, y: 20, width: 360, height: 208), cornerWidth: 62, cornerHeight: 62)
        shadowed(0x0B3A47, 0.35, blur: 40, y: 18) { fill(circle(512, 556, 232), 0xFFFFFF) }
        clipped(to: circle(512, 556, 232)) {
            linear([0xFFFFFF, 0xE3F6F4], from: CGPoint(x: 512, y: 324), to: CGPoint(x: 512, y: 788))
            let glare = CGMutablePath()
            glare.addLines(between: [CGPoint(x: 250, y: 700), CGPoint(x: 590, y: 300), CGPoint(x: 690, y: 300), CGPoint(x: 350, y: 700)])
            glare.addLines(between: [CGPoint(x: 400, y: 820), CGPoint(x: 780, y: 372), CGPoint(x: 824, y: 372), CGPoint(x: 444, y: 820)])
            fill(glare, 0x6CCFD0, 0.42)
        }
        fill(notch, 0x0B0C10)
        fill(circle(512, 172, 21), 0x27304A)
        fill(circle(512, 172, 9), 0x5B7BFF)
    }

    /// Light around a dark disc.
    func eclipse() {
        linear([0x1B2140, 0x0B0D1C, 0x05060D])
        radial([(0xFFB35C, 0.85, 0), (0xFF6A3D, 0.42, 0.55), (0xFF3D6E, 0, 1)], at: CGPoint(x: 560, y: 456), radius: 420)
        shadowed(0xFFC46B, 1, blur: 80) { fill(circle(528, 492, 250), 0xFFE3AE) }
        clipped(to: circle(528, 492, 250)) { linear([0xFFF7DF, 0xFFB65E, 0xFF6F55], from: CGPoint(x: 690, y: 300), to: CGPoint(x: 340, y: 700)) }
        clipped(to: circle(496, 528, 240)) { linear([0x1D2342, 0x080A15], from: CGPoint(x: 512, y: 288), to: CGPoint(x: 512, y: 768)) }
    }

    /// The face you check before the call.
    func wink() {
        linear([0xFFE36B, 0xFFC93A, 0xFFA326])
        let ink: UInt32 = 0x4A2A12
        fill(CGPath(ellipseIn: CGRect(x: 334, y: 356, width: 92, height: 128), transform: nil), ink)
        let eye = CGMutablePath()
        eye.move(to: CGPoint(x: 586, y: 440))
        eye.addQuadCurve(to: CGPoint(x: 714, y: 440), control: CGPoint(x: 650, y: 364))
        stroke(eye, ink, 50)
        let mouth = CGMutablePath()
        mouth.move(to: CGPoint(x: 332, y: 600))
        mouth.addCurve(to: CGPoint(x: 692, y: 600), control1: CGPoint(x: 400, y: 760), control2: CGPoint(x: 624, y: 760))
        stroke(mouth, ink, 54)
    }

    /// Three lights overlapping.
    func prism() {
        linear([0xFFFFFF, 0xF4F2F8, 0xDFDDE8])
        let pink = circle(512, 402, 196), blue = circle(402, 592, 196), gold = circle(622, 592, 196)
        for (path, y, top, bottom) in [(pink, 402.0, UInt32(0xFF8FB8), UInt32(0xFF5C93)), (blue, 592.0, 0x7FD0FF, 0x38A6FF), (gold, 592.0, 0xFFE07A, 0xFFC02E)] {
            clipped(to: path) { linear([top, bottom], from: CGPoint(x: 512, y: y - 196), to: CGPoint(x: 512, y: y + 196)) }
        }
        clipped(to: pink) { fill(blue, 0x9A6BFF) }
        clipped(to: pink) { fill(gold, 0xFF9447) }
        clipped(to: blue) { fill(gold, 0x45CF8B) }
        clipped(to: pink) { clipped(to: blue) { fill(gold, 0xFFFFFF) } }
    }

    /// A viewfinder, focused.
    func frame() {
        linear([0x62EBBE, 0x17B794, 0x0A7F86])
        let near: CGFloat = 296, far: CGFloat = 728, arm: CGFloat = 116, radius: CGFloat = 92
        let corners = CGMutablePath()
        for (x, y, dx, dy) in [(near, near, 1.0, 1.0), (far, near, -1, 1), (far, far, -1, -1), (near, far, 1, -1)] {
            corners.move(to: CGPoint(x: x, y: y + dy * (radius + arm * 0.35)))
            corners.addArc(tangent1End: CGPoint(x: x, y: y), tangent2End: CGPoint(x: x + dx * radius, y: y), radius: radius)
            corners.addLine(to: CGPoint(x: x + dx * (radius + arm * 0.35), y: y))
        }
        shadowed(0x04403F, 0.35, blur: 30, y: 14) { stroke(corners, 0xFFFFFF, 50) }
        shadowed(0x04403F, 0.35, blur: 34, y: 16) { fill(circle(512, 512, 118), 0xFFFFFF) }
        clipped(to: circle(512, 512, 118)) { linear([0xFFFFFF, 0xD4F7EA], from: CGPoint(x: 512, y: 394), to: CGPoint(x: 512, y: 630)) }
    }

    /// A G made of one ribbon, ending in a lens.
    func ribbon() {
        linear([0x34363F, 0x1B1C22, 0x101115])
        let letter = CGMutablePath()
        letter.addArc(center: Self.middle, radius: 214, startAngle: -.pi * 0.26, endAngle: 0, clockwise: true)
        letter.addLine(to: CGPoint(x: 556, y: 512))
        let band = letter.copy(strokingWithWidth: 104, lineCap: .round, lineJoin: .round, miterLimit: 1)
        shadowed(0x000000, 0.5, blur: 40, y: 18) { fill(band, 0x5A6BFF) }
        clipped(to: band) { linear([0x5FF0D0, 0x3FA5FF, 0x8B5BFF, 0xFF6FB5], from: CGPoint(x: 330, y: 270), to: CGPoint(x: 740, y: 770)) }
        fill(circle(556, 512, 27), 0xFFFFFF)
    }
}
