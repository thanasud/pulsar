import Foundation

// MARK: - Training Studio: "Your week"
//
// The week in one look (round-2 plan B.4.2): how many of the planned training days happened, whether that is a good
// week (80 % counts, never all-or-nothing; Scott & Nowlis 2013 on range goals), the two sentences of the week review
// and what comes first next week. Then the one weekly question (B.2.3): too much, about right, too little. Its answer
// becomes an offer for the coming days, one tap like every offer of the living plan, never applied silently.
//
// Analysis migration required: no. Worked out when shown from the plan and the recorded days; the answer is the
// wearer's input.

public struct StudioWeekRecap: Equatable, Sendable {
    /// The plan week this recap is about.
    public var weekIndex: Int
    /// Days of that week with a recorded session, at most `planned`.
    public var done: Int
    /// Days the plan had sessions on.
    public var planned: Int
    /// The low end of the week's range: every key day, four in five of the planned days, at least one.
    public var lowerBound: Int
    public var review: WeekReview.Review
    /// The first session of the week after it, and that week's phase.
    public var next: StudioSessionRecap.Next?
    public var nextPhase: StudioPhase.Kind?
    /// Whether the weekly question is asked: not before a taper, a race week, a lighter week or a comeback week, where
    /// the plan already decides the load.
    public var asks: Bool

    /// The share of planned days that makes a good week (owner, round 2).
    public static let goodShare = 0.8
    /// The hour on the week's last day from which the recap shows, and the days of the next week it stays.
    public static let showsFromHour = 17
    public static let staysDays = 3

    /// Whether the week reached its range.
    public var good: Bool { done >= lowerBound }

    /// The week the recap is about on `today` at `minuteOfDay`: the current week from 17:00 on its last day, the week
    /// before during the first three days of a new week. Nil otherwise, before the plan or after its end.
    public static func showing(plan: StudioPlan, today: String, minuteOfDay: Int) -> Int? {
        guard let days = StudioDay.days(from: plan.startDay, to: today), days >= 0 else { return nil }
        let current = days / 7, into = days % 7
        if into == 6, minuteOfDay >= showsFromHour * 60, current < plan.totalWeeks { return current }
        if into < staysDays, current >= 1, current - 1 < plan.totalWeeks { return current - 1 }
        return nil
    }

    /// The recap of week `weekIndex` with `doneDays` days that had a recorded session. Nil for a week without planned
    /// days or outside the plan.
    public static func make(plan: StudioPlan, weekIndex: Int, doneDays: Int, today: String) -> StudioWeekRecap? {
        guard let review = PlanAdaptation.weekReview(plan: plan, weekIndex: weekIndex, doneDays: doneDays, today: today)
        else { return nil }
        let days = plan.datedWeek(weekIndex).filter { PlanAdaptation.counts($0.session) }
        let planned = Set(days.map(\.day)).count
        let keyDays = Set(days.filter { $0.session.isKey }.map(\.day)).count
        let lower = max(1, min(planned, max(keyDays, Int((goodShare * Double(planned)).rounded(.down)))))
        let nextIndex = weekIndex + 1
        var next: StudioSessionRecap.Next?
        if nextIndex < plan.totalWeeks,
           let first = plan.datedWeek(nextIndex).first(where: { PlanAdaptation.counts($0.session) }) {
            next = .init(day: first.day, session: first.session)
        }
        return StudioWeekRecap(weekIndex: weekIndex, done: min(doneDays, planned), planned: planned, lowerBound: lower,
                               review: review, next: next,
                               nextPhase: nextIndex < plan.totalWeeks ? plan.phase(ofWeek: nextIndex)?.phase.kind : nil,
                               asks: PlanFeedback.asksWeekQuestion(plan: plan, week: nextIndex))
    }
}

/// What the wearer's answers change in the plan, always as an offer.
public enum PlanFeedback {

    /// The weekly answer: the week felt too much, about right, or too little.
    public enum WeekAnswer: Int, Codable, CaseIterable, Sendable {
        case tooLittle = -1, aboutRight = 0, tooMuch = 1
    }

    /// The reason codes of a week-answer offer, for the sentence under it.
    public enum Because: String, Codable, CaseIterable, Sendable {
        case weekTooMuch, weekTooLittle
        // The answers of `PlanFeedback.swift`.
        case wearerFeltRough, wearerSaidHurts, wearerSaidTooLong, wearerSaidTooShort, wearerChose, byFeel, stepsHeld
    }

    /// Whether week `week` may be changed by the weekly answer: it exists, is not a lighter week, not in a taper,
    /// race or easy-weeks phase, and holds no session the plan already made lighter (a comeback or a deload).
    public static func asksWeekQuestion(plan: StudioPlan, week: Int) -> Bool {
        guard week >= 0, week < plan.totalWeeks, !plan.isLighterWeek(week) else { return false }
        if let kind = plan.phase(ofWeek: week)?.phase.kind, [.taper, .race, .recovery].contains(kind) { return false }
        return !plan.week(week).contains { s in
            s.reasons.contains(.recoveryDay) || s.reasons.contains(.deload) || s.reasons.contains(.taper)
        }
    }

    /// The offer for week `week` from the weekly answer, touching only days from `today` on. Nil for "about right",
    /// for a week the question is not asked about, and when nothing would change.
    ///
    /// - Too much: easy endurance sessions about `feedbackVolumeStep` shorter (`PlanAdaptation.compress`, which keeps
    ///   warm-up, cool-down and work floors and never touches intensity); strength sessions lose working sets,
    ///   accessories only, until those days hold at most 90 % of their sets or the accessories are down to one set
    ///   each. Every session keeps its main lift whole.
    /// - Too little: easy endurance sessions grow by `feedbackVolumeStep`, never past the validator's growth caps
    ///   (`StudioGrowthCaps`: the week over the last four, the session over the longest) nor the day's available
    ///   minutes; one accessory per strength session gets one more set (the validator then holds every region at its
    ///   ceiling, as for any taken offer).
    public static func weekAnswerOffer(plan: StudioPlan, week: Int, answer: WeekAnswer, today: String,
                                       profile: AthleteProfile? = nil) -> StudioOffer? {
        guard answer != .aboutRight, asksWeekQuestion(plan: plan, week: week) else { return nil }
        let open = PlanAdaptation.grouped(plan.datedWeek(week).filter { $0.day >= today })
        guard !open.isEmpty else { return nil }
        let after: [(String, [StudioSession])]
        switch answer {
        case .tooMuch: after = lighter(open)
        case .tooLittle: after = more(open, plan: plan, week: week, today: today, profile: profile)
        case .aboutRight: return nil
        }
        var changes: [String: [StudioSession]] = [:]
        for ((day, old), (_, new)) in zip(open, after) where new != old { changes[day] = new }
        guard !changes.isEmpty else { return nil }
        let because: Because = answer == .tooMuch ? .weekTooMuch : .weekTooLittle
        return StudioOffer(id: "weekAnswer:\(plan.id):\(week)", kind: .nextWeek, day: plan.weekStart(week),
                           because: [because.rawValue], changes: changes,
                           values: ["percent": "\(Int((StudioConstants.feedbackVolumeStep * 100).rounded()))"])
    }

    // MARK: Too much

    private static func lighter(_ days: [(String, [StudioSession])]) -> [(String, [StudioSession])] {
        let share = 1 - StudioConstants.feedbackVolumeStep
        var out = days.map { day, group in
            (day, group.map { s -> StudioSession in
                guard PlanAdaptation.isEasy(s), s.family != .strength, s.family != .mobility,
                      case .endurance = s.content else { return s }
                return PlanAdaptation.compress(s, toMinutes: Int((Double(s.minutes) * share).rounded(.down)))
            })
        }
        // Strength: working sets off the accessories only (the session's last exercises first, up to two rounds),
        // never a main exercise of any session (decision 11, S33), at least one set per exercise.
        let total = out.flatMap(\.1).reduce(0) { $0 + workingSets($1) }
        var excess = total - Int((Double(total) * share).rounded(.down))
        for _ in 0..<2 where excess > 0 {
            for d in out.indices where excess > 0 {
                for i in out[d].1.indices where excess > 0 {
                    let s = out[d].1[i]
                    guard PlanAdaptation.movable(s), case .strength(var st) = s.content else { continue }
                    for e in st.exercises.indices.reversed() where excess > 0 {
                        let main = e == 0 || PlanAdaptation.isMainExercise(st.exercises[e])
                        if main { continue }
                        guard let last = st.exercises[e].sets.lastIndex(where: { $0.kind != .warmup }),
                              st.exercises[e].sets.filter({ $0.kind != .warmup }).count > 1 else { continue }
                        st.exercises[e].sets.remove(at: last)
                        excess -= 1
                    }
                    var changed = s
                    changed.content = .strength(st)
                    out[d].1[i] = changed
                }
            }
        }
        return out
    }

    private static func workingSets(_ s: StudioSession) -> Int {
        guard PlanAdaptation.movable(s), case .strength(let st) = s.content else { return 0 }
        return st.exercises.reduce(0) { $0 + $1.sets.filter { $0.kind != .warmup }.count }
    }

    // MARK: Too little

    private static func more(_ days: [(String, [StudioSession])], plan: StudioPlan, week: Int, today: String,
                             profile: AthleteProfile?) -> [(String, [StudioSession])] {
        let previous = PlanStart.weeksBefore(week, in: plan).map { plan.week($0) }
        let ahead = max(0, StudioDay.days(from: today, to: plan.weekStart(week)) ?? 0)
        let minutes = { (s: StudioSession) in StudioDuration.minutes(s, profile: profile) }
        // Room left in the week per family under the weekly cap.
        var room: [PlannedDay.Family: Double] = [:]
        for f in Set(plan.week(week).map(\.family)) {
            guard let cap = StudioGrowthCaps.limits(family: f, previous: previous, daysAhead: ahead, profile: profile,
                                                    engine: plan.engineVersion).week
            else { continue }
            let now = plan.week(week).filter { PlanRepair.grows($0) && $0.family == f }.map(minutes).reduce(0, +)
            room[f] = max(0, cap - now)
        }
        return days.map { day, group in
            let weekday = StudioDay.weekday(day)
            let dayLimit = weekday.flatMap { plan.availability.day($0)?.minutes }.map(Double.init)
            var used = group.filter { !PlanAdaptation.isRest($0) }.map(minutes).reduce(0, +)
            var grownAccessory = false
            let after = group.map { s -> StudioSession in
                switch s.content {
                case .endurance(let e) where PlanAdaptation.isEasy(s) && PlanRepair.grows(s):
                    let now = minutes(s)
                    var target = now * (1 + StudioConstants.feedbackVolumeStep)
                    if let cap = StudioGrowthCaps.limits(family: s.family, previous: previous, daysAhead: ahead,
                                                         profile: profile, engine: plan.engineVersion).session { target = min(target, cap) }
                    if let r = room[s.family] { target = min(target, now + r) }
                    if let dayLimit { target = min(target, now + max(0, dayLimit - used)) }
                    guard target >= now + 1, let grown = grow(s, e, from: now, to: target) else { return s }
                    if room[s.family] != nil { room[s.family]! -= target - now }
                    used += target - now
                    return grown
                case .strength(var st) where PlanAdaptation.movable(s) && !grownAccessory:
                    // One accessory gets one more working set: the last exercise that is not the main one.
                    guard let e = st.exercises.indices.reversed().first(where: {
                              $0 > 0 && !PlanAdaptation.isMainExercise(st.exercises[$0])
                          }),
                          let set = st.exercises[e].sets.last(where: { $0.kind != .warmup }) else { return s }
                    st.exercises[e].sets.append(set)
                    grownAccessory = true
                    var g = s
                    g.content = .strength(st)
                    return g
                default:
                    return s
                }
            }
            return (day, after)
        }
    }

    /// The session with its main steps stretched so it takes `target` minutes instead of `now`.
    static func grow(_ s: StudioSession, _ e: StudioEndurance, from now: Double, to target: Double) -> StudioSession? {
        let pace = PlanAdaptation.pace(e, minutes: s.minutes)
        let main = e.steps.filter(PlanAdaptation.isMain).reduce(0) { $0 + PlanAdaptation.estimate($1, pace) }
        guard main > 0, now > 0 else { return nil }
        let extra = (target - now) * 60 * (e.steps.reduce(0) { $0 + PlanAdaptation.estimate($1, pace) } / (now * 60))
        let f = (main + extra) / main
        var g = s
        g.content = .endurance(StudioEndurance(steps: e.steps.map { PlanAdaptation.isMain($0) ? PlanAdaptation.scaled($0, f) : $0 }))
        g.minutes = Int(target.rounded())
        return g
    }
}

extension StudioFeedback {
    /// The weekly answer about plan week `week`, one per week (answering again replaces it).
    public static func week(planId: String, week: Int, day: String, answer: PlanFeedback.WeekAnswer,
                            createdAt: Int) -> StudioFeedback {
        StudioFeedback(id: "week:\(planId):\(week)", planId: planId, day: day, kind: .week, value: answer.rawValue,
                       createdAt: createdAt)
    }
}
