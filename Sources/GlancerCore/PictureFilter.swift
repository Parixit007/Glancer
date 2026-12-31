import CoreImage
import CoreImage.CIFilterBuiltins

/// A look for the mirror and for Snaps. Other apps, such as a video call, never see it.
public enum PictureFilter: String, CaseIterable, Codable, Identifiable, Sendable {
    case none, natural, colorful, vivid, warm, amber, gold, cool, blackAndWhite, noir, cartoon, sketch

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .none: "None"
        case .blackAndWhite: "Mono"
        default: rawValue.capitalized
        }
    }

    /// The whole name, where there is room for it.
    public var fullTitle: String { self == .blackAndWhite ? "Black and White" : title }

    /// The filtered picture, exactly as large as `picture`.
    public func apply(to picture: CIImage) -> CIImage {
        let edge = picture.clampedToExtent() // so that filters looking at their surroundings don't darken the edges
        let result: CIImage = switch self {
        case .none: picture
        case .natural: Self.light(edge, shadows: 0.35, highlights: 0.85).colors(saturation: 1.08, contrast: 1.03)
        case .colorful: edge.colors(saturation: 1.55)
        case .vivid: edge.colors(saturation: 1.3).curved(0.24, 0.55, 0.82).sharpened(0.35)
        case .warm: edge.temperature(5000).colors(saturation: 1.05)
        case .amber: edge.colors(saturation: 0.75, contrast: 1.04).tinted(red: 1.12, green: 0.93, blue: 0.62)
        case .gold: edge.temperature(5600).tinted(red: 1.10, green: 1.02, blue: 0.74).colors(saturation: 1.12, brightness: 0.01).glowing(0.2)
        case .cool: edge.temperature(8600).colors(saturation: 1.02)
        case .blackAndWhite: edge.colors(saturation: 0)
        case .noir: Self.noir(picture)
        case .cartoon: Self.drawn(picture) { Self.paint($0).multiplied(by: Self.ink($0, strength: 9)) }
        case .sketch: Self.drawn(picture) { Self.pencil($0).multiplied(by: Self.ink($0, strength: 14)) }
        }
        return result.cropped(to: picture.extent)
    }

    private static func light(_ picture: CIImage, shadows: Float, highlights: Float) -> CIImage {
        let filter = CIFilter.highlightShadowAdjust()
        filter.inputImage = picture
        filter.shadowAmount = shadows
        filter.highlightAmount = highlights
        return filter.outputImage ?? picture
    }

    /// Deep shadows and bright highlights, darker towards the corners, like an old crime film.
    private static func noir(_ picture: CIImage) -> CIImage {
        let vignette = CIFilter.vignetteEffect()
        vignette.inputImage = picture.clampedToExtent().colors(saturation: 0).curved(0.13, 0.5, 0.88)
        vignette.center = CGPoint(x: picture.extent.midX, y: picture.extent.midY)
        vignette.radius = Float(hypot(picture.extent.width, picture.extent.height) * 0.36)
        vignette.intensity = 0.75
        vignette.falloff = 0.4
        return vignette.outputImage ?? picture
    }

    // MARK: Drawn looks

    /// Lines and strokes are measured in pixels, so these looks are always drawn at the same size and then enlarged.
    private static func drawn(_ picture: CIImage, _ draw: (CIImage) -> CIImage) -> CIImage {
        let whole = picture.extent, scale = 1120 / max(whole.width, 1)
        let size = CGRect(x: 0, y: 0, width: 1120, height: (whole.height * scale).rounded())
        let small = picture.clampedToExtent().transformed(by: CGAffineTransform(translationX: -whole.minX, y: -whole.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: size.height / whole.height), highQualityDownsample: true).cropped(to: size)
        // The eye judges light by how it looks rather than how much there is, and so do these filters.
        let seen = small.applyingFilter("CILinearToSRGBToneCurve")
        let result = draw(seen).cropped(to: size).applyingFilter("CISRGBToneCurveToLinear")
        return result.clampedToExtent().transformed(by: CGAffineTransform(scaleX: 1 / scale, y: whole.height / size.height))
            .transformed(by: CGAffineTransform(translationX: whole.minX, y: whole.minY))
    }

    /// Smooths skin and cloth into flat areas, but keeps edges.
    private static func smooth(_ picture: CIImage) -> CIImage {
        let small = CIFilter.lanczosScaleTransform()
        small.inputImage = picture
        small.scale = 0.1
        small.aspectRatio = 1
        let filter = CIFilter.edgePreserveUpsample()
        filter.inputImage = picture
        filter.smallImage = small.outputImage
        filter.spatialSigma = 3
        filter.lumaSigma = 0.09
        return filter.outputImage ?? picture
    }

    /// A few clean tones with soft steps between them, brighter and more colorful than life.
    private static func paint(_ picture: CIImage) -> CIImage {
        let filter = CIFilter.colorCube()
        filter.inputImage = smooth(picture)
        filter.cubeDimension = Float(paintSize)
        filter.cubeData = paintCube
        return filter.outputImage ?? picture
    }

    private static let paintSize = 48
    private static let paintCube: Data = {
        var values = [Float]()
        values.reserveCapacity(paintSize * paintSize * paintSize * 4)
        let last = Float(paintSize - 1), steps: Float = 6
        for b in 0..<paintSize { for g in 0..<paintSize { for r in 0..<paintSize {
            let color = SIMD3(Float(r), Float(g), Float(b)) / last
            let light = 0.3 * color.x + 0.59 * color.y + 0.11 * color.z
            let lifted = pow(light, 0.78) * steps, step = lifted.rounded(.down), rest = lifted - step
            let soft = min(max((rest - 0.5) / 0.24 + 0.5, 0), 1) // flat for most of a step, then a quick change
            let tone = (step + soft * soft * (3 - 2 * soft)) / steps
            // Keep the hue: scale the color to its new tone, then move it away from gray.
            let toned = light > 0.004 ? color * (tone / light) : SIMD3(repeating: tone)
            let vivid = SIMD3(repeating: tone) + (toned - SIMD3(repeating: tone)) * 1.18
            values += [min(max(vivid.x, 0), 1), min(max(vivid.y, 0), 1), min(max(vivid.z, 0), 1), 1]
        } } }
        return values.withUnsafeBufferPointer { Data(buffer: $0) }
    }()

    /// Light gray shading on paper.
    private static func pencil(_ picture: CIImage) -> CIImage {
        smooth(picture).colors(saturation: 0).curved(0.55, 0.85, 0.97, black: 0.22).tinted(red: 1, green: 0.985, blue: 0.95)
    }

    /// Dark lines on white, wherever something is darker than what surrounds it: eyes, brows, lips, folds and outlines.
    private static func ink(_ picture: CIImage, strength: CGFloat) -> CIImage {
        func blurred(_ radius: Float) -> CIImage {
            let filter = CIFilter.gaussianBlur()
            filter.inputImage = picture.clampedToExtent().colors(saturation: 0)
            filter.radius = radius
            return filter.outputImage ?? picture
        }
        let difference = CIFilter.subtractBlendMode()
        difference.inputImage = blurred(1.3)
        difference.backgroundImage = blurred(4.2)
        let lines = CIFilter.colorMatrix() // 1 - strength * (difference - a little, so that skin and noise stay clean)
        lines.inputImage = difference.outputImage
        let row = CIVector(x: -strength, y: 0, z: 0, w: 0)
        lines.rVector = row; lines.gVector = row; lines.bVector = row
        let bias = 1 + strength * 0.022
        lines.biasVector = CIVector(x: bias, y: bias, z: bias, w: 0)
        let clean = CIFilter.colorClamp()
        clean.inputImage = lines.outputImage
        clean.minComponents = CIVector(x: 0.08, y: 0.08, z: 0.08, w: 1)
        clean.maxComponents = CIVector(x: 1, y: 1, z: 1, w: 1)
        return clean.outputImage ?? picture
    }
}

private extension CIImage {
    func colors(saturation: Float = 1, contrast: Float = 1, brightness: Float = 0) -> CIImage {
        let filter = CIFilter.colorControls()
        filter.inputImage = self
        filter.saturation = saturation
        filter.contrast = contrast
        filter.brightness = brightness
        return filter.outputImage ?? self
    }

    /// Changes the tones: how bright a quarter, half and three quarters become.
    func curved(_ quarter: CGFloat, _ half: CGFloat, _ threeQuarters: CGFloat, black: CGFloat = 0) -> CIImage {
        let filter = CIFilter.toneCurve()
        filter.inputImage = self
        filter.point0 = CGPoint(x: 0, y: black)
        filter.point1 = CGPoint(x: 0.25, y: quarter)
        filter.point2 = CGPoint(x: 0.5, y: half)
        filter.point3 = CGPoint(x: 0.75, y: threeQuarters)
        filter.point4 = CGPoint(x: 1, y: 1)
        return filter.outputImage ?? self
    }

    func multiplied(by other: CIImage) -> CIImage {
        let filter = CIFilter.multiplyBlendMode()
        filter.inputImage = other
        filter.backgroundImage = self
        return filter.outputImage ?? self
    }

    /// Below 6500 is warmer, above is cooler.
    func temperature(_ kelvin: CGFloat) -> CIImage {
        let filter = CIFilter.temperatureAndTint()
        filter.inputImage = self
        filter.neutral = CIVector(x: 6500, y: 0)
        filter.targetNeutral = CIVector(x: kelvin, y: 0)
        return filter.outputImage ?? self
    }

    func tinted(red: CGFloat, green: CGFloat, blue: CGFloat) -> CIImage {
        let filter = CIFilter.colorMatrix()
        filter.inputImage = self
        filter.rVector = CIVector(x: red, y: 0, z: 0, w: 0)
        filter.gVector = CIVector(x: 0, y: green, z: 0, w: 0)
        filter.bVector = CIVector(x: 0, y: 0, z: blue, w: 0)
        return filter.outputImage ?? self
    }

    func sharpened(_ amount: Float) -> CIImage {
        let filter = CIFilter.sharpenLuminance()
        filter.inputImage = self
        filter.sharpness = amount
        return filter.outputImage ?? self
    }

    func glowing(_ amount: Float) -> CIImage {
        let filter = CIFilter.bloom()
        filter.inputImage = self
        filter.radius = 12
        filter.intensity = amount
        return filter.outputImage ?? self
    }
}
