// Signs updates, so that Glancer installs only those made by whoever holds the private key.
//
//   swift scripts/sign-update.swift new-key          makes a key, once. Keep a copy of the file somewhere safe!
//   swift scripts/sign-update.swift <Glancer.zip>    writes <Glancer.zip>.sig. scripts/package.sh does this.
//   swift scripts/sign-update.swift try <file.zip>   signs with a throwaway key and prints its public half. For scripts/try-update.sh.
//
// The private key is read from GLANCER_UPDATE_KEY, or else from ~/.glancer-update-key. It must never be in the repository.
import CryptoKit
import Foundation

func stop(_ message: String) -> Never { FileHandle.standardError.write(Data((message + "\n").utf8)); exit(1) }

let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".glancer-update-key")
let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let info = NSDictionary(contentsOf: project.appendingPathComponent("Support/Info.plist"))

func privateKey() -> Curve25519.Signing.PrivateKey {
    let given = ProcessInfo.processInfo.environment["GLANCER_UPDATE_KEY"].flatMap { $0.isEmpty ? nil : $0 }
    guard let text = given ?? (try? String(contentsOf: file, encoding: .utf8)) else {
        stop("There is no update key. Set GLANCER_UPDATE_KEY, or make one: swift scripts/sign-update.swift new-key")
    }
    guard let raw = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
          let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw) else { stop("The update key is damaged.") }
    return key
}

switch CommandLine.arguments.dropFirst().first {
case "new-key":
    guard !FileManager.default.fileExists(atPath: file.path) else {
        stop("\(file.path) exists already. Copies of Glancer that people have would refuse updates signed with another key.")
    }
    let key = Curve25519.Signing.PrivateKey()
    guard FileManager.default.createFile(atPath: file.path, contents: Data(key.rawRepresentation.base64EncodedString().utf8),
                                         attributes: [.posixPermissions: 0o600]) else { stop("Can't write \(file.path)") }
    print("Private key: \(file.path)\nPublic key, for GlancerUpdateKey in Support/Info.plist: \(key.publicKey.rawRepresentation.base64EncodedString())")
case "try"? where CommandLine.arguments.count > 2:
    let key = Curve25519.Signing.PrivateKey(), archive = URL(fileURLWithPath: CommandLine.arguments[2])
    guard let data = try? Data(contentsOf: archive), let signature = try? key.signature(for: data),
          (try? Data(signature.base64EncodedString().utf8).write(to: archive.appendingPathExtension("sig"))) != nil else { stop("Can't sign \(archive.path)") }
    print(key.publicKey.rawRepresentation.base64EncodedString())
case let path?:
    let key = privateKey(), archive = URL(fileURLWithPath: path)
    guard key.publicKey.rawRepresentation.base64EncodedString() == info?["GlancerUpdateKey"] as? String else {
        stop("This key doesn't belong to GlancerUpdateKey in Support/Info.plist, so Glancer would refuse the update.")
    }
    do {
        let signature = try key.signature(for: Data(contentsOf: archive))
        try Data(signature.base64EncodedString().utf8).write(to: archive.appendingPathExtension("sig"))
    } catch { stop("Can't sign \(path): \(error.localizedDescription)") }
case nil:
    stop("Usage: swift scripts/sign-update.swift new-key | <Glancer.zip>")
}
