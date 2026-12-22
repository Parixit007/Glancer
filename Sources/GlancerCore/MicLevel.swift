import Foundation

/// Turns raw decibel readings into something a person can read at a glance.
public struct MicLevel: Equatable, Sendable {
    public enum Verdict: Equatable, Sendable { case listening, silent, hearing, tooLoud }

    /// 0...1, smoothed for display. 0 is the room without anyone talking, 1 a loud voice.
    public private(set) var level: Double = 0
    /// The meter's bars, from the middle outwards. Each follows the one before it, so a voice ripples through them.
    public private(set) var bars = [Double](repeating: 0, count: 4)
    public private(set) var verdict: Verdict = .listening
    /// What the room sounds like between words. Fans and streets differ, so it is measured.
    private var room = MicLevel.quietest
    private var lastHeard: TimeInterval?
    private var started: TimeInterval?
    private var updated: TimeInterval?

    public init() {}

    /// Speech at a normal distance lands around -50...-20 dBFS.
    static let quietest = -65.0, noisiest = -45.0, loud = -24.0, speech = -42.0, clipping = -3.0
    static let patience: TimeInterval = 2.5

    /// Where a reading sits between the room and a loud voice.
    static func normalized(_ decibels: Double, room: Double) -> Double {
        guard decibels.isFinite else { return 0 }
        let bottom = room + 4
        // The curve gives soft voices more of the meter than they would get on a straight scale.
        return pow(min(max((decibels - bottom) / (loud - bottom), 0), 1), 0.6)
    }

    public mutating func update(decibels: Double, at time: TimeInterval) {
        if started == nil {
            started = time
            // Someone may be talking already, so the first reading only counts as the room if it is quiet.
            if decibels.isFinite { room = min(max(decibels, Self.quietest), -52) }
        }
        // Microphones report at different speeds, so everything is measured in seconds, not in readings.
        let step = min(max(time - (updated ?? time - 0.02), 0), 0.25)
        updated = time
        func share(_ seconds: Double) -> Double { 1 - exp(-step / seconds) }

        if decibels.isFinite {
            // Pauses show the room at once. It drifts up slowly, so that talking isn't taken for noise.
            let reading = min(max(decibels, Self.quietest), Self.noisiest)
            room = reading < room ? room + (reading - room) * share(0.1) : min(reading, room + 4 * step)
        }

        let target = Self.normalized(decibels, room: room)
        // Jump up quickly, fall a little slower, so short words stay visible.
        level += (target - level) * share(target > level ? 0.015 : 0.075)
        bars[0] = level
        for bar in 1..<bars.count { bars[bar] += (bars[bar - 1] - bars[bar]) * share(0.03) }

        let isSpeech = decibels.isFinite && (decibels >= Self.speech || decibels >= max(room + 12, -54))
        if isSpeech { lastHeard = time }
        if decibels.isFinite, decibels >= Self.clipping {
            verdict = .tooLoud
        } else if let lastHeard, time - lastHeard < Self.patience {
            verdict = .hearing
        } else if time - (lastHeard ?? started ?? time) >= Self.patience {
            verdict = .silent
        } else {
            verdict = .listening
        }
    }
}
