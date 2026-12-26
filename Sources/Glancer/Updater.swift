import AppKit
import GlancerCore
import Security

/// Looks for new versions on GitHub, and installs one when the person asks for it.
///
/// Looking sends nothing about the person or the Mac. Nothing is downloaded before they click Install.
@MainActor
final class Updater: ObservableObject {
    enum State: Equatable { case idle, checking, upToDate, installing, failed(String) }

    @Published private(set) var state = State.idle
    /// A version newer than this one, if there is one.
    @Published private(set) var available: Release?

    /// Told about a new version that the person hasn't seen or put off yet.
    var announce: (Release) -> Void = { _ in }
    /// Asked before Glancer closes, so that unsaved Snaps aren't lost.
    var mayQuit: () -> Bool = { true }
    /// Quits Glancer. It opens again by itself.
    var quit: () -> Void = {}

    private let preferences: Preferences
    private let source: UpdateSource?
    private let installer: UpdateInstaller
    private let load: (URL) async throws -> Data?
    private let now: () -> Date
    private var timer: Timer?

    init(preferences: Preferences, source: UpdateSource? = .current, installer: UpdateInstaller = .current,
         now: @escaping () -> Date = Date.init, load: @escaping (URL) async throws -> Data? = Updater.download) {
        self.preferences = preferences
        self.source = source
        self.installer = installer
        self.now = now
        self.load = load
    }

    /// False for copies without a key to check updates with.
    var isAvailable: Bool { source != nil }

    // MARK: Looking

    /// Looks shortly after launch and then once a day, also when the Mac sleeps in between.
    func start() {
        guard isAvailable else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.lookIfDue() }
        timer = Timer.scheduledTimer(withTimeInterval: 1800, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.lookIfDue() }
        }
    }

    private func lookIfDue() {
        guard preferences.looksForUpdates, isDue else { return }
        Task { await look(asked: false) }
    }

    /// Also due when the clock was turned back.
    var isDue: Bool {
        guard let last = preferences.lastUpdateCheck else { return true }
        return !(0..<86_400).contains(now().timeIntervalSince(last))
    }

    /// - Parameter asked: Whether the person pressed the button. Only then do problems get a message.
    func look(asked: Bool) async {
        guard let source, state != .checking, state != .installing else { return }
        state = .checking
        do {
            // GitHub answers "not found" for as long as nothing has been published.
            let release = try await load(source.latest).flatMap(Release.init(github:))
            preferences.lastUpdateCheck = now()
            available = release.flatMap { $0.version > installer.version ? $0 : nil }
            state = available == nil && asked ? .upToDate : .idle
            if !asked, let available, preferences.dismissedUpdate != available.version.description { announce(available) }
        } catch {
            state = asked ? .failed("GitHub can't be reached. Try again later.") : .idle
        }
    }

    /// "Later": this version isn't announced again, but stays in the menu and in Settings.
    func putOff() {
        preferences.dismissedUpdate = available?.version.description
        if case .failed = state { state = .idle }
    }

    // MARK: Installing

    func install() async {
        guard let source, let release = available, state != .installing else { return }
        guard let archiveURL = release.archive, let signatureURL = release.signature else {
            NSWorkspace.shared.open(release.page)
            return
        }
        guard mayQuit() else { return }
        state = .installing
        do {
            try installer.checkPlace()
            guard let archive = try await load(archiveURL), let signature = try await load(signatureURL) else { throw UpdateProblem.damaged }
            let installer = installer
            try await Task.detached(priority: .userInitiated) {
                let new = try installer.unpack(archive, signature: signature, version: release.version, key: source.key)
                try installer.replace(with: new)
            }.value
            try installer.openAgainAfterQuitting()
            quit()
        } catch {
            state = .failed((error as? UpdateProblem)?.message ?? "The update couldn't be installed: \(error.localizedDescription)")
        }
    }

    /// nil when the server says there is no such file.
    nonisolated static func download(_ url: URL) async throws -> Data? {
        let settings = URLSessionConfiguration.ephemeral // no cookies, nothing kept on disk
        settings.timeoutIntervalForRequest = 30
        settings.httpAdditionalHeaders = ["User-Agent": "Glancer"] // GitHub refuses requests without a name
        let session = URLSession(configuration: settings)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(from: url)
        if let status = (response as? HTTPURLResponse)?.statusCode {
            if status == 404 { return nil }
            guard status == 200 else { throw URLError(.badServerResponse) }
        }
        return data
    }
}

/// Where updates come from, and the key they must be signed with. Both are in Info.plist.
struct UpdateSource {
    let latest: URL
    let key: String

    /// `GLANCER_UPDATES=file:///path/latest.json` tries out a pretend release. Its signature is checked like any other.
    static var current: UpdateSource? {
        guard let key = Bundle.main.object(forInfoDictionaryKey: "GlancerUpdateKey") as? String, !key.isEmpty,
              let repository = Bundle.main.object(forInfoDictionaryKey: "GlancerRepository") as? String, !repository.isEmpty else { return nil }
        if let pretend = ProcessInfo.processInfo.environment["GLANCER_UPDATES"].flatMap(URL.init(string:)) { return UpdateSource(latest: pretend, key: key) }
        guard !DeveloperOptions.isDemo else { return nil }
        return URL(string: "https://api.github.com/repos/\(repository)/releases/latest").map { UpdateSource(latest: $0, key: key) }
    }
}

enum UpdateProblem: Error, Equatable {
    case wrongPlace, notSigned, damaged

    var message: String {
        switch self {
        case .wrongPlace: "Glancer can't replace itself here. Move it to your Applications folder, open it from there and try again."
        case .notSigned: "This update isn't signed by Glancer's maker, so it wasn't installed."
        case .damaged: "The update is damaged, so it wasn't installed. Try again later."
        }
    }
}

/// Swaps the app on disk for a newer one, after checking it. The old one stays until the new one is ready.
struct UpdateInstaller: Sendable {
    let app: URL
    let identifier: String
    let version: AppVersion

    static var current: UpdateInstaller {
        UpdateInstaller(app: Bundle.main.bundleURL, identifier: Bundle.main.bundleIdentifier ?? "",
                        version: AppVersion(Analytics.appVersion) ?? AppVersion("0")!)
    }

    /// An app opened straight from the disk image or the Downloads folder can't be replaced.
    func checkPlace() throws {
        let isMoved = app.path.contains("/AppTranslocation/") // macOS runs new downloads from a hidden, read-only copy
        guard app.pathExtension == "app", !isMoved, FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path),
              FileManager.default.isWritableFile(atPath: app.path) else { throw UpdateProblem.wrongPlace }
    }

    /// Checks the signature first, so nothing from a stranger is ever unpacked.
    /// - Returns: The new app, in a temporary folder on the same disk as the old one.
    func unpack(_ archive: Data, signature: Data, version expected: AppVersion, key: String) throws -> URL {
        guard UpdateSignature.isValid(signature, for: archive, key: key) else { throw UpdateProblem.notSigned }
        let folder = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        do {
            let zip = folder.appendingPathComponent("update.zip"), unpacked = folder.appendingPathComponent("unpacked")
            try archive.write(to: zip)
            let ditto = Process()
            ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            ditto.arguments = ["-x", "-k", zip.path, unpacked.path]
            try ditto.run()
            ditto.waitUntilExit()
            let new = unpacked.appendingPathComponent("Glancer.app")
            // Read from the file: Bundle remembers what it saw before.
            guard ditto.terminationStatus == 0,
                  let info = NSDictionary(contentsOf: new.appendingPathComponent("Contents/Info.plist")),
                  info["CFBundleIdentifier"] as? String == identifier,
                  // An old version that was signed once must not come back under a new number.
                  let found = (info["CFBundleShortVersionString"] as? String).flatMap(AppVersion.init), found == expected, found > version,
                  Self.isIntact(new) else { throw UpdateProblem.damaged }
            return new
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    func replace(with new: URL) throws {
        _ = try FileManager.default.replaceItemAt(app, withItemAt: new, options: .usingNewMetadataOnly)
        try? FileManager.default.removeItem(at: new.deletingLastPathComponent().deletingLastPathComponent())
    }

    /// Waits for process $1 to finish, because only one Glancer can run at a time, and then opens the app at $2.
    /// For a moment after that, macOS can still think the old one is running and refuse, so it tries more than once.
    static let reopenScript = #"while /bin/kill -0 "$1" 2>/dev/null; do /bin/sleep 0.2; done; for try in 1 2 3 4 5 6 7 8 9 10; do /bin/sleep 0.3; /usr/bin/open "$2" && exit; done"#

    func openAgainAfterQuitting() throws {
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = ["-c", Self.reopenScript, "glancer", String(ProcessInfo.processInfo.processIdentifier), app.path]
        try helper.run()
    }

    private static func isIntact(_ app: URL) -> Bool {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate), nil) == errSecSuccess
    }
}
