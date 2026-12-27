import Foundation

// MARK: - Training Studio: placing sessions into free time (plan point 6)
//
// The scheduler gives each session of a week a day and a start minute. It reads the days the wearer can train
// (`StudioAvailability`), busy intervals from the device calendar (already stripped of titles), the wearer's habits
// (adherence and usual start by weekday, from `AthleteProfile`) and sessions that are fixed (a club run). It is pure:
// the same input always gives the same placement, ties broken by day, then start minute, then session id.
//
// Rules, in the order a day is checked:
// 1. The day is one the wearer trains on and has the minutes (fixed sessions do not use the day's minutes).
// 2. One session a day, two only where the day allows a double; then at least `doubleGapHours` (6 h) from the end of
//    one to the start of the other. Strength and endurance on one day may sit closer when the day has no more room, but
//    never under `StudioConstants.concurrentMinGapHours` (3 h), and six hours are taken when they fit. The session of
//    the goal ranked higher comes first (`strengthFirst`): endurance before resistance work in the same day blunts
//    lower-body strength gains (Eddens et al. 2018, Sports Med 48:177-188). The order is a preference, not an error.
// 3. Session plus `bufferMinutes` (10) fit one free stretch between 05:00 and 22:00, outside every busy interval and
//    outside the last hour before the wearer's usual sleep window when one is given.
// 4. Two hard sessions are `hardGapHours` (48 h) apart, counted in whole days between their days: 48 h means one day
//    between them (Monday and Wednesday). Counting clock hours would forbid Monday evening then Wednesday morning,
//    which the hard-easy rule coaches use allows. A heavy lower-body session ends at least `legsBeforeKeyHours`
//    (24 h, Training Load plan Q73) before a key endurance session starts, counted in clock time.
//
// Key sessions go to the day the wearer most reliably trains on (adherence by weekday); other sessions stay as close
// to their planned weekday as the rules allow. A weekday without adherence data reads as the mean of the known ones,
// never as a bad day (§9.2 rule 2). Shortening is off unless the caller allows it, and never below 70 % of the
// planned minutes; a shortened session is the plan's own compressed variant (`PlanAdaptation.compress`).
//
// Analysis migration required: no. Scheduling places the wearer's plan; no derived value is stored or changed.

public enum PlanScheduler {

    /// The rules a placement keeps.
    public struct Rules: Equatable, Sendable {
        /// Earliest start and latest end of a session plus its buffer, minutes after midnight (05:00 and 22:00).
        public var earliest: Int
        public var latest: Int
        /// Minutes kept free after a session (changing, travel).
        public var bufferMinutes: Int
        /// Start of the wearer's usual sleep window, minutes after midnight (before noon reads as after midnight).
        /// The hour before it stays free of training.
        public var sleepStart: Int?
        /// Minimum distance between two hard sessions, counted in whole days (see the header).
        public var hardGapHours: Int
        /// A heavy lower-body session ends at least this long before a key endurance session starts.
        public var legsBeforeKeyHours: Int
        /// Minimum time from the end of one session to the start of the other on a double day.
        public var doubleGapHours: Int
        /// Whether a session may be shortened to fit; never below `minimumShare` of its planned minutes.
        public var allowShortening: Bool
        public var minimumShare: Double
        /// Start times are tried on this grid (plus the ideal start and the end of every busy interval).
        public var startStep: Int

        public init(earliest: Int = 5 * 60, latest: Int = 22 * 60, bufferMinutes: Int = 10, sleepStart: Int? = nil,
                    hardGapHours: Int = 48, legsBeforeKeyHours: Int = 24, doubleGapHours: Int = 6,
                    allowShortening: Bool = false, minimumShare: Double = 0.7, startStep: Int = 15) {
            self.earliest = min(max(0, earliest), 24 * 60); self.latest = min(max(self.earliest, latest), 24 * 60)
            self.bufferMinutes = max(0, bufferMinutes); self.sleepStart = sleepStart
            self.hardGapHours = max(0, hardGapHours); self.legsBeforeKeyHours = max(0, legsBeforeKeyHours)
            self.doubleGapHours = max(0, doubleGapHours); self.allowShortening = allowShortening
            self.minimumShare = min(max(0.7, minimumShare), 1); self.startStep = max(5, startStep)
        }
    }

    /// Why a session found no place. Ordered from "nowhere near" to "only the spacing rules stood in the way".
    public enum Unplaced: String, Codable, CaseIterable, Sendable {
        /// No day in the range is a training day.
        case noAvailableDay
        /// The session is longer than what any training day has left.
        case dayTooShort
        /// Every fitting day already holds its session (no double allowed, or no 6 h gap).
        case dayFull
        /// The calendar, the 05:00 to 22:00 frame or the hour before sleep leave no stretch long enough.
        case noFreeWindow
        /// Only the hard-day spacing or the legs-before-key rule stood in the way.
        case spacing

        var rank: Int { Self.allCases.firstIndex(of: self)! }
    }

    /// One placed session. `session` carries the weekday, start minute, minutes and reasons as placed.
    public struct Placement: Equatable, Sendable {
        public var day: String
        public var session: StudioSession
        /// Reasons the scheduler added (`placedInFreeWindow`, `movedForCalendar`, `shortenedForTime`).
        public var added: [StudioReason]
        public var startMinute: Int { session.startMinute ?? 0 }
    }

    public struct Miss: Equatable, Sendable {
        public var sessionId: String
        public var reason: Unplaced
    }

    public struct Result: Equatable, Sendable {
        /// Placements by day and start; fixed sessions included.
        public var placements: [Placement]
        public var unplaced: [Miss]
        public func placement(of id: String) -> Placement? { placements.first { $0.session.id == id } }
    }

    /// What the rules read besides the sessions.
    public struct Context: Sendable {
        public var availability: StudioAvailability
        public var busy: [String: [ClosedRange<Int>]]
        public var adherence: [TrainingWeekday: StudioEstimate]
        public var usualStart: [TrainingWeekday: Int]
        public var rules: Rules
        /// Exercise definitions by id, to tell a heavy lower-body session; unknown ids resolve through the anatomy
        /// catalogue by name.
        public var library: [String: TrainingExercise]
        /// The plan's goals in order, which decide what comes first on a shared day; nil reads as strength first.
        public var goals: StudioGoalStack?

        public init(availability: StudioAvailability, busy: [String: [ClosedRange<Int>]] = [:],
                    adherence: [TrainingWeekday: StudioEstimate] = [:], usualStart: [TrainingWeekday: Int] = [:],
                    rules: Rules = .init(), library: [String: TrainingExercise] = [:],
                    goals: StudioGoalStack? = nil) {
            self.availability = availability; self.busy = busy; self.adherence = adherence
            self.usualStart = usualStart; self.rules = rules; self.library = library
            self.goals = goals
        }
    }

    // MARK: Placing a week

    /// Places `sessions` on the days `weekStart ..< weekStart + days` (from `from` on, when given).
    ///
    /// Fixed sessions (`fixed`, plus sessions whose content is `.fixed`) stay on their weekday and start and are
    /// placed first; rest sessions are not placed (a day without a session is rest). The others are placed in order:
    /// key sessions, hard sessions, longer before shorter, then planned weekday and id.
    public static func place(_ sessions: [StudioSession], weekStart: String, context: Context,
                             fixed: [StudioSession]? = nil, from: String? = nil, days: Int = 7) -> Result {
        let dates = (0..<max(1, days)).map { StudioDay.add(weekStart, $0) }.filter { from == nil || $0 >= from! }
        var occupied: [Slot] = []
        var placements: [Placement] = []
        for s in (fixed ?? context.availability.fixed) + sessions.filter(isFixed) {
            guard let day = dates.first(where: { StudioDay.weekday($0) == s.weekday }) else { continue }
            let slot = Slot(day: day, offset: offset(day, weekStart), start: s.startMinute ?? idealStart(s, day, context),
                            minutes: s.minutes, session: s, fixed: true)
            occupied.append(slot)
            var placed = s; placed.startMinute = slot.start
            placements.append(Placement(day: day, session: placed, added: []))
        }
        var misses: [Miss] = []
        let ids = Set(sessions.map(\.id))
        let movable = sessions.filter { !isFixed($0) && !isRest($0) }
            .map { s in s.brickAfter.map(ids.contains) == false ? StudioChain.alone(s) : s }.sorted(by: priority)
        for s in movable where s.brickAfter == nil {
            // A ride and the run off it are placed as one block, never shortened apart.
            let after = StudioChain.followers(of: s.id, in: movable)
            var block = s
            var rules = context
            if !after.isEmpty {
                block.minutes += after.reduce(0) { $0 + $1.minutes }
                rules.rules.allowShortening = false
            }
            switch placeOne(block, dates: dates, occupied: occupied, reference: weekStart, context: rules) {
            case .success(let (found, added)):
                var slot = found
                if !after.isEmpty { slot.minutes = s.minutes; slot.session.minutes = s.minutes }
                occupied.append(slot)
                placements.append(Placement(day: slot.day, session: slot.session, added: added))
                var end = slot.start + slot.minutes
                for f in after {
                    var next = Slot(day: slot.day, offset: slot.offset, start: end, minutes: f.minutes, session: f)
                    next.session.weekday = slot.session.weekday
                    next.session.startMinute = min(end, 24 * 60 - 1)
                    occupied.append(next)
                    placements.append(Placement(day: next.day, session: next.session, added: []))
                    end += f.minutes
                }
            case .failure(let why):
                misses += ([s] + after).map { Miss(sessionId: $0.id, reason: why.reason) }
            }
        }
        placements.sort { ($0.day, $0.startMinute, $0.session.id) < ($1.day, $1.startMinute, $1.session.id) }
        return Result(placements: placements, unplaced: misses)
    }

    /// Places week `weekIndex` of `plan` with the wearer's habits from `profile`.
    public static func place(plan: StudioPlan, weekIndex: Int, profile: AthleteProfile? = nil,
                             busy: [String: [ClosedRange<Int>]] = [:], from: String? = nil, rules: Rules = .init(),
                             library: [String: TrainingExercise] = [:]) -> Result {
        let context = Context(availability: plan.availability, busy: busy,
                              adherence: profile?.adherenceByWeekday ?? [:],
                              usualStart: profile?.usualStartByWeekday ?? [:], rules: rules, library: library,
                              goals: plan.goals)
        let start = plan.weekStart(weekIndex)
        let week = plan.week(weekIndex)
        return place(week.filter { !isFixed($0) }, weekStart: start, context: context,
                     fixed: plan.availability.fixed + week.filter(isFixed), from: from)
    }

    // MARK: One session

    struct Failure: Error { let reason: Unplaced }

    /// The best feasible place for `session` among `dates`, given what is already placed.
    static func placeOne(_ session: StudioSession, dates: [String], occupied: [Slot], reference: String,
                         context: Context) -> Swift.Result<(Slot, [StudioReason]), Failure> {
        let rules = context.rules
        var lengths = [session.minutes]
        if rules.allowShortening, session.minutes > 0 {
            let floor = Int((Double(session.minutes) * rules.minimumShare).rounded(.up))
            lengths += Array(stride(from: session.minutes - 5, through: floor, by: -5))
            if lengths.last != floor { lengths.append(floor) }
        }
        let floor = Int((Double(session.minutes) * rules.minimumShare).rounded(.up))
        var worst: Unplaced = .noAvailableDay
        for minutes in lengths {
            let candidate = minutes == session.minutes ? session : PlanAdaptation.compress(session, toMinutes: minutes)
            guard minutes == session.minutes || (candidate.minutes <= minutes && candidate.minutes >= floor)
            else { continue }
            var best: (Slot, [Double])?
            for day in dates {
                if takesLastRestDay(session, day: day, occupied: occupied, reference: reference) {
                    if Unplaced.spacing.rank > worst.rank { worst = .spacing }
                    continue
                }
                switch check(candidate, day: day, occupied: occupied, reference: reference, context: context) {
                case .success(let slot):
                    let score = dayScore(slot, planned: session, context: context)
                    if best == nil || score.lexicographicallyPrecedes(best!.1) { best = (slot, score) }
                case .failure(let f):
                    if f.reason.rank > worst.rank { worst = f.reason }
                }
            }
            guard var slot = best?.0 else { continue }
            var added: [StudioReason] = []
            if candidate.minutes < session.minutes { added.append(.shortenedForTime) }
            if movedForCalendar(session, to: slot, dates: dates, occupied: occupied, reference: reference,
                                context: context) {
                added.append(.movedForCalendar)
            } else if !(context.busy[slot.day] ?? []).isEmpty {
                added.append(.placedInFreeWindow)
            }
            slot.session.reasons += added.filter { !slot.session.reasons.contains($0) }
            return .success((slot, added))
        }
        return .failure(Failure(reason: worst))
    }

    /// Whether a move would fill the week's last day without a session: a rest day stays empty. The session's own
    /// weekday is always open to it, so a week the wearer planned full is placed as it was planned.
    static func takesLastRestDay(_ session: StudioSession, day: String, occupied: [Slot], reference: String) -> Bool {
        guard StudioDay.weekday(day) != session.weekday else { return false }
        let week = Int((Double(offset(day, reference)) / 7).rounded(.down))
        let taken = Set(occupied.filter { Int((Double($0.offset) / 7).rounded(.down)) == week }.map(\.day))
        return !taken.contains(day) && taken.count >= 6
    }

    /// Whether `session` fits on `day`, and where: the slot with the best start, or the first rule that failed.
    static func check(_ session: StudioSession, day: String, occupied: [Slot], reference: String,
                      context: Context) -> Swift.Result<Slot, Failure> {
        let rules = context.rules
        guard let weekday = StudioDay.weekday(day), let avail = context.availability.day(weekday), avail.minutes > 0
        else { return .failure(Failure(reason: .noAvailableDay)) }
        let sameDay = occupied.filter { $0.day == day && $0.session.id != session.id }
        let used = sameDay.filter { !$0.fixed }.reduce(0) { $0 + $1.minutes }
        guard used + session.minutes <= avail.minutes else { return .failure(Failure(reason: .dayTooShort)) }
        if let id = session.brickAfter, let before = sameDay.first(where: { $0.session.id == id }) {
            // The run starts when its ride ends, whatever else the day holds.
            let start = before.start + before.minutes
            guard windowFits(start, session.minutes, day: day, context: context) else {
                return .failure(Failure(reason: .noFreeWindow))
            }
            var slot = Slot(day: day, offset: offset(day, reference), start: start, minutes: session.minutes, session: session)
            slot.session.weekday = weekday
            slot.session.startMinute = start
            return .success(slot)
        }
        let others = sameDay.filter { $0.session.brickAfter == nil }
        guard others.isEmpty || (avail.allowsDouble && others.count < 2) else {
            return .failure(Failure(reason: .dayFull))
        }
        let ideal = idealStart(session, day, context)
        let off = offset(day, reference)
        var starts = Set(stride(from: rules.earliest, through: rules.latest, by: rules.startStep))
        starts.insert(ideal)
        for b in context.busy[day] ?? [] { starts.insert(b.upperBound) }
        for o in sameDay {
            for gap in Set([leastGapHours(session, o.session, rules: rules), rules.doubleGapHours]) {
                starts.insert(o.start + o.minutes + gap * 60)
                starts.insert(o.start - session.minutes - gap * 60)
            }
        }
        let framed = starts.filter { windowFits($0, session.minutes, day: day, context: context) }.sorted()
        guard !framed.isEmpty else { return .failure(Failure(reason: .noFreeWindow)) }
        /// Whether a start keeps `hours` from every session of the day, the hours read per pair.
        func keeps(_ s: Int, _ hours: (Slot) -> Int) -> Bool {
            sameDay.allSatisfy { o in
                let gap = hours(o) * 60
                return s >= o.start + o.minutes + gap || s + session.minutes + gap <= o.start
            }
        }
        let apart = framed.filter { s in keeps(s) { leastGapHours(session, $0.session, rules: rules) } }
        guard !apart.isEmpty else { return .failure(Failure(reason: .dayFull)) }
        let slots = apart.map { Slot(day: day, offset: off, start: $0, minutes: session.minutes, session: session) }
            .filter { !conflicts($0, occupied, context: context) }
        guard !slots.isEmpty else { return .failure(Failure(reason: .spacing)) }
        // The preferred order on a shared day, then the preferred gap, then nearest to the ideal start, then earlier.
        let first = strengthFirst(context.goals)
        func key(_ s: Slot) -> (Int, Int, Int, Int) {
            (orderPenalty(s, sameDay, strengthFirst: first), keeps(s.start) { _ in rules.doubleGapHours } ? 0 : 1,
             abs(s.start - ideal), s.start)
        }
        let best = slots.min { key($0) < key($1) }!
        var s = best
        s.session.weekday = weekday
        s.session.startMinute = s.start
        return .success(s)
    }

    /// The start the session aims for on `day`: the day's preferred start, the session's own time, the wearer's
    /// usual start that weekday, else 18:00 (a neutral default with no source; any preference replaces it).
    static func idealStart(_ s: StudioSession, _ day: String, _ context: Context) -> Int {
        guard let wd = StudioDay.weekday(day) else { return 18 * 60 }
        return context.availability.day(wd)?.preferredStart ?? s.startMinute ?? context.usualStart[wd] ?? 18 * 60
    }

    /// Session plus buffer inside the frame, outside busy intervals (half-open, [start, end)) and before the hour
    /// ahead of sleep.
    static func windowFits(_ start: Int, _ minutes: Int, day: String, context: Context) -> Bool {
        let r = context.rules
        let end = start + minutes + r.bufferMinutes
        guard start >= r.earliest, end <= r.latest else { return false }
        for b in context.busy[day] ?? [] where start < b.upperBound && b.lowerBound < end { return false }
        if let sleep = r.sleepStart {
            let s = sleep < 12 * 60 ? sleep + 24 * 60 : sleep
            if start + minutes > s - 60 { return false }
        }
        return true
    }

    // MARK: Spacing

    /// Whether the slot breaks the hard-day spacing or the legs-before-key rule against any placed slot.
    static func conflicts(_ slot: Slot, _ occupied: [Slot], context: Context) -> Bool {
        let r = context.rules
        let legs = isHeavyLowerBody(slot.session, library: context.library)
        let key = isKeyEndurance(slot.session)
        for o in occupied where o.session.id != slot.session.id {
            if StudioChain.linked(slot.session, o.session) { continue }
            if isHard(slot.session), isHard(o.session), abs(slot.offset - o.offset) * 24 < r.hardGapHours { return true }
            if legs, isKeyEndurance(o.session), slot.t0 < o.t0, o.t0 - slot.t1 < r.legsBeforeKeyHours * 60 { return true }
            if key, isHeavyLowerBody(o.session, library: context.library), o.t0 < slot.t0,
               slot.t0 - o.t1 < r.legsBeforeKeyHours * 60 { return true }
        }
        return false
    }

    /// The least hours two sessions of one day keep: strength and endurance `concurrentMinGapHours` (or the rules' own
    /// gap when that is shorter), any other pair the rules' gap.
    static func leastGapHours(_ a: StudioSession, _ b: StudioSession, rules: Rules) -> Int {
        let concurrent = a.family.isStrength != b.family.isStrength
            && (SolverDemands.isEndurance(a.family) || SolverDemands.isEndurance(b.family))
        return concurrent ? min(rules.doubleGapHours, StudioConstants.concurrentMinGapHours) : rules.doubleGapHours
    }

    /// Whether strength comes first on a day it shares with hard endurance: when a strength or muscle goal ranks above
    /// the endurance goals, or when there is no endurance goal. An endurance goal ranked higher, or alone, turns the
    /// order round, so its key session is done fresh (science.md topic 1).
    static func strengthFirst(_ goals: StudioGoalStack?) -> Bool {
        guard let endurance = goals?.goals.firstIndex(where: \.isEndurance) else { return true }
        guard let strength = goals?.goals.firstIndex(where: \.isStrength) else { return false }
        return strength < endurance && StudioConstants.strengthFirstWhenStrengthRanksHigher
    }

    /// 1 when strength and a hard endurance session of one day come in the other order than `strengthFirst` asks for.
    static func orderPenalty(_ slot: Slot, _ sameDay: [Slot], strengthFirst: Bool) -> Int {
        for o in sameDay {
            let strength: Slot, endurance: Slot
            if slot.session.family.isStrength, o.session.isHardEndurance { (strength, endurance) = (slot, o) }
            else if slot.session.isHardEndurance, o.session.family.isStrength { (strength, endurance) = (o, slot) }
            else { continue }
            if (strength.start < endurance.start) != strengthFirst { return 1 }
        }
        return 0
    }

    /// A hard session for spacing: the session's effort is threshold or harder (`PlannedDay.Intent.hard`).
    public static func isHard(_ s: StudioSession) -> Bool {
        if case .rest = s.content { return false }
        return s.intent == .hard
    }

    public static func isKeyEndurance(_ s: StudioSession) -> Bool {
        guard case .endurance = s.content else { return false }
        return s.isKey
    }

    /// Hard working sets of squat, hinge or lunge patterns that make a strength session "heavy legs".
    public static let heavyLegSets = 3

    /// A heavy lower-body session: strength, effort above steady, and at least `heavyLegSets` hard sets of squat,
    /// hinge or lunge exercises (the patterns that load the legs under heavy external load).
    public static func isHeavyLowerBody(_ s: StudioSession, library: [String: TrainingExercise] = [:]) -> Bool {
        guard case .strength(let st) = s.content, s.effort > .steady else { return false }
        var sets = 0
        for ex in st.exercises {
            guard let a = anatomy(ex.exerciseId, library),
                  [.squat, .hinge, .lunge].contains(a.movementPattern) else { continue }
            sets += ex.sets.filter(\.isHard).count
        }
        return sets >= heavyLegSets
    }

    static func anatomy(_ id: String, _ library: [String: TrainingExercise]) -> ExerciseAnatomy? {
        if let ex = library[id] { return TrainingMuscleProjection.anatomy(for: ex) }
        let bare = id.split(separator: ":").last.map(String.init) ?? id
        return ExerciseAnatomyCatalog.resolve(title: bare.replacingOccurrences(of: "-", with: " "), canonicalId: bare)
    }

    // MARK: Helpers

    struct Slot: Equatable {
        var day: String
        /// Days from the reference day.
        var offset: Int
        var start: Int
        var minutes: Int
        var session: StudioSession
        var fixed = false
        var t0: Int { offset * 24 * 60 + start }
        var t1: Int { t0 + minutes }
    }

    static func offset(_ day: String, _ reference: String) -> Int { StudioDay.days(from: reference, to: day) ?? 0 }

    static func isFixed(_ s: StudioSession) -> Bool { if case .fixed = s.content { return true }; return false }
    static func isRest(_ s: StudioSession) -> Bool { if case .rest = s.content { return true }; return false }

    /// Placement order: key, hard, longer, planned weekday, id.
    static func priority(_ a: StudioSession, _ b: StudioSession) -> Bool {
        let ka = (a.isKey ? 0 : 1, isHard(a) ? 0 : 1, -a.minutes, a.weekday.rawValue, a.id)
        let kb = (b.isKey ? 0 : 1, isHard(b) ? 0 : 1, -b.minutes, b.weekday.rawValue, b.id)
        return ka < kb
    }

    /// Adherence of a weekday, the mean of the known weekdays when unknown (never read as a bad day).
    static func adherence(_ wd: TrainingWeekday, _ context: Context) -> Double {
        if let v = context.adherence[wd]?.value { return v }
        let known = context.adherence.values.map(\.value)
        return known.isEmpty ? 1 : known.reduce(0, +) / Double(known.count)
    }

    /// Lower is better. Key sessions: adherence first; others: distance from the planned weekday first.
    static func dayScore(_ slot: Slot, planned: StudioSession, context: Context) -> [Double] {
        let wd = StudioDay.weekday(slot.day) ?? planned.weekday
        let a = -((adherence(wd, context) * 100).rounded() / 100)
        let raw = abs(wd.rawValue - planned.weekday.rawValue)
        let distance = Double(min(raw, 7 - raw))
        let time = Double(abs(slot.start - idealStart(planned, slot.day, context)))
        return planned.isKey ? [a, distance, time, Double(slot.offset)] : [distance, a, time, Double(slot.offset)]
    }

    /// Whether the calendar moved the session: its planned day and ideal start would have fitted without the busy
    /// intervals, and the placement is elsewhere.
    static func movedForCalendar(_ s: StudioSession, to slot: Slot, dates: [String], occupied: [Slot],
                                 reference: String, context: Context) -> Bool {
        guard let planned = dates.first(where: { StudioDay.weekday($0) == s.weekday }) else { return false }
        let ideal = idealStart(s, planned, context)
        if slot.day == planned && slot.start == ideal { return false }
        guard !(context.busy[planned] ?? []).isEmpty else { return false }
        var free = context
        free.busy[planned] = nil
        var probe = s; probe.startMinute = ideal
        guard case .success(let alt) = check(probe, day: planned, occupied: occupied, reference: reference,
                                             context: free), alt.start == ideal else { return false }
        return !windowFits(ideal, s.minutes, day: planned, context: context)
    }
}
