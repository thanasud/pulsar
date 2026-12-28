import Foundation

/// How much training the wearer has behind them. It decides how many sets a movement gets, in what
/// repetition range, and how a prescription is meant to move.
public enum TrainingExperience: String, Codable, CaseIterable, Sendable {
    case beginner
    case intermediate
    case advanced
}

/// What the plan should lean towards. Balanced is the default because it is the honest answer when
/// nobody has said.
public enum TrainingEmphasis: String, Codable, CaseIterable, Sendable {
    case balanced
    case strength
    case hypertrophy
    case upperBody
    case lowerBody
}

/// The answers a plan is built from.
public struct PlanRequest: Equatable, Sendable {
    public var daysPerWeek: Int
    /// Canonical equipment ids the wearer has. Empty means no filter, exactly as the exercise
    /// library's own "available equipment" setting behaves.
    public var equipment: Set<String>
    public var experience: TrainingExperience
    public var emphasis: TrainingEmphasis
    public var minutesPerSession: Int
    /// The smallest weight step this wearer can actually load, from their settings.
    public var weightStepKg: Double
    public var title: String?
    /// A block, when the wearer wants the plan to run for a fixed number of weeks.
    public var block: TrainingProgramBlock?
    /// The goal, its urgency and the if-then plan, kept with the plan (Q46).
    public var intent: PlanIntent?
    /// Regions the wearer wants stronger or bigger: each gets one more accessory in the sessions that train it.
    public var focus: [TrainingBodyRegion] = []
    /// Parts the wearer spares (`BodyCare`, the same marks every planner reads): their accessories are left out and
    /// nearby main movements are made gentler.
    public var spare: Set<BodyCare.Part> = []
    /// What the safety layer holds back (Q67), mapped from `TrainingSafety.Constraints` by the caller.
    public var limits = PlanLimits()
    /// Exercises the wearer chose on the board, kept through every rebuild while they still fit.
    public var pins: [PlanPin] = []
    /// The running and walking plans' days this week, true for a key run (the long run or a harder one). Strength
    /// days keep off them and a leg-heavy session keeps two days clear before a key run (`HybridWeek`, Q73). The
    /// run plan is never changed.
    public var endurance: [TrainingWeekday: Bool] = [:]
    /// The weekday of each session, in session order, when the wearer moved sessions on the board. Nil lets the
    /// builder place them.
    public var weekdays: [TrainingWeekday]?
    /// Exercises the wearer does not want (`ExerciseIdentity` keys), for example from a wish to the coach. The
    /// builder takes the next exercise for the movement instead.
    public var avoided: Set<String> = []
    /// Which implements come first (Studio, round-2 plan D.1). Nil keeps the order the old planner always had.
    public var style: StudioStrengthStyle?
    /// Whether exercises that do not compete are paired back to back (D.3). Nil never pairs.
    public var supersets: StudioSupersetUse?
    /// Which block of the plan this is, for a change of accessories between blocks (D.2). Nil keeps them.
    public var rotation: PlanRotation?

    public init(daysPerWeek: Int = 3, equipment: Set<String> = [],
                experience: TrainingExperience = .beginner,
                emphasis: TrainingEmphasis = .balanced, minutesPerSession: Int = 60,
                weightStepKg: Double = 2.5, title: String? = nil,
                block: TrainingProgramBlock? = nil, intent: PlanIntent? = nil) {
        self.intent = intent
        self.daysPerWeek = min(6, max(2, daysPerWeek))
        self.equipment = equipment
        self.experience = experience
        self.emphasis = emphasis
        self.minutesPerSession = min(180, max(20, minutesPerSession))
        self.weightStepKg = max(0.5, weightStepKg)
        self.title = title
        self.block = block
    }
}

/// A block's place in the rotation of accessories (round-2 plan D.2): block `index` takes candidate
/// `index % min(3, count)` for each accessory and each later weekly occurrence of a main movement.
public struct PlanRotation: Equatable, Hashable, Sendable {
    public var index: Int
    public init(index: Int) { self.index = max(0, index) }
}

/// What the safety layer (Q67, `TrainingSafety` in StrandAnalytics, which this package does not import) holds back
/// when a plan is built. The caller maps the constraints once (`PlanSafety` in StrandCore); the builder only reads
/// these flags.
public struct PlanLimits: Equatable, Sendable {
    /// Warning signs are open: no plan is built, the doctor note shows instead.
    public var stop: Bool
    /// No weight increases while this lasts (pregnancy, postpartum). The plan is built as usual; the sessions hold
    /// the weight at run time through `TrainingProgressionEngine.limited`, so the plan steps up again by itself once
    /// the state ends.
    public var holdWeights: Bool
    /// No maximal-strength work (under 18, pregnancy, postpartum): no set below `minimumReps` repetitions.
    public var noMaxStrength: Bool
    /// Suggest a doctor's clearance before starting (a known condition, after the birth). A note, never a block.
    public var clearance: Bool

    /// The fewest repetitions a working set may ask for while maximal-strength work is held back.
    public static let minimumReps = 6

    public init(stop: Bool = false, holdWeights: Bool = false, noMaxStrength: Bool = false, clearance: Bool = false) {
        self.stop = stop; self.holdWeights = holdWeights; self.noMaxStrength = noMaxStrength
        self.clearance = clearance
    }
}

/// A line the board shows above the plan because of what the plan was built under.
public enum PlanNote: String, Codable, Equatable, CaseIterable, Sendable {
    /// No plan: warning signs are open and want a doctor first.
    case stopped
    /// The weights hold while the safety layer says so.
    case holdingWeights
    /// No sets below six repetitions.
    case noMaxStrength
    /// A doctor's clearance is worth having before starting.
    case clearance
    /// A leg-heavy session still sits in the two days before a key run (the wearer put it there, or no day was
    /// free); the board says so and leaves the run plan alone.
    case legsBeforeKeyRun
}

/// Builds a whole plan from a handful of answers: its routines, their exercises, sets, repetitions,
/// rests and progression, and the week they sit in.
///
/// **Why this is code and not a prompt.** A plan has to come out the same twice, has to work with no
/// network and no key, and has to be testable case by case. The coach can still propose one where it
/// is switched on, and goes through the same review before anything is saved.
///
/// **What the numbers are.** The split by days, the repetition ranges and the rests below are
/// ordinary strength-training practice, written down here with their reasons rather than hidden in a
/// table. They are a starting point the wearer edits, not a claim about what is right for them:
/// nothing in NOOP knows that. Where a judgement would need evidence about this wearer, the plan
/// review says what their own history has been and leaves the decision where it belongs.
public enum PlanBuilder {

    // MARK: - Shape of a session

    /// One slot in a session: a movement pattern and whether it is a main lift or an accessory.
    /// Patterns rather than exercise names, so the same shape works with a barbell, a pair of
    /// dumbbells or nothing but the floor.
    struct Slot {
        let pattern: TrainingMovementPattern
        let isCompound: Bool
        /// The region this slot was added for, when it is a focus accessory.
        var focus: TrainingBodyRegion? = nil
        /// How often the slot's pattern came up in the week before it (`PlanPin.occurrence`), counted over the
        /// split's own slots before any shaping, so a focus region or a spared part never renumbers the others.
        var occurrence = 0

        static func main(_ p: TrainingMovementPattern) -> Slot { Slot(pattern: p, isCompound: true) }
        static func extra(_ p: TrainingMovementPattern) -> Slot { Slot(pattern: p, isCompound: false) }
    }

    struct DayTemplate {
        let title: String
        let slots: [Slot]
    }

    /// The splits, by how many days a week the wearer has. Each is the common shape for that number:
    /// few days means every session covers the whole body, more days means each session can be
    /// narrower and still hit everything twice.
    static func split(days: Int, emphasis: TrainingEmphasis) -> [DayTemplate] {
        var templates: [DayTemplate]
        switch days {
        case 2:
            templates = [fullBody("Full body A", .squat, .horizontalPush, .horizontalPull),
                         fullBody("Full body B", .hinge, .verticalPush, .verticalPull)]
        case 3:
            templates = [fullBody("Full body A", .squat, .horizontalPush, .horizontalPull),
                         fullBody("Full body B", .hinge, .verticalPush, .verticalPull),
                         fullBody("Full body C", .lunge, .horizontalPush, .verticalPull)]
        case 4:
            templates = [upper("Upper A", vertical: false), lower("Lower A", hinge: false),
                         upper("Upper B", vertical: true, chest: true), lower("Lower B", hinge: true)]
        case 5:
            // The upper day presses horizontally and pulls vertically, so the week holds two of each kind of press
            // and pull between the push, pull and upper days (the persona bank found 4 hard chest sets a week
            // against 15 or more for the back when it pressed overhead again, S37).
            templates = [push("Push"), pull("Pull"), legs("Legs"),
                         upper("Upper", vertical: false), lower("Lower", hinge: true)]
        default:
            templates = [push("Push A"), pull("Pull A"), legs("Legs A"),
                         push("Push B"), pull("Pull B"), legs("Legs B")]
        }
        return templates.map { DayTemplate(title: $0.title, slots: emphasised($0.slots, emphasis)) }
    }

    private static func fullBody(_ title: String, _ first: TrainingMovementPattern,
                                 _ push: TrainingMovementPattern,
                                 _ pull: TrainingMovementPattern) -> DayTemplate {
        DayTemplate(title: title, slots: [.main(first), .main(push), .main(pull),
                                          .extra(.trunkStability)])
    }

    /// `chest` adds a chest accessory to a day whose main lifts have none, so a four-day week trains it twice.
    private static func upper(_ title: String, vertical: Bool, chest: Bool = false) -> DayTemplate {
        let first: TrainingMovementPattern = vertical ? .verticalPush : .horizontalPush
        let second: TrainingMovementPattern = vertical ? .horizontalPull : .verticalPull
        return DayTemplate(title: title, slots: [.main(first), .main(second)]
            + (chest ? [.extra(.horizontalPush)] : [])
            + [.extra(.shoulderIsolation), .extra(.elbowFlexion), .extra(.elbowExtension)])
    }

    private static func lower(_ title: String, hinge: Bool) -> DayTemplate {
        let first: TrainingMovementPattern = hinge ? .hinge : .squat
        let second: TrainingMovementPattern = hinge ? .lunge : .hinge
        return DayTemplate(title: title, slots: [.main(first), .main(second),
                                                 .extra(.kneeFlexion), .extra(.calfRaise),
                                                 .extra(.trunkFlexion)])
    }

    private static func push(_ title: String) -> DayTemplate {
        DayTemplate(title: title, slots: [.main(.horizontalPush), .main(.verticalPush),
                                          .extra(.shoulderIsolation), .extra(.elbowExtension)])
    }

    private static func pull(_ title: String) -> DayTemplate {
        DayTemplate(title: title, slots: [.main(.verticalPull), .main(.horizontalPull),
                                          .extra(.elbowFlexion), .extra(.trunkStability)])
    }

    private static func legs(_ title: String) -> DayTemplate {
        DayTemplate(title: title, slots: [.main(.squat), .main(.hinge),
                                          .extra(.kneeExtension), .extra(.calfRaise)])
    }

    /// What a lean adds. Nothing is taken away: an emphasis gives its region one more accessory, so
    /// a plan is never thinner than the balanced one.
    private static func emphasised(_ slots: [Slot], _ emphasis: TrainingEmphasis) -> [Slot] {
        switch emphasis {
        case .balanced, .strength, .hypertrophy:
            return slots
        case .upperBody:
            return slots.contains(where: { isUpper($0.pattern) })
                ? slots + [.extra(.horizontalPull)] : slots
        case .lowerBody:
            return slots.contains(where: { isLower($0.pattern) })
                ? slots + [.extra(.hinge)] : slots
        }
    }

    static func isUpper(_ pattern: TrainingMovementPattern) -> Bool {
        [.horizontalPush, .verticalPush, .horizontalPull, .verticalPull, .elbowFlexion,
         .elbowExtension, .shoulderIsolation].contains(pattern)
    }

    static func isLower(_ pattern: TrainingMovementPattern) -> Bool {
        [.squat, .hinge, .lunge, .kneeFlexion, .kneeExtension, .calfRaise].contains(pattern)
    }

    // MARK: - Prescription

    /// Sets and repetitions per slot. Lower repetitions and more rest for a main lift, more
    /// repetitions and less rest for an accessory; a strength lean goes lower still, a hypertrophy
    /// lean higher. Beginners get fewer sets, since the first weeks add strength without needing
    /// volume and a shorter session is one that actually happens.
    static func prescription(_ slot: Slot, request: PlanRequest) -> (sets: Int, low: Int, high: Int) {
        let shape = usualPrescription(slot, request: request)
        guard request.limits.noMaxStrength, shape.low < PlanLimits.minimumReps else { return shape }
        let low = PlanLimits.minimumReps
        return (shape.sets, low, max(shape.high, low + 2))
    }

    private static func usualPrescription(_ slot: Slot, request: PlanRequest) -> (sets: Int, low: Int, high: Int) {
        switch (slot.isCompound, request.experience, request.emphasis) {
        case (true, .beginner, .strength):      return (3, 4, 6)
        case (true, .beginner, _):              return (3, 6, 8)
        case (true, .intermediate, .strength):  return (4, 3, 5)
        case (true, .intermediate, .hypertrophy): return (4, 8, 12)
        case (true, .intermediate, _):          return (3, 5, 8)
        case (true, .advanced, .strength):      return (5, 3, 5)
        case (true, .advanced, .hypertrophy):   return (4, 8, 12)
        case (true, .advanced, _):              return (4, 4, 8)
        case (false, .beginner, _):             return (2, 10, 12)
        case (false, _, .hypertrophy):          return (3, 10, 15)
        case (false, _, _):                     return (3, 8, 12)
        }
    }

    /// Rest between sets. A main lift needs the minutes; an accessory does not, and giving it them
    /// is the quickest way to a session nobody has time for.
    static func restSeconds(_ slot: Slot, request: PlanRequest) -> Int {
        guard slot.isCompound else {
            return [.trunkStability, .trunkFlexion, .trunkExtension].contains(slot.pattern) ? 60 : 90
        }
        return request.emphasis == .strength ? 210 : 150
    }

    /// How a prescription is meant to move. A beginner adds weight while the sets stay easy, which
    /// linear progression says plainly; anyone past that earns the step by filling the repetition
    /// range first.
    static func progression(_ request: PlanRequest, low: Int, high: Int) -> ProgressionConfiguration {
        ProgressionConfiguration(
            policy: request.experience == .beginner ? .linear : .doubleProgression,
            weightIncrementKg: request.weightStepKg, repsMin: low, repsMax: high)
    }

    // MARK: - Which exercise

    /// The exercises that can fill a pattern, best first, out of the wearer's own library.
    ///
    /// Only the equipment they have, and never an exercise this plan already uses: `used` holds
    /// `ExerciseIdentity` keys, so a session does not prescribe the same exercise twice under two
    /// catalogue ids. Reviewed anatomy comes first because a
    /// guessed pattern is a guessed session, and the order is fully determined so that building the
    /// same plan twice gives the same plan.
    static func candidates(for pattern: TrainingMovementPattern, slot: Slot,
                           from library: [(TrainingExercise, ExerciseAnatomy)],
                           equipment: Set<String>, used: Set<String>,
                           gentle: Bool = false, style: StudioStrengthStyle? = nil) -> [TrainingExercise] {
        library
            .filter { $0.1.movementPattern == pattern }
            .filter { !used.contains(ExerciseIdentity.key($0.0, anatomy: $0.1)) }
            .filter { equipment.isEmpty || TrainingEquipmentCatalog.matches($0.0.equipmentIds, available: equipment) }
            .filter { !gentle || gentleRank($0.0) != nil }
            .sorted { left, right in
                let (a, b) = gentle
                    ? ((gentleRank(left.0) ?? 9) * 1000 + rank(left, slot: slot, style: style),
                       (gentleRank(right.0) ?? 9) * 1000 + rank(right, slot: slot, style: style))
                    : (rank(left, slot: slot, style: style), rank(right, slot: slot, style: style))
                if a != b { return a < b }
                let byTitle = left.0.title.localizedCaseInsensitiveCompare(right.0.title)
                if byTitle != .orderedSame { return byTitle == .orderedAscending }
                return ExerciseIdentity.preferred(left.0, over: right.0)
            }
            .map(\.0)
    }

    /// Lower sorts first. Reviewed mapping beats a guess; for a main lift a loaded implement beats
    /// body weight, because that is what can be stepped up week to week; for an accessory the order
    /// does not matter much and the title decides.
    private static func rank(_ entry: (TrainingExercise, ExerciseAnatomy), slot: Slot,
                             style: StudioStrengthStyle? = nil) -> Int {
        var score = entry.1.confidence == .reviewed ? 0 : 100
        // A main press or pull bends the elbow. A fly or a face pull stands in only when nothing else is there.
        if slot.isCompound, let arm = elbowMover(entry.1.movementPattern),
           !(entry.1.primaryMuscleIds + entry.1.secondaryMuscleIds).contains(arm) { score += 50 }
        if let style {
            return score + styleRank(entry.0.equipmentIds.map(TrainingEquipmentCatalog.canonical), slot: slot,
                                     style: style)
        }
        if slot.isCompound {
            let ids = entry.0.equipmentIds.map(TrainingEquipmentCatalog.canonical)
            if ids.contains("barbell") { score += 0 }
            else if ids.contains("dumbbell") || ids.contains("kettlebell") { score += 2 }
            else if ids.contains("machine") || ids.contains("cable") { score += 4 }
            else { score += 6 }
        }
        return score
    }

    /// The arm muscle that works in a press or a pull.
    private static func elbowMover(_ pattern: TrainingMovementPattern) -> String? {
        switch pattern {
        case .horizontalPush, .verticalPush: return "triceps"
        case .horizontalPull, .verticalPull: return "biceps"
        default: return nil
        }
    }

    /// The implement order of a training style (round-2 plan D.1), behind the reviewed-first rule. Mixed takes the
    /// main lifts as free weights and the extras as machines.
    static func styleRank(_ ids: [String], slot: Slot, style: StudioStrengthStyle) -> Int {
        func has(_ any: String...) -> Bool { any.contains { ids.contains($0) } }
        let bodyweight = ids.isEmpty || ids.allSatisfy { ["bodyweight", "pull-up-bar", "dip-bar", "bench", "box"].contains($0) }
        switch style == .mixed ? (slot.isCompound ? .freeWeights : .machines) : style {
        case .freeWeights:
            if has("barbell", "ez-bar", "trap-bar") { return 0 }
            if has("dumbbell", "kettlebell") { return 2 }
            if has("cable") { return 4 }
            if has("machine", "smith-machine") { return 5 }
            return 6
        case .machines:
            if has("machine") { return 0 }
            if has("cable") { return 1 }
            if has("smith-machine") { return 2 }
            if has("dumbbell", "kettlebell") { return 3 }
            if has("barbell", "ez-bar", "trap-bar") { return 4 }
            return 6
        case .bodyweight:
            if bodyweight { return 0 }
            if has("band") { return 1 }
            if has("dumbbell", "kettlebell") { return 3 }
            return 9
        case .mixed:
            return 0
        }
    }

    // MARK: - The build

    /// A plan, resting until the wearer takes it up, and its routines.
    ///
    /// Returns an empty list of routines only when the library cannot fill a single slot with the
    /// equipment given, which a caller should say out loud rather than saving an empty plan.
    public static func build(_ request: PlanRequest, exercises: [TrainingExercise],
                             now: Int) -> (program: TrainingProgram, routines: [TrainingRoutine]) {
        let built = draft(request, exercises: exercises, now: now)
        return (built.program, built.routines)
    }

    /// The plan with the reason each exercise is there and the slot it fills, which the board needs for its chips
    /// and to keep a swap through the next rebuild. The same plan `build` returns.
    public static func draft(_ request: PlanRequest, exercises: [TrainingExercise], now: Int) -> PlanDraft {
        var notes = notes(request.limits)
        if request.limits.stop {
            let program = TrainingProgram(title: request.title ?? defaultTitle(request), kind: .strength,
                                          isActive: false, origin: .builder, createdAt: now, updatedAt: now)
            return PlanDraft(program: program, routines: [], reasons: [:], slots: [:], notes: notes)
        }
        let library: [(TrainingExercise, ExerciseAnatomy)] = exercises.compactMap { exercise in
            guard let anatomy = TrainingMuscleProjection.anatomy(for: exercise) else { return nil }
            return (exercise, anatomy)
        }
        let templates = split(days: request.daysPerWeek, emphasis: request.emphasis)
        let days = placement(templates, endurance: request.endurance, chosen: request.weekdays)
        if legsBeforeKeyRun(templates, days: days, endurance: request.endurance) { notes.append(.legsBeforeKeyRun) }
        let avoided = request.spare.reduce(into: Set<TrainingMovementPattern>()) { $0.formUnion($1.avoided) }

        var program = TrainingProgram(
            title: request.title ?? defaultTitle(request),
            kind: .strength, targets: TrainingProgramTargets(sessionsPerWeek: request.daysPerWeek,
                                                             intent: request.intent),
            block: request.block, isActive: false, origin: .builder,
            createdAt: now, updatedAt: now)
        var routines: [TrainingRoutine] = []
        var used = request.avoided
        var schedule: [TrainingWeekday: [UUID]] = [:]
        var reasons: [UUID: PlanReason] = [:]
        var slotsById: [UUID: PlanPinSlot] = [:]
        var seen: [TrainingMovementPattern: Int] = [:]
        var focusSeen: [TrainingMovementPattern: Int] = [:]
        var rotated: Set<UUID> = []
        var mainsByRoutine: [UUID: Int] = [:]

        for (index, template) in templates.enumerated() {
            var entries: [RoutineExercise] = []
            // The exercises already in this session, by `ExerciseIdentity`: one exercise under two catalogue ids
            // is still one exercise, and a session holds it once.
            var sessionKeys = request.avoided
            // How many of the entries are main lifts. They are added first, so they are the first
            // `mains` of the list, and `trim` must never cut into them.
            var mains = 0
            // Every slot of the split is numbered first, the ones a spared part drops included; focus accessories
            // are numbered on their own (`PlanPin.focusBase`). A pin then stays on its slot whatever the body card says.
            let numbered = template.slots.map { slot -> Slot in
                var slot = slot
                slot.occurrence = seen[slot.pattern, default: 0]
                seen[slot.pattern] = slot.occurrence + 1
                return slot
            }
            for var slot in shaped(numbered, request: request, avoided: avoided) {
                if slot.focus != nil {
                    slot.occurrence = PlanPin.focusBase + focusSeen[slot.pattern, default: 0]
                    focusSeen[slot.pattern] = slot.occurrence - PlanPin.focusBase + 1
                }
                let occurrence = slot.occurrence
                let spot = request.spare.sorted { $0.rawValue < $1.rawValue }
                    .first { $0.gentle.contains(slot.pattern) || $0.avoided.contains(slot.pattern) }
                let pinned = request.pins.first { $0.pattern == slot.pattern && $0.occurrence == occurrence }
                    .flatMap { pin in library.first { $0.0.id == pin.exerciseId }?.0 }
                    .flatMap { exercise -> TrainingExercise? in
                        guard request.equipment.isEmpty
                                || TrainingEquipmentCatalog.matches(exercise.equipmentIds, available: request.equipment)
                        else { return nil }
                        // A pin never puts one exercise twice into a session, nor brings back one the wearer does
                        // not want: the slot is filled as if nothing were pinned.
                        let identity = ExerciseIdentity.key(exercise)
                        guard !sessionKeys.contains(identity) else { return nil }
                        return exercise
                    }
                // A pattern nothing can fill is skipped rather than substituted: a session with one
                // movement missing is honest, a session with a movement that does not belong is not.
                // A later block takes another accessory, and another form of a movement's second weekly main
                // lift; the first main lift of each movement stays so its progress can be seen (D.2).
                let rotates = request.rotation != nil && pinned == nil && (!slot.isCompound || occurrence >= 1)
                var changed = false
                func pick(_ list: [TrainingExercise]) -> TrainingExercise? {
                    guard rotates, let r = request.rotation, !list.isEmpty else { return list.first }
                    let k = r.index % min(3, list.count)
                    changed = k > 0
                    return list[k]
                }
                guard let exercise = pinned
                      ?? pick(candidates(for: slot.pattern, slot: slot, from: library,
                                         equipment: request.equipment, used: used, gentle: spot != nil,
                                         style: request.style))
                      // Repeating another day's exercise is fine; repeating one in the same session is not.
                      ?? pick(candidates(for: slot.pattern, slot: slot, from: library,
                                         equipment: request.equipment, used: sessionKeys,
                                         gentle: spot != nil, style: request.style))
                      // A main lift with no gentler implement at hand keeps its usual one: dropping it would
                      // be a different plan. Its chip then says nothing, since nothing about it is gentler.
                      ?? (slot.isCompound && spot != nil
                          ? candidates(for: slot.pattern, slot: slot, from: library,
                                       equipment: request.equipment, used: used, style: request.style).first : nil)
                else { continue }
                let identity = ExerciseIdentity.key(exercise)
                used.insert(identity)
                sessionKeys.insert(identity)
                let made = entry(exercise, slot: slot, request: request)
                entries.append(made)
                slotsById[made.id] = PlanPinSlot(pattern: slot.pattern, occurrence: occurrence)
                if pinned != nil { reasons[made.id] = .chosen }
                else if let region = slot.focus { reasons[made.id] = .focus(region) }
                else if let spot, gentleRank(exercise) != nil { reasons[made.id] = .spares(spot) }
                if changed, pinned == nil { rotated.insert(made.id) }
                if slot.isCompound { mains += 1 }
            }
            guard !entries.isEmpty else { continue }
            var routine = TrainingRoutine(
                title: template.title, exercises: entries,
                defaultProgression: progression(request, low: 6, high: 10),
                programId: program.id, createdAt: now, updatedAt: now)
            // Pairing comes before trimming, or the trim cuts the extras a pair would have saved (D.3).
            if let use = request.supersets, use != .never {
                routine = paired(routine, slots: slotsById, request: request, spared: avoided,
                                 onlyWhileOver: use == .whenShort ? request.minutesPerSession * 60 : nil)
            }
            routine = trim(routine, to: request.minutesPerSession, keeping: mains)
            if request.daysPerWeek == 4 {
                routine = filled(routine, to: request.minutesPerSession, slots: slotsById)
            }
            mainsByRoutine[routine.id] = mains
            routines.append(routine)
            if index < days.count { schedule[days[index], default: []].append(routine.id) }
        }
        placeUnfilledPins(request, library: library, avoided: avoided, mains: mainsByRoutine, routines: &routines,
                          reasons: &reasons, slots: &slotsById)
        program.schedule = schedule
        let kept = Set(routines.flatMap { $0.exercises.map(\.id) })
        return PlanDraft(program: program, routines: routines,
                         reasons: reasons.filter { kept.contains($0.key) },
                         slots: slotsById.filter { kept.contains($0.key) }, notes: notes,
                         rotated: rotated.intersection(kept))
    }

    /// A pinned exercise whose movement has no slot in this split (an isolation or a skill the week has no place for,
    /// or any exercise of the catalogue's "other" movement) is still the wearer's choice: it goes into the shortest
    /// session that does not hold it yet, right behind the main lifts, so the time trim cuts the ordinary extras before
    /// it. A pin the equipment, a spared part or the avoided list rules out stays out, as in a slot.
    private static func placeUnfilledPins(_ request: PlanRequest, library: [(TrainingExercise, ExerciseAnatomy)],
                                          avoided: Set<TrainingMovementPattern>, mains: [UUID: Int],
                                          routines: inout [TrainingRoutine], reasons: inout [UUID: PlanReason],
                                          slots: inout [UUID: PlanPinSlot]) {
        for pin in request.pins {
            guard !routines.isEmpty,
                  let found = library.first(where: { $0.0.id == pin.exerciseId }),
                  !avoided.contains(found.1.movementPattern) else { continue }
            let exercise = found.0
            let identity = ExerciseIdentity.key(exercise)
            guard !request.avoided.contains(identity),
                  request.equipment.isEmpty
                    || TrainingEquipmentCatalog.matches(exercise.equipmentIds, available: request.equipment),
                  !routines.contains(where: { r in
                      r.exercises.contains { held in
                          library.first { $0.0.id == held.exerciseId }.map { ExerciseIdentity.key($0.0) == identity } ?? false
                      }
                  }) else { continue }
            guard let target = routines.indices.min(by: {
                SessionEstimate.seconds(routines[$0]) < SessionEstimate.seconds(routines[$1])
            }) else { continue }
            let made = entry(exercise, slot: .extra(found.1.movementPattern), request: request)
            let held = mains[routines[target].id] ?? 0
            routines[target].exercises.insert(made, at: min(held, routines[target].exercises.count))
            routines[target] = trim(routines[target], to: request.minutesPerSession, keeping: held + 1)
            reasons[made.id] = .chosen
            slots[made.id] = PlanPinSlot(pattern: pin.pattern, occurrence: pin.occurrence)
        }
    }

    /// The board's lines for what the plan was built under, most important first.
    static func notes(_ limits: PlanLimits) -> [PlanNote] {
        if limits.stop { return [.stopped] }
        var notes: [PlanNote] = []
        if limits.clearance { notes.append(.clearance) }
        if limits.holdWeights { notes.append(.holdingWeights) }
        if limits.noMaxStrength { notes.append(.noMaxStrength) }
        return notes
    }

    /// A session's slots in the order the builder fills them: main lifts, then the focus accessories, then the
    /// rest. Trimming to the time drops from the end, so what the wearer asked for outlasts the ordinary extras.
    /// Accessories that load a sore spot are left out; main lifts never are.
    static func shaped(_ slots: [Slot], request: PlanRequest, avoided: Set<TrainingMovementPattern>) -> [Slot] {
        let mains = slots.filter(\.isCompound)
        let extras = slots.filter { !$0.isCompound && !avoided.contains($0.pattern) }
        var focus: [Slot] = []
        for region in request.focus {
            guard trainsHalf(of: region, in: slots), let pattern = focusPattern(region),
                  !avoided.contains(pattern) else { continue }
            var slot = Slot.extra(pattern)
            slot.focus = region
            focus.append(slot)
        }
        return mains + focus + extras
    }

    private static func entry(_ exercise: TrainingExercise, slot: Slot,
                              request: PlanRequest) -> RoutineExercise {
        let shape = prescription(slot, request: request)
        var sets: [RoutineSetPlan] = []
        // One warm-up set for a loaded main lift, with no weight on it: the plan does not yet know
        // what the wearer lifts, and inventing a number would be a prescription nobody checked.
        // Once there is a working weight, the session's own ramp fills it in.
        if slot.isCompound, TrainingEquipmentCatalog.carriesExternalLoad(exercise.equipmentIds) {
            sets.append(RoutineSetPlan(phase: .warmup, repsMin: 8, repsMax: 8))
        }
        let records = exercise.mode.recordsRepetitions
        sets += (0..<shape.sets).map { _ in
            RoutineSetPlan(repsMin: records ? shape.low : nil, repsMax: records ? shape.high : nil,
                           targetDurationS: records ? nil : 45)
        }
        return RoutineExercise(exerciseId: exercise.id, sets: sets,
                               restSeconds: restSeconds(slot, request: request),
                               warmupRestSeconds: 60,
                               progression: progression(request, low: shape.low, high: shape.high))
    }

    /// Pairs exercises that do not compete into supersets (round-2 plan D.3), scanning from the last accessory upward
    /// so the extras the trim would cut first are the ones saved. With `onlyWhileOver`, pairing stops once the session
    /// fits that many seconds. Each pair rests once per round, as long as the longer of the two rests and at least 90 s.
    ///
    /// Pairs: horizontal press and row, overhead press and pull-down, curl and press-down, leg extension and leg curl,
    /// and an upper-body or knee accessory with calf or trunk work. Never two leg compounds, never a hinge or carry with
    /// a pull (both tax the grip), never a main lift of a strength dose (6 repetitions or fewer; Schoenfeld 2016: full
    /// rests for heavy sets) and never an exercise for a spared movement.
    static func paired(_ routine: TrainingRoutine, slots: [UUID: PlanPinSlot], request: PlanRequest,
                       spared: Set<TrainingMovementPattern>, onlyWhileOver budget: Int?) -> TrainingRoutine {
        var out = routine
        let pattern = { (e: RoutineExercise) in slots[e.id]?.pattern }
        func heavy(_ e: RoutineExercise) -> Bool {
            let high = e.sets.filter { $0.phase != .warmup }.compactMap { $0.repsMax ?? $0.repsMin }.max()
            return request.emphasis == .strength || (high.map { $0 <= 6 } ?? false)
        }
        func pairable(_ a: RoutineExercise, _ b: RoutineExercise) -> Bool {
            guard let p = pattern(a), let q = pattern(b), !spared.contains(p), !spared.contains(q) else { return false }
            let main: Set<TrainingMovementPattern> = [.squat, .hinge, .lunge, .horizontalPush, .verticalPush,
                                                      .horizontalPull, .verticalPull]
            if (main.contains(p) && heavy(a)) || (main.contains(q) && heavy(b)) { return false }
            return Self.pairs(p, q)
        }
        var i = out.exercises.count - 1
        while i > 0 {
            if let budget, SessionEstimate.seconds(out) <= budget { break }
            guard out.exercises[i].supersetId == nil else { i -= 1; continue }
            if let j = (0..<i).reversed().first(where: { out.exercises[$0].supersetId == nil
                                                    && pairable(out.exercises[$0], out.exercises[i]) }) {
                let group = TrainingCSVImporter.deterministicUUID("superset:\(out.exercises[j].id):\(out.exercises[i].id)")
                let rest = max(90, out.exercises[i].restSeconds, out.exercises[j].restSeconds)
                for k in [j, i] { out.exercises[k].supersetId = group; out.exercises[k].restSeconds = rest }
                // The pair runs together: the later one moves up beside the earlier.
                let moved = out.exercises.remove(at: i)
                out.exercises.insert(moved, at: j + 1)
            }
            i -= 1
        }
        return out
    }

    /// Whether two movements can share a superset (see `paired`).
    static func pairs(_ p: TrainingMovementPattern, _ q: TrainingMovementPattern) -> Bool {
        let antagonists: Set<Set<TrainingMovementPattern>> = [
            [.horizontalPush, .horizontalPull], [.verticalPush, .verticalPull], [.elbowFlexion, .elbowExtension],
            [.kneeExtension, .kneeFlexion],
        ]
        if antagonists.contains([p, q]) { return true }
        let quiet: Set<TrainingMovementPattern> = [.calfRaise, .trunkFlexion, .trunkExtension, .trunkStability]
        let accessory: Set<TrainingMovementPattern> = [.shoulderIsolation, .elbowFlexion, .elbowExtension,
                                                       .kneeExtension, .kneeFlexion]
        return (quiet.contains(p) && accessory.contains(q)) || (quiet.contains(q) && accessory.contains(p))
    }

    /// Gives a session with time to spare more sets, chest first, then back and side shoulders, one at a time and
    /// five at most per exercise. Legs and arms are left alone: the split already gives them their weekly sets.
    static func filled(_ routine: TrainingRoutine, to minutes: Int, slots: [UUID: PlanPinSlot]) -> TrainingRoutine {
        var out = routine
        let order: [TrainingMovementPattern] = [.horizontalPush, .horizontalPull, .verticalPull, .shoulderIsolation]
        let indices = order.flatMap { pattern in out.exercises.indices.filter { slots[out.exercises[$0].id]?.pattern == pattern } }
        var added = true
        while added {
            added = false
            for i in indices where out.exercises[i].sets.filter({ $0.phase != .warmup }).count < 5 {
                guard let last = out.exercises[i].sets.last(where: { $0.phase != .warmup }) else { continue }
                var longer = out
                longer.exercises[i].sets.append(RoutineSetPlan(repsMin: last.repsMin, repsMax: last.repsMax,
                                                              targetDurationS: last.targetDurationS))
                guard SessionEstimate.seconds(longer) <= minutes * 60 else { continue }
                out = longer
                added = true
            }
        }
        return out
    }

    /// Cuts a session down to the time the wearer said they have, by dropping accessories from the
    /// end. Main lifts are never dropped: a shorter session that keeps them is still the session,
    /// and one without them is a different plan. A session that is still over its time with nothing
    /// but main lifts left simply stays over, and the plan review says so.
    ///
    /// `keeping` is how many of the leading entries are main lifts. A count alone cannot tell them
    /// apart, and stopping at two dropped the third main lift of a full-body day: at twenty minutes
    /// a three-day plan lost its pulling altogether while this said it could not happen.
    static func trim(_ routine: TrainingRoutine, to minutes: Int, keeping mains: Int) -> TrainingRoutine {
        var trimmed = routine
        let budget = minutes * 60
        let floor = max(1, min(mains, routine.exercises.count))
        while SessionEstimate.seconds(trimmed) > budget, trimmed.exercises.count > floor {
            trimmed.exercises.removeLast()
        }
        return trimmed
    }

    /// One day of the week a plan would run, as the questions can show it before anything is built.
    public struct PlannedDay: Equatable, Sendable, Identifiable {
        public let weekday: TrainingWeekday
        public let title: String
        public var id: Int { weekday.rawValue }
    }

    /// The shape of the week these answers produce: which days train, and what each session is.
    ///
    /// `build` pairs its sessions with days through this same function, so a picture of the week
    /// drawn before the build cannot promise a week the plan does not have.
    public static func weekShape(daysPerWeek: Int, emphasis: TrainingEmphasis) -> [PlannedDay] {
        zip(weekdays(for: daysPerWeek), split(days: daysPerWeek, emphasis: emphasis))
            .map { PlannedDay(weekday: $0, title: $1.title) }
    }

    /// The shape of the week with the wearer's runs and moved sessions taken into account, as `draft` places it.
    public static func weekShape(_ request: PlanRequest) -> [PlannedDay] {
        let templates = split(days: request.daysPerWeek, emphasis: request.emphasis)
        return zip(placement(templates, endurance: request.endurance, chosen: request.weekdays), templates)
            .map { PlannedDay(weekday: $0, title: $1.title) }
    }

    /// The weekday of each session. Days the wearer chose stand as given. Without runs the usual spread. With runs,
    /// the set of days and the order of sessions on them that keep off the runs, keep a leg-heavy session out of the
    /// two days before a key run, put one the day after a key run where that is free, and leave rest between
    /// sessions, nearest the usual spread when several are as good.
    static func placement(_ templates: [DayTemplate], endurance: [TrainingWeekday: Bool],
                          chosen: [TrainingWeekday]?) -> [TrainingWeekday] {
        let count = templates.count
        if let chosen, chosen.count == count, Set(chosen).count == count { return chosen }
        let usual = weekdays(for: count)
        guard !endurance.isEmpty, count > 0, count < 7 else { return usual }
        let keyRuns = endurance.filter(\.value).map(\.key)
        let heavy = templates.map(leansOnLegs)
        var best = usual
        var bestScore = Double.infinity
        for combo in combinations(TrainingWeekday.allCases, count) {
            for shift in 0..<count {
                let days = (0..<count).map { combo[($0 + shift) % count] }
                var score = 0.0
                for day in combo {
                    if let key = endurance[day] { score += key ? 20 : 10 }
                    if combo.contains(TrainingWeekday(rawValue: day.rawValue % 7 + 1)!) { score += 1 }
                }
                for (index, day) in days.enumerated() where heavy[index] {
                    if HybridWeek.tooClose(day, keyRuns: keyRuns) != nil { score += 15 }
                    if keyRuns.contains(where: { HybridWeek.daysForward($0, day) == 1 }) { score -= 1 }
                }
                score += 0.01 * Double(days.enumerated().filter { $0.element != usual[$0.offset] }.count)
                if score < bestScore { bestScore = score; best = days }
            }
        }
        return best
    }

    /// The sessions' days after the wearer moved the session on `from` to `to`, one per session of the split in its
    /// order (`weekShape(_:)`), which is what `PlanRequest.weekdays` takes: a session already on `to` takes `from`.
    /// Counting the split's sessions rather than the drawn ones keeps a move working when a session found no
    /// exercises and was left off the board. Nil when nothing moves.
    public static func moving(_ request: PlanRequest, from: TrainingWeekday, to: TrainingWeekday) -> [TrainingWeekday]? {
        var days = weekShape(request).map(\.weekday)
        guard from != to, let index = days.firstIndex(of: from) else { return nil }
        if let other = days.firstIndex(of: to) { days[other] = from }
        days[index] = to
        return days
    }

    /// Whether a leg-heavy session still sits in the two days before a key run.
    static func legsBeforeKeyRun(_ templates: [DayTemplate], days: [TrainingWeekday],
                                 endurance: [TrainingWeekday: Bool]) -> Bool {
        let keyRuns = endurance.filter(\.value).map(\.key)
        return zip(templates, days).contains { leansOnLegs($0) && HybridWeek.tooClose($1, keyRuns: keyRuns) != nil }
    }

    /// A session template that leans on the legs: more than half its slots are leg movements.
    static func leansOnLegs(_ template: DayTemplate) -> Bool {
        let legs: Set<TrainingMovementPattern> = [.squat, .hinge, .lunge, .kneeFlexion, .kneeExtension, .calfRaise]
        return template.slots.filter { legs.contains($0.pattern) }.count * 2 > template.slots.count
    }

    static func combinations<T>(_ items: [T], _ k: Int) -> [[T]] {
        guard k > 0 else { return [[]] }
        guard items.count >= k else { return [] }
        let head = items[0], tail = Array(items.dropFirst())
        return combinations(tail, k - 1).map { [head] + $0 } + combinations(tail, k)
    }

    /// Training days spread through the week with rest between them where the number allows it.
    static func weekdays(for days: Int) -> [TrainingWeekday] {
        switch days {
        case 2: return [.monday, .thursday]
        case 3: return [.monday, .wednesday, .friday]
        case 4: return [.monday, .tuesday, .thursday, .friday]
        case 5: return [.monday, .tuesday, .wednesday, .friday, .saturday]
        default: return [.monday, .tuesday, .wednesday, .thursday, .friday, .saturday]
        }
    }

    private static func defaultTitle(_ request: PlanRequest) -> String {
        switch request.daysPerWeek {
        case 2, 3: return "Full body plan"
        case 4: return "Upper and lower plan"
        case 5: return "Five day plan"
        default: return "Push, pull and legs plan"
        }
    }
}
