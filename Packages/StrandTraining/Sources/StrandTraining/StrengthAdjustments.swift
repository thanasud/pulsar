import Foundation

/// What the wearer accepted on top of their plan: an easier day, a lighter spell for one exercise, a set more or less
/// for a muscle (plan S2.1, S2.3, S2.5).
///
/// One place, applied when a session's draft is built and never written into a routine. So the plan stays as it was
/// written, a Studio plan that is materialised again loses nothing, taking an offer back is removing its entry, and
/// own plans and Studio plans follow the same rule.
///
/// Analysis migration required: no. A setting (`settingsKey`, in the backup); nothing derived is stored.
public struct StrengthAdjustments: Codable, Equatable, Sendable {
    public static let settingsKey = "training.strengthAdjustments"

    /// The two ways to take a day easier, and both together.
    public enum DayChoice: String, Codable, CaseIterable, Sendable {
        case fewerSets = "fewer_sets"
        case lighterWeight = "lighter_weight"
        case both

        public var easesSets: Bool { self != .lighterWeight }
        public var easesWeight: Bool { self != .fewerSets }
    }

    /// A lighter spell for one exercise, both days included.
    public struct EasedExercise: Codable, Equatable, Sendable {
        public var exerciseId: String
        public var from: String
        public var through: String
        public init(exerciseId: String, from: String, through: String) {
            self.exerciseId = exerciseId; self.from = from; self.through = through
        }
    }

    public struct MuscleDose: Codable, Equatable, Sendable {
        public var programId: UUID
        public var muscleId: String
        /// Weekly sets against the plan.
        public var sets: Int
        public init(programId: UUID, muscleId: String, sets: Int) {
            self.programId = programId; self.muscleId = muscleId; self.sets = sets
        }
    }

    /// Easier days by day key, kept a while because a lighter weight on such a day must not become the next session's
    /// starting point.
    public var days: [String: DayChoice]
    public var easedExercises: [EasedExercise]
    public var doses: [MuscleDose]
    /// Offers answered either way, by id, with the day of the answer.
    public var answered: [String: String]

    public init(days: [String: DayChoice] = [:], easedExercises: [EasedExercise] = [], doses: [MuscleDose] = [],
                answered: [String: String] = [:]) {
        self.days = days; self.easedExercises = easedExercises; self.doses = doses; self.answered = answered
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(days: (try? c.decodeIfPresent([String: DayChoice].self, forKey: .days)) ?? [:],
                  easedExercises: (try? c.decodeIfPresent([EasedExercise].self, forKey: .easedExercises)) ?? [],
                  doses: (try? c.decodeIfPresent([MuscleDose].self, forKey: .doses)) ?? [],
                  answered: (try? c.decodeIfPresent([String: String].self, forKey: .answered)) ?? [:])
    }

    public static func decode(_ raw: String?) -> StrengthAdjustments {
        raw.flatMap { $0.data(using: .utf8) }
            .flatMap { try? JSONDecoder().decode(StrengthAdjustments.self, from: $0) } ?? StrengthAdjustments()
    }

    public func encode() -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    /// Days and answers older than this are dropped when something is written.
    public static let keptDays = 90
    /// A lighter spell for an exercise lasts this long.
    public static let easedDays = 7
    /// The share of the sets an easier day or spell keeps, the app's light week share.
    public static let setShare = 0.6
    /// The share of the weight it keeps, the same step back as a progression's own deload.
    public static let loadShare = 0.9

    // MARK: Accepting and taking back

    public mutating func take(day: String, choice: DayChoice, offerId: String? = nil) {
        days[day] = choice
        if let offerId { answered[offerId] = day }
        tidy(today: day)
    }

    public mutating func takeBack(day: String) { days[day] = nil }

    public mutating func ease(_ exerciseId: String, from day: String, offerId: String? = nil) {
        easedExercises.removeAll { $0.exerciseId == exerciseId }
        easedExercises.append(EasedExercise(exerciseId: exerciseId, from: day,
                                            through: StudioDay.add(day, Self.easedDays - 1)))
        if let offerId { answered[offerId] = day }
        tidy(today: day)
    }

    public mutating func stopEasing(_ exerciseId: String) { easedExercises.removeAll { $0.exerciseId == exerciseId } }

    public mutating func accept(_ offer: MuscleDoseOffer, today: String) {
        // A second tap while the page reads again must not count twice.
        guard answered[offer.id] == nil else { return }
        let now = dose(offer.programId, offer.muscleId) + offer.sets
        doses.removeAll { $0.programId == offer.programId && $0.muscleId == offer.muscleId }
        if now != 0 { doses.append(MuscleDose(programId: offer.programId, muscleId: offer.muscleId, sets: now)) }
        answered[offer.id] = today
        tidy(today: today)
    }

    public mutating func resetDose(programId: UUID, muscleId: String) {
        doses.removeAll { $0.programId == programId && $0.muscleId == muscleId }
    }

    public mutating func decline(_ offerId: String, today: String) {
        answered[offerId] = today
        tidy(today: today)
    }

    mutating func tidy(today: String) {
        func recent(_ day: String) -> Bool {
            TrainingBlockState.dayDifference(from: day, to: today).map { $0 <= Self.keptDays } ?? false
        }
        days = days.filter { recent($0.key) }
        answered = answered.filter { recent($0.value) }
        easedExercises.removeAll { !recent($0.through) }
    }

    // MARK: Reading

    public func dose(_ programId: UUID, _ muscleId: String) -> Int {
        doses.first { $0.programId == programId && $0.muscleId == muscleId }?.sets ?? 0
    }

    public func doses(of programId: UUID) -> [String: Int] {
        doses.filter { $0.programId == programId }.reduce(into: [:]) { $0[$1.muscleId] = $1.sets }
    }

    public func eased(_ exerciseId: String, on day: String) -> EasedExercise? {
        easedExercises.first { $0.exerciseId == exerciseId && $0.from <= day && day <= $0.through }
    }

    /// Whether the weights an exercise was lifted with on `lifted` say nothing about `today`: an easier day's weights
    /// never do, and inside a running spell its own lighter sessions do not, or every one of them would be ten per
    /// cent lighter than the one before. After the spell the climb starts from its last weight.
    public func isLightSession(_ exerciseId: String, lifted: String, today: String) -> Bool {
        if days[lifted]?.easesWeight == true { return true }
        guard let spell = eased(exerciseId, on: today) else { return false }
        return lifted >= spell.from
    }

    /// The accepted day and spells laid over a draft that is ready otherwise. `stepKg` and `loads` say what the
    /// equipment allows. Sessions a rule already made lighter (`skipsDay`) keep their own easing and get no second one.
    public func apply(to draft: inout WorkoutDraft, day: String, skipsDay: Bool = false,
                      stepKg: (NativeWorkoutExercise) -> Double,
                      loads: (NativeWorkoutExercise) -> [Double]? = { _ in nil }) {
        let choice = skipsDay ? nil : days[day]
        for e in draft.exercises.indices {
            let spell = eased(draft.exercises[e].exerciseId, on: day) != nil
            guard spell || choice != nil else { continue }
            Self.ease(e, in: &draft, sets: spell || choice?.easesSets == true,
                      weight: spell || choice?.easesWeight == true,
                      stepKg: stepKg(draft.exercises[e]), loads: loads(draft.exercises[e]))
            draft.exercises[e].progressionReason = spell ? .exerciseEased : .easierDay
        }
    }

    /// Eases one exercise of a session: fewer open sets, lighter open sets, or both. A set "as many as you can"
    /// becomes an ordinary one, because the end of the road is not the place to be on an easier day.
    public static func ease(_ e: Int, in draft: inout WorkoutDraft, sets: Bool, weight: Bool, stepKg: Double,
                            loads: [Double]?) {
        guard draft.exercises.indices.contains(e) else { return }
        if sets {
            let work = draft.exercises[e].sets.filter { $0.phase == .work && !$0.isClusterSegment }
            let open = work.filter { !$0.isCompleted }.count
            let kept = open > 1 ? max(1, Int((Double(open) * setShare).rounded(.up))) : open
            NativeWorkoutEngine.dropLightestSets(open - kept, ofExerciseAt: e, in: &draft)
        }
        let assisted = draft.exercises[e].equipmentSnapshot?.loadSemantics == .assistance
        for i in draft.exercises[e].sets.indices {
            guard !draft.exercises[e].sets[i].isCompleted, draft.exercises[e].sets[i].phase == .work else { continue }
            if draft.exercises[e].sets[i].intensifier == .amrap || draft.exercises[e].sets[i].intensifier == .failure {
                draft.exercises[e].sets[i].intensifier = .none
            }
            // Less help is harder: an assisted movement is left alone rather than eased the wrong way.
            guard weight, !assisted, let old = draft.exercises[e].sets[i].weightKg, old > 0 else { continue }
            draft.exercises[e].sets[i].weightKg = lighter(old, stepKg: stepKg, loads: loads)
        }
    }

    /// `loadShare` of a weight, rounded down to one the equipment has. Never zero: with nothing lighter to load, the
    /// weight stays.
    static func lighter(_ weight: Double, stepKg: Double, loads: [Double]?) -> Double {
        let wanted = weight * loadShare
        if let loads { return loads.filter { $0 <= wanted + 0.01 }.max() ?? loads.filter { $0 < weight }.min() ?? weight }
        // Down from the weight in whole steps, so a machine's odd stack keeps its offset.
        let step = max(WeightIncrement.minimumStepKg, stepKg)
        let lower = weight - ((weight - wanted) / step - 1e-9).rounded(.up) * step
        return lower > 0 ? lower : weight
    }
}
