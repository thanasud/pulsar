import Foundation

// MARK: - Training Studio: what the wearer's answers change (round-2 plan B.2.2 and B.2.4 to B.2.7)
//
// Every answer becomes an offer, never a change by itself (S21). The offers reuse the living plan's own tools: the
// lighter and shorter variants of `PlanAdaptation`, the growth caps of `StudioGrowthCaps`, the one swap check of
// `PlanScheduler`. Thresholds are NOOP choices unless a source is named.
//
// Analysis migration required: no. Offers are computed when shown; answers are the wearer's input.

/// The wearer's answers of the last weeks, summed up when read.
public struct StudioFeedbackSummary: Equatable, Sendable {
    public struct Mean: Equatable, Sendable {
        public var mean: Double
        public var n: Int
    }

    /// Mean feeling per kind over the last `feelingWindowDays`.
    public var feelingByFamily: [PlannedDay.Family: Mean]
    /// Kinds that felt good: mean of +1 or more over two answers or more, best first.
    public var preferred: [PlannedDay.Family]
    /// A kind whose last `roughAnswers` answers within `roughWindowDays` were all rough (−1 or below).
    public var unpleasant: PlannedDay.Family?
    /// Exercises the wearer said they dislike or like; the latest answer per exercise wins.
    public var disliked: Set<String>
    public var liked: Set<String>
    /// The last week answers, newest first (−1 too little, 0 about right, +1 too much).
    public var weekAnswers: [Int]
    private var lengths: [StudioFeedback]

    /// Days a feeling counts toward the mean.
    public static let feelingWindowDays = 42
    /// Rough answers in a row, within this many days, before another kind is offered.
    public static let roughAnswers = 3
    public static let roughWindowDays = 28
    /// Same-direction length answers within `lengthWindowDays` before the length is offered to change.
    public static let lengthAnswers = 2
    public static let lengthWindowDays = 28

    public static func make(_ rows: [StudioFeedback], today: String) -> StudioFeedbackSummary {
        let feelingFrom = StudioDay.add(today, -feelingWindowDays)
        let roughFrom = StudioDay.add(today, -roughWindowDays)
        let feelings = rows.filter { $0.kind == .feeling && $0.day >= feelingFrom && $0.day <= today && $0.family != nil }
            .sorted { ($0.day, $0.createdAt) < ($1.day, $1.createdAt) }
        var byFamily: [PlannedDay.Family: [Int]] = [:]
        for r in feelings { byFamily[r.family!, default: []].append(r.value) }
        let means = byFamily.mapValues { Mean(mean: Double($0.reduce(0, +)) / Double($0.count), n: $0.count) }
        let preferred = means.filter { $0.value.mean >= 1 && $0.value.n >= 2 }
            .sorted { ($0.value.mean, $0.value.n, $1.key.rawValue) > ($1.value.mean, $1.value.n, $0.key.rawValue) }
            .map(\.key)
        let unpleasant = byFamily.keys.sorted { $0.rawValue < $1.rawValue }.first { f in
            let recent = feelings.filter { $0.family == f && $0.day >= roughFrom }.suffix(roughAnswers)
            return recent.count == roughAnswers && recent.allSatisfy { $0.value <= -1 }
        }
        var latest: [String: StudioFeedback] = [:]
        for r in rows where r.kind == .exercise {
            guard let id = r.exerciseId else { continue }
            if let old = latest[id], (old.createdAt, old.day) > (r.createdAt, r.day) { continue }
            latest[id] = r
        }
        let weeks = rows.filter { $0.kind == .week }.sorted { ($0.day, $0.createdAt) > ($1.day, $1.createdAt) }
        return StudioFeedbackSummary(
            feelingByFamily: means, preferred: preferred, unpleasant: unpleasant,
            disliked: Set(latest.values.filter { $0.value < 0 }.compactMap(\.exerciseId)),
            liked: Set(latest.values.filter { $0.value > 0 }.compactMap(\.exerciseId)),
            weekAnswers: Array(weeks.prefix(3).map(\.value)),
            lengths: rows.filter { $0.kind == .length && $0.day >= StudioDay.add(today, -lengthWindowDays) && $0.day <= today })
    }

    /// +1 when a session was said too long `lengthAnswers` times within the window and never too short, −1 the other
    /// way round, nil otherwise (one answer alone only stores).
    public func lengthTrend(sessionId: String) -> Int? {
        let answers = lengths.filter { $0.sessionId == sessionId }.map(\.value)
        guard answers.count >= Self.lengthAnswers else { return nil }
        if answers.allSatisfy({ $0 > 0 }) { return 1 }
        if answers.allSatisfy({ $0 < 0 }) { return -1 }
        return nil
    }

    /// Sessions with a length trend, for the offers to look at.
    public var lengthSessions: [String] { Array(Set(lengths.compactMap(\.sessionId))).sorted() }

    /// Whether the summary holds anything to tell.
    public var isEmpty: Bool {
        feelingByFamily.isEmpty && disliked.isEmpty && liked.isEmpty && weekAnswers.isEmpty && lengths.isEmpty
    }
}

extension StudioFeedback {
    /// "Like it" or "don't like it" for an exercise, one answer per exercise across plans.
    public static func exercise(_ exerciseId: String, planId: String, day: String, likes: Bool,
                                createdAt: Int) -> StudioFeedback {
        StudioFeedback(id: "exercise:\(exerciseId)", planId: planId, day: day, kind: .exercise, exerciseId: exerciseId,
                       value: likes ? 1 : -1, createdAt: createdAt)
    }

    /// A session said too long (+1) or too short (−1).
    public static func length(planId: String, day: String, session: StudioSession, tooLong: Bool,
                              createdAt: Int) -> StudioFeedback {
        StudioFeedback(id: "length:\(planId):\(day):\(session.id)", planId: planId, day: day, kind: .length,
                       sessionId: session.id, family: session.family, value: tooLong ? 1 : -1, createdAt: createdAt)
    }
}

extension StudioPlan {
    /// The plan with an exercise the wearer likes kept in its picks (`setup.wanted`); nothing else changes.
    public func liking(_ exerciseId: String) -> StudioPlan {
        var p = self
        if !p.setup.wanted.contains(exerciseId) { p.setup.wanted.append(exerciseId) }
        p.setup.avoided.remove(exerciseId)
        return p
    }
}

extension PlanFeedback {
    /// Days the sore-spot offer covers, today included (the planner's 14 days, `BodyCare.plannerDays`).
    public static let spareDays = BodyCare.plannerDays
    /// Alternatives `todayChoices` offers at most (Patall 2008: two to four choices; two keep the line short).
    public static let todayChoiceCount = 2

    // MARK: Another kind (B.2.2)

    /// When a kind keeps feeling rough: its easy, non-key sessions of the next seven days become the best liked kind
    /// (walking for running when nothing is liked, cycling while a knee, hip or ankle is spared) with the same minutes
    /// and effort as one steady step. Sessions that serve a goal of that very sport are never moved to another sport;
    /// they are offered by feel instead (pace, heart rate and power targets become effort words; Williams 2008, self-
    /// paced intensity). Key, long and race sessions are never touched. Nil when nothing would change.
    public static func otherKindOffer(plan: StudioPlan, today: String, summary: StudioFeedbackSummary,
                                      bodyCare: [BodyCare.Mark] = [], doneIds: Set<String> = []) -> StudioOffer? {
        guard let rough = summary.unpleasant, let weekIndex = plan.weekIndex(of: today) else { return nil }
        let ownSport = Set(plan.goals.goals.filter { $0.family == rough }.map(\.id))
        let holds = BodyCare.holdsSteps(BodyCare.active(bodyCare, today: today))
        let liked = summary.preferred.first { f in
            f != rough && SolverDemands.isEndurance(f) && f != .hiit && !(holds && [.running, .walking, .hiking].contains(f))
        }
        let other: PlannedDay.Family? = holds ? .cycling : liked ?? (rough == .running ? .walking : nil)
        var changes: [String: [StudioSession]] = [:]
        var moved = false, byFeel = false
        let last = StudioDay.add(today, 6)
        for w in weekIndex...(weekIndex + 1) where w < plan.totalWeeks {
            for (day, group) in PlanAdaptation.grouped(plan.datedWeek(w).filter { $0.day >= today && $0.day <= last }) {
                let after = group.map { s -> StudioSession in
                    guard s.family == rough, !doneIds.contains(s.id), PlanAdaptation.isEasy(s), !s.isRace,
                          !s.reasons.contains(.keyLongSession), case .endurance(let e) = s.content else { return s }
                    if !ownSport.isDisjoint(with: s.serves) || other == nil {
                        let felt = feel(e)
                        guard felt != e else { return s }
                        var f = s
                        f.content = .endurance(felt)
                        byFeel = true
                        return f
                    }
                    moved = true
                    return asKind(other!, s)
                }
                if after != group { changes[day] = after }
            }
        }
        guard !changes.isEmpty else { return nil }
        var values = ["from": rough.rawValue, "count": "\(StudioFeedbackSummary.roughAnswers)"]
        if moved, let other { values["to"] = other.rawValue }
        if let liked, moved, other == liked { values["liked"] = liked.rawValue }
        let because: [Because] = [.wearerFeltRough] + (byFeel ? [.byFeel] : []) + (holds && moved ? [.stepsHeld] : [])
        return StudioOffer(id: "otherKind:\(plan.id):\(rough.rawValue):\(weekIndex)", kind: .otherKind, day: today,
                           because: because.map(\.rawValue), changes: changes, values: values)
    }

    /// The steps with every measured target read as its effort word.
    static func feel(_ e: StudioEndurance) -> StudioEndurance {
        func step(_ s: StudioStep) -> StudioStep {
            var s = s
            if let t = s.target, case .effort = t {} else if let t = s.target { s.target = .effort(t.effort) }
            s.children = s.children.map(step)
            return s
        }
        return StudioEndurance(steps: e.steps.map(step))
    }

    /// The session as another endurance kind: same id, day, minutes and effort, one steady step by feel.
    static func asKind(_ family: PlannedDay.Family, _ s: StudioSession) -> StudioSession {
        var n = s
        n.family = family
        n.title = StudioSessionTitle.easy.english(family)
        n.content = .endurance(StudioEndurance(steps: [
            StudioStep(id: "\(s.id)-steady", role: .steady, length: .seconds(s.minutes * 60),
                       target: .effort(min(s.effort, .steady)))]))
        return n
    }

    // MARK: A sore spot (B.2.5)

    /// The next `spareDays` days without what loads the marked parts: a strength exercise working one of them is
    /// swapped for the best `ExerciseSwap` suggestion that spares it, or left out while another remains; while a knee,
    /// hip or ankle is marked, runs, walks and hikes become rides of the same minutes and effort. Spare, never
    /// diagnose. Nil when nothing loads the parts.
    public static func spareOffer(plan: StudioPlan, today: String, parts: Set<BodyCare.Part>,
                                  library: [TrainingExercise], doneIds: Set<String> = []) -> StudioOffer? {
        guard !parts.isEmpty, let first = plan.weekIndex(of: today) else { return nil }
        let marks = parts.map { BodyCare.Mark(part: $0, until: nil) }
        let steps = BodyCare.holdsSteps(marks)
        let have = plan.setup.equipment.isEmpty ? Set<String>() : Set(plan.setup.equipment.map { $0.lowercased() } + ["bodyweight"])
        let byId = Dictionary(library.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let loads = { (def: TrainingExercise) in
            BodyCare.spares(primaryMuscle: def.primaryMuscleId, secondary: def.secondaryMuscleIds, active: marks)
        }
        let last = StudioDay.add(today, spareDays - 1)
        var changes: [String: [StudioSession]] = [:]
        for w in first..<plan.totalWeeks {
            guard plan.weekStart(w) <= last else { break }
            for (day, group) in PlanAdaptation.grouped(plan.datedWeek(w).filter { $0.day >= today && $0.day <= last }) {
                let after = group.map { s -> StudioSession in
                    guard PlanAdaptation.movable(s), !doneIds.contains(s.id), !s.isRace else { return s }
                    switch s.content {
                    case .strength(var st):
                        var kept: [StudioExercise] = []
                        for ex in st.exercises {
                            guard let def = byId[ex.exerciseId], loads(def) else { kept.append(ex); continue }
                            let swap = ExerciseSwap.suggestions(for: def, library: library, equipment: have,
                                                                held: plan.setup.avoided, limit: 8)
                                .first { !loads($0) && !st.exercises.map(\.exerciseId).contains($0.id) }
                            guard let swap else { continue }
                            var n = ex
                            n.exerciseId = swap.id
                            n.sets = n.sets.map { var set = $0; set.weightKg = nil; return set }
                            n.variant = nil
                            kept.append(n)
                        }
                        guard !kept.isEmpty, kept != st.exercises else { return s }
                        st.exercises = kept
                        var n = s
                        n.content = .strength(st)
                        if !n.reasons.contains(.sparesBodyPart) { n.reasons.append(.sparesBodyPart) }
                        return n
                    case .endurance where steps && [.running, .walking, .hiking].contains(s.family):
                        var n = asKind(.cycling, s)
                        if !n.reasons.contains(.sparesBodyPart) { n.reasons.append(.sparesBodyPart) }
                        return n
                    default:
                        return s
                    }
                }
                if after != group { changes[day] = after }
            }
        }
        guard !changes.isEmpty else { return nil }
        var because: [Because] = [.wearerSaidHurts]
        if steps { because.append(.stepsHeld) }
        return StudioOffer(id: "spare:\(plan.id):\(today)", kind: .spare, day: today, because: because.map(\.rawValue),
                           changes: changes,
                           values: ["parts": parts.map(\.rawValue).sorted().joined(separator: ","), "until": last])
    }

    // MARK: Length (B.2.6)

    /// A session said too long (or too short) twice within four weeks: the same session on every remaining day of
    /// the current block `feedbackVolumeStep` shorter (`PlanAdaptation.compress`, which keeps the main stimulus) or
    /// longer (endurance only, within the growth caps and the day's minutes, as for the weekly answer). Nil after
    /// one answer, in a taper, race or recovery block, or when nothing changes.
    public static func lengthOffer(plan: StudioPlan, sessionId: String, summary: StudioFeedbackSummary,
                                   today: String, profile: AthleteProfile? = nil) -> StudioOffer? {
        guard let trend = summary.lengthTrend(sessionId: sessionId), let now = plan.weekIndex(of: today),
              let current = plan.phase(ofWeek: now),
              ![.taper, .race, .recovery].contains(current.phase.kind) else { return nil }
        let end = now - current.weekInPhase + current.phase.weeks
        var changes: [String: [StudioSession]] = [:]
        var title: String?
        for w in now..<min(end, plan.totalWeeks) where !plan.isLighterWeek(w) {
            let dated = plan.datedWeek(w).filter { $0.day > today }
            for (day, group) in PlanAdaptation.grouped(dated) {
                let after = group.map { s -> StudioSession in
                    guard s.id == sessionId, PlanAdaptation.movable(s) else { return s }
                    title = s.title
                    let share = StudioConstants.feedbackVolumeStep
                    if trend > 0 { return PlanAdaptation.compress(s, toMinutes: Int((Double(s.minutes) * (1 - share)).rounded(.down))) }
                    guard case .endurance(let e) = s.content else { return s }
                    let minutes = Double(StudioDuration.minutes(s, profile: profile))
                    var target = minutes * (1 + share)
                    let previous = PlanStart.weeksBefore(w, in: plan).map { plan.week($0) }
                    let ahead = max(0, StudioDay.days(from: today, to: plan.weekStart(w)) ?? 0)
                    if let cap = StudioGrowthCaps.limits(family: s.family, previous: previous, daysAhead: ahead,
                                                         profile: profile, engine: plan.engineVersion).session { target = min(target, cap) }
                    if let limit = plan.availability.day(s.weekday)?.minutes {
                        let others = group.filter { $0.id != s.id && !PlanAdaptation.isRest($0) }
                            .reduce(0) { $0 + $1.minutes }
                        target = min(target, Double(limit - others))
                    }
                    guard target >= minutes + 1 else { return s }
                    return PlanFeedback.grow(s, e, from: minutes, to: target) ?? s
                }
                if after != group { changes[day] = after }
            }
        }
        guard !changes.isEmpty else { return nil }
        let because: Because = trend > 0 ? .wearerSaidTooLong : .wearerSaidTooShort
        var values = ["percent": "\(Int((StudioConstants.feedbackVolumeStep * 100).rounded()))",
                      "count": "\(StudioFeedbackSummary.lengthAnswers)", "session": sessionId]
        if let title { values["title"] = title }
        return StudioOffer(id: "length:\(plan.id):\(sessionId):\(now)", kind: .length, day: today,
                           because: [because.rawValue], changes: changes, values: values)
    }

    // MARK: Choose today's session (B.2.7)

    /// Up to `todayChoiceCount` later sessions of this week the wearer may do today instead, each as a swap offer:
    /// the chosen session comes to today, today's open sessions go to its day. Each must pass the one swap check
    /// (`PlanAdaptation.exchange`) both ways, so hard-day spacing, heavy legs before a key run and sport days hold.
    /// Order follows the morning advice: easy or rest puts the lightest first, push the key sessions, steady the plan.
    public static func todayChoices(plan: StudioPlan, today: String, advice: MorningAdviceLevel? = nil,
                                    doneIds: Set<String> = [], busy: [String: [ClosedRange<Int>]] = [:],
                                    library: [String: TrainingExercise] = [:]) -> [StudioOffer] {
        guard let weekIndex = plan.weekIndex(of: today) else { return [] }
        let dated = plan.datedWeek(weekIndex)
        let todays = dated.filter { $0.day == today }.map(\.session)
        guard !todays.contains(where: { doneIds.contains($0.id) }) else { return [] }
        let open = todays.filter { PlanAdaptation.movable($0) && $0.family != .mobility }
        var candidates = dated.filter { d in
            d.day > today && PlanAdaptation.movable(d.session) && d.session.family != .mobility
                && !doneIds.contains(d.session.id) && !d.session.isRace
                && !open.contains(where: { $0.content == d.session.content && $0.family == d.session.family })
        }
        switch advice {
        case .easy?, .rest?:
            candidates.sort { ($0.session.effort, $0.day) < ($1.session.effort, $1.day) }
        case .push?:
            candidates.sort { ($0.session.isKey ? 0 : 1, $0.day) < ($1.session.isKey ? 0 : 1, $1.day) }
        default:
            break
        }
        var out: [StudioOffer] = []
        for c in candidates where out.count < todayChoiceCount {
            guard let changes = PlanAdaptation.exchange(plan: plan, weekIndex: weekIndex, today: today, outgoing: open,
                                                        incoming: [c.session], other: c.day, busy: busy, library: library)
            else { continue }
            out.append(StudioOffer(id: "choose:\(plan.id):\(today):\(c.session.id)", kind: .swap, day: today,
                                   because: [Because.wearerChose.rawValue], changes: changes,
                                   values: ["session": c.session.id, "title": c.session.title, "day": c.day]))
        }
        return out
    }
}
