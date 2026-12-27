import Foundation

/// Heart-rate recovery after workouts over time (wave 2, package W2-4): each session the recovery engine
/// (`HeartRateRecovery`, #516) could measure, as the drop in the first minute after it ended, and the typical drop
/// over the most recent sessions beside the sessions before them. Facts only: how far the pulse fell, on how many
/// sessions. No fitness verdict is drawn from it; the Lab instrument (`FitnessInstruments.pulseRecovery`) has not
/// passed its check. Pure and computed on read, nothing stored. Analysis migration required: no.
public enum HeartRateRecoveryHistory {
    /// The sessions the recent figure rests on at most.
    public static let recentCount = 10
    /// Sessions a figure needs at least before it is named.
    public static let minimumCount = 3

    /// One measured session.
    public struct Session: Equatable, Sendable, Codable {
        public let startTs: Int
        /// Its local day key.
        public let day: String
        public let sport: String
        /// The pulse as the session ended.
        public let endHR: Int
        /// How far it fell in the first minute and in the first two, nil without a reading then.
        public let dropOneMinute: Int?
        public let dropTwoMinutes: Int?

        public init(startTs: Int, day: String, sport: String, endHR: Int, dropOneMinute: Int?, dropTwoMinutes: Int?) {
            self.startTs = startTs; self.day = day; self.sport = sport; self.endHR = endHR
            self.dropOneMinute = dropOneMinute; self.dropTwoMinutes = dropTwoMinutes
        }

        /// From the engine's result, whose `after1Minute` and `after2Minutes` already ARE the drops (the end pulse minus
        /// the reading then; the workout page prints them as "−24"). Subtracting them from the end pulse again turned a
        /// 31-beat fall into "130", the reading itself (seen with the demo pulse, 2026-12-18).
        public init?(startTs: Int, day: String, sport: String, result: HeartRateRecovery.Result) {
            let one = result.after1Minute
            let two = result.after2Minutes
            guard one != nil || two != nil else { return nil }
            self.init(startTs: startTs, day: day, sport: sport, endHR: result.endHR, dropOneMinute: one,
                      dropTwoMinutes: two)
        }
    }

    public struct Summary: Equatable, Sendable, Codable {
        /// Every measured session, newest first.
        public let sessions: [Session]
        /// The median first-minute drop over the newest `recentCount` sessions that have one, and how many.
        public let recentDrop: Int?
        public let recentCount: Int
        /// The same over the sessions before those, nil with fewer than `minimumCount`.
        public let earlierDrop: Int?
        public let earlierCount: Int
    }

    public static func summarize(_ sessions: [Session]) -> Summary {
        let newestFirst = sessions.sorted { $0.startTs > $1.startTs }
        let drops = newestFirst.compactMap(\.dropOneMinute)
        let recent = Array(drops.prefix(recentCount))
        let earlier = Array(drops.dropFirst(recentCount).prefix(recentCount))
        func typical(_ v: [Int]) -> Int? {
            guard v.count >= minimumCount else { return nil }
            let s = v.sorted(), m = s.count / 2
            return s.count % 2 == 1 ? s[m] : Int((Double(s[m - 1] + s[m]) / 2).rounded())
        }
        return Summary(sessions: newestFirst, recentDrop: typical(recent), recentCount: recent.count,
                       earlierDrop: typical(earlier), earlierCount: earlier.count)
    }
}
