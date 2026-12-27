import Foundation

// MARK: - Training Studio: the living plan (plan point 6)
//
// Every change to a running plan is an offer (`StudioOffer`): a kind, reason codes (`because`) and a preview of the
// touched days (`changes`). Nothing here writes; `apply` turns an offer the wearer tapped into week overrides. The
// rules follow the Training Load plan: offers, not commands (§9.2 rule 4); no red, no counting of missed sessions and
// no streaks, so the codes name what changes and why, never "you missed" (§9.2 rule 5); the comeback week after
// illness or a pause of seven days or more (Q73); a lighter week only on a signal (Q75).
//
// The morning advice is decided once, by `MorningAdvice.resolve` in StrandAnalytics (§8, Q22 to Q24). StrandTraining
// cannot import StrandAnalytics, so the caller passes the stance in as `MorningAdviceLevel`, whose raw values equal
// `AdviceStance`'s (`MorningAdviceLevel(rawValue: reading.stance.rawValue)`), and the limited lane as
// `MorningAdviceLane` (raw values of `TrainingLaneKind`). This file never computes a second advice.
//
// Constants and their sources:
// - Lighter day: hard work turns easy and the session is 25 % shorter; strength keeps its exercises at three or more
//   repetitions in reserve with one set fewer (the Studio brief for plan point 6).
// - Compress and plan B: the main stimulus is kept and the volume around it cut. Endurance keeps intensity and loses
//   repeats, never below a third of the planned work; strength keeps the main exercises' working sets and drops
//   accessories. Performance holds over weeks when intensity is kept and volume falls by a third to two thirds
//   (Spiering et al. 2021, J Strength Cond Res 35:1449-1458). Warm-up keeps at least 5 minutes, cool-down 3.
// - Health goals: plan B keeps the WHO weekly floor of 150 moderate minutes (a vigorous minute counts two) and two
//   muscle-strengthening days when the planned week reaches it (WHO 2020 guidelines, Bull et al. 2020, Br J Sports
//   Med 54:1451-1462).
//
// Analysis migration required: no. Offers change the wearer's plan only when tapped; no derived value is stored.

/// The morning advice's four stances, mirrored from `AdviceStance` (StrandAnalytics) with equal raw values.
public enum MorningAdviceLevel: String, Codable, CaseIterable, Sendable {
    /// "Gas geben" / Push.
    case push
    /// "Normal" / Steady.
    case steady
    /// "Locker" / Easy.
    case easy
    /// "Schonen" / Rest.
    case rest
}

/// The lane the advice holds back on its own (`MorningAdviceReading.limitedLane`), mirrored from `TrainingLaneKind`.
public enum MorningAdviceLane: String, Codable, CaseIterable, Sendable { case strength, cardio }

public enum PlanAdaptation {

    /// Reason codes of the offers. The platforms word them; none counts or blames.
    public enum Because: String, Codable, CaseIterable, Sendable {
        case adviceEasy, adviceRest, laneLimited, bodyCareSpared, illness, comeback, noSwapDay
        case missedSession, keyKept, easyShortened, easyDropped, movedForCalendar
        case lighterWeekSignal, fieldTestDue, testWeekFit, planB, healthFloorKept
        case keepGoing, weeksLeft, dateMatters, fitToWeek, dateReached
        case regionUntrained, regionAboveUsual, heavyDaysBackToBack, sessionLongerThanAsked
        case travel, equipmentSwapped, exerciseDropped
        /// Links to the rest of the app (round-2 plan C.P6): a journal entry, logged cycle symptoms, a sleep debt.
        case journalAlcohol, journalStress, cycleSymptoms, sleepDebt
        /// Eating too little in a heavy stretch (`TrainingSafety.lowEnergy`, S50).
        case lowEnergy
    }

    /// A lighter session is this share of the planned minutes.
    public static let lighterShare = 0.75
    /// Repetitions in reserve a lighter strength set aims for at least.
    public static let lighterMinRIR = 3.0
    /// Floors of `compress`.
    public static let warmupFloorSeconds = 300
    public static let cooldownFloorSeconds = 180
    public static let workFloorShare = 1.0 / 3.0
    /// WHO weekly floor (moderate minutes, vigorous counting double) and muscle-strengthening days.
    public static let whoWeeklyMinutes = 150
    public static let whoStrengthDays = 2
    /// A pause of this many days or more is answered with the comeback week (Q73).
    public static let breakDays = 7

    // MARK: Morning

    /// The offer for today from the morning advice, or nil.
    ///
    /// - Locker: today's harder sessions as their lighter variant (`lighter`).
    /// - Schonen: today's sessions swapped with a later easy or rest day of the week that keeps the spacing rules;
    ///   when there is none, the lighter variant compressed to its minimum.
    /// - Illness: the comeback offer (rest today, the rest of the week lighter).
    /// - Gas geben and Normal: nil.
    public static func morningOffer(today: String, plan: StudioPlan, weekIndex: Int, advice: MorningAdviceLevel,
                                    bodyCareSpared: Set<BodyCare.Part> = [], illness: Bool,
                                    lane: MorningAdviceLane? = nil, doneIds: Set<String> = [],
                                    busy: [String: [ClosedRange<Int>]] = [:],
                                    library: [String: TrainingExercise] = [:],
                                    signals: [Because] = []) -> StudioOffer? {
        if illness {
            return comeback(plan: plan, weekIndex: weekIndex, today: today, illness: true, doneIds: doneIds,
                            spare: bodyCareSpared, library: library)
        }
        let dated = plan.datedWeek(weekIndex)
        let todays = dated.filter { $0.day == today }.map(\.session)
        let open = todays.filter { s in
            !doneIds.contains(s.id) && movable(s) && s.family != .mobility && inLane(s, lane)
        }
        var because: [Because] = lane == nil ? [] : [.laneLimited]
        // Signals from the rest of the app (journal, cycle symptoms, sleep debt) offer a lighter day even when the
        // morning advice is fine; they never make a rest advice softer and never act by themselves (C.P6).
        let softened: MorningAdviceLevel = (advice == .push || advice == .steady) && !signals.isEmpty ? .easy : advice
        switch softened {
        case .push, .steady:
            return nil
        case .easy:
            let targets = Set(open.filter { $0.effort > .easy }.map(\.id))
            guard !targets.isEmpty else { return nil }
            var spared = false
            let after = todays.map { s -> StudioSession in
                guard targets.contains(s.id) else { return s }
                let l = lighter(s, spare: bodyCareSpared, library: library)
                if exerciseCount(l) < exerciseCount(s) { spared = true }
                return l
            }
            because = (advice == .easy ? [.adviceEasy] : []) + signals + because + (spared ? [.bodyCareSpared] : [])
            return StudioOffer(id: "lighterToday:\(plan.id):\(today)", kind: .lighterToday, day: today,
                               because: because.map(\.rawValue), changes: [today: after])
        case .rest:
            guard !open.isEmpty else { return nil }
            let ids = Set(open.map(\.id))
            var day = StudioDay.add(today, 1)
            while plan.weekIndex(of: day) == weekIndex {
                let there = dated.filter { $0.day == day }.map(\.session).filter { !isRest($0) }
                if there.allSatisfy({ !$0.isKey && movable($0) && $0.intent != .hard && $0.intent != .moderate }),
                   let changes = exchange(plan: plan, weekIndex: weekIndex, today: today, outgoing: open,
                                          incoming: there, other: day, busy: busy, library: library) {
                    return StudioOffer(id: "swap:\(plan.id):\(today)", kind: .swap, day: today,
                                       because: ([.adviceRest] + because).map(\.rawValue), changes: changes)
                }
                day = StudioDay.add(day, 1)
            }
            let after = todays.map { ids.contains($0.id) ? compress(lighter($0, spare: bodyCareSpared, library: library),
                                                                    toMinutes: 0) : $0 }
            return StudioOffer(id: "compress:\(plan.id):\(today)", kind: .compress, day: today,
                               because: ([.adviceRest, .noSwapDay] + because).map(\.rawValue), changes: [today: after])
        }
    }

    /// The comeback offer after illness or a pause of `breakDays` or more (Q73): rest today when ill, every other
    /// open session of the week from today on as its lighter variant. Nil when neither applies or nothing changes.
    public static func comeback(plan: StudioPlan, weekIndex: Int, today: String, illness: Bool,
                                daysSinceLastSession: Int? = nil, doneIds: Set<String> = [],
                                spare: Set<BodyCare.Part> = [], library: [String: TrainingExercise] = [:]) -> StudioOffer? {
        guard illness || (daysSinceLastSession ?? 0) >= breakDays else { return nil }
        var changes: [String: [StudioSession]] = [:]
        for (day, group) in grouped(plan.datedWeek(weekIndex).filter { $0.day >= today }) {
            let after = group.compactMap { s -> StudioSession? in
                guard movable(s), !doneIds.contains(s.id) else { return s }
                if illness && day == today { return nil }
                return lighter(s, spare: spare, library: library)
            }
            if after != group { changes[day] = after }
        }
        if illness, changes[today] == nil { changes[today] = [] }
        guard changes.values.contains(where: { !$0.isEmpty }) || illness else { return nil }
        return StudioOffer(id: "comeback:\(plan.id):\(today)", kind: .comeback, day: today,
                           because: (illness ? [Because.illness, .comeback] : [.comeback]).map(\.rawValue),
                           changes: changes)
    }

    // MARK: Variants

    /// The lighter variant of a session, keeping its kind. Endurance: work and steady steps at easy effort, repeat
    /// groups as one easy steady stretch, strides dropped, `lighterShare` of the minutes. Strength: every set at
    /// `lighterMinRIR` or more in reserve, one working set fewer per exercise (at least one stays), an AMRAP set as a
    /// plain set, and exercises loading a spared body part left out while one remains. Other content is unchanged.
    public static func lighter(_ session: StudioSession, spare: Set<BodyCare.Part> = [],
                               library: [String: TrainingExercise] = [:]) -> StudioSession {
        var s = session
        switch s.content {
        case .endurance(let e):
            let pace = Self.pace(e, minutes: s.minutes)
            let total = e.steps.reduce(0) { $0 + estimate($1, pace) }
            let easy = e.steps.compactMap { easyStep($0, pace) }
            let main = easy.filter(isMain).reduce(0) { $0 + estimate($1, pace) }
            let rest = easy.filter { !isMain($0) }.reduce(0) { $0 + estimate($1, pace) }
            let f = main > 0 ? min(max((total * lighterShare - rest) / main, workFloorShare), 1) : 1
            s.content = .endurance(StudioEndurance(steps: easy.map { isMain($0) ? scaled($0, f) : $0 }))
            s.minutes = Int((Double(s.minutes) * lighterShare).rounded())
            s.effort = min(s.effort, .easy)
        case .strength(var st):
            let before = setCount(st)
            st.exercises = st.exercises.map { ex in
                var ex = ex
                let working = ex.sets.indices.filter { ex.sets[$0].kind != .warmup }
                if working.count > 1, let last = working.last { ex.sets.remove(at: last) }
                ex.sets = ex.sets.map { set in
                    guard set.kind != .warmup else { return set }
                    var set = set
                    set.rir = max(set.rir ?? lighterMinRIR, lighterMinRIR)
                    if set.kind == .amrap { set.kind = .working }
                    return set
                }
                return ex
            }
            if !spare.isEmpty {
                let muscles = spare.reduce(into: Set<String>()) { $0.formUnion($1.muscles) }
                let kept = st.exercises.filter { ex in
                    guard let a = PlanScheduler.anatomy(ex.exerciseId, library) else { return true }
                    return muscles.isDisjoint(with: a.primaryMuscleIds)
                }
                if !kept.isEmpty { st.exercises = kept }
            }
            s.content = .strength(st)
            s.minutes = before > 0 ? Int((Double(s.minutes) * Double(setCount(st)) / Double(before)).rounded()) : s.minutes
            s.effort = min(s.effort, .steady)
        default:
            return s
        }
        if !s.reasons.contains(.recoveryDay) { s.reasons.append(.recoveryDay) }
        return s
    }

    /// A shorter variant with the same main stimulus, as close to `toMinutes` as the floors allow (`toMinutes: 0`
    /// gives the minimum). Endurance: warm-up and cool-down shortened to their floors first, then repeat groups lose
    /// repeats (never below a third, at least one), then plain work trimmed (never below a third); intensity is never
    /// touched. Strength: accessories dropped from the end; the first exercise and every exercise with a top set or a
    /// load of 75 % of 1RM or more keep all their working sets. Mobility: drills dropped from the end, one stays.
    public static func compress(_ session: StudioSession, toMinutes: Int) -> StudioSession {
        guard session.minutes > toMinutes else { return session }
        var s = session
        switch s.content {
        case .endurance(let e):
            let pace = Self.pace(e, minutes: s.minutes)
            let total = e.steps.reduce(0) { $0 + estimate($1, pace) }
            guard total > 0 else { return s }
            var excess = total - Double(max(0, toMinutes) * 60) * total / Double(max(1, s.minutes) * 60)
            var steps = e.steps
            // 1. Warm-up and cool-down towards their floors.
            for i in steps.indices where !steps[i].isGroup && excess > 0 {
                guard case .seconds(let sec) = steps[i].length else { continue }
                let floor = steps[i].role == .warmup ? warmupFloorSeconds : steps[i].role == .cooldown ? cooldownFloorSeconds : sec
                let cut = min(Double(sec - min(sec, floor)), excess)
                steps[i].length = .seconds(sec - Int(cut)); excess -= cut
            }
            // 2. Repeats off the largest group, one at a time.
            let floors = steps.map { max(1, Int((Double($0.repeats) * workFloorShare).rounded(.up))) }
            while excess > 0 {
                let open = steps.indices.filter { steps[$0].isGroup && steps[$0].repeats > floors[$0] }
                guard let i = open.max(by: { (steps[$0].repeats, -$0) < (steps[$1].repeats, -$1) }) else { break }
                excess -= estimate(steps[i], pace) / Double(steps[i].repeats)
                steps[i].repeats -= 1
            }
            // 3. Plain work trimmed.
            for i in steps.indices where !steps[i].isGroup && isMain(steps[i]) && excess > 0 {
                let len = estimate(steps[i], pace)
                let f = max(workFloorShare, (len - excess) / len)
                excess -= len * (1 - f)
                steps[i] = scaled(steps[i], f)
            }
            let now = steps.reduce(0) { $0 + estimate($1, pace) }
            s.content = .endurance(StudioEndurance(steps: steps))
            s.minutes = Int((Double(s.minutes) * now / total).rounded())
        case .strength(var st):
            let before = setCount(st)
            guard before > 0 else { return s }
            let perSet = Double(s.minutes) / Double(before)
            while Double(setCount(st)) * perSet > Double(toMinutes),
                  let i = st.exercises.indices.last(where: { $0 > 0 && !isMainExercise(st.exercises[$0]) }) {
                st.exercises.remove(at: i)
            }
            s.content = .strength(st)
            s.minutes = Int((Double(setCount(st)) * perSet).rounded())
        case .mobility(var drills):
            let length: (StudioDrill) -> Int = { $0.seconds * $0.rounds * ($0.perSide ? 2 : 1) }
            let before = drills.reduce(0) { $0 + length($1) }
            guard before > 0 else { return s }
            let perSecond = Double(s.minutes) / Double(before)
            while drills.count > 1, Double(drills.reduce(0) { $0 + length($1) }) * perSecond > Double(toMinutes) {
                drills.removeLast()
            }
            s.content = .mobility(drills)
            s.minutes = Int((Double(drills.reduce(0) { $0 + length($1) }) * perSecond).rounded())
        default:
            return s
        }
        return s
    }

    // MARK: Plan B

    /// The smallest effective week: key sessions only (the highest-priority session when none is marked), each
    /// compressed to its minimum; fixed sessions stay. With `healthFloor`, the WHO weekly floor and two strength days
    /// are kept when the planned week reaches them: other sessions are added compressed, then at full length.
    public static func planB(week: [StudioSession], healthFloor: Bool = false) -> [StudioSession] {
        let candidates = week.filter { movable($0) }
        var keys = candidates.filter(\.isKey)
        if keys.isEmpty, let first = candidates.filter({ $0.family != .mobility }).sorted(by: PlanScheduler.priority).first {
            keys = [first]
        }
        var b = week.filter(PlanScheduler.isFixed) + keys.map { compress($0, toMinutes: 0) }
        if healthFloor {
            let keyIds = Set(keys.map(\.id))
            let rest = candidates.filter { !keyIds.contains($0.id) }
            if whoMinutes(week) >= whoWeeklyMinutes {
                for s in rest.filter({ whoMinutes([$0]) > 0 }).sorted(by: { (whoMinutes([$0]), $1.id) > (whoMinutes([$1]), $0.id) })
                where whoMinutes(b) < whoWeeklyMinutes {
                    b.append(compress(s, toMinutes: 0))
                }
                for i in b.indices where whoMinutes(b) < whoWeeklyMinutes {
                    if let full = week.first(where: { $0.id == b[i].id }) { b[i] = full }
                }
            }
            let weekDays = Set(week.filter { $0.family.isStrength }.map(\.weekday))
            if weekDays.count >= whoStrengthDays {
                for s in rest.filter({ $0.family.isStrength }).sorted(by: PlanScheduler.priority)
                where Set(b.filter { $0.family.isStrength }.map(\.weekday)).count < whoStrengthDays
                    && !b.contains(where: { $0.family.isStrength && $0.weekday == s.weekday }) {
                    b.append(compress(s, toMinutes: 0))
                }
            }
        }
        return b.sorted { ($0.weekday.rawValue, $0.startMinute ?? 0, $0.id) < ($1.weekday.rawValue, $1.startMinute ?? 0, $1.id) }
    }

    /// Plan B of week `weekIndex`, keeping the WHO floor when a goal is health.
    public static func planB(plan: StudioPlan, weekIndex: Int) -> [StudioSession] {
        planB(week: plan.week(weekIndex), healthFloor: plan.goals.goals.contains { $0.kind == .health })
    }

    /// Moderate-equivalent minutes of a week for the WHO floor: endurance and other non-strength work at easy effort or
    /// above counts its minutes, at threshold or above twice; recovery effort, strength and mobility count none.
    public static func whoMinutes(_ week: [StudioSession]) -> Int {
        week.reduce(0) { sum, s in
            guard !s.family.isStrength, s.family != .mobility, !isRest(s), s.effort >= .easy else { return sum }
            return sum + s.minutes * (s.effort.isHard ? 2 : 1)
        }
    }

    // MARK: Missed

    /// The offer after a session was not done. A key session moves to the next day in `today ..< today + horizon`
    /// (7 to 14 days) where the scheduler's rules hold; when a day fails only on room, the lowest-priority easy session
    /// there is shortened (never below 70 %) or else dropped. Other sessions stay where they are. A missed session
    /// that is not key is offered a free day of the same week, else let go (nil). A session moved off a past day gets
    /// a new id ("<id>@<day>"), because rows of past days stay as they are (`StudioMaterialize`).
    ///
    /// The plan's own days come first. When none has room, today is offered even though the plan has no time on it:
    /// with three chosen days all in use, a missed session would otherwise never fit, and only the wearer knows
    /// whether today works.
    public static func replanMissed(plan: StudioPlan, weekIndex: Int, missed sessionId: String, today: String,
                                    doneIds: Set<String>, availability: StudioAvailability? = nil,
                                    busy: [String: [ClosedRange<Int>]] = [:], horizonDays: Int = 7,
                                    rules: PlanScheduler.Rules = .init(),
                                    library: [String: TrainingExercise] = [:]) -> StudioOffer? {
        let reference = plan.weekStart(weekIndex)
        let all = (weekIndex...weekIndex + 2).flatMap { plan.datedWeek($0) }.filter { !isRest($0.session) }
        // A run off the bike only makes sense with its ride, and a race happens once: neither is made up later.
        guard let missed = all.first(where: { $0.session.id == sessionId && plan.weekIndex(of: $0.day) == weekIndex }),
              missed.session.brickAfter == nil, makesUp(missed.session) else { return nil }
        let horizon = min(max(7, horizonDays), 14)
        let end = missed.session.isKey ? StudioDay.add(today, horizon) : plan.weekStart(weekIndex + 1)
        let others = all.filter { e in
            !(e.session.id == sessionId && e.day == missed.day)
                && (e.day >= today ? e.day < StudioDay.add(end, 3) : doneIds.contains(e.session.id))
        }
        let context = PlanScheduler.Context(availability: availability ?? plan.availability, busy: busy, rules: rules,
                                            library: library, goals: plan.goals)
        var day = today
        while day < end {
            var because: [Because] = [.missedSession]
            var dayOthers = others
            var placed = attempt(missed.session, day: day, others: dayOthers, reference: reference, context: context)
            if placed == nil, missed.session.isKey {
                let easy = others.enumerated().filter { $0.element.day == day && isEasy($0.element.session)
                    && !doneIds.contains($0.element.session.id) }
                    .sorted { ($0.element.session.effort, $0.element.session.minutes, $0.element.session.id)
                        < ($1.element.session.effort, $1.element.session.minutes, $1.element.session.id) }
                for (i, e) in easy where placed == nil {
                    let room = missed.session.minutes - freeMinutes(day, others: others, context: context)
                    let floor = Int((Double(e.session.minutes) * rules.minimumShare).rounded(.up))
                    let short = compress(e.session, toMinutes: e.session.minutes - room)
                    if room > 0, short.minutes >= floor, short.minutes < e.session.minutes {
                        var trial = others; trial[i].session = short
                        if let p = attempt(missed.session, day: day, others: trial, reference: reference, context: context) {
                            placed = p; dayOthers = trial; because.append(.easyShortened); break
                        }
                    }
                    var trial = others; trial.remove(at: i)
                    if let p = attempt(missed.session, day: day, others: trial, reference: reference, context: context) {
                        placed = p; dayOthers = trial; because.append(.easyDropped)
                    }
                }
            }
            if let placed {
                let added = placed.1
                var moved = placed.0.session
                if missed.day < today { moved = renamed(moved, "\(moved.id)@\(day)") }
                if missed.session.isKey { because.insert(.keyKept, at: 1) }
                if added.contains(.movedForCalendar) { because.append(.movedForCalendar) }
                var changes: [String: [StudioSession]] = [:]
                changes[missed.day] = all.filter { $0.day == missed.day && $0.session.id != sessionId }.map(\.session)
                changes[day] = dayOthers.filter { $0.day == day }.map(\.session) + [moved]
                // The id names the session, not the day it is offered on: "Keep my plan" holds tomorrow too.
                return StudioOffer(id: "replanMissed:\(plan.id):\(weekIndex):\(sessionId)", kind: .replanMissed, day: today,
                                   because: because.map(\.rawValue), changes: changes,
                                   values: ["session": moved.id, "from": missed.day, "to": day])
            }
            day = StudioDay.add(day, 1)
        }
        guard availability == nil, let weekday = StudioDay.weekday(today), (plan.availability.day(weekday)?.minutes ?? 0) == 0
        else { return nil }
        var withToday = plan.availability
        withToday.days.removeAll { $0.weekday == weekday }
        withToday.days.append(.init(weekday: weekday, minutes: missed.session.minutes))
        return replanMissed(plan: plan, weekIndex: weekIndex, missed: sessionId, today: today, doneIds: doneIds,
                            availability: withToday, busy: busy, horizonDays: horizonDays, rules: rules, library: library)
    }

    /// Whether a session can be done on another day at all: a race and a fixed date (a match, a round of golf) cannot.
    static func makesUp(_ s: StudioSession) -> Bool { movable(s) && !s.isRace }

    /// How many days back a session that was not done is still worth asking about.
    public static let missedWindowDays = 3

    /// The session the app may offer to move: the plan's newest open row of the last `missedWindowDays` days, a key
    /// session before any other. Nil when nothing is open.
    ///
    /// - Parameters:
    ///   - rows: the plan's stored rows; answered ones (done, skipped, declined) and moved ones are left alone.
    ///   - trainedDays: days with any recorded workout. The wearer trained then, so whatever the plan said is not
    ///     called missed; the match may simply not have been made.
    public static func missedSession(rows: [PlannedDay], plan: StudioPlan, today: String,
                                     trainedDays: Set<String>) -> (weekIndex: Int, sessionId: String)? {
        let from = StudioDay.add(today, -missedWindowDays)
        let open = rows.filter {
            StudioMaterialize.belongs($0, to: plan.id) && $0.status == .planned && $0.day >= from && $0.day < today
                && !trainedDays.contains($0.day)
        }
        let found = open.compactMap { row -> (day: String, week: Int, session: StudioSession)? in
            guard let week = StudioMaterialize.week(ofRow: row, planId: plan.id) else { return nil }
            let id = String(row.id.dropFirst(StudioMaterialize.rowId(planId: plan.id, week: week, sessionId: "").count))
            // The plan as it stands decides: a session taken out since is not offered back.
            guard let session = plan.week(week).first(where: { $0.id == id }), makesUp(session) else { return nil }
            return (row.day, week, session)
        }
        let best = found.max { a, b in
            (a.session.isKey ? 1 : 0, a.day, b.session.id) < (b.session.isKey ? 1 : 0, b.day, a.session.id)
        }
        return best.map { ($0.week, $0.session.id) }
    }

    // MARK: Weekly

    /// The offers for week `weekIndex` from the weekly checks, in the order lighter week, field test, next week.
    ///
    /// - `lighterWeek` (`LighterWeekOffer.evaluate`, the Q75 signal): the week at the phase's lighter share by the
    ///   plan's own growth rule; not when the week is already a lighter one.
    /// - `fieldTest`: the given test session (built where the test is chosen) on its weekday, in place of that day's
    ///   easy endurance sessions.
    /// - `review` (`WeekReview.make`), `testWeek` (`TestWeekCheck.suggestions`, weights fitted onto the week's
    ///   matching exercises) and `planFindings` (`PlanReview.evaluate`): the next-week offer, plan B when the review
    ///   says to fit the plan to the week.
    public static func weeklyOffer(plan: StudioPlan, weekIndex: Int, review: WeekReview.Review? = nil,
                                   lighterWeek: LighterWeekOffer.Offer? = nil, testWeek: [TestWeekCheck.Suggestion] = [],
                                   planFindings: [PlanReview.Finding] = [],
                                   fieldTest: StudioSession? = nil, lowEnergy: Bool = false) -> [StudioOffer] {
        let week = plan.week(weekIndex)
        guard !week.isEmpty else { return [] }
        let start = plan.weekStart(weekIndex)
        var offers: [StudioOffer] = []
        if lighterWeek != nil || lowEnergy, !plan.isLighterWeek(weekIndex) {
            let share = plan.phase(ofWeek: weekIndex)?.phase.growth.lighterShare ?? StudioGrowth().lighterShare
            let lighter = StudioGrowthRule.apply(StudioGrowth(lighterEvery: 1, lighterShare: share), to: week, weekInPhase: 0)
            offers.append(StudioOffer(id: "lighterWeek:\(plan.id):\(weekIndex)", kind: .lighterWeek, day: start,
                                      because: (lighterWeek != nil ? [Because.lighterWeekSignal] : [])
                                          .map(\.rawValue) + (lowEnergy ? [Because.lowEnergy.rawValue] : []),
                                      changes: changes(of: lighter, replacing: week, weekStart: start)))
        }
        if let test = fieldTest {
            let kept = week.filter { !($0.weekday == test.weekday && isEasy($0) && $0.family != .strength
                                       && $0.family != .mobility && movable($0)) }
            offers.append(StudioOffer(id: "fieldTest:\(plan.id):\(weekIndex)", kind: .fieldTest, day: start,
                                      because: [Because.fieldTestDue.rawValue],
                                      changes: changes(of: kept + [test], replacing: week, weekStart: start)))
        }
        guard review != nil || !testWeek.isEmpty || !planFindings.isEmpty else { return offers }
        var because: [Because] = []
        var next = week
        switch review?.second {
        case .keepGoing?: because.append(.keepGoing)
        case .weeksLeft?: because.append(.weeksLeft)
        case .missedImportant?: because.append(.dateMatters)
        case .dateReached?: because.append(.dateReached)
        case .fitToWeek?:
            because.append(.fitToWeek)
            next = planB(plan: plan, weekIndex: weekIndex)
        case nil: break
        }
        if !testWeek.isEmpty {
            let fitted = fitWeights(next, testWeek)
            if fitted != next { next = fitted; because.append(.testWeekFit) }
        }
        for f in planFindings {
            let code: Because
            switch f {
            case .regionUntrained: code = .regionUntrained
            case .regionAboveUsual: code = .regionAboveUsual
            case .heavyDaysBackToBack: code = .heavyDaysBackToBack
            case .sessionLongerThanAsked: code = .sessionLongerThanAsked
            }
            if !because.contains(code) { because.append(code) }
        }
        offers.append(StudioOffer(id: "nextWeek:\(plan.id):\(weekIndex)", kind: .nextWeek, day: start,
                                  because: because.map(\.rawValue),
                                  changes: changes(of: next, replacing: [], weekStart: start)))
        return offers
    }

    // MARK: The week behind

    /// Last week of a Studio plan in the two sentences of `WeekReview`: `doneDays` (days with a recorded session in
    /// that week) against the days the plan had sessions on, the anchor event setting the urgency (an A race is a
    /// date that matters, any other dated goal a date). Nil for a week before the plan or without planned days.
    public static func weekReview(plan: StudioPlan, weekIndex: Int, doneDays: Int, today: String) -> WeekReview.Review? {
        guard weekIndex >= 0, weekIndex < plan.totalWeeks else { return nil }
        let planned = Set(plan.week(weekIndex).filter(counts).map(\.weekday)).count
        guard planned > 0 else { return nil }
        let event = plan.goals.anchorEvent(today: today)
        let urgency: PlanIntent.Urgency = event?.dueDay == nil ? .longTerm
            : (event?.effectiveTier == .a ? .datedImportant : .dated)
        return WeekReview.make(done: doneDays, planned: planned, dueDay: event?.dueDay, urgency: urgency, today: today)
    }

    /// A session that makes a planned training day: not rest, not a fixed appointment, with minutes.
    static func counts(_ session: StudioSession) -> Bool {
        switch session.content {
        case .rest, .fixed: return false
        default: return session.minutes > 0
        }
    }

    // MARK: Travel

    /// The week with every strength exercise the equipment does not cover swapped for the best `ExerciseSwap`
    /// suggestion (body weight always counts as available), or left out when there is none; a session left without
    /// exercises is dropped. A swapped exercise keeps its sets without a fixed load (the new movement's load is the
    /// logger's to suggest). Empty `equipment` means a full gym (`StudioSetup`), so nothing changes; pass
    /// `["bodyweight"]` for no equipment. Exercises missing from `library` stay as they are.
    public static func travel(week: [StudioSession], equipment: Set<String>, library: [TrainingExercise],
                              held: Set<String> = []) -> [StudioSession] {
        guard !equipment.isEmpty else { return week }
        let have = Set(equipment.map { $0.lowercased() } + ["bodyweight"])
        return week.compactMap { s in
            guard case .strength(var st) = s.content else { return s }
            st.exercises = st.exercises.compactMap { ex in
                guard let def = library.first(where: { $0.id == ex.exerciseId }) else { return ex }
                let needs = Set(def.equipmentIds.map { $0.lowercased() }).subtracting(["bodyweight", "none"])
                guard !needs.isSubset(of: have) else { return ex }
                guard let swap = ExerciseSwap.suggestions(for: def, library: library, equipment: have, held: held,
                                                          limit: 1).first else { return nil }
                var ex = ex
                ex.exerciseId = swap.id
                ex.sets = ex.sets.map { var set = $0; set.weightKg = nil; return set }
                return ex
            }
            guard !st.exercises.isEmpty else { return nil }
            var s = s; s.content = .strength(st)
            return s
        }
    }

    /// The travel offer for the open days of week `weekIndex` from `today` on, nil when nothing changes.
    public static func travel(plan: StudioPlan, weekIndex: Int, today: String, equipment: Set<String>,
                              library: [TrainingExercise], held: Set<String> = []) -> StudioOffer? {
        var changes: [String: [StudioSession]] = [:]
        var dropped = false, swapped = false
        for (day, group) in grouped(plan.datedWeek(weekIndex).filter { $0.day >= today }) {
            let after = travel(week: group, equipment: equipment, library: library, held: held)
            guard after != group else { continue }
            changes[day] = after
            if exerciseCount(after) < exerciseCount(group) || after.count < group.count { dropped = true }
            if zip(group, after).contains(where: { $0.content != $1.content }) { swapped = true }
        }
        guard !changes.isEmpty else { return nil }
        let because: [Because] = [.travel] + (swapped ? [.equipmentSwapped] : []) + (dropped ? [.exerciseDropped] : [])
        return StudioOffer(id: "travel:\(plan.id):\(today)", kind: .travel, day: today, because: because.map(\.rawValue),
                           changes: changes)
    }

    // MARK: Applying

    /// The plan with a tapped offer written in: every week the offer touches becomes an override in which the touched
    /// days hold exactly the offer's sessions (weekday set from the day) and every other day stays as it was.
    public static func apply(_ offer: StudioOffer, to plan: StudioPlan) -> StudioPlan {
        var p = plan
        var byWeek: [Int: [String]] = [:]
        for day in offer.changes.keys { if let w = plan.weekIndex(of: day) { byWeek[w, default: []].append(day) } }
        for (w, days) in byWeek {
            let touched = Set(days.compactMap(StudioDay.weekday))
            let incoming = days.sorted().flatMap { d in
                (offer.changes[d] ?? []).map { s -> StudioSession in var s = s; s.weekday = StudioDay.weekday(d)!; return s }
            }
            let ids = Set(incoming.map(\.id))
            let kept = plan.week(w).filter { !touched.contains($0.weekday) && !ids.contains($0.id) }
            p.overrides[w] = (kept + incoming).sorted {
                ($0.weekday.rawValue, $0.startMinute ?? 0, $0.id) < ($1.weekday.rawValue, $1.startMinute ?? 0, $1.id)
            }
        }
        return p
    }

    // MARK: Helpers

    static func isRest(_ s: StudioSession) -> Bool { PlanScheduler.isRest(s) }
    /// Sessions an offer may change: not rest, not fixed.
    static func movable(_ s: StudioSession) -> Bool { !PlanScheduler.isRest(s) && !PlanScheduler.isFixed(s) }
    /// A run off the bike is no easy session of its own: it goes where its ride goes.
    static func isEasy(_ s: StudioSession) -> Bool { !s.isKey && s.brickAfter == nil && movable(s) && (s.intent == .easy || s.intent == .mobility) }
    static func inLane(_ s: StudioSession, _ lane: MorningAdviceLane?) -> Bool {
        guard let lane else { return true }
        return (lane == .strength) == s.family.isStrength
    }

    static func isMain(_ step: StudioStep) -> Bool { step.role == .work || step.role == .steady || step.isGroup }

    static func exerciseCount(_ s: StudioSession) -> Int {
        if case .strength(let st) = s.content { return st.exercises.count }
        return 0
    }
    static func exerciseCount(_ w: [StudioSession]) -> Int { w.reduce(0) { $0 + exerciseCount($1) } }

    static func setCount(_ st: StudioStrength) -> Int { st.exercises.reduce(0) { $0 + $1.sets.count } }

    static func isMainExercise(_ ex: StudioExercise) -> Bool {
        ex.sets.contains { $0.kind == .top || ($0.percent1RM ?? 0) >= 0.75 }
    }

    /// Seconds per metre for distance steps: the planned minutes not taken by timed steps, over the distance.
    /// 0.36 s/m (6:00 per km) when the minutes say nothing.
    static func pace(_ e: StudioEndurance, minutes: Int) -> Double {
        var timed = 0.0, metres = 0.0
        for step in e.flattened {
            switch step.length {
            case .seconds(let s): timed += Double(s)
            case .meters(let m): metres += m
            case .untilHeartRateBelow(_, let m): timed += Double(m)
            case .open: break
            }
        }
        guard metres > 0 else { return 0 }
        let p = (Double(minutes) * 60 - timed) / metres
        return p > 0.1 ? p : 0.36
    }

    static func estimate(_ step: StudioStep, _ pace: Double) -> Double {
        if step.isGroup { return Double(step.repeats) * step.children.reduce(0) { $0 + estimate($1, pace) } }
        switch step.length {
        case .seconds(let s): return Double(s)
        case .meters(let m): return m * pace
        case .untilHeartRateBelow(_, let m): return Double(m)
        case .open: return 0
        }
    }

    /// Easy form of a step: a repeat group becomes one easy steady stretch of its length, work and steady steps easy,
    /// strides dropped.
    static func easyStep(_ step: StudioStep, _ pace: Double) -> StudioStep? {
        if step.isGroup {
            return StudioStep(id: step.id, role: .steady, length: .seconds(Int(estimate(step, pace).rounded())),
                              target: .effort(.easy))
        }
        switch step.role {
        case .strides: return nil
        case .work, .steady:
            var s = step; s.role = .steady; s.target = .effort(.easy); return s
        default: return step
        }
    }

    static func scaled(_ step: StudioStep, _ f: Double) -> StudioStep {
        var s = step
        if s.isGroup { s.children = s.children.map { scaled($0, f) }; return s }
        switch s.length {
        case .seconds(let sec): s.length = .seconds(Int((Double(sec) * f).rounded()))
        case .meters(let m): s.length = .meters((m * f).rounded())
        default: break
        }
        return s
    }

    static func renamed(_ s: StudioSession, _ id: String) -> StudioSession {
        StudioSession(id: id, family: s.family, effort: s.effort, title: s.title, weekday: s.weekday,
                      startMinute: s.startMinute, minutes: s.minutes, isKey: s.isKey, serves: s.serves,
                      content: s.content, reasons: s.reasons, brickAfter: s.brickAfter)
    }

    static func grouped(_ dated: [(day: String, session: StudioSession)]) -> [(String, [StudioSession])] {
        var order: [String] = []
        var map: [String: [StudioSession]] = [:]
        for e in dated {
            if map[e.day] == nil { order.append(e.day) }
            map[e.day, default: []].append(e.session)
        }
        return order.sorted().map { ($0, map[$0]!) }
    }

    /// The preview of a whole week: every day of the new or the old week, with the new week's sessions.
    static func changes(of new: [StudioSession], replacing old: [StudioSession],
                        weekStart: String) -> [String: [StudioSession]] {
        guard let first = StudioDay.weekday(weekStart) else { return [:] }
        var out: [String: [StudioSession]] = [:]
        for s in old + new {
            let day = StudioDay.add(weekStart, (s.weekday.rawValue - first.rawValue + 7) % 7)
            out[day] = new.filter { $0.weekday == s.weekday }
        }
        return out
    }

    static func fitWeights(_ week: [StudioSession], _ suggestions: [TestWeekCheck.Suggestion]) -> [StudioSession] {
        let kg = Dictionary(suggestions.map { ($0.exerciseId, $0.suggestedKg) }, uniquingKeysWith: { a, _ in a })
        return week.map { s in
            guard case .strength(var st) = s.content else { return s }
            st.exercises = st.exercises.map { ex in
                guard let w = kg[ex.exerciseId] else { return ex }
                var ex = ex
                ex.sets = ex.sets.map { set in
                    guard set.kind != .warmup, set.kind != .backoff else { return set }
                    var set = set; set.weightKg = w; return set
                }
                return ex
            }
            var s = s; s.content = .strength(st); return s
        }
    }

    /// The one swap check of the living plan: `outgoing` (today's sessions) go to `other`, `incoming` (sessions of
    /// `other`) come to today, and every moved session must pass `PlanScheduler.check` on its new day against the rest
    /// of the week, so hard-day spacing, heavy legs before a key run, sport days and the day's minutes hold both ways.
    /// Returns the two days as they would be, or nil when either direction fails.
    static func exchange(plan: StudioPlan, weekIndex: Int, today: String, outgoing: [StudioSession],
                         incoming: [StudioSession], other: String, busy: [String: [ClosedRange<Int>]],
                         library: [String: TrainingExercise]) -> [String: [StudioSession]]? {
        let dated = plan.datedWeek(weekIndex)
        let moving = Set((outgoing + incoming).map(\.id))
        let context = PlanScheduler.Context(availability: plan.availability, busy: busy, library: library,
                                            goals: plan.goals)
        let reference = plan.weekStart(weekIndex)
        var occupied = slots(dated.filter { !moving.contains($0.session.id) }, reference: reference, context: context)
        var toOther: [StudioSession] = []
        var toToday: [StudioSession] = []
        for s in incoming {
            var s = s; s.startMinute = nil
            guard case .success(let slot) = PlanScheduler.check(s, day: today, occupied: occupied, reference: reference,
                                                                context: context) else { return nil }
            occupied.append(slot); toToday.append(slot.session)
        }
        for s in outgoing {
            var s = s; s.startMinute = nil
            guard case .success(let slot) = PlanScheduler.check(s, day: other, occupied: occupied, reference: reference,
                                                                context: context) else { return nil }
            occupied.append(slot); toOther.append(slot.session)
        }
        let stayToday = dated.filter { $0.day == today && !moving.contains($0.session.id) }.map(\.session)
        let stayOther = dated.filter { $0.day == other && !moving.contains($0.session.id) }.map(\.session)
        return [today: stayToday + toToday, other: stayOther + toOther]
    }

    /// Slots of dated sessions, starts resolved to the session's time or the day's ideal start.
    static func slots(_ dated: [(day: String, session: StudioSession)], reference: String,
                      context: PlanScheduler.Context) -> [PlanScheduler.Slot] {
        dated.filter { !isRest($0.session) }.map { e in
            PlanScheduler.Slot(day: e.day, offset: PlanScheduler.offset(e.day, reference),
                               start: e.session.startMinute ?? PlanScheduler.idealStart(e.session, e.day, context),
                               minutes: e.session.minutes, session: e.session, fixed: PlanScheduler.isFixed(e.session))
        }
    }

    static func attempt(_ s: StudioSession, day: String, others: [(day: String, session: StudioSession)],
                        reference: String, context: PlanScheduler.Context) -> (PlanScheduler.Slot, [StudioReason])? {
        let occupied = slots(others, reference: reference, context: context)
        guard case .success(let r) = PlanScheduler.placeOne(s, dates: [day], occupied: occupied, reference: reference,
                                                            context: context) else { return nil }
        return r
    }

    static func freeMinutes(_ day: String, others: [(day: String, session: StudioSession)],
                            context: PlanScheduler.Context) -> Int {
        guard let wd = StudioDay.weekday(day), let a = context.availability.day(wd) else { return 0 }
        return a.minutes - others.filter { $0.day == day && !PlanScheduler.isFixed($0.session) }
            .reduce(0) { $0 + $1.session.minutes }
    }
}
