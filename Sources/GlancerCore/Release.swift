import CryptoKit
import Foundation

/// A version such as 1.2.3. Compared by number, so 1.10 is newer than 1.9.
public struct AppVersion: Comparable, CustomStringConvertible, Sendable {
    private let parts: [Int]

    /// Accepts "1.2.3" and "v1.2.3". Anything else, such as "1.2-beta", isn't offered to people.
    public init?(_ text: String) {
        let numbers = (text.hasPrefix("v") ? String(text.dropFirst()) : text).split(separator: ".", omittingEmptySubsequences: false)
        parts = numbers.compactMap { $0.allSatisfy { ("0"..."9").contains($0) } ? Int($0) : nil }
        guard !parts.isEmpty, parts.count == numbers.count, parts.count <= 4 else { return nil }
    }

    public var description: String { parts.map(String.init).joined(separator: ".") }

    private func padded(to count: Int) -> [Int] { parts + Array(repeating: 0, count: max(0, count - parts.count)) }
    public static func == (a: AppVersion, b: AppVersion) -> Bool { a.padded(to: 4) == b.padded(to: 4) }
    public static func < (a: AppVersion, b: AppVersion) -> Bool { a.padded(to: 4).lexicographicallyPrecedes(b.padded(to: 4)) }
}

/// A published version of Glancer, as GitHub describes it.
public struct Release: Equatable, Sendable {
    public let version: AppVersion
    /// What's new, for people to read.
    public let page: URL
    /// The zipped app and its signature. Without both, it can only be downloaded by hand.
    public let archive: URL?
    public let signature: URL?

    public var canInstall: Bool { archive != nil && signature != nil }

    /// Reads the answer of `https://api.github.com/repos/<owner>/<name>/releases/latest`.
    public init?(github data: Data) {
        struct Answer: Decodable {
            struct Asset: Decodable { let name: String, browser_download_url: URL }
            let tag_name: String, html_url: URL, draft: Bool?, prerelease: Bool?, assets: [Asset]
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data), answer.draft != true, answer.prerelease != true,
              let version = AppVersion(answer.tag_name) else { return nil }
        self.version = version
        page = answer.html_url
        let zip = "Glancer-\(version).zip"
        func file(_ name: String) -> URL? {
            answer.assets.first { $0.name == name && ["https", "file"].contains($0.browser_download_url.scheme) }?.browser_download_url
        }
        archive = file(zip)
        signature = file(zip + ".sig")
    }
}

/// Proves that an update comes from whoever holds Glancer's private key, even if someone else got into the GitHub account.
public enum UpdateSignature {
    /// - Parameters:
    ///   - signature: What `scripts/sign-update.swift` wrote: base64 text.
    ///   - key: The public key from Info.plist, also base64.
    public static func isValid(_ signature: Data, for archive: Data, key: String) -> Bool {
        guard let bytes = decode(String(decoding: signature, as: UTF8.self)), let raw = decode(key),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw) else { return false }
        return key.isValidSignature(bytes, for: archive)
    }

    private static func decode(_ text: String) -> Data? { Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)) }
}
