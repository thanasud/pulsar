import Foundation

/// How the rest timer behaves (plan S5.6). One JSON setting; the defaults are exactly what the timer did before it.
///
/// The lengths stay where they were (the exercise's own rest, `training.defaultRestSeconds`,
/// `training.warmupRestSeconds`), and so do the switches for sound and vibration (`training.timerSound`,
/// `training.timerHaptics`): this adds what those could not say.
public struct RestTimerRules: Codable, Equatable, Sendable {
    public static let settingsKey = "training.restRules"

    public enum Sound: String, Codable, CaseIterable, Sendable { case standard, soft, bell }

    /// Keep counting after zero, so a longer rest shows how much longer it is.
    public var countPastZero: Bool
    public var sound: Sound
    /// Seconds between two members of a superset, for walking to the next machine. Zero starts no timer.
    public var betweenSupersetMembersS: Int

    public init(countPastZero: Bool = false, sound: Sound = .standard, betweenSupersetMembersS: Int = 0) {
        self.countPastZero = countPastZero
        self.sound = sound
        self.betweenSupersetMembersS = min(300, max(0, betweenSupersetMembersS))
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(countPastZero: try c.decodeIfPresent(Bool.self, forKey: .countPastZero) ?? false,
                  sound: (try? c.decodeIfPresent(Sound.self, forKey: .sound)) ?? .standard,
                  betweenSupersetMembersS: try c.decodeIfPresent(Int.self, forKey: .betweenSupersetMembersS) ?? 0)
    }

    public static func decode(_ raw: String?) -> RestTimerRules {
        raw.flatMap { $0.data(using: .utf8) }.flatMap { try? JSONDecoder().decode(RestTimerRules.self, from: $0) }
            ?? RestTimerRules()
    }

    public func encode() -> String {
        (try? JSONEncoder().encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    /// What a rest timer reads: the seconds left, and once it is over the seconds past zero when the wearer wants them.
    public func reading(_ timer: WorkoutTimerState, now: Int) -> (remaining: Int, over: Int) {
        let remaining = WorkoutTimerCoordinator.remaining(timer, now: now)
        guard countPastZero, timer.kind != .timedSet, timer.pausedRemainingSeconds == nil, remaining == 0 else {
            return (remaining, 0)
        }
        return (0, max(0, now - timer.endsAtTs))
    }
}
