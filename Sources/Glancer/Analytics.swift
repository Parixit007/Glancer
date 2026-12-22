import Foundation
import GlancerCore

/// Anonymous counts: how many people use Glancer, on which versions, and which features.
///
/// Off unless the person says yes, and impossible unless the app was built with a key (see CONTRIBUTING.md).
/// Times, pictures, sound, device names and anything else about the person are never included.
@MainActor
final class Analytics {
    nonisolated static let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development"

    private let preferences: Preferences
    private let key: String
    private let server: URL?
    private let now: () -> Date
    private let send: (URLRequest) -> Void
    private let session: String

    /// The key this copy was built with. `GLANCER_ANALYTICS_KEY=A-DEV-0` sends to localhost:3000 instead.
    nonisolated static var builtInKey: String {
        ProcessInfo.processInfo.environment["GLANCER_ANALYTICS_KEY"]
            ?? Bundle.main.object(forInfoDictionaryKey: "GlancerAnalyticsKey") as? String ?? ""
    }

    init(preferences: Preferences, key: String = Analytics.builtInKey, now: @escaping () -> Date = Date.init,
         send: @escaping (URLRequest) -> Void = Analytics.post) {
        self.preferences = preferences
        self.key = key
        self.now = now
        self.send = send
        server = UsageEvent.server(for: key)
        session = UsageEvent.newSession(at: now())
    }

    /// Whether this copy can send anything at all.
    var isAvailable: Bool { server != nil }
    private var isOn: Bool { isAvailable && preferences.shareUsage == true }

    /// Call once, when the app starts.
    func started() {
        guard isOn else { return }
        reportFinishedDay()
        report("app_started")
    }

    func setSharing(_ on: Bool) {
        guard on != preferences.shareUsage else { return }
        preferences.shareUsage = on
        preferences.usage = nil // counts nobody agreed to share aren't kept
        guard isOn, !preferences.countedFirstUse else { return }
        preferences.countedFirstUse = true
        report("first_use")
    }

    func count(_ action: Usage.Action) {
        guard isOn else { return }
        reportFinishedDay()
        var usage = preferences.usage ?? Usage(day: Usage.day(of: now()))
        usage.add(action)
        preferences.usage = usage
    }

    /// What a day's report looks like, with this Mac's own values. Shown to people before they decide.
    var example: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        var usage = preferences.usage ?? Usage(day: "")
        if usage.isEmpty { usage.add(.opened) }
        return (try? encoder.encode(event("daily_use", daily(usage)))).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    private func reportFinishedDay() {
        guard var usage = preferences.usage, let finished = usage.turnPage(to: Usage.day(of: now())) else { return }
        preferences.usage = usage
        report("daily_use", daily(finished))
    }

    private func daily(_ usage: Usage) -> [String: UsageEvent.Value] {
        [
            "opened": .number(usage.opened),
            "snaps": .number(usage.snapped),
            "reactions": .number(usage.reacted),
            "mirror": .text(preferences.presentation.rawValue),
            "shape": .text(preferences.presentation == .window ? preferences.shape.rawValue : "none"),
            "mic_check": .text(preferences.micCheck ? "on" : "off"),
        ]
    }

    private func event(_ name: String, _ props: [String: UsageEvent.Value]) -> UsageEvent {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        #if arch(arm64)
        let chip = "Apple silicon"
        #else
        let chip = "Intel"
        #endif
        return UsageEvent(name, at: now(), session: session, system: .init(
            osVersion: "\(os.majorVersion).\(os.minorVersion)", locale: Locale.current.language.languageCode?.identifier(.alpha2) ?? "",
            appVersion: Self.appVersion, deviceModel: chip), props: props)
    }

    private func report(_ name: String, _ props: [String: UsageEvent.Value] = [:]) {
        guard isOn, let server, let body = try? JSONEncoder().encode([event(name, props)]) else { return }
        var request = URLRequest(url: server, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "App-Key")
        request.setValue("Glancer/\(Self.appVersion)", forHTTPHeaderField: "User-Agent")
        send(request)
    }

    /// Sent once and forgotten: a lost count matters less than retrying behind someone's back.
    nonisolated static func post(_ request: URLRequest) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        let session = URLSession(configuration: configuration)
        session.dataTask(with: request).resume()
        session.finishTasksAndInvalidate()
    }
}
