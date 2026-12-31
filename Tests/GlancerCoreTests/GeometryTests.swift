import CoreGraphics
import Foundation
import Testing
@testable import GlancerCore

/// A picture with a different color in each corner, so flips and crops are easy to tell apart.
private func cornerImage(width: Int = 160, height: Int = 90) -> CGImage {
    let context = CGContext.canvas(size: CGSize(width: width, height: height))!
    let w = CGFloat(width) / 2, h = CGFloat(height) / 2
    for (x, y, hex) in [(0.0, 0.0, 0xFF0000), (1.0, 0.0, 0x00FF00), (0.0, 1.0, 0x0000FF), (1.0, 1.0, 0xFFFFFF)] {
        context.setFillColor(RGBA(hex: UInt32(hex)).cgColor)
        context.fill(CGRect(x: x * w, y: y * h, width: w, height: h))
    }
    return context.makeImage()!
}

/// Reads the four corners as letters: top-left, top-right, bottom-left, bottom-right.
private func corners(_ image: CGImage) -> String {
    let context = CGContext.canvas(size: CGSize(width: image.width, height: image.height))!
    context.drawUpright(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    let data = context.data!.assumingMemoryBound(to: UInt8.self)
    func letter(_ x: Int, _ y: Int) -> String {
        let i = y * context.bytesPerRow + x * 4
        switch (data[i] > 128, data[i + 1] > 128, data[i + 2] > 128) {
        case (true, false, false): return "R"
        case (false, true, false): return "G"
        case (false, false, true): return "B"
        case (true, true, true): return "W"
        default: return "?"
        }
    }
    let l = image.width / 8, r = image.width * 7 / 8, t = image.height / 8, b = image.height * 7 / 8
    return letter(l, t) + letter(r, t) + letter(l, b) + letter(r, b)
}

@Suite struct FeedGeometryTests {
    @Test func leavesAnUntouchedPictureAlone() throws {
        let out = try #require(FeedGeometry(mirrored: false).render(cornerImage(), aspectRatio: 16.0 / 9))
        #expect(corners(out) == "RGBW")
        #expect(out.width == 160 && out.height == 90)
    }

    @Test func mirrorsLeftToRight() throws {
        let out = try #require(FeedGeometry(mirrored: true).render(cornerImage(), aspectRatio: 16.0 / 9))
        #expect(corners(out) == "GRWB")
    }

    @Test func panningWhenZoomedReachesACorner() throws {
        let geometry = FeedGeometry(mirrored: false, zoom: 2, pan: CGPoint(x: 1, y: 1))
        let out = try #require(geometry.render(cornerImage(), aspectRatio: 16.0 / 9))
        #expect(corners(out) == "WWWW")
    }

    @Test func flippingKeepsTheSamePartInView() throws {
        for pan in [CGPoint(x: 1, y: 1), CGPoint(x: -1, y: 0.8)] {
            let geometry = FeedGeometry(mirrored: true, zoom: 2.5, pan: pan)
            let before = try #require(geometry.render(cornerImage(), aspectRatio: 1))
            let after = try #require(geometry.flipped.render(cornerImage(), aspectRatio: 1))
            #expect(corners(before) == corners(after)) // zoomed into a single color, so left and right match
            #expect(Set(corners(before)).count == 1)
        }
    }

    @Test(arguments: [1.0, 1.7, 4.0], [CGSize(width: 1920, height: 1080), CGSize(width: 1080, height: 1920), CGSize(width: 640, height: 480)])
    func alwaysCoversTheWindow(zoom: Double, source: CGSize) {
        for pan in [CGPoint(x: -1, y: -1), .zero, CGPoint(x: 1, y: 1)] {
            let container = CGSize(width: 300, height: 220)
            let placed = FeedGeometry(zoom: zoom, pan: pan).layout(source: source, in: container)
            #expect(placed.center.x - placed.size.width / 2 <= 0.001)
            #expect(placed.center.y - placed.size.height / 2 <= 0.001)
            #expect(placed.center.x + placed.size.width / 2 >= container.width - 0.001)
            #expect(placed.center.y + placed.size.height / 2 >= container.height - 0.001)
        }
    }

    @Test func clampsBadInput() {
        let geometry = FeedGeometry(zoom: 99, pan: CGPoint(x: 5, y: -5))
        #expect(geometry.zoom == 4)
        #expect(geometry.pan == CGPoint(x: 1, y: -1))
    }
}

@Suite struct ShapeTests {
    @Test(arguments: MirrorShape.allCases)
    func staysInsideTheWindowAndCoversTheMiddle(shape: MirrorShape) {
        let rect = CGRect(x: 10, y: 20, width: 200, height: shape.isSquare ? 200 : 120)
        let path = shape.path(in: rect, cornerRadius: 0.3)
        #expect(rect.insetBy(dx: -0.5, dy: -0.5).contains(path.boundingBoxOfPath))
        #expect(path.contains(CGPoint(x: rect.midX, y: rect.midY)))
        #expect(path.boundingBoxOfPath.width > rect.width * 0.8)
        #expect(path.boundingBoxOfPath.height > rect.height * 0.8)
    }

    @Test func survivesAnEmptyWindow() {
        for shape in MirrorShape.allCases { #expect(shape.path(in: .zero).boundingBoxOfPath.width == 0 || shape.path(in: .zero).isEmpty) }
    }
}

@Suite struct PlacementTests {
    let area = CGRect(x: 100, y: 50, width: 1000, height: 700)

    @Test(arguments: ScreenSpot.allCases)
    func staysOnScreen(placement: ScreenSpot) {
        for size in [CGSize(width: 300, height: 200), CGSize(width: 5000, height: 5000)] {
            let frame = placement.frame(for: size, in: area, lastOrigin: CGPoint(x: 9999, y: -9999))
            #expect(area.contains(frame))
        }
    }

    @Test func putsTheWindowUnderTheCamera() {
        let frame = ScreenSpot.topCenter.frame(for: CGSize(width: 200, height: 100), in: area, margin: 10)
        #expect(frame == CGRect(x: 500, y: 640, width: 200, height: 100))
        // With the Dock on the right, the camera is not above the middle of the free space.
        #expect(ScreenSpot.topCenter.frame(for: CGSize(width: 200, height: 100), in: area, cameraX: 640).midX == 640)
    }

    @Test func editorOpensClearOfTheMirror() {
        let size = CGSize(width: 400, height: 380)
        for mirror in [CGRect(x: 500, y: 550, width: 200, height: 190), CGRect(x: 110, y: 60, width: 300, height: 600),
                       CGRect(x: 790, y: 60, width: 300, height: 600)] {
            let frame = ScreenSpot.frame(for: size, avoiding: mirror, in: area)
            #expect(area.contains(frame))
            #expect(!frame.intersects(mirror))
        }
        // No room anywhere: still on screen.
        #expect(area.contains(ScreenSpot.frame(for: size, avoiding: area, in: area)))
    }

    @Test func keepsProportionsWhenShrinking() {
        #expect(ScreenSpot.fit(CGSize(width: 2000, height: 1000), in: CGSize(width: 500, height: 500)) == CGSize(width: 500, height: 250))
    }

    @Test func resizingKeepsTheTopLeftCornerAndProportions() {
        let start = CGRect(x: 100, y: 200, width: 320, height: 180)
        let bounds = CGSize(width: 1000, height: 700)
        func resize(_ w: CGFloat, _ h: CGFloat, _ ratio: CGFloat?) -> CGRect {
            WindowAspect.resize(start, by: CGSize(width: w, height: h), ratio: ratio, minimumSide: 130, in: bounds)
        }
        #expect(resize(40, 20, nil) == CGRect(x: 100, y: 180, width: 360, height: 200))
        for (w, h) in [(160.0, 90.0), (-500.0, -500.0), (9000.0, 9000.0)] {
            for ratio in [1, 16.0 / 9, 9.0 / 16] {
                let frame = resize(w, h, ratio)
                #expect(frame.minX == start.minX && abs(frame.maxY - start.maxY) < 0.001)
                #expect(abs(frame.width / frame.height - ratio) < 0.001)
                #expect(frame.width >= 129.9 && frame.height >= 129.9)
                #expect(frame.width <= bounds.width + 0.001 && frame.height <= bounds.height + 0.001)
            }
        }
    }

    @Test func roundShapesAreAlwaysSquare() {
        for aspect in WindowAspect.allCases {
            let size = aspect.size(area: 64_000, shape: .circle, freeRatio: 2)
            #expect(size.width == size.height)
        }
        #expect(WindowAspect.free.size(area: 80_000, shape: .rectangle, freeRatio: 2) == CGSize(width: 400, height: 200))
    }
}

@Suite struct DisplayNameTests {
    @Test func tellsTwinsApartByPosition() {
        let left = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        let main = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let above = CGRect(x: 0, y: 1080, width: 1920, height: 1080)
        #expect(DisplayNames.labels(for: [("LG", main), ("LG", left), ("Built-in", above)]) == ["LG (right)", "LG (left)", "Built-in"])
        #expect(DisplayNames.labels(for: [("LG", main), ("LG", above)]) == ["LG (bottom)", "LG (top)"])
        #expect(DisplayNames.labels(for: [("LG", main), ("LG", main)]).count == 2) // mirrored displays
    }
}

@Suite struct MicLevelTests {
    @Test func hearsSpeechThenNoticesSilence() {
        var mic = MicLevel()
        mic.update(decibels: -80, at: 0)
        #expect(mic.verdict == .listening)
        mic.update(decibels: -25, at: 1)
        #expect(mic.verdict == .hearing)
        #expect(mic.level > 0.3)
        mic.update(decibels: -70, at: 2)
        #expect(mic.verdict == .hearing) // a pause between words
        mic.update(decibels: -70, at: 4)
        #expect(mic.verdict == .silent)
        mic.update(decibels: -1, at: 5)
        #expect(mic.verdict == .tooLoud)
    }

    /// Syllables of a voice over the noise of a room, at the loudness laptops report.
    private func listen(voice: Double?, room: Double, seconds: Double = 4) -> (bars: [Double], last: MicLevel) {
        var mic = MicLevel(), bars: [Double] = []
        for tick in 0..<Int((seconds + 2) * 94) {
            let time = Double(tick) / 94, talking = time > 2 && sin(time * 2 * .pi * 4) > 0 // four syllables a second
            mic.update(decibels: talking ? voice ?? room : room, at: time)
            if time > 2 { bars.append(mic.bars[0]) }
        }
        return (bars, mic)
    }

    @Test(arguments: [(-45.0, -58.0), (-38, -55), (-36, -47), (-26, -55)])
    func barsMoveClearlyWithAVoice(voice: Double, room: Double) {
        let heard = listen(voice: voice, room: room)
        #expect(heard.bars.max()! - heard.bars.min()! > 0.35)
        #expect(heard.last.verdict == .hearing)
    }

    @Test(arguments: [-70.0, -58, -47])
    func barsRestWhenNobodyTalks(room: Double) {
        let quiet = listen(voice: nil, room: room)
        #expect(quiet.bars.max()! < 0.05)
        #expect(quiet.last.verdict == .silent)
    }

    @Test func louderVoicesMakeTallerBars() {
        let peaks = [-48.0, -40, -32, -24].map { listen(voice: $0, room: -58).bars.max()! }
        #expect(peaks == peaks.sorted() && Set(peaks).count == 4)
    }

    @Test func survivesDigitalSilence() {
        var mic = MicLevel()
        for t in 0..<5 { mic.update(decibels: -.infinity, at: Double(t)) }
        #expect(mic.level == 0)
        #expect(mic.verdict == .silent)
    }
}

@Suite struct ShortcutTests {
    @Test func readsLikeAMacShortcut() {
        #expect(Shortcut(keyCode: 46, modifiers: [.control, .option, .shift, .command], characters: "m").display == "⌃⌥⇧⌘M")
        #expect(Shortcut(keyCode: 49, modifiers: .command, characters: " ").display == "⌘Space")
    }

    @Test func refusesPlainTyping() {
        #expect(!Shortcut(keyCode: 46, modifiers: [], characters: "m").isUsable)
        #expect(!Shortcut(keyCode: 46, modifiers: .shift, characters: "M").isUsable)
        #expect(Shortcut(keyCode: 96, modifiers: [], characters: nil).isUsable) // F5
    }

    @Test func survivesSaving() throws {
        let shortcut = Shortcut(keyCode: 46, modifiers: [.option, .command], characters: "m")
        #expect(try JSONDecoder().decode(Shortcut.self, from: JSONEncoder().encode(shortcut)) == shortcut)
    }
}

@Suite struct SnapTests {
    @Test func framesThePhotoLikeAnInstantPrint() throws {
        let photo = cornerImage(width: 200, height: 100)
        let out = try #require(SnapRenderer.render(photo: photo, frame: .instant, strokes: []))
        #expect(out.width == 224 && out.height == 156)
        let plain = try #require(SnapRenderer.render(photo: photo, frame: .plain, strokes: []))
        #expect(corners(plain) == "RGBW")
    }

    @Test func drawsMarkerLinesWhereTheyWereMade() throws {
        let line = Stroke(points: [CGPoint(x: 0, y: 0.125), CGPoint(x: 0.5, y: 0.125), CGPoint(x: 1, y: 0.125)],
                          color: RGBA(hex: 0x0000FF), width: 0.1)
        let out = try #require(SnapRenderer.render(photo: cornerImage(), frame: .plain, strokes: [line]))
        #expect(corners(out) == "BBBW") // the top edge is now blue; the bottom is unchanged
    }

    @Test(arguments: SnapFrame.allCases)
    func longCaptionsStillFit(frame: SnapFrame) throws {
        let photo = cornerImage(width: 400, height: 300)
        let without = try #require(SnapRenderer.render(photo: photo, frame: frame))
        let with = try #require(SnapRenderer.render(photo: photo, frame: frame, caption: String(repeating: "Sunday ", count: 20)))
        #expect(with.width == without.width && with.height == without.height)
        #expect(with.dataProvider?.data != without.dataProvider?.data)
    }

    @Test func namesFilesByDate() {
        #expect(SnapRenderer.fileName(for: Date(timeIntervalSince1970: 0), timeZone: TimeZone(identifier: "UTC")!) == "Snap 1970-01-01 at 00.00.00.png")
    }
}

struct PanningTests {
    let camera = CGSize(width: 1920, height: 1080)

    @Test func aRoundWindowCanBePannedWithoutZoom() throws {
        let circle = CGSize(width: 288, height: 288)
        #expect(FeedGeometry().slack(source: camera, in: circle).width == 112)
        #expect(FeedGeometry().slack(source: camera, in: circle).height == 0)
        let moved = try #require(FeedGeometry().scrolled(by: CGSize(width: -56, height: 30), source: camera, in: circle))
        #expect(moved.pan == CGPoint(x: 0.5, y: 0))
    }

    @Test func snapsToTheMiddleOnlyWhenClose() {
        let circle = CGSize(width: 288, height: 288) // 112 points of room to each side
        func snapped(_ x: CGFloat) -> CGFloat { FeedGeometry(pan: CGPoint(x: x, y: 0)).snappedToCenter(within: 7, source: camera, in: circle).pan.x }
        #expect(snapped(0.05) == 0 && snapped(-0.05) == 0)
        #expect(snapped(0.1) == 0.1 && snapped(-1) == -1)
    }

    @Test func zoomingAllTheWayOutCentersThePicture() {
        let aside = FeedGeometry(mirrored: false, zoom: 3, pan: CGPoint(x: -1, y: 0.4))
        #expect(aside.zoomed(to: 1.5).pan == aside.pan)
        for zoom in [1, 0.4] { #expect(aside.zoomed(to: zoom) == FeedGeometry(mirrored: false)) }
    }

    @Test func aFullPictureCannotBePanned() {
        #expect(FeedGeometry().scrolled(by: CGSize(width: 9, height: 9), source: camera, in: CGSize(width: 384, height: 216)) == nil)
    }

    @Test func scrollingMovesThePictureWithTheFingers() throws {
        let window = CGSize(width: 384, height: 216), start = FeedGeometry(zoom: 2)
        let moved = try #require(start.scrolled(by: CGSize(width: 10, height: -6), source: camera, in: window))
        let a = start.layout(source: camera, in: window).center, b = moved.layout(source: camera, in: window).center
        #expect(abs(b.x - a.x - 10) < 0.001 && abs(b.y - a.y + 6) < 0.001)
    }
}

struct StrokeTests {
    @Test func aDrawingStaysOnTheSamePartOfThePhotoInEveryFrame() {
        let photo = CGSize(width: 1920, height: 1080)
        let stroke = Stroke(points: [CGPoint(x: 0.25, y: 0.5)], color: RGBA(hex: 0), width: 0.01)
        for frame in SnapFrame.allCases {
            let rect = SnapRenderer.layout(photo: photo, frame: frame).photo
            let start = stroke.path(in: rect).boundingBox.origin
            #expect(abs(start.x - rect.minX - 480) < 0.1 && abs(start.y - rect.minY - 540) < 0.1)
        }
    }
}

struct UsageTests {
    @Test func turnsThePageOnlyOnANewDay() {
        var usage = Usage(day: "2026-01-01")
        #expect(usage.turnPage(to: "2026-01-02") == nil) // nothing happened, nothing to say
        usage.add(.opened)
        #expect(usage.turnPage(to: "2026-01-02") == nil)
        #expect(usage.turnPage(to: "2026-01-03")?.opened == 1)
        #expect(usage.isEmpty && usage.day == "2026-01-03")
    }

    @Test func sessionStartsWithTheTime() throws {
        let id = try #require(UInt64(UsageEvent.newSession(at: Date(timeIntervalSince1970: 1_790_000_000))))
        #expect(id / 100_000_000 == 1_790_000_000)
    }
}

struct SmallWindowTests {
    @Test(arguments: MirrorShape.allCases)
    func neverSmallerThanTheControlsNeed(shape: MirrorShape) {
        for aspect in WindowAspect.allCases {
            for area in [1.0, 16_900, 82_944] {
                let size = aspect.size(area: area, shape: shape, freeRatio: 2.2)
                #expect(min(size.width, size.height) >= shape.minimumSide - 1, "\(shape) \(aspect) \(area)")
            }
        }
    }

    @Test(arguments: MirrorShape.allCases)
    func theResizeHandleIsInsideTheShape(shape: MirrorShape) {
        for size in [CGSize(width: 200, height: 200), CGSize(width: 384, height: 216), CGSize(width: 216, height: 384)] {
            for radius in [0, 0.5, 1.0] {
                let rect = CGRect(origin: .zero, size: size)
                let handle = shape.handle(in: rect, cornerRadius: radius, inset: 14)
                #expect(shape.path(in: rect, cornerRadius: radius).contains(handle), "\(shape) \(size)")
                #expect(handle.x > size.width / 2 && handle.y > size.height / 2)
            }
        }
    }
}

