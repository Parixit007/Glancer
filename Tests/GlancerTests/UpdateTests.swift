import AppKit
import CryptoKit
@testable import Glancer
import GlancerCore
import Testing

extension AppTests { @MainActor struct UpdateTests {
    private static let key = Curve25519.Signing.PrivateKey()
    private var publicKey: String { Self.key.publicKey.rawRepresentation.base64EncodedString() }

    private func release(_ version: String, files: Bool = true) -> Data {
        let zip = "Glancer-\(version).zip", base = "https://example.com/"
        let assets = files ? #"{"name": "\#(zip)", "browser_download_url": "\#(base)\#(zip)"}, {"name": "\#(zip).sig", "browser_download_url": "\#(base)\#(zip).sig"}"# : ""
        return Data(#"{"tag_name": "v\#(version)", "html_url": "\#(base)new", "assets": [\#(assets)]}"#.utf8)
    }

    private func make(_ answer: @escaping () throws -> Data?, now: @escaping () -> Date = Date.init) -> (Updater, Preferences, () -> [String]) {
        useEmptySettings()
        final class Log { var announced: [String] = [] }
        let log = Log(), preferences = Preferences()
        let updater = Updater(preferences: preferences, source: UpdateSource(latest: URL(string: "https://example.com/latest")!, key: publicKey),
                              installer: UpdateInstaller(app: URL(fileURLWithPath: "/nowhere/Glancer.app"), identifier: "x", version: AppVersion("1.0.0")!),
                              now: now) { _ in try answer() }
        updater.announce = { log.announced.append($0.version.description) }
        return (updater, preferences, { log.announced })
    }

    // MARK: Looking

    @Test func announcesANewVersionUntilItIsPutOff() async {
        var version = "1.0.1"
        let (updater, _, announced) = make { release(version) }
        await updater.look(asked: false)
        #expect(updater.available?.version == AppVersion("1.0.1") && announced() == ["1.0.1"])
        updater.putOff()
        await updater.look(asked: false)
        #expect(announced() == ["1.0.1"] && updater.available != nil, "it stays in the menu, but doesn't come back by itself")
        version = "1.1.0"
        await updater.look(asked: false)
        #expect(announced() == ["1.0.1", "1.1.0"], "the next one is new again")
    }

    @Test(arguments: ["1.0.0", "0.9.9"]) func sameOrOlderVersionsAreNoNews(version: String) async {
        let (updater, _, announced) = make { release(version) }
        await updater.look(asked: false)
        #expect(updater.available == nil && announced().isEmpty && updater.state == .idle)
        await updater.look(asked: true)
        #expect(updater.state == .upToDate)
    }

    @Test func nothingPublishedYetIsNotAnError() async {
        let (updater, preferences, _) = make { nil }
        await updater.look(asked: true)
        #expect(updater.state == .upToDate && preferences.lastUpdateCheck != nil)
    }

    @Test func beingOfflineIsOnlyMentionedWhenAsked() async {
        let (updater, preferences, _) = make { throw URLError(.notConnectedToInternet) }
        await updater.look(asked: false)
        #expect(updater.state == .idle && preferences.lastUpdateCheck == nil, "so it tries again soon")
        await updater.look(asked: true)
        guard case .failed = updater.state else { Issue.record("no message"); return }
    }

    @Test func looksOnceADay() async {
        var time = Date(timeIntervalSince1970: 1_800_000_000)
        let (updater, _, _) = make({ nil }, now: { time })
        #expect(updater.isDue)
        await updater.look(asked: false)
        #expect(!updater.isDue)
        time += 23 * 3600; #expect(!updater.isDue)
        time += 2 * 3600; #expect(updater.isDue)
        time -= 10 * 86_400; #expect(updater.isDue, "the clock was turned back")
    }

    @Test func unsavedSnapsStopAnUpdate() async {
        let (updater, _, _) = make { release("1.0.1") }
        await updater.look(asked: false)
        updater.mayQuit = { false }
        updater.quit = { Issue.record("it must not quit") }
        await updater.install()
        #expect(updater.state == .idle)
    }

    @Test func saysSoWhenItCannotReplaceItself() async {
        let (updater, _, _) = make { release("1.0.1") }
        await updater.look(asked: false)
        updater.quit = { Issue.record("it must not quit") }
        await updater.install()
        #expect(updater.state == .failed(UpdateProblem.wrongPlace.message))
    }

    @Test func theAnnouncementWaitsForTheMirrorToClose() async {
        let app = await TestApp { $0.presentation = .window }
        app.coordinator.open()
        app.delegate.updater.announce(Release(github: release("1.0.1"))!)
        await app.settle(0.3)
        #expect(app.delegate.updateWindow == nil)
        app.coordinator.close()
        #expect(await app.until { app.delegate.updateWindow?.isVisible == true })
        #expect(app.delegate.updateWindow?.isKeyWindow == false, "it must not take the keyboard")
        app.delegate.updateWindow?.close()
        await app.finish()
    }

    // MARK: Installing

    private func run(_ tool: String, _ arguments: String...) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardError = nil
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0)
    }

    /// A tiny signed app that only looks like Glancer.
    private func app(in folder: URL, version: String, identifier: String = "test.glancer") throws -> URL {
        let app = folder.appendingPathComponent("Glancer.app"), contents = app.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(atPath: "/usr/bin/true", toPath: contents.appendingPathComponent("MacOS/Glancer").path)
        let info: NSDictionary = ["CFBundleIdentifier": identifier, "CFBundleShortVersionString": version, "CFBundleExecutable": "Glancer", "CFBundlePackageType": "APPL"]
        try info.write(to: contents.appendingPathComponent("Info.plist"))
        try run("/usr/bin/codesign", "--force", "--sign", "-", app.path)
        return app
    }

    enum Trick: CaseIterable { case none, strangersKey, changedZip, brokenSeal, oldVersionNewNumber, notNewer, otherApp }

    @Test(arguments: Trick.allCases) func installsOnlyGenuineNewerVersions(trick: Trick) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("GlancerUpdate-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let installed = try app(in: folder.appendingPathComponent("Applications"), version: "1.0.0")
        let said = trick == .notNewer ? "1.0.0" : "1.0.1"
        let new = try app(in: folder.appendingPathComponent("new"), version: trick == .oldVersionNewNumber ? "0.9.0" : said,
                          identifier: trick == .otherApp ? "someone.else" : "test.glancer")
        if trick == .brokenSeal { try Data("x".utf8).write(to: new.appendingPathComponent("Contents/MacOS/extra")) }
        let zip = folder.appendingPathComponent("update.zip")
        try run("/usr/bin/ditto", "-c", "-k", "--keepParent", new.path, zip.path)
        var archive = try Data(contentsOf: zip)
        let signer = trick == .strangersKey ? Curve25519.Signing.PrivateKey() : Self.key
        let signature = Data(try signer.signature(for: archive).base64EncodedString().utf8)
        if trick == .changedZip { archive[archive.count / 2] ^= 1 }

        let installer = UpdateInstaller(app: installed, identifier: "test.glancer", version: AppVersion("1.0.0")!)
        try installer.checkPlace()
        func version() -> String? { NSDictionary(contentsOf: installed.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String }
        let update = { try installer.unpack(archive, signature: signature, version: AppVersion(said)!, key: publicKey) }
        switch trick {
        case .none:
            try installer.replace(with: update())
            #expect(version() == "1.0.1")
            try run("/usr/bin/codesign", "--verify", "--strict", installed.path)
            #expect(try FileManager.default.contentsOfDirectory(atPath: installed.deletingLastPathComponent().path) == ["Glancer.app"], "nothing is left lying around")
        case .strangersKey, .changedZip:
            #expect(throws: UpdateProblem.notSigned) { try update() }
        default:
            #expect(throws: UpdateProblem.damaged) { try update() }
        }
        if trick != .none { #expect(version() == "1.0.0") }
    }

    @Test func refusesToRunFromADiskImageOrAHiddenCopy() {
        for path in ["/private/var/folders/x/AppTranslocation/1/d/Glancer.app", "/System/Applications/Glancer.app", "/tmp/Glancer"] {
            let installer = UpdateInstaller(app: URL(fileURLWithPath: path), identifier: "x", version: AppVersion("1")!)
            #expect(throws: UpdateProblem.wrongPlace) { try installer.checkPlace() }
        }
    }
} }
