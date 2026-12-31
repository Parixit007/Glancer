import CoreImage
import GlancerCore
import Testing

struct FilterTests {
    /// Skin-like orange on the left, blue on the right, with a dark line between them.
    private let picture: CIImage = {
        let all = CGRect(x: 0, y: 0, width: 640, height: 360)
        let left = CIImage(color: CIColor(red: 0.8, green: 0.55, blue: 0.42)).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 360))
        let line = CIImage(color: CIColor(red: 0.05, green: 0.05, blue: 0.05)).cropped(to: CGRect(x: 317, y: 0, width: 6, height: 360))
        return line.composited(over: left.composited(over: CIImage(color: CIColor(red: 0.3, green: 0.5, blue: 0.8)))).cropped(to: all)
    }()

    /// Red, green and blue at a place, 0...255.
    private func color(_ image: CIImage, x: CGFloat, y: CGFloat = 180) -> SIMD3<Int> {
        var pixel = [UInt8](repeating: 0, count: 4)
        CIContext(options: [.useSoftwareRenderer: false]).render(image, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: x, y: y, width: 1, height: 1),
                                                                format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return SIMD3(Int(pixel[0]), Int(pixel[1]), Int(pixel[2]))
    }

    private func saturation(_ c: SIMD3<Int>) -> Int { c.max() - c.min() }

    @Test(arguments: PictureFilter.allCases) func keepsTheSizeAndPlace(filter: PictureFilter) {
        let moved = picture.transformed(by: CGAffineTransform(translationX: 100, y: 50))
        #expect(filter.apply(to: moved).extent == moved.extent, "\(filter): \(filter.apply(to: moved).extent)")
        // Not empty or see-through anywhere, corners included.
        for (x, y) in [(101.0, 51.0), (738, 408), (400, 200)] {
            #expect(color(filter.apply(to: moved), x: x, y: y) != SIMD3(0, 0, 0) || filter == .noir, "\(filter) at \(x), \(y)")
        }
    }

    @Test func everyFilterButNoneChangesThePicture() {
        let plain = [color(picture, x: 100), color(picture, x: 500)]
        #expect([color(PictureFilter.none.apply(to: picture), x: 100), color(PictureFilter.none.apply(to: picture), x: 500)] == plain)
        var seen: [[SIMD3<Int>]] = []
        for filter in PictureFilter.allCases {
            let result = filter.apply(to: picture), colors = [color(result, x: 100), color(result, x: 500), color(result, x: 6, y: 6)]
            #expect(!seen.contains(colors), "\(filter) looks like another one")
            seen.append(colors)
        }
    }

    @Test func doWhatTheirNamesSay() {
        let plain = color(picture, x: 100)
        func skin(_ filter: PictureFilter) -> SIMD3<Int> { color(filter.apply(to: picture), x: 100) }
        #expect(saturation(skin(.colorful)) > saturation(plain) + 15)
        #expect(saturation(skin(.vivid)) > saturation(plain) + 10)
        for filter in [PictureFilter.blackAndWhite, .noir] { #expect(saturation(skin(filter)) <= 3, "\(filter): \(skin(filter))") }
        for filter in [PictureFilter.warm, .amber, .gold] {
            #expect(skin(filter).x - skin(filter).z > plain.x - plain.z, "\(filter) is warmer: \(skin(filter)), was \(plain)")
        }
        #expect(skin(.cool).x - skin(.cool).z < plain.x - plain.z)
        #expect(saturation(skin(.sketch)) < 25 && skin(.sketch).min() > 170, "light paper: \(skin(.sketch))")
    }

    @Test func drawnLooksHaveLines() {
        for filter in [PictureFilter.cartoon, .sketch] {
            let result = filter.apply(to: picture)
            #expect(color(result, x: 320).max() < 90, "\(filter): a dark line stays dark")
            #expect(color(result, x: 2).max() > 150 && color(result, x: 100, y: 2).max() > 150, "\(filter): but there is none around the edge")
        }
    }
}
