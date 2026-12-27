import Foundation

// MARK: - Training Studio: the one validator every plan passes
//
// Plans come from the engine, from the coach (a language model writing the whole plan), from imports of other
// people's plans and from the wearer's own edits. Every one passes `PlanValidator.validate` before it is stored or
// shown: what must be repaired is repaired, and each repair comes back as a `StudioFinding` code with its numbers, so
// the screens can say what changed and the coach can revise its plan from the codes.
//
// Repairs work on the plan's sources (phase templates and week overrides), never on a single computed week, so
// `StudioPlan.week(_:)` is valid for every week afterwards. A repair found in a grown week of a phase changes the
// phase's template, which is what made that week. The validator is deterministic and idempotent: validating a
// validated plan repairs nothing. A limit it cannot meet by a repair is reported as a `.notice` instead.
//
// Every limit is read from `StudioConstants`. The rules are planning habits and floors from the evidence
// (docs/fork/training-studio/science.md); nothing here claims that a plan prevents injury or is optimal.
//
// Analysis migration required: no. Plans are the wearer's input; nothing derived is stored.

/// What a plan is checked against.
public struct ValidationContext: Sendable {
    /// The exercises the wearer's library holds (starter, bundled, own, imported).
    public var catalogue: [TrainingExercise]
    /// What the safety layer holds back (`PlanLimits`, mapped once by the caller).
    public var limits: PlanLimits
    /// Body parts spared today (`BodyCare.active`); the plan's own `setup.spare` counts as well.
    public var spared: Set<BodyCare.Part>
    /// The equipment the wearer has now (canonical ids); empty means a full gym.
    public var equipment: Set<String>
    public var profile: AthleteProfile?
    public var age: Int?
    /// The local day (yyyy-MM-dd). Weeks that ended before it are history and are not repaired.
    public var today: String

    public init(catalogue: [TrainingExercise], limits: PlanLimits = .init(), spared: Set<BodyCare.Part> = [],
                equipment: Set<String> = [], profile: AthleteProfile? = nil, age: Int? = nil, today: String) {
        self.catalogue = catalogue; self.limits = limits; self.spared = spared; self.equipment = equipment
        self.profile = profile; self.age = age; self.today = today
    }
}

public enum PlanValidator {

    /// Rounds of week repairs at most. A move or a cut can make another week's check fail (a moved session lands
    /// next to another one); the rounds stop as soon as one changes nothing.
    static let maxRounds = 6

    /// The plan with every repair applied, and the findings: `.repaired` for what changed, `.notice` for a limit
    /// no repair could meet, `.blocking` when the safety layer stops the plan as a whole.
    public static func validate(_ plan: StudioPlan,
                                context: ValidationContext) -> (plan: StudioPlan, findings: [StudioFinding]) {
        guard !context.limits.stop else {
            return (plan, [StudioFinding(code: .unsafeForLimits, severity: .blocking, values: ["limit": "stop"])])
        }
        var context = context
        context.profile = context.profile.map(plan.setup.effectiveProfile)?.read(forEngine: plan.engineVersion)
        var run = PlanRepair(plan: plan, context: context)
        run.repairExercises()
        run.holdBackMaxStrength()
        run.capGrowthSteps()
        for _ in 0..<maxRounds {
            let before = run.plan
            run.notices = []
            for i in 0..<run.plan.totalWeeks where !run.isPast(i) { run.repairWeek(i) }
            if run.plan == before { break }
        }
        return (run.plan, run.repaired + run.notices)
    }
}

// MARK: - The catalogue, read once per check

/// The exercise catalogue indexed for the validator and the audit: ids, identity keys (`ExerciseIdentity`) and the
/// reviewed anatomy (`TrainingMuscleProjection`).
struct StudioCatalogue {
    let byId: [String: TrainingExercise]
    /// One entry per exercise, the preferred one, in catalogue order.
    let distinct: [TrainingExercise]
    private let anatomyById: [String: ExerciseAnatomy]
    private let keyById: [String: String]
    private let preferredByKey: [String: TrainingExercise]
    private let byFoldedName: [String: TrainingExercise]

    init(_ list: [TrainingExercise]) {
        var byId: [String: TrainingExercise] = [:], anatomy: [String: ExerciseAnatomy] = [:]
        var keys: [String: String] = [:], preferred: [String: TrainingExercise] = [:]
        var ordered: [TrainingExercise] = []
        for e in list where byId[e.id] == nil {
            byId[e.id] = e
            ordered.append(e)
            let a = TrainingMuscleProjection.anatomy(for: e)
            anatomy[e.id] = a
            let k = ExerciseIdentity.key(e, anatomy: a)
            keys[e.id] = k
            if let current = preferred[k], !ExerciseIdentity.preferred(e, over: current) { continue }
            preferred[k] = e
        }
        var folded: [String: TrainingExercise] = [:]
        for e in ordered {
            guard let k = keys[e.id], let p = preferred[k] else { continue }
            for name in [e.title] + e.aliases + (anatomy[e.id]?.aliases ?? []) {
                let f = ExerciseIdentity.folded(name)
                if !f.isEmpty, folded[f] == nil { folded[f] = p }
            }
        }
        self.byId = byId; anatomyById = anatomy; keyById = keys; preferredByKey = preferred; byFoldedName = folded
        distinct = ordered.filter { preferred[keys[$0.id] ?? ""]?.id == $0.id }
    }

    func anatomy(_ id: String) -> ExerciseAnatomy? { anatomyById[id] }

    /// The identity key; an id the catalogue does not hold is its own key.
    func key(_ id: String) -> String { keyById[id] ?? "id:" + id }

    /// The regions an exercise trains directly (a primary muscle) and indirectly (only a secondary muscle).
    func regions(_ id: String) -> (primary: Set<TrainingBodyRegion>, secondary: Set<TrainingBodyRegion>) {
        guard let a = anatomy(id) else { return ([], []) }
        let primary = Set(a.primaryMuscleIds.map(TrainingBodyRegion.forMuscle)).subtracting([.other])
        let secondary = Set(a.secondaryMuscleIds.map(TrainingBodyRegion.forMuscle)).subtracting(primary)
            .subtracting([.other])
        return (primary, secondary)
    }

    /// Weekly hard sets per region, the app's counting rule (VolumeTargets, Q8): a hard set (`StudioSet.isHard`)
    /// counts once for each region the exercise trains directly and `StudioConstants.indirectSetWeight` for each
    /// region it trains only indirectly. An exercise counts once per region, however many muscles of it work.
    /// The weekly hard-set ceiling of a region: the wearer's volume tolerance (upper end) or, without one, the top of
    /// the hypertrophy range for the experience. One reader for the solver and the validator (S27).
    static func regionLimit(_ r: TrainingBodyRegion, profile: AthleteProfile?, experience: TrainingExperience) -> Double {
        profile?.volumeTolerance[r]?.high ?? Double(StudioConstants.regionHardSets(r, experience).upperBound)
    }

    /// `sessions` with accessory sets trimmed, last session and last exercise first, never below one working set and
    /// never on a session's first (main) exercise, until no region exceeds `limit`: the validator's own trimming
    /// order, applied by the solver to each phase template so its plans need no repair (S15, S27).
    func cappingRegionSets(_ sessions: [StudioSession], limit: (TrainingBodyRegion) -> Double) -> [StudioSession] {
        var out = sessions
        for r in TrainingBodyRegion.allCases where r != .other {
            var guardCount = 0
            trimming: while (hardSets(out)[r] ?? 0) > limit(r) + 1e-9, guardCount < 500 {
                guardCount += 1
                for directly in [true, false] {
                    for si in out.indices.reversed() {
                        guard case .strength(var st) = out[si].content else { continue }
                        for k in st.exercises.indices.reversed() where k > 0 {
                            let (primary, secondary) = regions(st.exercises[k].exerciseId)
                            guard (directly ? primary : secondary).contains(r),
                                  st.exercises[k].sets.filter({ $0.kind != .warmup }).count > 1,
                                  let last = st.exercises[k].sets.lastIndex(where: \.isHard) else { continue }
                            st.exercises[k].sets.remove(at: last)
                            out[si].content = .strength(st)
                            continue trimming
                        }
                    }
                }
                break
            }
        }
        return out
    }

    func hardSets(_ sessions: [StudioSession]) -> [TrainingBodyRegion: Double] {
        var out: [TrainingBodyRegion: Double] = [:]
        for s in sessions {
            guard case .strength(let strength) = s.content else { continue }
            for ex in strength.exercises {
                let n = Double(ex.sets.filter(\.isHard).count)
                guard n > 0 else { continue }
                let (primary, secondary) = regions(ex.exerciseId)
                for r in primary { out[r, default: 0] += n }
                for r in secondary { out[r, default: 0] += n * StudioConstants.indirectSetWeight }
            }
        }
        return out
    }

    /// Whether a strength session leans on the legs, by `HybridWeek.leansOnLegs` (more than half its sets work leg
    /// muscles) and holds hard sets: the "heavy legs" of the Q73 rule.
    func heavyLegs(_ s: StudioSession) -> Bool {
        guard case .strength(let strength) = s.content, strength.exercises.contains(where: { $0.sets.contains(where: \.isHard) }),
              let routine = StudioMaterialize.routine(for: s, planId: "check", week: 0, now: 0) else { return false }
        return HybridWeek.leansOnLegs([routine], exercises: byId)
    }

    /// Whether an exercise works a spared part (`BodyCare.spares`: a primary or secondary muscle loads it).
    func loads(_ id: String, _ marks: [BodyCare.Mark]) -> Bool {
        guard !marks.isEmpty else { return false }
        if let a = anatomy(id) {
            return BodyCare.spares(primaryMuscle: a.primaryMuscleIds.first,
                                   secondary: Array(a.primaryMuscleIds.dropFirst()) + a.secondaryMuscleIds, active: marks)
        }
        guard let e = byId[id] else { return false }
        return BodyCare.spares(primaryMuscle: e.primaryMuscleId, secondary: e.secondaryMuscleIds, active: marks)
    }

    /// The exercise an id the catalogue does not hold names, by its words: "noop:back-squat" without the prefix, a
    /// reviewed-anatomy alias ("bench press"), a title or alias spelled differently, or a title holding every word
    /// of it ("barbell bench" is the Barbell Bench Press). Nil when nothing names it unambiguously enough.
    func resolve(_ raw: String) -> TrainingExercise? {
        let name = Self.name(of: raw)
        if let e = byId["noop:" + name] { return preferred(e) }
        let title = name.replacingOccurrences(of: "[-_]+", with: " ", options: .regularExpression)
        if let a = ExerciseAnatomyCatalog.resolve(title: title), let e = preferredByKey["anatomy:" + a.id] { return e }
        if let e = byFoldedName[ExerciseIdentity.folded(title)] { return e }
        let words = Set(Self.words(title))
        guard !words.isEmpty else { return nil }
        return distinct.compactMap { e -> (TrainingExercise, Int)? in
            let own = Set(Self.words(e.title))
            return words.isSubset(of: own) ? (e, own.count - words.count) : nil
        }.min { $0.1 != $1.1 ? $0.1 < $1.1 : ExerciseIdentity.preferred($0.0, over: $1.0) }?.0
    }

    /// The catalogue exercise sharing most words with an unknown id and its note, the anchor for the nearest
    /// replacement (its primary muscle and pattern). Words shorter than three letters are ignored.
    func hint(for raw: String, note: String?) -> TrainingExercise? {
        let words = Set(Self.words(Self.name(of: raw)) + Self.words(note ?? "")).filter { $0.count >= 3 }
        guard !words.isEmpty else { return nil }
        return distinct.compactMap { e -> (TrainingExercise, Int)? in
            let own = Set(([e.title] + e.aliases + (anatomy(e.id)?.aliases ?? [])).flatMap(Self.words))
            let shared = words.intersection(own).count
            return shared > 0 ? (e, shared) : nil
        }.min { $0.1 != $1.1 ? $0.1 > $1.1 : ($0.0.title, $0.0.id) < ($1.0.title, $1.0.id) }?.0
    }

    private func preferred(_ e: TrainingExercise) -> TrainingExercise { preferredByKey[key(e.id)] ?? e }

    private static func name(of raw: String) -> String {
        String(raw.split(separator: ":").last ?? Substring(raw)).lowercased()
    }

    private static func words(_ text: String) -> [String] {
        ExerciseAnatomyCatalog.normalize(text).split(separator: " ").map(String.init)
    }
}

// MARK: - The repairs

/// One validation run: the plan being repaired and what was found.
struct PlanRepair {
    var plan: StudioPlan
    let context: ValidationContext
    let catalogue: StudioCatalogue
    let marks: [BodyCare.Mark]
    let experience: TrainingExperience
    var repaired: [StudioFinding] = []
    var notices: [StudioFinding] = []
    private var seen = Set<String>()

    init(plan: StudioPlan, context: ValidationContext) {
        self.plan = plan; self.context = context
        catalogue = StudioCatalogue(context.catalogue)
        let parts = context.spared.union(plan.setup.spare)
        marks = BodyCare.Part.allCases.filter(parts.contains).map { BodyCare.Mark(part: $0, until: nil) }
        experience = context.profile?.experience ?? plan.setup.experience
    }

    // MARK: Findings

    private mutating func fixed(_ code: StudioFinding.Code, week: Int?, session: String?, _ values: [String: String]) {
        let key = [code.rawValue, week.map(String.init) ?? "", session ?? "", values["exercise"] ?? "",
                   values["region"] ?? "", values["kind"] ?? "", values["family"] ?? ""].joined(separator: "|")
        guard seen.insert(key).inserted else { return }
        repaired.append(StudioFinding(code: code, severity: .repaired, weekIndex: week, sessionId: session, values: values))
    }

    private mutating func notice(_ code: StudioFinding.Code, week: Int?, session: String?, _ values: [String: String]) {
        let f = StudioFinding(code: code, severity: .notice, weekIndex: week, sessionId: session,
                              values: values.merging(["action": "unresolved"]) { a, _ in a })
        if !notices.contains(f) { notices.append(f) }
    }

    // MARK: Sources

    /// Where a week's sessions come from: a phase's template or an explicit override.
    enum Source: Hashable { case template(Int), override(Int) }

    func source(ofWeek i: Int) -> Source? {
        if plan.overrides[i] != nil { return .override(i) }
        var start = 0
        for (p, phase) in plan.phases.enumerated() {
            if i >= 0, i < start + phase.weeks { return .template(p) }
            start += phase.weeks
        }
        return nil
    }

    var allSources: [Source] {
        plan.phases.indices.map(Source.template) + plan.overrides.keys.sorted().map(Source.override)
    }

    func sessions(_ src: Source) -> [StudioSession] {
        switch src {
        case .template(let p): return plan.phases[p].template
        case .override(let i): return plan.overrides[i] ?? []
        }
    }

    mutating func set(_ src: Source, _ list: [StudioSession]) {
        switch src {
        case .template(let p): plan.phases[p].template = list
        case .override(let i): plan.overrides[i] = list
        }
    }

    /// Edits the source session that makes session `id` of week `i`.
    mutating func edit(_ id: String, week i: Int, _ body: (inout StudioSession) -> Void) {
        guard let src = source(ofWeek: i) else { return }
        var list = sessions(src)
        guard let k = list.firstIndex(where: { $0.id == id }) else { return }
        body(&list[k])
        set(src, list)
    }

    func isPast(_ i: Int) -> Bool { StudioDay.add(plan.weekStart(i), 6) < context.today }

    /// Days from today to the start of week `i`.
    private func daysAhead(_ i: Int) -> Int { StudioDay.days(from: context.today, to: plan.weekStart(i)) ?? 0 }

    private func minutes(_ s: StudioSession) -> Double { StudioDuration.minutes(s, profile: context.profile) }

    private func session(_ id: String, week i: Int) -> StudioSession? { plan.week(i).first { $0.id == id } }

    // MARK: Exercises (every source, once)

    /// Unknown ids, spared parts, missing equipment and one exercise named twice in a session.
    mutating func repairExercises() {
        for src in allSources {
            var list = sessions(src)
            let week: Int? = { if case .override(let i) = src { return i } else { return nil } }()
            for k in list.indices {
                guard case .strength(var strength) = list[k].content, !strength.exercises.isEmpty else { continue }
                strength.exercises = repairedExercises(strength.exercises, session: list[k].id, week: week)
                // Nothing left to train that day: the day becomes rest, the findings say why.
                list[k].content = strength.exercises.isEmpty ? .rest : .strength(strength)
            }
            set(src, list)
        }
    }

    private mutating func repairedExercises(_ list: [StudioExercise], session: String, week: Int?) -> [StudioExercise] {
        var out: [StudioExercise] = []
        for original in list {
            var ex = original
            let taken = Set(out.map { catalogue.key($0.exerciseId) })
            if catalogue.byId[ex.exerciseId] == nil {
                if let found = catalogue.resolve(ex.exerciseId) {
                    fixed(.exerciseMerged, week: week, session: session,
                          ["exercise": ex.exerciseId, "to": found.id, "how": "name"])
                    ex.exerciseId = found.id
                } else if let hint = catalogue.hint(for: ex.exerciseId, note: ex.note),
                          let r = replacement(for: hint, taken: taken) {
                    fixed(.unknownExercise, week: week, session: session,
                          ["exercise": ex.exerciseId, "to": r.id, "action": "replaced"])
                    ex.exerciseId = r.id
                } else {
                    fixed(.unknownExercise, week: week, session: session, ["exercise": ex.exerciseId, "action": "removed"])
                    continue
                }
            }
            if catalogue.loads(ex.exerciseId, marks) {
                let parts = marks.filter { catalogue.loads(ex.exerciseId, [$0]) }.map(\.part.rawValue)
                guard substitute(&ex, code: .sparedPartLoaded, taken: taken, week: week, session: session,
                                 extra: ["parts": parts.joined(separator: ",")]) else { continue }
            }
            if !hasGear(ex.exerciseId) {
                guard substitute(&ex, code: .missingEquipment, taken: taken, week: week, session: session,
                                 extra: [:]) else { continue }
            }
            let key = catalogue.key(ex.exerciseId)
            if let j = out.firstIndex(where: { catalogue.key($0.exerciseId) == key }) {
                out[j].sets += ex.sets.filter { $0.kind != .warmup }
                fixed(.exerciseMerged, week: week, session: session,
                      ["exercise": ex.exerciseId, "to": out[j].exerciseId, "how": "duplicate"])
                continue
            }
            out.append(ex)
        }
        return out
    }

    /// Swaps `ex` for the nearest acceptable exercise; false when none is left and it is removed.
    private mutating func substitute(_ ex: inout StudioExercise, code: StudioFinding.Code, taken: Set<String>,
                                     week: Int?, session: String, extra: [String: String]) -> Bool {
        let from = ex.exerciseId
        if let base = catalogue.byId[from], let r = replacement(for: base, taken: taken) {
            fixed(code, week: week, session: session,
                  extra.merging(["exercise": from, "to": r.id, "action": "replaced"]) { a, _ in a })
            ex.exerciseId = r.id
            return true
        }
        fixed(code, week: week, session: session, extra.merging(["exercise": from, "action": "removed"]) { a, _ in a })
        return false
    }

    /// The nearest catalogue exercise to `base` (itself first, then `ExerciseSwap`'s order: movement pattern, shared
    /// main muscles) that the wearer can do: equipment at hand, no spared part loaded, not avoided, not already in
    /// the session.
    private func replacement(for base: TrainingExercise, taken: Set<String>) -> TrainingExercise? {
        let candidates = [base] + ExerciseSwap.suggestions(for: base, library: catalogue.distinct, limit: Int.max)
        return candidates.first { e in
            let key = catalogue.key(e.id)
            return hasGear(e.id) && !catalogue.loads(e.id, marks) && !plan.setup.avoided.contains(key)
                && !taken.contains(key)
        }
    }

    private func hasGear(_ id: String) -> Bool {
        catalogue.byId[id].map { TrainingEquipmentCatalog.matches($0.equipmentIds, available: context.equipment) } ?? true
    }

    // MARK: Limits (every source, once)

    /// No maximal-strength work: every working set below `PlanLimits.minimumReps` repetitions asks for that many,
    /// with the top of the range at least two above, as `PlanBuilder` prescribes.
    mutating func holdBackMaxStrength() {
        guard context.limits.noMaxStrength else { return }
        let low = PlanLimits.minimumReps
        for src in allSources {
            var list = sessions(src)
            let week: Int? = { if case .override(let i) = src { return i } else { return nil } }()
            for k in list.indices {
                guard case .strength(var strength) = list[k].content else { continue }
                var raised = 0
                for e in strength.exercises.indices {
                    for s in strength.exercises[e].sets.indices {
                        let set = strength.exercises[e].sets[s]
                        guard set.kind != .warmup, set.durationS == nil, let reps = set.repsMin ?? set.repsMax,
                              reps < low else { continue }
                        strength.exercises[e].sets[s].repsMin = low
                        strength.exercises[e].sets[s].repsMax = max(set.repsMax ?? low, low + 2)
                        raised += 1
                    }
                }
                guard raised > 0 else { continue }
                list[k].content = .strength(strength)
                fixed(.maxStrengthHeldBack, week: week, session: list[k].id, ["sets": "\(raised)", "limit": "\(low)"])
            }
            set(src, list)
        }
    }

    /// A phase's weekly endurance growth step is held at the single-session cap: with a larger step each week's
    /// longest session would outgrow the last one by more than `singleSessionCap` (and the week by more than
    /// `weeklyCeiling`).
    mutating func capGrowthSteps() {
        let limit = min(StudioConstants.weeklyCeiling, StudioConstants.singleSessionCap) - 1
        for p in plan.phases.indices {
            let step = plan.phases[p].growth.enduranceStep
            guard step > limit + 1e-9, plan.phases[p].template.contains(where: Self.isEndurance) else { continue }
            plan.phases[p].growth.enduranceStep = limit
            fixed(.enduranceJumpCapped, week: nil, session: nil,
                  ["kind": "growthStep", "phase": plan.phases[p].id, "value": Self.format(step), "limit": Self.format(limit)])
        }
    }

    // MARK: Weeks

    mutating func repairWeek(_ i: Int) {
        fitDays(i)
        enduranceJumps(i)
        legLoad(i)
        doubles(i)
        hardDays(i)
        heavyLegs(i)
        regionSets(i)
    }

    /// A session longer than its day's available minutes is shortened: endurance main steps, strength accessories
    /// then sets, mobility drills.
    private mutating func fitDays(_ i: Int) {
        for inst in plan.week(i) {
            guard Self.isPlanned(inst), !inst.isRace, let day = plan.availability.day(inst.weekday), day.minutes > 0
            else { continue }
            let now = minutes(inst)
            guard now > Double(day.minutes) + 0.5 else { continue }
            let changed: Bool
            switch inst.content {
            case .endurance: changed = fit(inst.id, week: i, to: Double(day.minutes))
            case .strength: changed = trimStrength(inst.id, week: i, to: day.minutes)
            case .mobility: changed = trimMobility(inst.id, week: i, to: day.minutes)
            default: changed = false
            }
            let values = ["value": "\(Int(now.rounded()))", "limit": "\(day.minutes)"]
            if changed { fixed(.sessionTooLongForDay, week: i, session: inst.id, values) }
            else { notice(.sessionTooLongForDay, week: i, session: inst.id, values) }
        }
    }

    /// Endurance growth: a family's week above `weeklyCeiling` times the most of the four weeks before (or the
    /// wearer's recent running week), and a session above `singleSessionCap` times the longest of about the last 30
    /// days (four plan weeks, or the profile's longest while the plan is that young), are cut to the limit.
    private mutating func enduranceJumps(_ i: Int) {
        let week = plan.week(i)
        let previous = PlanStart.weeksBefore(i, in: plan).map { plan.week($0) }
        var families: [PlannedDay.Family] = []
        for s in week where Self.grows(s) && !families.contains(s.family) { families.append(s.family) }
        for f in families {
            let weekly = familyMinutes(i, f)
            guard let limit = StudioGrowthCaps.limits(family: f, previous: previous, daysAhead: daysAhead(i),
                                                      profile: context.profile, engine: plan.engineVersion).week,
                  weekly > limit + 0.5 else { continue }
            var changed = false
            for s in plan.week(i) where Self.grows(s) && s.family == f {
                changed = fit(s.id, week: i, to: minutes(s) * limit / weekly) || changed
            }
            let values = ["kind": "week", "family": f.rawValue, "value": "\(Int(weekly.rounded()))",
                          "limit": "\(Int(limit.rounded()))"]
            if changed { fixed(.enduranceJumpCapped, week: i, session: nil, values) }
            else { notice(.enduranceJumpCapped, week: i, session: nil, values) }
        }
        for s in plan.week(i) where Self.grows(s) {
            let now = minutes(s)
            guard let limit = StudioGrowthCaps.limits(family: s.family, previous: previous, daysAhead: daysAhead(i),
                                                      profile: context.profile, engine: plan.engineVersion).session,
                  now > limit + 0.5 else { continue }
            let values = ["kind": "session", "family": s.family.rawValue, "value": "\(Int(now.rounded()))",
                          "limit": "\(Int(limit.rounded()))"]
            if fit(s.id, week: i, to: limit) { fixed(.enduranceJumpCapped, week: i, session: s.id, values) }
            else { notice(.enduranceJumpCapped, week: i, session: s.id, values) }
        }
    }

    /// Whether the plan was made under the rules that count every sport together (engine 4). A plan from before keeps
    /// the rules it was built with, so checking it again never changes a week that is already running.
    private var sharesTheLegs: Bool { plan.engineVersion >= 4 }

    /// A heavy leg day by the validator's older reading, and from engine 4 also by the shared count of leg lifts.
    private func heavyLegs(_ s: StudioSession) -> Bool {
        catalogue.heavyLegs(s) || (sharesTheLegs && StudioLegLoad.isHeavy(s, catalogue: catalogue))
    }

    /// A week that asks more of the legs than `StudioLegLoad.budget`: its endurance sessions give the difference, each
    /// by the same share, the leg lifts stay as they are.
    private mutating func legLoad(_ i: Int) {
        guard sharesTheLegs else { return }
        func points(_ s: StudioSession) -> Double {
            s.isRace ? 0 : StudioLegLoad.points(s, catalogue: catalogue, profile: context.profile)
        }
        let previous = PlanStart.weeksBefore(i, in: plan).map { plan.week($0).map(points).reduce(0, +) }
        let limit = StudioLegLoad.budget(previous: previous, daysAhead: daysAhead(i), profile: context.profile)
        let week = plan.week(i)
        let total = week.map(points).reduce(0, +)
        guard total > limit + 0.5 else { return }
        let movable = week.filter { Self.grows($0) && points($0) > 0 }
        let share = movable.map(points).reduce(0, +)
        let values = ["value": "\(Int(total.rounded()))", "limit": "\(Int(limit.rounded()))"]
        let factor = share > 0 ? (limit - (total - share)) / share : 0
        // Under half their length the sessions would be something else: the week is named instead.
        guard factor >= 0.5 else { return notice(.legLoadSteep, week: i, session: nil, values) }
        var changed = false
        for s in movable { changed = fit(s.id, week: i, to: minutes(s) * factor) || changed }
        if changed { fixed(.legLoadSteep, week: i, session: nil, values) }
        else { notice(.legLoadSteep, week: i, session: nil, values) }
    }

    private func familyMinutes(_ i: Int, _ f: PlannedDay.Family) -> Double {
        plan.week(i).filter { Self.grows($0) && $0.family == f }.map(minutes).reduce(0, +)
    }

    /// Two sessions on a day that does not allow doubles: the one ranked lower (a fixed session first, then a key
    /// session, then the earlier one) moves to the next free day.
    private mutating func doubles(_ i: Int) {
        for w in TrainingWeekday.allCases where !(plan.availability.day(w)?.allowsDouble ?? false) {
            let week = plan.week(i)
            let extra = plan.availability.fixed.filter { f in f.weekday == w && !week.contains { $0.id == f.id } }
            let here = week.enumerated()
                .filter { $0.element.weekday == w && $0.element.countsTowardDayLimit && Self.isPlanned($0.element, fixedToo: true) }
                .sorted { a, b in
                    (Self.isFixed(a.element) ? 0 : 1, a.element.isKey ? 0 : 1, a.element.startMinute ?? 0, a.offset)
                        < (Self.isFixed(b.element) ? 0 : 1, b.element.isKey ? 0 : 1, b.element.startMinute ?? 0, b.offset)
                }.map(\.element)
            guard here.count + extra.count >= 2 else { continue }
            for victim in here.dropFirst(extra.isEmpty ? 1 : 0) where !Self.isFixed(victim) {
                let values = ["day": "\(w.rawValue)"]
                if let to = move(victim.id, week: i) {
                    fixed(.doubleDayNotAllowed, week: i, session: victim.id, values.merging(["to": "\(to.rawValue)"]) { a, _ in a })
                } else {
                    notice(.doubleDayNotAllowed, week: i, session: victim.id, values)
                }
            }
        }
    }

    /// Two key-day anchors (hard endurance, or a hard fixed session) less than `hoursBetweenHardEndurance` apart: the
    /// one that is not fixed moves; of two movable ones the later one (the other one when
    /// only the later is a key session) moves to the next feasible day, else it becomes easy.
    private mutating func hardDays(_ i: Int) {
        let limit = Double(StudioConstants.hoursBetweenHardEndurance)
        for _ in 0..<20 {
            let hard = events(around: i).filter { $0.session.anchorsKeyDay }
            var pair: (StudioTimeline.Event, Double)?
            search: for (x, a) in hard.enumerated() {
                for b in hard[(x + 1)...] {
                    let h = StudioTimeline.hours(a, b)
                    // The legs of one race are one hard day.
                    guard h < limit, !(a.day == b.day && StudioChain.linked(a.session, b.session)) else { continue }
                    // A fixed session (a club training, a match) never moves; two fixed ones are the wearer's own.
                    let aFixed = Self.isFixed(a.session), bFixed = Self.isFixed(b.session)
                    if aFixed && bFixed { continue }
                    let victim = bFixed ? a : aFixed ? b : (b.session.isKey && !a.session.isKey ? a : b)
                    if victim.week == i { pair = (victim, h); break search }
                }
            }
            guard let found = pair else { return }
            let (victim, h) = found
            let values = ["hours": "\(Int(h.rounded()))", "limit": "\(Int(limit))"]
            if let to = move(victim.session.id, week: i) {
                fixed(.hardDaysTooClose, week: i, session: victim.session.id,
                      values.merging(["action": "moved", "to": "\(to.rawValue)"]) { a, _ in a })
            } else {
                edit(victim.session.id, week: i) { Self.makeEasy(&$0) }
                fixed(.hardDaysTooClose, week: i, session: victim.session.id,
                      values.merging(["action": "easier"]) { a, _ in a })
            }
        }
    }

    /// A heavy leg session within `heavyLegsBeforeKeyRunHours` before a key endurance session moves to the next
    /// day that keeps that distance from every key session; one on the day after a hard session moves too.
    private mutating func heavyLegs(_ i: Int) {
        let limit = Double(StudioConstants.heavyLegsBeforeKeyRunHours)
        for inst in plan.week(i) where heavyLegs(inst) {
            if sharesTheLegs, let hard = events(around: i).first(where: { $0.session.id == inst.id && $0.week == i })
                .flatMap({ me in events(around: i).first { PlanAudit.dayAfterHard(me, hard: $0) } }) {
                let values = ["hardSession": hard.session.id]
                if let to = move(inst.id, week: i) {
                    fixed(.dayAfterHardNotEasy, week: i, session: inst.id,
                          values.merging(["to": "\(to.rawValue)"]) { a, _ in a })
                    continue
                }
                notice(.dayAfterHardNotEasy, week: i, session: inst.id, values)
            }
            let all = events(around: i)
            guard let me = all.first(where: { $0.week == i && $0.session.id == inst.id }),
                  let key = all.first(where: { e in
                      guard e.session.anchorsKeyDay else { return false }
                      let h = StudioTimeline.hours(me, e)
                      return h >= 0 && h < limit
                  }) else { continue }
            let values = ["hours": "\(Int(StudioTimeline.hours(me, key).rounded()))", "limit": "\(Int(limit))",
                          "keySession": key.session.id]
            if let to = move(inst.id, week: i) {
                fixed(.legsBeforeKeySession, week: i, session: inst.id, values.merging(["to": "\(to.rawValue)"]) { a, _ in a })
            } else {
                notice(.legsBeforeKeySession, week: i, session: inst.id, values)
            }
        }
    }

    /// Weekly hard sets of a region above the wearer's volume tolerance (the upper end of its estimate) or, without
    /// one, above the top of the hypertrophy range for the experience: accessory sets are trimmed, last first, never
    /// below one working set and never on a session's first (main) exercise.
    private mutating func regionSets(_ i: Int) {
        for r in TrainingBodyRegion.allCases where r != .other {
            let limit = StudioCatalogue.regionLimit(r, profile: context.profile, experience: experience)
            let before = catalogue.hardSets(plan.week(i))[r] ?? 0
            guard before > limit + 1e-9 else { continue }
            var changed = false
            while (catalogue.hardSets(plan.week(i))[r] ?? 0) > limit + 1e-9, trimOneSet(r, week: i) { changed = true }
            let after = catalogue.hardSets(plan.week(i))[r] ?? 0
            let values = ["region": r.rawValue, "value": Self.format(before), "after": Self.format(after),
                          "limit": Self.format(limit)]
            if changed { fixed(.tooManyHardSetsForRegion, week: i, session: nil, values) }
            else { notice(.tooManyHardSetsForRegion, week: i, session: nil, values) }
        }
    }

    // MARK: Cutting and moving

    /// Cuts endurance session `id` so week `i`'s instance takes `target` minutes. The main steps (work and steady)
    /// carry the cut, as in `StudioGrowthRule`; warm-up, recoveries and cool-down stay as written unless they alone
    /// exceed the target. False when nothing was cut.
    @discardableResult
    private mutating func fit(_ id: String, week i: Int, to target: Double) -> Bool {
        guard let inst = session(id, week: i), case .endurance(let e) = inst.content, target > 0 else { return false }
        let now = minutes(inst)
        guard now > target + 1e-6 else { return false }
        let main = e.flattened.filter(Self.isMain).map {
            StudioDuration.seconds($0, session: inst, profile: context.profile)
        }.reduce(0, +)
        let rest = now * 60 - main
        let mainOnly = main > 0 && target * 60 > rest
        let factor = mainOnly ? (target * 60 - rest) / main : target / now
        edit(id, week: i) { s in
            s.minutes = Int((Double(s.minutes) * target / now).rounded(.down))
            if case .endurance(var x) = s.content {
                x.steps = x.steps.map { Self.scale($0, factor, mainOnly: mainOnly) }
                s.content = .endurance(x)
            }
        }
        return true
    }

    private mutating func trimStrength(_ id: String, week i: Int, to limit: Int) -> Bool {
        let catalogue = self.catalogue
        var changed = false
        while let inst = session(id, week: i), case .strength(let st) = inst.content,
              (StudioDuration.strengthSeconds(inst) ?? 0) > Double(limit) * 60 + 30 {
            var done = false
            edit(id, week: i) { s in
                guard case .strength(var x) = s.content else { return }
                if let k = Self.lastAccessory(x.exercises, catalogue: catalogue) {
                    x.exercises.remove(at: k)
                } else if let k = x.exercises.indices.last(where: { x.exercises[$0].sets.filter { $0.kind != .warmup }.count > 1 }),
                          let set = x.exercises[k].sets.lastIndex(where: { $0.kind != .warmup }) {
                    x.exercises[k].sets.remove(at: set)
                } else { return }
                s.content = .strength(x)
                done = true
            }
            guard done, !st.exercises.isEmpty else { break }
            changed = true
        }
        if let inst = session(id, week: i), inst.minutes > limit {
            edit(id, week: i) { $0.minutes = min($0.minutes, limit) }
            changed = true
        }
        return changed
    }

    private mutating func trimMobility(_ id: String, week i: Int, to limit: Int) -> Bool {
        var changed = false
        while let inst = session(id, week: i), case .mobility(let drills) = inst.content, drills.count > 1,
              StudioDuration.drillSeconds(drills) > Double(limit) * 60 + 30 {
            edit(id, week: i) { s in if case .mobility(var d) = s.content { d.removeLast(); s.content = .mobility(d) } }
            changed = true
        }
        if let inst = session(id, week: i), inst.minutes > limit {
            edit(id, week: i) { $0.minutes = min($0.minutes, limit) }
            changed = true
        }
        return changed
    }

    /// Moves session `id` of week `i` to the next weekday (forward, wrapping in the week template) that is available
    /// with enough minutes, holds no other session, and keeps the hard-endurance and heavy-legs distances. Nil when
    /// no day does.
    private mutating func move(_ id: String, week i: Int) -> TrainingWeekday? {
        guard let inst = session(id, week: i) else { return nil }
        let needed = ([inst] + StudioChain.followers(of: id, in: plan.week(i))).map(minutes).reduce(0, +)
        // A rest day stays empty: a move never takes the last day without a session.
        let week = plan.week(i)
        let taken = Set((week.filter { Self.isPlanned($0, fixedToo: true) } + plan.availability.fixed).map(\.weekday))
        for d in 1...6 {
            guard let w = TrainingWeekday(rawValue: (inst.weekday.rawValue - 1 + d) % 7 + 1),
                  let day = plan.availability.day(w), Double(day.minutes) + 0.5 >= needed,
                  isFree(w, week: i, except: id), taken.contains(w) || taken.count < 6 else { continue }
            var moved = inst
            moved.weekday = w
            if let start = day.preferredStart { moved.startMinute = start }
            guard keepsDistances(moved, week: i) else { continue }
            edit(id, week: i) { $0.weekday = w; $0.startMinute = moved.startMinute }
            return w
        }
        return nil
    }

    private func isFree(_ w: TrainingWeekday, week i: Int, except id: String) -> Bool {
        let week = plan.week(i)
        return !week.contains { $0.id != id && $0.weekday == w && Self.isPlanned($0, fixedToo: true) }
            && !plan.availability.fixed.contains { f in f.weekday == w && !week.contains { $0.id == f.id } }
    }

    /// Whether `moved` (in week `i`) keeps `hoursBetweenHardEndurance` from every other hard endurance session and
    /// `heavyLegsBeforeKeyRunHours` between heavy legs and a later hard endurance session.
    private func keepsDistances(_ moved: StudioSession, week i: Int) -> Bool {
        let list = plan.week(i).map { $0.id == moved.id ? moved : $0 }
        let all = events(around: i, replacing: list)
        guard let me = all.first(where: { $0.week == i && $0.session.id == moved.id }) else { return true }
        if sharesTheLegs {
            let legs = heavyLegs(moved)
            for e in all where e.session.id != moved.id || e.week != i {
                if legs && PlanAudit.dayAfterHard(me, hard: e) { return false }
                if heavyLegs(e.session) && PlanAudit.dayAfterHard(e, hard: me) { return false }
            }
        }
        let hardGap = Double(StudioConstants.hoursBetweenHardEndurance)
        let legsGap = Double(StudioConstants.heavyLegsBeforeKeyRunHours)
        for e in all where e.session.id != moved.id || e.week != i {
            if moved.isHardEndurance {
                if StudioChain.linked(moved, e.session) { continue }
                if e.session.anchorsKeyDay, abs(StudioTimeline.hours(me, e)) < hardGap { return false }
                if heavyLegs(e.session) {
                    let h = StudioTimeline.hours(e, me)
                    if h >= 0 && h < legsGap { return false }
                }
            }
            if heavyLegs(moved), e.session.anchorsKeyDay {
                let h = StudioTimeline.hours(me, e)
                if h >= 0 && h < legsGap { return false }
            }
        }
        return true
    }

    private func events(around i: Int, replacing list: [StudioSession]? = nil) -> [StudioTimeline.Event] {
        StudioTimeline.events(plan, weeks: [i - 1, i, i + 1], replacing: list.map { (i, $0) })
    }

    private mutating func trimOneSet(_ r: TrainingBodyRegion, week i: Int) -> Bool {
        let week = StudioTimeline.events(plan, weeks: [i]).map(\.session).reversed()
        for directly in [true, false] {
            for s in week {
                guard case .strength(let st) = s.content else { continue }
                for (k, ex) in st.exercises.enumerated().reversed() where k > 0 {
                    let (primary, secondary) = catalogue.regions(ex.exerciseId)
                    guard (directly ? primary : secondary).contains(r), ex.sets.contains(where: \.isHard) else { continue }
                    var done = false
                    edit(s.id, week: i) { source in
                        guard case .strength(var x) = source.content,
                              let e = x.exercises.firstIndex(where: { $0.id == ex.id }),
                              x.exercises[e].sets.filter({ $0.kind != .warmup }).count > 1,
                              let last = x.exercises[e].sets.lastIndex(where: \.isHard) else { return }
                        x.exercises[e].sets.remove(at: last)
                        source.content = .strength(x)
                        done = true
                    }
                    if done { return true }
                }
            }
        }
        return false
    }

    // MARK: Helpers

    static func isEndurance(_ s: StudioSession) -> Bool {
        if case .endurance = s.content { return true } else { return false }
    }

    /// Endurance the growth caps measure: every endurance session but the race, whose length is the race's.
    static func grows(_ s: StudioSession) -> Bool { isEndurance(s) && !s.isRace }

    static func isFixed(_ s: StudioSession) -> Bool {
        if case .fixed = s.content { return true } else { return false }
    }

    /// A session the plan places and can change: not rest and, unless `fixedToo`, not a fixed practice.
    static func isPlanned(_ s: StudioSession, fixedToo: Bool = false) -> Bool {
        switch s.content {
        case .rest: return false
        case .fixed: return fixedToo
        default: return true
        }
    }

    static func isMain(_ step: StudioStep) -> Bool { step.role == .work || step.role == .steady }

    /// Movement patterns that are accessory work: dropped first when a session is too long.
    private static let isolation: Set<TrainingMovementPattern> = [
        .elbowFlexion, .elbowExtension, .shoulderIsolation, .calfRaise, .kneeFlexion, .kneeExtension,
        .trunkFlexion, .trunkExtension, .trunkStability, .other,
    ]

    /// The accessory to drop first: the last isolation exercise, else the last exercise after the first.
    private static func lastAccessory(_ list: [StudioExercise], catalogue: StudioCatalogue) -> Int? {
        guard list.count > 1 else { return nil }
        let later = Array(list.indices.dropFirst())
        return later.last { isolation.contains(catalogue.anatomy(list[$0].exerciseId)?.movementPattern ?? .other) }
            ?? later.last
    }

    static func scale(_ step: StudioStep, _ f: Double, mainOnly: Bool) -> StudioStep {
        var step = step
        if step.isGroup {
            step.children = step.children.map { scale($0, f, mainOnly: mainOnly) }
            return step
        }
        guard !mainOnly || isMain(step) else { return step }
        switch step.length {
        case .seconds(let s): step.length = .seconds(Int((Double(s) * f).rounded(.down)))
        case .meters(let m): step.length = .meters((m * f).rounded(.down))
        default: break
        }
        return step
    }

    /// The downgrade when no day keeps two hard sessions apart: the session becomes easy, steps included.
    static func makeEasy(_ s: inout StudioSession) {
        func easier(_ step: StudioStep) -> StudioStep {
            var step = step
            step.children = step.children.map(easier)
            if let t = step.target, t.effort > .easy { step.target = .effort(.easy) }
            return step
        }
        s.effort = .easy
        s.isKey = false
        if case .endurance(var e) = s.content {
            e.steps = e.steps.map(easier)
            s.content = .endurance(e)
        }
    }

    static func format(_ x: Double) -> String {
        x == x.rounded() ? "\(Int(x))" : String(format: "%.2f", x)
    }
}

// MARK: - Endurance growth limits, one reader

/// The two endurance growth limits of a week, read by the validator's repair and by the solver's growth check, so
/// the two cannot drift: a family's week may reach `weeklyCeiling` times the most of the four weeks before (or
/// the wearer's recent week in that sport while the week starts within 28 days), and one session `singleSessionCap` times
/// the longest of about the last 30 days (the four weeks before, or the profile's longest while the week starts within
/// 30 days). Minutes are `StudioDuration`'s; the race is not growth (`PlanRepair.grows`).
enum StudioGrowthCaps {
    /// `previous` holds the up to four weeks before the week (oldest first), `daysAhead` the days from today to the
    /// week's start. Nil where there is nothing to measure against.
    /// `engine` is the version the plan was made under: the two-week limit for runs came with engine 4.
    static func limits(family f: PlannedDay.Family, previous: [[StudioSession]], daysAhead: Int,
                       profile: AthleteProfile?, engine: Int = StudioEngine.version)
        -> (week: Double?, session: Double?) {
        let grown = previous.suffix(4).map { $0.filter { PlanRepair.grows($0) && $0.family == f } }
        let minutes = { (s: StudioSession) in StudioDuration.minutes(s, profile: profile) }
        var weekRef = grown.map { $0.map(minutes).reduce(0, +) }.max() ?? 0
        if let recent = profile?.weeklyMinutes(f), daysAhead < 28 {
            weekRef = max(weekRef, Double(recent))
        }
        var week = weekRef > 0 ? weekRef * StudioConstants.weeklyCeiling : nil
        if f == .running, engine >= 4 {
            var before = grown.dropLast().map { $0.map(minutes).reduce(0, +) }.max() ?? 0
            if daysAhead < 28, let recent = profile?.weeklyMinutes(f) { before = max(before, Double(recent)) }
            if before > 0 { week = min(week ?? .infinity, before * StudioConstants.twoWeekRunCeiling) }
        }
        var sessionRef = grown.flatMap { $0 }.map(minutes).max() ?? 0
        if let longest = profile?.longestRecentMinutes[f], daysAhead < 30 { sessionRef = max(sessionRef, Double(longest)) }
        return (week, sessionRef > 0 ? sessionRef * StudioConstants.singleSessionCap : nil)
    }
}
