import Foundation

// MARK: - Training Studio: the solver's season and session content
//
// Turns the solver's week (which sessions, on which days, how long) into the plan's phases: a week template per phase
// with a growth rule, the race week, and field-test weeks as explicit overrides built from the same growth rule. The
// content reuses the existing planners instead of writing its own:
//   - strength sessions are `PlanBuilder` drafts (split, exercise choice, sets, repetitions, rests, spared parts,
//     wanted and avoided exercises, the safety limits), converted to `StudioStrength` with repetitions-in-reserve
//     targets from `targetRIRStrength` / `targetRIRHypertrophy`;
//   - endurance sessions are `LadderCatalog` steps (the running plan's easy, threshold and interval sessions, the
//     walking ladder's brisk and hill walks) converted to `StudioStep`s, with critical-speed targets when the profile
//     has a critical speed;
//   - mobility sessions are fixed drill keys; fixed sessions are copied in as `.fixed`.
// Endurance minutes grow by `weeklyGrowth` inside base and build phases, never past what the day holds and never past
// `singleSessionCap` times the longest session of the previous four weeks; each phase is checked week by week through
// `StudioGrowthRule`, the reader the board uses, and its growth is lowered until every week passes.
//
// Analysis migration required: no. Plans are input.

enum SolverStrength {
    static let mainPatterns: Set<TrainingMovementPattern> = [.squat, .hinge, .lunge, .horizontalPush, .verticalPush,
                                                             .horizontalPull, .verticalPull]
    static let legPatterns: Set<TrainingMovementPattern> = [.squat, .hinge, .lunge]

    /// The split's lean from the highest-ranked strength or muscle goal.
    static func emphasis(_ goals: StudioGoalStack) -> TrainingEmphasis {
        switch goals.goals.first(where: \.isStrength)?.kind {
        case .strength?: return .strength
        case .muscle?: return .hypertrophy
        default: return .balanced
        }
    }

    static func heavyLegs(_ template: PlanBuilder.DayTemplate) -> Bool {
        template.slots.contains { $0.isCompound && legPatterns.contains($0.pattern) }
    }

    /// How a strength session is prescribed in a phase.
    struct Dose: Equatable {
        var emphasis: TrainingEmphasis
        var rirMain: Double
        var rirAccessory: Double
        /// Working sets added per exercise (realisation drops one).
        var setsDelta: Int
        /// Repetitions added to a main lift's range: the "More reps" weeks of a model that keeps its lifts and rests.
        var repsDelta = 0
    }

    static func dose(goals: StudioGoalStack, model: StudioPeriodization, phase: StudioPhase.Kind,
                     dayIndex: Int) -> Dose {
        let rs = StudioConstants.targetRIRStrength
        let rh = StudioConstants.targetRIRHypertrophy
        let mid = (rs.lowerBound + rs.upperBound) / 2
        switch goals.goals.first(where: \.isStrength)?.kind {
        case .muscle?:
            return Dose(emphasis: .hypertrophy, rirMain: rh.upperBound - 1, rirAccessory: rh.lowerBound + 1,
                        setsDelta: 0)
        case .strength?:
            switch model {
            case .undulating:
                // Heavy, volume and light days in turn (daily undulating). The heavy day follows the block, so a week
                // called "More reps" and one called "Heaviest" are not the same week.
                switch dayIndex % 3 {
                case 0 where phase == .accumulation:
                    return Dose(emphasis: .strength, rirMain: mid, rirAccessory: mid, setsDelta: 0, repsDelta: 2)
                case 0 where phase == .realization:
                    return Dose(emphasis: .strength, rirMain: rs.lowerBound, rirAccessory: mid, setsDelta: 0)
                case 0: return Dose(emphasis: .strength, rirMain: mid, rirAccessory: mid, setsDelta: 0)
                case 1: return Dose(emphasis: .hypertrophy, rirMain: mid, rirAccessory: mid, setsDelta: 0)
                default: return Dose(emphasis: .balanced, rirMain: rs.upperBound, rirAccessory: rs.upperBound,
                                     setsDelta: 0)
                }
            case .block:
                switch phase {
                case .intensification, .build:
                    return Dose(emphasis: .strength, rirMain: mid, rirAccessory: mid, setsDelta: 0)
                case .realization, .peak, .taper, .race:
                    return Dose(emphasis: .strength, rirMain: rs.lowerBound, rirAccessory: mid, setsDelta: -1)
                default:
                    return Dose(emphasis: .hypertrophy, rirMain: rs.upperBound, rirAccessory: rs.upperBound,
                                setsDelta: 0)
                }
            default:
                // Linear, a beginner's model: the groundwork and the "More reps" weeks learn the same lifts with more
                // repetitions and more in reserve; the blocks after them are the heavier strength dose.
                if phase == .accumulation || phase == .base {
                    return Dose(emphasis: .strength, rirMain: rs.upperBound, rirAccessory: rs.upperBound,
                                setsDelta: 0, repsDelta: 2)
                }
                return Dose(emphasis: .strength, rirMain: mid, rirAccessory: mid, setsDelta: 0)
            }
        default:
            // Health, maintenance and support work: well short of failure.
            return Dose(emphasis: .balanced, rirMain: rs.upperBound, rirAccessory: rs.upperBound, setsDelta: 0)
        }
    }
}

/// Builds the phases of one candidate.
struct SolverSeason {
    let ctx: SolverContext
    let layout: SolverLayout
    let strategy: StudioStrategy.Kind
    let demands: [SolverDemand]
    let shapes: [PhaseShape]
    let catalog: [TrainingExercise]
    /// Strength sessions already built, by everything that shapes them (the growth search rebuilds templates).
    let cache: Cache

    final class Cache {
        var strength: [String: StudioSession?] = [:]
        /// `PlanBuilder` drafts by the request fields that differ inside one solve.
        var drafts: [String: PlanDraft] = [:]
        /// The catalogue read once, and the leg load of every strength session already counted.
        var catalogue: StudioCatalogue?
        var legs: [StudioSession: Double] = [:]
    }

    private var request: StudioRequest { ctx.request }
    private var goals: StudioGoalStack { request.goals }

    // MARK: Fixed facts of the week

    private var assignment: [(weekday: TrainingWeekday, template: Int, legs: Bool, upperOnly: Bool)] {
        SolverRules.strengthAssignment(layout.placed, ctx: ctx) ?? []
    }

    /// The most minutes each placed session may grow to on its day.
    private func dayCaps() -> [Int: Int] {
        if multisport != nil { return MultisportWeek.caps(layout.placed, ctx: ctx) }
        var caps: [Int: Int] = [:]
        for day in ctx.days {
            let here = layout.placed.enumerated().filter { $0.element.weekday == day.weekday }
            let used = here.reduce(0) { $0 + $1.element.minutes }
            let growing = here.filter { $0.element.item.isEnduranceKind }
            let left = max(0, ctx.free(day) - used)
            for (k, p) in here {
                caps[k] = p.minutes + (p.item.isEnduranceKind ? left / max(1, growing.count) : 0)
            }
        }
        return caps
    }

    private func serves(_ item: SolverItem) -> [String] {
        demands.compactMap { d -> String? in
            guard let id = d.goalId else { return nil }
            let n = d.need(strategy)
            switch item.kind {
            case .long, .quality, .easy:
                let endurance = (d.family == item.family || d.legs.contains(item.family))
                    && (n.enduranceMinutes > 0 || n.enduranceSessions > 0 || n.long || n.quality > 0)
                return endurance || n.activeMinutes > 0 ? id : nil
            case .strength: return n.strengthSessions > 0 ? id : nil
            case .mobility: return n.mobilitySessions > 0 ? id : nil
            }
        }
    }

    /// The most working sets per exercise a strength session holds in this strategy, nil for the full prescription:
    /// the minimal week gives a muscle goal two (Iversen 2021: at least four sets per muscle over two sessions) and
    /// everything else its maintenance set; the primary-first week holds strength at maintenance when the primary
    /// goal is not a strength goal.
    ///
    /// Strength that is no goal of its own (the health dose a weight-loss or health plan keeps) is not something held
    /// at maintenance: it gets two working sets, so its session is a session rather than the day's leftover (persona
    /// bank finding 5; ACSM 2009 one to three sets for novices).
    private var strengthSetCap: Int? {
        let maintenance = Periodization.maintenanceDose(age: ctx.request.age).setsPerExercise
        let primaryStrength = goals.primary?.isStrength ?? false
        let strengthGoal = goals.goals.contains(where: \.isStrength)
        switch strategy {
        case .minimal:
            if SolverDemands.promisesStrength(request) { return max(maintenance, 2) }
            return goals.primary?.kind == .muscle ? 2 : maintenance
        case .primaryFirst: return primaryStrength ? nil : (strengthGoal ? maintenance : max(maintenance, 2))
        case .balanced: return nil
        }
    }

    private var strengthAtMaintenance: Bool { strengthSetCap != nil && !(goals.primary?.isStrength ?? false) }

    private var sparedGentle: Set<TrainingMovementPattern> {
        request.setup.spare.reduce(into: Set<TrainingMovementPattern>()) { $0.formUnion($1.gentle) }
    }

    private var stepsHeld: Bool {
        BodyCare.holdsSteps(request.setup.spare.map { BodyCare.Mark(part: $0, until: nil) })
    }

    // MARK: Build

    func build() -> (phases: [StudioPhase], overrides: [Int: [StudioSession]]) {
        let placed = layout.placed
        let caps = dayCaps()
        var levels: [Int: Int] = [:]
        for (k, p) in placed.enumerated() where p.item.isEnduranceKind { levels[k] = p.minutes }
        var preTaper = levels
        // Every week built so far, as `StudioPlan.week` will read it (overrides included): the growth limits'
        // reference.
        var history: [[StudioSession]] = []
        var phases: [StudioPhase] = []
        var overrides: [Int: [StudioSession]] = [:]
        var weekStart = 0
        let lighterShare = goals.primary?.isStrength == true ? StudioConstants.deloadSetShare
                                                             : RunWeekPlanner.lighterShare
        let races = racesOnTheWay
        let familyHolds = placed.contains { [.running, .walking, .hiking].contains($0.item.family) } && stepsHeld

        for (pi, shape) in shapes.enumerated() {
            if shape.kind == .taper || shape.kind == .race,
               pi == 0 || (shapes[pi - 1].kind != .taper && shapes[pi - 1].kind != .race) {
                preTaper = levels
            }
            if shape.kind == .race, let race = raceGoal {
                var share = 1.0
                var template = raceWeek(race: race, phaseIndex: pi, levels: preTaper, share: share)
                for _ in 0..<20 where !passes([template], from: weekStart, history: history, caps: caps) {
                    share *= 0.9
                    template = raceWeek(race: race, phaseIndex: pi, levels: preTaper, share: share)
                }
                template = withRaces(template, week: weekStart, races: races) ?? template
                phases.append(StudioPhase(id: phaseId(pi), kind: .race, weeks: 1, template: template))
                history.append(template)
                weekStart += 1
                continue
            }
            var step = shape.enduranceGrows && !familyHolds ? StudioConstants.weeklyGrowth - 1 : 0
            let grown = (0..<shape.weeks).filter { !shape.isLighter($0) }
                .map { $0 - (shape.lighterEvery > 0 ? $0 / shape.lighterEvery : 0) }.max() ?? 0
            var minutes: [Int: Int] = [:]
            for (k, level) in levels {
                if shape.kind == .taper {
                    minutes[k] = Int((Double(preTaper[k] ?? level) * (1 - StudioConstants.taperVolumeCut.lowerBound))
                        .rounded())
                } else {
                    minutes[k] = phases.isEmpty ? level : min(Int(Double(level) * (1 + step)), caps[k] ?? level)
                }
            }
            // A session that already fills its day holds its length through the phase; the others grow. Shrinking it
            // so the phase's last week fits would make the phase start shorter than the one before ended.
            var held = shape.kind == .taper ? Set<Int>()
                : Set(minutes.keys.filter { k in minutes[k]! >= (caps[k] ?? 0) && (levels[k] ?? 0) >= (caps[k] ?? 0) })
            for k in held { minutes[k] = caps[k] ?? minutes[k]! }
            // Sessions a limit has stopped, beside those that fill their day already.
            var stopped = held
            var most = step
            func spread() {
                held = stopped
                step = MultisportWeek.growth(minutes, caps: caps, placed: placed, weak: multisport?.multisport?.weakLeg,
                                             held: &held, weeks: grown, most: most)
            }
            if multisport != nil, shape.kind != .taper { spread() }
            let growing = minutes.keys.filter { !held.contains($0) }
            if grown > 0, step > 0, !growing.isEmpty, multisport == nil {
                let start = Double(growing.reduce(0) { $0 + minutes[$1]! })
                let room = Double(growing.reduce(0) { $0 + (caps[$1] ?? 0) })
                var limit = pow(max(1, room / max(1, start)), 1 / Double(grown)) - 1
                if let race = raceGoal {
                    let family = SolverDemands.family(of: race, stack: goals)
                    let peak = Double(max(Periodization.peakWeekGoalMinutes(race, profile: request.profile),
                                          request.profile.weeklyMinutes(family) ?? 0))
                    let heldMinutes = Double(held.reduce(0) { $0 + minutes[$1]! })
                    limit = min(limit, pow(max(1, (peak - heldMinutes) / max(1, start)), 1 / Double(grown)) - 1)
                }
                step = max(0, min(step, limit))
            }
            for k in growing {
                let room = Double(caps[k] ?? 0) / pow(1 + step, Double(grown))
                minutes[k] = min(minutes[k]!, Int(room.rounded(.down)))
            }
            // Lower the growth, then the minutes, until every week of the phase (its field tests included) keeps the
            // day and the growth limits the validator reads (`StudioGrowthCaps`).
            var template: [StudioSession] = []
            var growth = StudioGrowth()
            var weeks: [[StudioSession]] = []
            var tested: [Int: [StudioSession]] = [:]
            for _ in 0..<(multisport == nil ? 60 : 120) {
                template = phaseTemplate(shape: shape, phaseIndex: pi, minutes: minutes, caps: caps)
                // No region above its weekly hard-set ceiling, by the validator's own limit and trimming (S27).
                let experience = request.profile.experience
                template = catalogue.cappingRegionSets(template) {
                    StudioCatalogue.regionLimit($0, profile: request.profile, experience: experience)
                }
                growth = StudioGrowth(enduranceStep: step, lighterEvery: shape.lighterEvery, lighterShare: lighterShare,
                                      holding: held.map { sessionId(pi, $0) } + heldQuality(template),
                                      alternates: programme != nil, repeatsGrow: multisport != nil)
                weeks = (0..<shape.weeks).map { StudioGrowthRule.apply(growth, to: template, weekInPhase: $0) }
                tested = [:]
                for n in weeks.indices {
                    let raced = withRaces(weeks[n], week: weekStart + n, races: races)
                    if let raced = clearedBeforeRace(raced ?? weeks[n], week: weekStart + n) ?? raced { tested[n] = raced }
                }
                let raced = tested
                for n in shape.testWeeks where n < shape.weeks && raced[n] == nil {
                    if let t = fieldTest(weeks[n], caps: caps) { tested[n] = t }
                }
                let read = weeks.indices.map { tested[$0] ?? weeks[$0] }
                let over = blocker(read, from: weekStart, history: history, caps: caps)
                if over == nil { break }
                // A field test that alone breaks a limit is left out rather than shrinking the phase for it.
                if tested.count > raced.count,
                   passes(weeks.indices.map { raced[$0] ?? weeks[$0] }, from: weekStart, history: history, caps: caps) {
                    tested = raced; break
                }
                // A race of several sports names what is over its limit: that session, or the sessions of that sport,
                // wait at their length or get shorter, and the other sports go on.
                if multisport != nil, let over, let these = concerned(over, minutes: minutes) {
                    // Too much in the phase's first week is no matter of growth: only a shorter start helps.
                    let growing = over.week > 0 && step > 0 ? these.filter { !held.contains($0) } : []
                    if growing.isEmpty {
                        for k in these { minutes[k] = max(10, Int(Double(minutes[k]!) * 0.95)) }
                        if over.week == 0, step > 0 { spread() }
                    } else {
                        stopped.formUnion(growing); held.formUnion(growing)
                    }
                    continue
                }
                if step > 0 { step = max(0, step - 0.02); most = step; continue }
                guard minutes.values.contains(where: { $0 > 10 }) else { break }
                // A race of several sports gives up its shorter sessions first: the long ride, the long run and the
                // long swim are what the race asks for.
                let shorter = multisport == nil ? [] : minutes.keys.filter { k in
                    let item = placed[k].item
                    return [.easy, .quality, .swim].contains(item.part) && minutes[k]! > max(item.minimum, item.size * 2 / 3)
                }
                for k in shorter.isEmpty ? Array(minutes.keys) : shorter {
                    minutes[k] = max(10, Int(Double(minutes[k]!) * 0.9))
                }
            }
            for (n, w) in weeks.enumerated() { history.append(tested[n] ?? w) }
            for k in levels.keys {
                let id = sessionId(pi, k)
                let lastGrown = (0..<shape.weeks).last { !shape.isLighter($0) } ?? 0
                if let s = weeks[lastGrown].first(where: { $0.id == id }) { levels[k] = s.minutes }
                // Swims are whole lengths and whole repeats, so they often end a little under their minutes. The next
                // phase goes on from the minutes, or the swimming would shrink with every phase.
                if multisport != nil, shape.kind != .taper, placed[k].item.family == .swimming, let planned = minutes[k] {
                    let grew = held.contains(k) ? 1 : pow(1 + step, Double(grown))
                    levels[k] = max(levels[k] ?? 0, Int(Double(planned) * grew))
                }
            }
            phases.append(StudioPhase(id: phaseId(pi), kind: shape.kind, weeks: shape.weeks, template: template,
                                      growth: growth, season: shape.season))
            for (n, t) in tested { overrides[weekStart + n] = t }
            weekStart += shape.weeks
        }
        return (phases, overrides)
    }

    private var raceGoal: StudioGoal? {
        guard let anchor = goals.anchorEvent(today: request.anchorDay), anchor.isEndurance else { return nil }
        return anchor
    }

    /// The race of several sports the week is built for, nil in every other plan.
    private var multisport: StudioGoal? { MultisportWeek.leading(request) }

    private func phaseId(_ pi: Int) -> String { "\(strategy.rawValue)-p\(pi)" }
    private func sessionId(_ pi: Int, _ k: Int) -> String { "\(strategy.rawValue)-p\(pi)-s\(k)" }

    // MARK: Caps

    /// Minutes the validator and the audit measure for a session (`StudioDuration`).
    private func measured(_ s: StudioSession) -> Double { StudioDuration.minutes(s, profile: request.profile) }

    /// Days from today to the start of plan week `i`.
    private func daysAhead(_ i: Int) -> Int {
        StudioDay.days(from: request.today, to: StudioDay.add(request.startDay, i * 7)) ?? 0
    }

    /// Whether weeks `from`, `from + 1`, ... keep every planned session inside its day's share and every growing
    /// family and session inside `StudioGrowthCaps`, the limits `PlanValidator` repairs to.
    private func passes(_ weeks: [[StudioSession]], from start: Int, history: [[StudioSession]],
                        caps: [Int: Int]) -> Bool {
        blocker(weeks, from: start, history: history, caps: caps) == nil
    }

    /// The first limit a run of weeks breaks.
    private struct Blocker {
        enum Limit {
            /// One session is longer than its day or its own growth limit allows.
            case session(Int)
            /// The week of one sport grows too fast.
            case family(PlannedDay.Family)
            /// The whole week asks too much.
            case total
        }
        var limit: Limit
        /// Which of the weeks, from 0.
        var week: Int
    }

    /// The placed sessions a limit is about; nil for the whole week and when none of them has minutes left to give.
    private func concerned(_ over: Blocker, minutes: [Int: Int]) -> [Int]? {
        let all: [Int]
        switch over.limit {
        case .session(let k): all = [k]
        case .family(let f): all = minutes.keys.filter { layout.placed[$0].item.family == f }.sorted()
        case .total: return nil
        }
        let able = all.filter { (minutes[$0] ?? 0) > 10 }
        return able.isEmpty ? nil : able
    }

    private func blocker(_ weeks: [[StudioSession]], from start: Int, history: [[StudioSession]],
                         caps: [Int: Int]) -> Blocker? {
        SolverMeter.count { $0.seasonPasses += 1 }
        var h = history
        for (n, week) in weeks.enumerated() {
            let previous = Array(h.suffix(4))
            let ahead = daysAhead(start + n)
            var families: [PlannedDay.Family: Double] = [:]
            for s in week where PlanRepair.grows(s) {
                let m = measured(s)
                let k = index(of: s.id).flatMap { $0 < layout.placed.count ? $0 : nil }
                if let k, m > Double(caps[k] ?? layout.placed[k].minutes) { return Blocker(limit: .session(k), week: n) }
                if let cap = StudioGrowthCaps.limits(family: s.family, previous: previous, daysAhead: ahead,
                                                     profile: request.profile).session, m > cap {
                    return Blocker(limit: k.map(Blocker.Limit.session) ?? .total, week: n)
                }
                families[s.family, default: 0] += m
            }
            for (f, total) in families.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
                if let cap = StudioGrowthCaps.limits(family: f, previous: previous, daysAhead: ahead,
                                                     profile: request.profile).week, total > cap { return Blocker(limit: .family(f), week: n) }
            }
            // The planned load (minutes times effort) climbs no faster than the audit allows: a phase that turns easy
            // minutes hard raises the load even when no session grows.
            // What the week asks of the legs, every sport and the leg lifts together. Cutting minutes cannot help a
            // week whose leg lifts alone are over it, so only then it is let through.
            let legs = week.filter { !$0.isRace }.map { (grows: PlanRepair.grows($0), points: legPoints($0)) }
            let budget = StudioLegLoad.budget(previous: previous.map { $0.filter { !$0.isRace }.map(legPoints).reduce(0, +) },
                                              daysAhead: ahead, profile: request.profile)
            if legs.reduce(0, { $0 + $1.points }) > budget + 1e-9,
               legs.filter({ !$0.grows }).reduce(0, { $0 + $1.points }) < budget { return Blocker(limit: .total, week: n) }
            let reference = previous.map(weekLoad).max() ?? 0
            if reference > 0, weekLoad(week) > reference * StudioConstants.weeklyCeiling + 1e-9 { return Blocker(limit: .total, week: n) }
            h.append(week)
        }
        return nil
    }

    /// The audit's weekly load (`PlanAudit.sessionLoad`), the race itself left out as the audit leaves it out.
    private func weekLoad(_ week: [StudioSession]) -> Double {
        week.filter { !$0.isRace }.map { PlanAudit.sessionLoad($0, profile: request.profile) }.reduce(0, +)
    }

    /// The catalogue, indexed once for the solve.
    private var catalogue: StudioCatalogue {
        if let made = cache.catalogue { return made }
        let made = StudioCatalogue(catalog)
        cache.catalogue = made
        return made
    }

    private func legPoints(_ s: StudioSession) -> Double {
        guard case .strength = s.content else {
            return StudioLegLoad.points(s, catalogue: catalogue, profile: request.profile)
        }
        if let known = cache.legs[s] { return known }
        let made = StudioLegLoad.points(s, catalogue: catalogue, profile: request.profile)
        cache.legs[s] = made
        return made
    }

    // MARK: Races on the way

    /// Dated races inside the plan that are not its anchor: tier B gets a small taper, tier C is trained through.
    private var racesOnTheWay: [StudioGoal] {
        let anchor = goals.anchorEvent(today: request.anchorDay)
        return goals.goals.filter { g in
            guard g.kind == .race, g.id != anchor?.id, let due = g.dueDay, due >= request.startDay else { return false }
            return anchor?.isEndurance != true || due < anchor!.dueDay!
        }.sorted { ($0.dueDay!, $0.id) < ($1.dueDay!, $1.id) }
    }

    /// Week `i` with the races on the way in it: the race takes its day, the days before it hold no hard session and
    /// no heavy legs (`hoursBetweenHardEndurance`, `heavyLegsBeforeKeyRunHours`), a tier B race shortens the endurance
    /// of its small taper, and the days after stay easy. Everything is decided by date, so a race on a Sunday also
    /// eases the Monday of the next week. Nil when no race touches the week.
    private func withRaces(_ week: [StudioSession], week i: Int, races: [StudioGoal]) -> [StudioSession]? {
        let start = StudioDay.add(request.startDay, i * 7)
        guard let first = StudioDay.weekday(start), !races.isEmpty else { return nil }
        func day(_ s: StudioSession) -> Int { SolverRules.forward(first, s.weekday) }
        var out = week
        var touched = false
        for race in races {
            guard let due = race.dueDay, let raceDay = StudioDay.weekday(due),
                  let raceOffset = StudioDay.days(from: start, to: due) else { continue }
            let minutes = SolverContent.raceMinutes(goal: race, profile: request.profile)
            let tier = race.effectiveTier ?? .b
            let taper = race.multisport == nil
                ? StudioConstants.smallTaperDays(raceMinutes: minutes, family: race.family ?? .running, tier: tier)
                : (tier == .c ? 0 : (race.taperDays(profile: request.profile).lowerBound + 1) / 2)
            let after = StudioConstants.easyDaysAfterRace(raceMinutes: minutes, tier: tier)
            let clear = StudioConstants.heavyLegsBeforeKeyRunHours / 24
            guard raceOffset + after >= 0, raceOffset - max(taper, clear) <= 6 else { continue }
            out = out.compactMap { s -> StudioSession? in
                if case .fixed = s.content { return s }
                if s.isRace { return s }
                let to = raceOffset - day(s)   // days from the session to the race
                if to == 0 { touched = true; return nil }
                let eased = (to > 0 && to <= clear) || (to < 0 && -to <= after)
                let tapered = to > 0 && to <= taper
                guard eased || tapered else { return s }
                var s = s
                switch s.content {
                case .endurance:
                    let short = tapered || (to < 0 && SolverRules.isLong(s))
                    let m = short ? Int(Double(s.minutes) * (1 - StudioConstants.taperVolumeCut.lowerBound)) : s.minutes
                    if eased && (s.isKey || s.effort > .easy) {
                        s = SolverContent.easier(s, minutes: m, profile: request.profile)
                    } else if short {
                        s = SolverContent.fitted(s, to: max(10, m), profile: request.profile)
                    }
                case .strength:
                    guard eased else { return s }
                    guard let light = StudioLegLoad.withoutHeavyLegs(s, catalogue: catalogue) else {
                        touched = true
                        return nil
                    }
                    s = light
                default: return s
                }
                if to > 0, !s.reasons.contains(.taper) { s.reasons.append(.taper) }
                touched = true
                return s
            }
            guard (0...6).contains(raceOffset) else { continue }
            out += SolverContent.raceDay(id: "\(strategy.rawValue)-w\(i)-race-\(race.id)", goal: race, weekday: raceDay,
                                         profile: request.profile, isPrimary: race.id == goals.primary?.id)
            // The race may have taken the week's rest day: the day before it is free then, or the day after.
            for d in [raceOffset - 1, raceOffset + 1] where Set(out.map(\.weekday)).count == 7 && (0...6).contains(d) {
                out.removeAll { s in
                    if case .fixed = s.content { return false }
                    return !s.isRace && day(s) == d
                }
            }
        }
        return touched ? out : nil
    }

    private func index(of id: String) -> Int? {
        guard let r = id.range(of: "-s", options: .backwards) else { return nil }
        return Int(id[r.upperBound...])
    }

    // MARK: Phase templates

    private func phaseTemplate(shape: PhaseShape, phaseIndex pi: Int, minutes: [Int: Int],
                               caps: [Int: Int]) -> [StudioSession] {
        var out: [StudioSession] = []
        var qualityIndex: [PlannedDay.Family: Int] = [:]
        var easyIndex: [PlannedDay.Family: Int] = [:]
        let strengthDays = assignment
        var setting = SolverContent.Setting(turn: shapes[..<pi].filter { $0.kind == shape.kind }.count, flat: stepsHeld)
        setting.weekMinutes = layout.placed.enumerated().filter { $0.element.item.family == .running }
            .reduce(0) { $0 + Double(minutes[$1.offset] ?? $1.element.minutes) }
        for (k, p) in layout.placed.enumerated() {
            let id = sessionId(pi, k)
            let serving = serves(p.item)
            switch p.item.kind {
            case .long, .quality, .easy:
                let m = minutes[k] ?? p.minutes
                guard m >= 10 else { continue }
                var nth = 0
                if p.item.kind == .quality { nth = qualityIndex[p.item.family, default: 0]; qualityIndex[p.item.family] = nth + 1 }
                if p.item.kind == .easy { nth = easyIndex[p.item.family, default: 0]; easyIndex[p.item.family] = nth + 1 }
                if let part = p.item.part, let race = multisport?.multisport {
                    let after = part == .brickRun ? out.last { $0.weekday == p.weekday && $0.family == .cycling }?.id : nil
                    if let own = MultisportContent.session(part, family: p.item.family, id: id, minutes: m, weekday: p.weekday, phase: shape.kind,
                                                           format: race.format, openWater: multisport?.openWater == true,
                                                           after: after, profile: request.profile,
                                                           pool: request.setup.poolLengthM ?? 25, serves: serving,
                                                           primaryId: goals.primary?.id) {
                        out.append(SolverContent.fitted(own, to: m, profile: request.profile))
                        continue
                    }
                }
                let session = SolverContent.endurance(id: id, kind: p.item.kind, family: p.item.family, minutes: m,
                                                      weekday: p.weekday, phase: shape.kind, nth: nth,
                                                      model: Periodization.enduranceModel(request),
                                                      profile: request.profile, serves: serving,
                                                      primaryId: goals.primary?.id,
                                                      pool: request.setup.poolLengthM ?? 25,
                                                      setting: with(setting, family: p.item.family))
                out.append(SolverContent.fitted(session, to: m, profile: request.profile))
            case .strength:
                guard let slot = strengthDays.first(where: { $0.weekday == p.weekday }),
                      let dayIndex = strengthDays.firstIndex(where: { $0.weekday == p.weekday }) else { continue }
                // In season one strength session a week holds strength (slice 4b, Rønnestad 2011).
                if shape.season == .inSeason && dayIndex > 0 { continue }
                let weeksToRace = shape.kind == .taper || shape.kind == .race ? shape.weeksToEvent : nil
                if let s = strengthSession(id: id, weekday: p.weekday, minutes: p.minutes, template: slot.template,
                                           count: strengthDays.count, dayIndex: dayIndex, phase: shape.kind,
                                           phaseIndex: pi, weeksToRace: weeksToRace, serves: serving,
                                           upperOnly: slot.upperOnly) {
                    out.append(s)
                }
            case .mobility:
                out.append(SolverContent.fitted(SolverContent.mobility(id: id, weekday: p.weekday, minutes: p.minutes,
                                                                       serves: serving, primaryId: goals.primary?.id,
                                                                       balance: request.setup.wantsBalance, balanceLevel: request.setup.balanceLevel ?? 1,
                                                                       withMobility: goals.goals.contains { $0.kind == .mobility },
                                                                       sportDrills: StudioSports.leading(goals)?.profile.drills),
                                                to: p.minutes, profile: request.profile))
            }
        }
        out += fixedCopies(pi)
        return SolverContent.keepEasyShare(out).map { SolverContent.declaredAsMeasured($0, profile: request.profile) }
    }

    /// The setting with the length of the race the sport's highest goal names.
    private func with(_ setting: SolverContent.Setting, family: PlannedDay.Family) -> SolverContent.Setting {
        var out = setting
        if multisport == nil, goals.goals.contains(where: { $0.openWater == true && $0.families == [family] }) {
            out.openWater = true
        }
        out.goalMinutes = goals.goals.first { $0.isEndurance && $0.family ?? .running == family && $0.distanceM != nil }
            .map { SolverContent.raceMinutes(goal: $0, profile: request.profile) }
        return out
    }

    /// Quality rides and runs hold their length through a phase: their blocks are written to fit together and stay
    /// inside the limits of their kind, so the easy riding and running grows around them and the next phase brings a
    /// longer one.
    private func heldQuality(_ template: [StudioSession]) -> [String] {
        template.filter { s in
            guard case .endurance = s.content, s.isKey, [.running, .cycling].contains(s.family) else { return false }
            return s.effort > .easy
        }.map(\.id)
    }

    private func fixedCopies(_ pi: Int) -> [StudioSession] {
        ctx.fixed.map { f in
            StudioSession(id: f.id, family: f.family, effort: f.effort, title: f.title, weekday: f.weekday,
                          startMinute: f.startMinute, minutes: f.minutes, isKey: f.isKey, serves: f.serves,
                          content: .fixed, reasons: f.reasons)
        }
    }

    // MARK: Race week

    /// The last two days before the main race, as the race page words them: the day before at most one short easy
    /// session to loosen up, two days before no endurance at all unless the race takes less than an hour. The day
    /// before a race on a week's first day lies in the week before. Nil when nothing changes.
    private func clearedBeforeRace(_ week: [StudioSession], week i: Int) -> [StudioSession]? {
        guard let race = raceGoal, let due = race.dueDay, let first = StudioDay.weekday(request.startDay),
              let raceOffset = StudioDay.days(from: StudioDay.add(request.startDay, i * 7), to: due) else { return nil }
        let rests = SolverContent.raceMinutes(goal: race, profile: request.profile) >= 60
        var loosened = false, touched = false
        let out = week.compactMap { s -> StudioSession? in
            guard case .endurance = s.content, !s.isRace else { return s }
            switch raceOffset - SolverRules.forward(first, s.weekday) {
            case 1:
                if loosened { touched = true; return nil }
                loosened = true
                let minutes = min(s.minutes, StudioConstants.looseningUpMinutes)
                guard minutes < s.minutes || s.effort > .easy else { return s }
                touched = true
                var short = s.effort > .easy || s.isKey ? SolverContent.easier(s, minutes: minutes, profile: request.profile)
                    : SolverContent.fitted(s, to: minutes, profile: request.profile)
                if !short.reasons.contains(.taper) { short.reasons.append(.taper) }
                return short
            case 2 where rests: touched = true; return nil
            default: return s
            }
        }
        return touched ? out : nil
    }

    private func raceWeek(race: StudioGoal, phaseIndex pi: Int, levels: [Int: Int],
                          share: Double) -> [StudioSession] {
        guard let due = race.dueDay, let raceDay = StudioDay.weekday(due),
              let startDay = StudioDay.weekday(request.startDay) else { return fixedCopies(pi) }
        let raceOffset = SolverRules.forward(startDay, raceDay)
        var out: [StudioSession] = []
        var strides = false
        for (k, p) in layout.placed.enumerated() {
            let offset = SolverRules.forward(startDay, p.weekday)
            guard p.item.part != .brickRun else { continue }   // the last days bring nothing new for the legs
            guard offset < raceOffset else { continue }   // easy days after the race (`easyDaysAfterRace`)
            let id = sessionId(pi, k)
            switch p.item.kind {
            case .long, .quality, .easy:
                let m = Int((Double(levels[k] ?? p.minutes) * (1 - StudioConstants.taperVolumeCut.upperBound) * share)
                    .rounded())
                guard m >= 10 else { continue }
                // Race week keeps its sessions short and easy; the first carries strides to keep the legs quick.
                let session = SolverContent.endurance(id: id, kind: .easy, family: p.item.family, minutes: m,
                                                      weekday: p.weekday, phase: strides ? .taper : .race, nth: 0,
                                                      model: Periodization.enduranceModel(request),
                                                      profile: request.profile, serves: serves(p.item),
                                                      primaryId: goals.primary?.id,
                                                      pool: request.setup.poolLengthM ?? 25)
                out.append(SolverContent.fitted(session, to: m, profile: request.profile))
                strides = true
            case .strength:
                guard let slot = assignment.first(where: { $0.weekday == p.weekday }),
                      let dayIndex = assignment.firstIndex(where: { $0.weekday == p.weekday }),
                      !(slot.legs && SolverRules.legsTooClose(p.weekday, keys: [raceDay])),
                      let s = strengthSession(id: id, weekday: p.weekday, minutes: p.minutes, template: slot.template,
                                              count: assignment.count, dayIndex: dayIndex, phase: .race,
                                              phaseIndex: pi, weeksToRace: 0, serves: serves(p.item),
                                              upperOnly: slot.upperOnly) else { continue }
                out.append(s)
            case .mobility:
                out.append(SolverContent.fitted(SolverContent.mobility(id: id, weekday: p.weekday, minutes: p.minutes,
                                                                       serves: serves(p.item),
                                                                       primaryId: goals.primary?.id,
                                                                       balance: request.setup.wantsBalance, balanceLevel: request.setup.balanceLevel ?? 1,
                                                                       withMobility: goals.goals.contains { $0.kind == .mobility }),
                                                to: p.minutes, profile: request.profile))
            }
        }
        out = clearedBeforeRace(out, week: shapes[..<pi].reduce(0) { $0 + $1.weeks }) ?? out
        out += SolverContent.raceDay(id: "\(strategy.rawValue)-p\(pi)-race", goal: race, weekday: raceDay,
                                     profile: request.profile, isPrimary: race.id == goals.primary?.id)
        return out + fixedCopies(pi)
    }

    // MARK: Strength

    private func strengthSession(id: String, weekday: TrainingWeekday, minutes: Int, template: Int, count: Int,
                                 dayIndex: Int, phase: StudioPhase.Kind, phaseIndex: Int, weeksToRace: Int?,
                                 serves: [String], upperOnly: Bool = false) -> StudioSession? {
        let key = "\(id)|\(weekday.rawValue)|\(minutes)|\(template)|\(count)|\(dayIndex)|\(phase.rawValue)|\(weeksToRace ?? -1)"
            + (upperOnly ? "|upper" : "") + (programme.map { "|p\($0.id)" } ?? "")
        if let hit = cache.strength[key] { return hit }
        let made = makeStrengthSession(id: id, weekday: weekday, minutes: minutes, template: template, count: count,
                                       dayIndex: dayIndex, phase: phase, phaseIndex: phaseIndex,
                                       weeksToRace: weeksToRace, serves: serves, upperOnly: upperOnly)
        cache.strength[key] = made
        return made
    }

    private func makeStrengthSession(id: String, weekday: TrainingWeekday, minutes: Int, template: Int, count: Int,
                                     dayIndex: Int, phase: StudioPhase.Kind, phaseIndex: Int, weeksToRace: Int?,
                                     serves: [String], upperOnly: Bool) -> StudioSession? {
        if let programme {
            return programmeSession(programme, id: id, weekday: weekday, minutes: minutes, dayIndex: dayIndex,
                                    serves: serves)
        }
        let model = Periodization.strengthModel(request)
        let dose = SolverStrength.dose(goals: goals, model: model, phase: phase, dayIndex: dayIndex)
        let days = max(2, count)
        let templates = PlanBuilder.split(days: days, emphasis: ctx.strengthEmphasis)
        guard template < templates.count else { return nil }
        var plan = PlanRequest(daysPerWeek: days, equipment: request.setup.usableEquipment,
                               experience: request.setup.experience, emphasis: dose.emphasis,
                               minutesPerSession: minutes, weightStepKg: request.setup.weightStepKg)
        let prefs = request.setup.strength
        plan.focus = (goals.goals.filter(\.isStrength).flatMap(\.regions) + (prefs?.focus ?? [])).reduce(into: []) {
            if !$0.contains($1) { $0.append($1) }
        }
        plan.spare = request.setup.spare
        plan.limits = request.limits
        // A held exercise is given by catalogue id; the builder compares identity keys.
        plan.avoided = request.setup.avoided.union(request.held).union(request.held.compactMap { id in
            catalog.first { $0.id == id }.map(ExerciseIdentity.key)
        })
        plan.pins = pins()
        plan.style = prefs?.style
        plan.supersets = prefs?.supersets
        let rotating = prefs?.rotation.map { $0 != .keep } ?? false
        if rotating { plan.rotation = PlanRotation(index: phaseIndex) }
        let order = assignment.sorted { $0.template < $1.template }.map(\.weekday)
        if order.count == days { plan.weekdays = order }
        // The key grows only for what is set, so a plan without preferences keeps the draft it always had.
        var draftKey = "\(days)|\(dose.emphasis.rawValue)|\(minutes)|\(order.map(\.rawValue))"
        if let style = plan.style { draftKey += "|s\(style.rawValue)" }
        if let use = plan.supersets { draftKey += "|ss\(use.rawValue)" }
        if rotating { draftKey += "|r\(phaseIndex)" }
        let draft = cache.drafts[draftKey] ?? PlanBuilder.draft(plan, exercises: catalog, now: 0)
        cache.drafts[draftKey] = draft
        guard let routine = draft.routines.first(where: { $0.title == templates[template].title }) else { return nil }
        var exercises: [StudioExercise] = []
        let goalLifts = Set(goals.goals.filter(\.isStrength).flatMap(\.lifts).map(\.exerciseId))
        // Superset ids become group numbers in session order.
        var groups: [UUID: Int] = [:]
        // A harder form only in blocks that build, never where specificity rules (D.2).
        let variantsAllowed = prefs?.rotation == .accessoriesAndVariants
            && ![.peak, .taper, .race, .realization].contains(phase)
        for (i, ex) in routine.exercises.enumerated() {
            // The day before a match or a key session: the leg lifts stay out (S28).
            if upperOnly, let p = draft.slots[ex.id]?.pattern, SolverStrength.legPatterns.contains(p) { continue }
            let main = draft.slots[ex.id].map { SolverStrength.mainPatterns.contains($0.pattern) } ?? false
            let working = ex.sets.filter { $0.phase != .warmup }
            var keep = working.count
            if let cap = strengthSetCap { keep = min(keep, cap) }
            keep = max(1, keep + dose.setsDelta)
            keep = HybridWeek.taperedSets(keep, weeksToRace: weeksToRace)
            let warmups = ex.sets.filter { $0.phase == .warmup }
            let pattern = draft.slots[ex.id]?.pattern
            let gentle = pattern.map { sparedGentle.contains($0) } ?? false
            // A main lift kept gentler for a spared part is never taken heavy: at least the lower end of the
            // hypertrophy repetitions and the widest strength reserve (BodyCare: hold, never ask for more).
            let rir = gentle ? StudioConstants.targetRIRStrength.upperBound : (main ? dose.rirMain : dose.rirAccessory)
            let sets = warmups.map { StudioSet(kind: .warmup, repsMin: $0.repsMin, repsMax: $0.repsMax) }
                + working.prefix(keep).map { set -> StudioSet in
                    let more = main ? dose.repsDelta : 0
                    var low = set.repsMin.map { $0 + more }, high = set.repsMax.map { $0 + more }
                    if gentle, let l = low {
                        low = max(l, StudioConstants.hypertrophyReps.lowerBound)
                        high = max(high ?? low!, low! + 2)
                    }
                    return StudioSet(kind: .working, repsMin: low, repsMax: high, rir: rir,
                                     durationS: set.targetDurationS)
                }
            let slot = draft.slots[ex.id]
            var variant: StudioLiftVariant?
            var finalSets = sets
            if variantsAllowed, main, let slot, slot.occurrence >= 1 {
                switch slot.pattern {
                case .squat, .horizontalPush, .verticalPush:
                    variant = phaseIndex % 2 == 0 ? .paused : .slowLowering
                case .hinge:
                    variant = phaseIndex % 2 == 0 ? .deficit : .slowLowering
                default: break
                }
                if let tempo = variant?.tempo {
                    finalSets = sets.map { var s = $0; if s.kind != .warmup { s.tempo = tempo }; return s }
                }
            }
            let why = Self.reasons(draft.reasons[ex.id], main: main, slot: slot,
                                   goalLift: goalLifts.contains(ex.exerciseId)
                                       || catalog.first { $0.id == ex.exerciseId }
                                           .map { goalLifts.contains(ExerciseIdentity.key($0)) } ?? false,
                                   exerciseId: ex.exerciseId, style: plan.style,
                                   rotated: draft.rotated.contains(ex.id), paired: ex.supersetId != nil)
            var group: Int?
            if let sid = ex.supersetId {
                group = groups[sid] ?? (groups.values.max() ?? 0) + 1
                groups[sid] = group
            }
            exercises.append(StudioExercise(id: "\(id)-e\(i)", exerciseId: ex.exerciseId, sets: finalSets,
                                            restSeconds: ex.restSeconds, supersetGroup: group, why: why,
                                            slot: slot, variant: variant))
        }
        // A pair whose main lift now carries a strength dose (6 repetitions or fewer) runs apart with full rests.
        for g in Set(exercises.compactMap(\.supersetGroup)) {
            let members = exercises.indices.filter { exercises[$0].supersetGroup == g }
            let heavy = members.contains { k in
                exercises[k].sets.contains { $0.kind == .working && ($0.repsMax ?? $0.repsMin ?? 99) <= 6 }
            }
            if heavy || members.count < 2 {
                for k in members {
                    exercises[k].supersetGroup = nil
                    exercises[k].why = exercises[k].why?.filter { $0 != .pairedForTime }
                }
            }
        }
        guard !exercises.isEmpty else { return nil }
        let sportAdded = sportSupport(into: &exercises, id: id, dayIndex: dayIndex, rir: dose.rirAccessory,
                                      legs: SolverStrength.heavyLegs(templates[template]) && !upperOnly)
        var reasons: [StudioReason] = []
        if let p = goals.primary?.id, serves.contains(p) { reasons.append(.servesPrimaryGoal) }
        reasons.append(strengthAtMaintenance ? .maintenanceDose : .heavyDay)
        if !request.setup.spare.isEmpty { reasons.append(.sparesBodyPart) }
        if phase == .taper || phase == .race { reasons.append(.taper) }
        if sportAdded { reasons.append(.sportSupport) }
        let title = upperOnly ? "Upper" : routine.title
        let session = StudioSession(id: id, family: .strength, effort: .hard, title: title, weekday: weekday,
                                    minutes: minutes, isKey: false, serves: serves,
                                    content: .strength(StudioStrength(exercises: exercises, progression: progression)),
                                    reasons: reasons)
        let pulls: Set<String> = Set(routine.exercises.enumerated().compactMap { i, ex in
            guard let p = draft.slots[ex.id]?.pattern, p == .horizontalPull || p == .verticalPull else { return nil }
            return "\(id)-e\(i)"
        })
        return SolverContent.fitted(session, to: minutes, profile: request.profile) { pulls.contains($0.id) }
    }

    /// The leading sport's support exercises (slice 5): up to two a session, taken in turn from the sport's list so
    /// the week's sessions share it out, inserted after the first two lifts so trimming for time takes the plain
    /// accessories first. Leg work only on a leg day. Only what the equipment allows, nothing the wearer avoids or
    /// already does, and nothing while
    /// a body part is spared (the sport list carries no reviewed load map yet). Two working sets well short of
    /// failure (NOOP); a carry is held 40 seconds. Returns whether anything was added.
    private func sportSupport(into exercises: inout [StudioExercise], id: String, dayIndex: Int, rir: Double,
                              legs: Bool) -> Bool {
        guard let sport = StudioSports.leading(goals), request.setup.spare.isEmpty, programme == nil,
              let name = sport.goal.sport?.rawValue else { return false }
        let equipment = request.setup.usableEquipment
        let present = Set(exercises.compactMap { e in catalog.first { $0.id == e.exerciseId }.map(ExerciseIdentity.key) })
        let ids = sport.profile.exercises
        guard !ids.isEmpty else { return false }
        var added: [StudioExercise] = []
        for k in 0..<ids.count where added.count < 2 {
            let exId = ids[(dayIndex * 2 + k) % ids.count]
            guard let ex = catalog.first(where: { $0.id == exId }),
                  StudioSports.usable(ex, equipment: equipment),
                  !request.setup.avoided.contains(ex.id), !request.setup.avoided.contains(ExerciseIdentity.key(ex)),
                  !present.contains(ExerciseIdentity.key(ex)),
                  !added.contains(where: { $0.exerciseId == ex.id }) else { continue }
            let pattern = TrainingMuscleProjection.anatomy(for: ex)?.movementPattern
            // Leg work only on a day that already trains the legs (the heavy-legs spacing holds, S28).
            if !legs, StudioSports.loadsLegs(ex) { continue }
            let carry = pattern == .carry
            let sets = (0..<2).map { _ in
                carry ? StudioSet(kind: .working, rir: rir, durationS: 40)
                      : StudioSet(kind: .working, repsMin: 8, repsMax: 12, rir: rir)
            }
            added.append(StudioExercise(id: "\(id)-sport\(added.count)", exerciseId: ex.id, sets: sets,
                                        restSeconds: 90, why: [.sport(name)]))
        }
        guard !added.isEmpty else { return false }
        exercises.insert(contentsOf: added, at: min(2, exercises.count))
        return true
    }

    /// How loads move in the logger: the wearer's choice, else linear for a beginner and double progression for
    /// everyone else, as the old planner chose (`PlanBuilder.progression`).
    private var progression: ProgressionPolicy {
        request.setup.strength?.progression ?? (request.setup.experience == .beginner ? .linear : .doubleProgression)
    }

    /// The published programme the wearer runs, when the catalogue knows it.
    private var programme: StudioProgrammes.Programme? {
        request.setup.strength?.programme.flatMap(StudioProgrammes.programme)
    }

    /// A strength day of a published programme: its sessions in turn by the day's place in the week (A, B, A), as
    /// published, neither fitted nor dosed; the next week takes the other turn (`StudioGrowth.alternates`).
    private func programmeSession(_ p: StudioProgrammes.Programme, id: String, weekday: TrainingWeekday, minutes: Int,
                                  dayIndex: Int, serves: [String]) -> StudioSession? {
        guard !p.sessions.isEmpty else { return nil }
        let turn = p.sessions[dayIndex % p.sessions.count]
        let exercises = turn.exercises.enumerated().map { i, ex in
            StudioExercise(id: "\(id)-e\(i)", exerciseId: ex.exerciseId, sets: ex.sets, restSeconds: ex.restSeconds,
                           supersetGroup: ex.supersetGroup, note: ex.note, why: ex.why, slot: ex.slot)
        }
        var reasons: [StudioReason] = []
        if let primary = goals.primary?.id, serves.contains(primary) { reasons.append(.servesPrimaryGoal) }
        reasons.append(.heavyDay)
        return StudioSession(id: id, family: .strength, effort: .hard, title: turn.title, weekday: weekday,
                             minutes: minutes, isKey: false, serves: serves,
                             content: .strength(StudioStrength(exercises: exercises,
                                                               progression: request.setup.strength?.progression ?? p.policy)),
                             reasons: reasons)
    }

    /// Why an exercise is there, most telling first: the wearer's choice, a goal's lift, a main lift, a focus, a spared
    /// part, the style, a new block's change and a pair for time.
    static func reasons(_ drafted: PlanReason?, main: Bool, slot: PlanPinSlot?, goalLift: Bool, exerciseId: String,
                        style: StudioStrengthStyle?, rotated: Bool, paired: Bool) -> [StudioExerciseReason] {
        var out: [StudioExerciseReason] = []
        if case .chosen = drafted { out.append(.chosen) }
        if goalLift { out.append(.goalLift(exerciseId)) }
        if main, let slot { out.append(.mainLift(slot.pattern)) }
        switch drafted {
        case .focus(let r): out.append(.focus(r))
        case .spares(let p): out.append(.spares(p))
        default: break
        }
        if let style, style != .mixed { out.append(.style(style)) }
        if rotated { out.append(.rotated) }
        if paired { out.append(.pairedForTime) }
        return out
    }

    /// Exercises pinned to their movement: every strength goal's lifts in rank order (so a bench goal is planned with
    /// a bench press), then the swaps kept on the board, then the exercises the wearer wants. A later pin for a
    /// pattern takes the next weekly occurrence, so two goal lifts of one movement both appear.
    private func pins() -> [PlanPin] {
        var seen: [TrainingMovementPattern: Int] = [:]
        var out: [PlanPin] = []
        for goal in goals.goals where goal.isStrength {
            for lift in goal.lifts {
                guard let ex = catalog.first(where: { $0.id == lift.exerciseId || ExerciseIdentity.key($0) == lift.exerciseId }),
                      let anatomy = TrainingMuscleProjection.anatomy(for: ex),
                      !out.contains(where: { $0.exerciseId == ex.id }) else { continue }
                let n = seen[anatomy.movementPattern, default: 0]
                seen[anatomy.movementPattern] = n + 1
                out.append(PlanPin(pattern: anatomy.movementPattern, occurrence: n, exerciseId: ex.id))
            }
        }
        for pin in request.setup.strength?.pins ?? [] where !out.contains(where: {
            $0.pattern == pin.pattern && $0.occurrence == pin.occurrence }) {
            out.append(pin)
        }
        for wanted in request.setup.wanted {
            guard let ex = catalog.first(where: { $0.id == wanted || ExerciseIdentity.key($0) == wanted }),
                  let anatomy = TrainingMuscleProjection.anatomy(for: ex) else { continue }
            let n = seen[anatomy.movementPattern, default: 0]
            seen[anatomy.movementPattern] = n + 1
            out.append(PlanPin(pattern: anatomy.movementPattern, occurrence: n, exerciseId: ex.id))
        }
        return out
    }

    // MARK: Field tests

    /// The week with a field test: the first key quality session of a run or walk becomes the test (it already has
    /// the spacing of a hard session), and the first strength session's first main lift that loads no spared part
    /// ends with an as-many-as-possible set (e1RM from a set of up to ten). Nil when nothing in the week can carry one.
    private func fieldTest(_ week: [StudioSession], caps: [Int: Int]) -> [StudioSession]? {
        var out = week
        var changed = false
        if let i = out.firstIndex(where: { s in
            s.isKey && s.effort > .easy && (s.family == .running || s.family == .walking)
                && !(SolverRules.isLong(s))
        }), let k = index(of: out[i].id) {
            let test = SolverContent.fieldTest(from: out[i])
            if measured(test) <= Double(caps[k] ?? 0) { out[i] = test; changed = true }
        }
        let spared = request.setup.spare.reduce(into: Set<TrainingMovementPattern>()) {
            $0.formUnion($1.avoided); $0.formUnion($1.gentle)
        }
        let byId = Dictionary(catalog.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        if let i = out.firstIndex(where: { if case .strength = $0.content { return true }; return false }),
           case .strength(var st) = out[i].content {
            if let e = st.exercises.firstIndex(where: { ex in
                guard let exercise = byId[ex.exerciseId],
                      let pattern = TrainingMuscleProjection.anatomy(for: exercise)?.movementPattern else { return false }
                return SolverStrength.mainPatterns.contains(pattern) && !spared.contains(pattern)
            }), let last = st.exercises[e].sets.lastIndex(where: { $0.kind == .working }) {
                st.exercises[e].sets[last].kind = .amrap
                out[i].content = .strength(st)
                out[i].reasons.append(.fieldTest)
                changed = true
            }
        }
        return changed ? out : nil
    }
}
