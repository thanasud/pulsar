import Foundation

/// The one sentence a finished session ends on: what it brought, read from the wearer's own log and pulse.
///
/// One line, the most telling one. It names what was measured and never promises an effect a single session cannot
/// show; a weaker day is said plainly and without blame.
///
/// Analysis migration required: no. A readout, nothing is stored.
public enum SessionTakeaway: Equatable, Sendable {
    /// The first strength session in the log.
    case firstStrength
    /// The first strength session after a longer break, in days.
    case back(days: Int)
    /// More weight than ever on one exercise, and on how many others.
    case best(exercise: String, more: Int)
    /// More than last time on `up` of `compared` exercises.
    case stronger(up: Int, compared: Int)
    /// Everything as last time.
    case held
    /// Mostly less than last time.
    case lighter
    /// Nothing to compare with: the sets done.
    case sets(Int)
    /// An endurance session that was mostly easy.
    case easyMinutes(Int)
    /// A session with a real share of hard minutes.
    case hardMinutes(Int)
    /// An endurance session between the two.
    case steadyMinutes(Int)
    /// Time alone, when the pulse says too little.
    case minutes(Int)

    /// A break from this many days on is worth a welcome.
    public static let breakDays = 14

    /// - Parameters:
    ///   - daysSinceLast: days since the strength session before this one, nil when there is none.
    ///   - bests: exercises that beat everything logged before, best first.
    ///   - compared: exercises with an earlier session; `up` and `down` of them moved.
    public static func strength(daysSinceLast: Int?, bests: [String], up: Int, down: Int, compared: Int,
                                sets: Int) -> SessionTakeaway? {
        guard sets > 0 else { return nil }
        guard let daysSinceLast else { return .firstStrength }
        if daysSinceLast >= breakDays { return .back(days: daysSinceLast) }
        if let first = bests.first { return .best(exercise: first, more: bests.count - 1) }
        guard compared > 0 else { return .sets(sets) }
        if up > 0, up >= down { return .stronger(up: up, compared: compared) }
        if up == 0, down == 0 { return .held }
        return .lighter
    }

    /// - Parameters:
    ///   - seconds: the session's active seconds.
    ///   - zoneSeconds: seconds in the five heart-rate zones; empty without a pulse.
    ///   - endurance: whether easy minutes of this activity build endurance; a yoga session's do not say so.
    public static func cardio(seconds: Double, zoneSeconds: [Double], endurance: Bool) -> SessionTakeaway? {
        let minutes = Int((seconds / 60).rounded())
        // A recording this short was started by mistake.
        guard minutes >= 5 else { return nil }
        let covered = zoneSeconds.reduce(0, +)
        // Below half of the session the pulse does not speak for it.
        guard zoneSeconds.count == 5, covered >= seconds * 0.5, covered >= 300 else { return .minutes(minutes) }
        let easy = zoneSeconds[0] + zoneSeconds[1], hard = zoneSeconds[3] + zoneSeconds[4]
        if hard >= 600 || (hard >= 300 && hard >= covered * 0.25) { return .hardMinutes(Int((hard / 60).rounded())) }
        guard endurance else { return .minutes(minutes) }
        return easy >= covered * 0.7 ? .easyMinutes(minutes) : .steadyMinutes(minutes)
    }
}
