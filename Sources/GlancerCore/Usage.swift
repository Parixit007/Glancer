import Foundation

/// How often Glancer was used on one day. This is all that is ever counted.
public struct Usage: Codable, Equatable, Sendable {
    public enum Action: Sendable { case opened, snapped, reacted }

    public private(set) var day: String
    public private(set) var opened = 0
    public private(set) var snapped = 0
    public private(set) var reacted = 0

    public init(day: String) { self.day = day }

    public var isEmpty: Bool { opened + snapped + reacted == 0 }

    public mutating func add(_ action: Action) {
        switch action {
        case .opened: opened += 1
        case .snapped: snapped += 1
        case .reacted: reacted += 1
        }
    }

    /// Starts counting `today` afresh. Returns the day before, if there is anything to report.
    public mutating func turnPage(to today: String) -> Usage? {
        guard today != day else { return nil }
        let finished = self
        self = Usage(day: today)
        return finished.isEmpty ? nil : finished
    }

    /// The day at the person's own clock, such as "2026-01-31".
    public static func day(of date: Date, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

/// One event, in the format of Aptabase's `/api/v0/events`.
public struct UsageEvent: Encodable, Sendable {
    public enum Value: Encodable, Equatable, Sendable {
        case text(String), number(Int)
        public func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case let .text(text): try container.encode(text)
            case let .number(number): try container.encode(number)
            }
        }
    }

    public struct System: Encodable, Equatable, Sendable {
        public var osName = "macOS"
        public var osVersion: String
        public var locale: String
        public var appVersion: String
        /// "Apple silicon" or "Intel", not the exact Mac.
        public var deviceModel: String
        public var isDebug = false
        public var sdkVersion = "glancer@1"

        public init(osVersion: String, locale: String, appVersion: String, deviceModel: String) {
            self.osVersion = osVersion
            self.locale = locale
            self.appVersion = appVersion
            self.deviceModel = deviceModel
        }
    }

    public var timestamp: String
    public var sessionId: String
    public var eventName: String
    public var systemProps: System
    public var props: [String: Value]

    public init(_ name: String, at date: Date, session: String, system: System, props: [String: Value] = [:]) {
        eventName = name
        timestamp = ISO8601DateFormatter().string(from: date)
        sessionId = session
        systemProps = system
        self.props = props
    }

    /// A random number for this run of the app, starting with the time, as Aptabase expects.
    public static func newSession(at date: Date) -> String {
        String(UInt64(date.timeIntervalSince1970) * 100_000_000 + UInt64.random(in: 0..<100_000_000))
    }

    /// The server that belongs to an app key such as "A-EU-1234567890", or nil if it isn't one.
    public static func server(for key: String) -> URL? {
        let parts = key.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "A", !parts[2].isEmpty else { return nil }
        switch parts[1] {
        case "EU": return URL(string: "https://eu.aptabase.com/api/v0/events")
        case "US": return URL(string: "https://us.aptabase.com/api/v0/events")
        case "DEV": return URL(string: "http://localhost:3000/api/v0/events")
        default: return nil
        }
    }
}
