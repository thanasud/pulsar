import Foundation

// MARK: - Training Studio: triathlon and duathlon (science.md topics 40 to 44)
//
// A multisport race is one goal with several legs. This file holds what the format fixes (distances, how a week is
// shared between the sports, the lengths a build aims for, the taper) and the one rule that keeps a run on the day of
// the ride it follows. `PlanSolverMultisport.swift` turns it into a week.
//
// The shares and lengths are planning targets of NOOP unless a source is named beside them.
//
// Analysis migration required: no. Planning, not derived values.

/// What a race of several sports asks for. Kept on a `.race` goal whose `family` is nil.
public struct StudioMultisport: Codable, Equatable, Hashable, Sendable {
    public enum Format: String, Codable, CaseIterable, Sendable {
        case triSprint, triOlympic, triHalf, triFull, duSprint, duStandard

        public var isTriathlon: Bool { self != .duSprint && self != .duStandard }
    }

    /// One part of the race.
    public struct Leg: Equatable, Hashable, Sendable {
        public let family: PlannedDay.Family
        public let distanceM: Double
    }

    public var format: Format
    /// The sport the wearer calls their weak side. Nil: the week is shared by the format alone.
    public var weakLeg: PlannedDay.Family?

    public init(format: Format, weakLeg: PlannedDay.Family? = nil) {
        self.format = format
        self.weakLeg = weakLeg.flatMap { w in format.families.contains(w) ? w : nil }
    }
}

extension StudioMultisport.Format {
    typealias Leg = StudioMultisport.Leg

    /// The legs in race order (World Triathlon and Ironman distances; the duathlon's second run is a leg of its own).
    public var legs: [StudioMultisport.Leg] {
        switch self {
        case .triSprint: return [Leg(family: .swimming, distanceM: 750), Leg(family: .cycling, distanceM: 20_000),
                                 Leg(family: .running, distanceM: 5_000)]
        case .triOlympic: return [Leg(family: .swimming, distanceM: 1_500), Leg(family: .cycling, distanceM: 40_000),
                                  Leg(family: .running, distanceM: 10_000)]
        case .triHalf: return [Leg(family: .swimming, distanceM: 1_900), Leg(family: .cycling, distanceM: 90_000),
                               Leg(family: .running, distanceM: 21_097.5)]
        case .triFull: return [Leg(family: .swimming, distanceM: 3_800), Leg(family: .cycling, distanceM: 180_000),
                               Leg(family: .running, distanceM: 42_195)]
        case .duSprint: return [Leg(family: .running, distanceM: 5_000), Leg(family: .cycling, distanceM: 20_000),
                                Leg(family: .running, distanceM: 2_500)]
        case .duStandard: return [Leg(family: .running, distanceM: 10_000), Leg(family: .cycling, distanceM: 40_000),
                                  Leg(family: .running, distanceM: 5_000)]
        }
    }

    /// The sports of the race, each once, in race order.
    public var families: [PlannedDay.Family] { isTriathlon ? [.swimming, .cycling, .running] : [.running, .cycling] }

    public var distanceM: Double { legs.reduce(0) { $0 + $1.distanceM } }

    /// How the week's training time is shared. Recreational athletes on the Olympic distance spent 28 % of it swimming,
    /// 44 % riding and 28 % running (Falk Neto 2021, science.md topic 40); the longer races lean on the ride because
    /// the race does. NOOP assumption.
    var baseShares: [PlannedDay.Family: Double] {
        switch self {
        case .triSprint, .triOlympic: return [.swimming: 0.20, .cycling: 0.45, .running: 0.35]
        case .triHalf, .triFull: return [.swimming: 0.15, .cycling: 0.55, .running: 0.30]
        case .duSprint, .duStandard: return [.cycling: 0.50, .running: 0.50]
        }
    }

    /// Minutes of the biggest week a build aims for. NOOP assumption, between the 6 to 9 hours recreational Olympic
    /// athletes train (Falk Neto 2021) and the 12.9 hours of amateurs before a full distance (Esteve-Lanao 2017).
    var peakWeekMinutes: Int {
        switch self {
        case .triSprint, .duSprint: return 300
        case .triOlympic, .duStandard: return 420
        case .triHalf: return 600
        case .triFull: return 780
        }
    }

    /// The longest session of each sport a build aims for, minutes. NOOP assumption.
    func longestMinutes(_ family: PlannedDay.Family) -> Int {
        let row: (swim: Int, ride: Int, run: Int)
        switch self {
        case .triSprint, .duSprint: row = (45, 75, 45)
        case .triOlympic, .duStandard: row = (60, 120, 75)
        case .triHalf: row = (70, 180, 105)
        case .triFull: row = (90, 300, 150)
        }
        switch family {
        case .swimming: return row.swim
        case .cycling: return row.ride
        default: return row.run
        }
    }

    /// Minutes of the run straight after the long ride at the end of the build. NOOP assumption: the uneven first part
    /// of the run lasts some hundred metres (Weich 2022, topic 41), so a short run practises it.
    var brickMinutes: Int {
        switch self {
        case .triSprint, .duSprint: return 15
        case .triOlympic, .duStandard: return 20
        case .triHalf: return 30
        case .triFull: return 40
        }
    }

    /// Days of the taper: about two weeks suit swimmers, riders and runners best (Bosquet 2007, topic 4); how the short
    /// and the full distance differ is an NOOP assumption.
    var taperDays: ClosedRange<Int> {
        switch self {
        case .triSprint, .duSprint, .triOlympic, .duStandard: return 7...10
        case .triHalf: return 10...14
        case .triFull: return 14...21
        }
    }

    /// The stored English name in a plan's title, worded by the app when shown (like "Half marathon").
    public var englishName: String {
        switch self {
        case .triSprint: return "Sprint triathlon"
        case .triOlympic: return "Olympic triathlon"
        case .triHalf: return "Half distance triathlon"   // i18n: ignore stored title, worded by the app
        case .triFull: return "Full distance triathlon"   // i18n: ignore stored title, worded by the app
        case .duSprint: return "Sprint duathlon"
        case .duStandard: return "Standard duathlon"
        }
    }

    /// Minutes both changes take together. NOOP assumption, used to block the calendar and in the finishing time.
    public var transitionMinutes: Int {
        switch self {
        case .triSprint, .duSprint: return 4
        case .triOlympic, .duStandard: return 5
        case .triHalf: return 8
        case .triFull: return 15
        }
    }
}

extension StudioMultisport {
    /// How much more of the week the weak side gets before the shares are brought back to one. NOOP assumption.
    static let weakLift = 1.35

    /// The share of the week's training time each sport gets, summing to one.
    public var shares: [PlannedDay.Family: Double] {
        var out = format.baseShares
        if let weakLeg, let now = out[weakLeg] { out[weakLeg] = now * Self.weakLift }
        let sum = out.values.reduce(0, +)
        return out.mapValues { $0 / sum }
    }
}

extension StudioGoal {
    /// The sports the goal is trained in: its own, or the legs of a race of several sports.
    public var families: [PlannedDay.Family] {
        if let multisport { return multisport.format.families }
        return isEndurance ? [family ?? .running] : []
    }

    /// The taper the goal's race gets, by format for a race of several sports.
    func taperDays(profile: AthleteProfile) -> ClosedRange<Int> {
        if let multisport { return multisport.format.taperDays }
        return StudioConstants.taperDays(raceMinutes: SolverContent.raceMinutes(goal: self, profile: profile),
                                         family: family ?? .running)
    }
}

// MARK: - A session that directly follows another

/// A run straight off the bike, and the parts of a race day, belong to the session before them. Whoever moves the ride
/// moves the run with it; without its ride the run is an ordinary easy run.
public enum StudioChain {
    /// The week with every follower on the day of the session it follows, starting when that one ends. A follower whose
    /// session is gone stands on its own.
    static func joined(_ week: [StudioSession]) -> [StudioSession] {
        guard week.contains(where: { $0.brickAfter != nil }) else { return week }
        var out = week
        // Race legs follow each other: twice is enough for the longest chain there is (three legs).
        for _ in 0..<2 {
            for i in out.indices {
                guard let id = out[i].brickAfter else { continue }
                guard id != out[i].id, let before = out.first(where: { $0.id == id }) else {
                    out[i] = alone(out[i])
                    continue
                }
                out[i].weekday = before.weekday
                out[i].startMinute = before.startMinute.map { min($0 + before.minutes, 24 * 60 - 1) }
            }
        }
        return out
    }

    /// The session without the one it followed.
    static func alone(_ s: StudioSession) -> StudioSession {
        guard s.brickAfter != nil else { return s }
        var out = s
        out.brickAfter = nil
        if StudioSessionTitle.match(s) == .offTheBike { out.title = StudioSessionTitle.easy.english(s.family) }
        return out
    }

    /// The sessions that follow `id`, directly or through another, in order.
    public static func followers(of id: String, in week: [StudioSession]) -> [StudioSession] {
        var out: [StudioSession] = [], last = id
        while out.count < 4, let next = week.first(where: { $0.brickAfter == last && $0.id != id }),
              !out.contains(where: { $0.id == next.id }) {
            out.append(next); last = next.id
        }
        return out
    }

    /// Whether two sessions are parts of one chain, so no rule about the time between sessions applies to them.
    static func linked(_ a: StudioSession, _ b: StudioSession) -> Bool {
        guard a.weekday == b.weekday, a.brickAfter != nil || b.brickAfter != nil else { return false }
        return a.brickAfter == b.id || b.brickAfter == a.id || (a.isRace && b.isRace)
    }
}
