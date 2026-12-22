import CryptoKit
import Foundation
import GlancerCore
import Testing

struct ReleaseTests {
    @Test func versionsCompareByNumber() throws {
        let sorted = try ["0.9", "1", "1.0.1", "1.9", "1.10", "2.0.0"].map { try #require(AppVersion($0)) }
        #expect(sorted == sorted.sorted())
        #expect(AppVersion("v1.2.0") == AppVersion("1.2"))
        #expect(AppVersion("1.2")! >= AppVersion("1.2.0")!)
    }

    @Test(arguments: ["", "v", "1.2-beta", "1..2", "1.2.", "latest", "1.2.3.4.5", "-1.2", "１.2", "99999999999999999999"])
    func oddVersionsAreIgnored(text: String) { #expect(AppVersion(text) == nil) }

    private func answer(tag: String = "v1.1.0", flags: String = #""draft": false, "prerelease": false,"#, files: [String]) -> Data {
        let assets = files.map { #"{"name": "\#($0)", "browser_download_url": "https://github.com/a/b/releases/download/\#(tag)/\#($0)", "size": 1}"# }
        return Data(#"{"tag_name": "\#(tag)", "html_url": "https://github.com/a/b/releases/tag/\#(tag)", \#(flags) "assets": [\#(assets.joined(separator: ","))]}"#.utf8)
    }

    @Test func readsWhatGitHubSays() throws {
        let release = try #require(Release(github: answer(files: ["Glancer-1.1.0.dmg", "Glancer-1.1.0.sha256", "Glancer-1.1.0.zip", "Glancer-1.1.0.zip.sig"])))
        #expect(release.version == AppVersion("1.1.0") && release.canInstall)
        #expect(release.archive?.lastPathComponent == "Glancer-1.1.0.zip")
        #expect(release.signature?.lastPathComponent == "Glancer-1.1.0.zip.sig")
    }

    @Test func withoutASignatureItCannotBeInstalled() throws {
        #expect(try #require(Release(github: answer(files: ["Glancer-1.1.0.zip"]))).canInstall == false)
        #expect(try #require(Release(github: answer(files: []))).canInstall == false)
    }

    @Test func unfinishedReleasesAndNonsenseAreIgnored() {
        #expect(Release(github: answer(flags: #""draft": true,"#, files: [])) == nil)
        #expect(Release(github: answer(flags: #""prerelease": true,"#, files: [])) == nil)
        #expect(Release(github: answer(tag: "nightly", files: [])) == nil)
        #expect(Release(github: Data("<html>".utf8)) == nil)
        #expect(Release(github: Data()) == nil)
    }

    @Test func onlyTheRightSignatureCounts() throws {
        let key = Curve25519.Signing.PrivateKey(), stranger = Curve25519.Signing.PrivateKey(), archive = Data("the app".utf8)
        let publicKey = key.publicKey.rawRepresentation.base64EncodedString()
        func signed(by key: Curve25519.Signing.PrivateKey) throws -> Data { Data(try key.signature(for: archive).base64EncodedString().utf8) }
        #expect(UpdateSignature.isValid(try signed(by: key) + Data("\n".utf8), for: archive, key: publicKey))
        #expect(!UpdateSignature.isValid(try signed(by: stranger), for: archive, key: publicKey))
        #expect(!UpdateSignature.isValid(try signed(by: key), for: Data("another app".utf8), key: publicKey))
        #expect(!UpdateSignature.isValid(Data(), for: archive, key: publicKey))
        #expect(!UpdateSignature.isValid(try signed(by: key), for: archive, key: ""))
    }
}
