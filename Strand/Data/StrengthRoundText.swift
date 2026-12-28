import Foundation
import StrandCore
import StrandTraining
import WhoopStore

// What the strength round's cards say, worded once for both phones (the core on Android compiles this file). The
// screens draw these values; they decide nothing and form no sentence of their own.
//
// Analysis migration required: no.

/// The offers of today as cards, with what is in force and can be taken back.
struct StrengthRoundCards: Encodable, Equatable {
    struct Way: Encodable, Equatable, Identifiable {
        let choice: StrengthAdjustments.DayChoice
        let title: String
        let detail: String
        var id: String { choice.rawValue }
    }
    struct Day: Encodable, Equatable {
        let offerId: String
        let title: String
        let line: String
        /// The suggested way first.
        let ways: [Way]
    }
    struct Taken: Encodable, Equatable {
        let title: String
        let line: String
    }
    struct Stall: Encodable, Equatable, Identifiable {
        let offerId: String
        let exerciseId: String
        let title: String
        let line: String
        var id: String { offerId }
    }
    struct Eased: Encodable, Equatable, Identifiable {
        let exerciseId: String
        let title: String
        let line: String
        var id: String { exerciseId }
    }
    struct Dose: Encodable, Equatable, Identifiable {
        let offer: MuscleDoseOffer
        let title: String
        let line: String
        var id: String { offer.id }
    }
    struct ChangedDose: Encodable, Equatable, Identifiable {
        let programId: UUID
        let muscleId: String
        let title: String
        let line: String
        var id: String { "\(programId.uuidString)|\(muscleId)" }
    }
    struct WeekRow: Encodable, Equatable, Identifiable {
        let muscleId: String
        let title: String
        /// Weekly sets in the plan and in this week.
        let baseSets: Int
        let sets: Int
        let reason: String
        let isLighter: Bool
        var id: String { muscleId }
    }
    struct Week: Encodable, Equatable {
        let title: String
        let line: String
        let isLighter: Bool
        let rows: [WeekRow]
    }

    var day: Day?
    var taken: Taken?
    var stalls: [Stall]
    var eased: [Eased]
    var doses: [Dose]
    var changedDoses: [ChangedDose]
    var week: Week?

    /// Nothing to answer and nothing to take back.
    var hasNoOffer: Bool {
        day == nil && taken == nil && stalls.isEmpty && eased.isEmpty && doses.isEmpty && changedDoses.isEmpty
    }

    init(_ offers: StrengthRound.Offers, exercise: (String) -> String) {
        typealias T = StrengthRoundText
        day = offers.day.map { day in
            Day(offerId: day.id, title: String(localized: "An easier session today?"), line: T.reason(day.reason),
                ways: day.ways.map { Way(choice: $0.choice, title: T.way($0.choice), detail: T.detail($0)) })
        }
        taken = offers.dayTaken.map { Taken(title: String(localized: "Easier session today"), line: T.way($0)) }
        stalls = offers.stalls.map {
            Stall(offerId: $0.id, exerciseId: $0.exerciseId,
                  title: String(localized: "\(exercise($0.exerciseId)) stands still"),
                  line: String(localized: "No new best in \($0.sessions) sessions. Take it easier for a week, only here?"))
        }
        eased = offers.eased.map {
            Eased(exerciseId: $0.exerciseId, title: exercise($0.exerciseId),
                  line: String(localized: "Easier until \(T.dayText($0.through))"))
        }
        doses = offers.doses.map(T.dose)
        changedDoses = offers.changedDoses.map {
            ChangedDose(programId: $0.programId, muscleId: $0.muscleId, title: TrainingDisplayNames.muscle($0.muscleId),
                        line: String(localized: "Sets a week against your plan: \(T.signed($0.sets))"))
        }
        week = offers.week.map { week in
            Week(title: week.isLighter ? String(localized: "A lighter week") : String(localized: "Your sets this week"),
                 line: week.isLighter
                    ? String(localized: "About half the sets at the same weights. Then it starts again from your plan.")
                    : String(localized: "A muscle that coped last week gets one set more."),
                 isLighter: week.isLighter,
                 rows: week.doses.map {
                     WeekRow(muscleId: $0.muscleId, title: TrainingDisplayNames.muscle($0.muscleId), baseSets: $0.baseSets,
                             sets: $0.sets, reason: T.reason($0.reason), isLighter: $0.isLighter)
                 })
        }
    }
}

/// The page after a session: one question per muscle, what follows, and what the routine could keep.
struct StrengthAfterSession: Encodable, Equatable {
    struct Muscle: Encodable, Equatable, Identifiable {
        let muscleId: String
        let title: String
        /// How it went against the last sessions, from the log. Nil without earlier sessions.
        let measured: String?
        let measuredValue: MuscleFeedback.Performance?
        /// What is stored, or an empty answer to fill in.
        let answer: MuscleSessionFeedback
        var id: String { muscleId }
    }
    struct Change: Encodable, Equatable, Identifiable {
        let id: String
        let text: String
        let isSuggested: Bool
    }
    struct Follow: Encodable, Equatable, Identifiable {
        let muscleId: String
        let text: String
        var id: String { muscleId }
    }

    let muscles: [Muscle]
    let changes: [Change]
    /// Next week's sets of the muscles just trained, for a plan whose sets rise.
    let follows: [Follow]
    /// A set more or less, offered for any other plan.
    let doses: [StrengthRoundCards.Dose]

    init(workout: NativeWorkout, day: String, questions: [StrengthRound.Question], structure: RoutineStructureUpdate,
         offers: StrengthRound.Offers, exercise: (String) -> String) {
        typealias T = StrengthRoundText
        muscles = questions.map {
            Muscle(muscleId: $0.muscleId, title: TrainingDisplayNames.muscle($0.muscleId), measured: $0.measured.map(T.measured),
                   measuredValue: $0.measured,
                   answer: $0.answer ?? MuscleSessionFeedback(workoutId: workout.id, day: day, muscleId: $0.muscleId))
        }
        changes = structure.changes.map { Change(id: $0.id, text: T.change($0, exercise: exercise), isSuggested: $0.isSuggested) }
        let asked = Set(questions.map(\.muscleId))
        follows = questions.compactMap { question in
            guard let next = offers.nextWeek?.dose(question.muscleId) else { return nil }
            return Follow(muscleId: question.muscleId, text: T.follow(next, now: offers.week?.dose(question.muscleId)))
        }
        doses = offers.doses.filter { asked.contains($0.muscleId) }.map(T.dose)
    }
}

/// A change that can be taken back, as the list shows it.
struct TrainingChangeRow: Encodable, Equatable, Identifiable {
    let id: String
    let at: Int
    let title: String
    let line: String
    let isUndone: Bool

    init(_ change: TrainingChange) {
        isUndone = change.undoneAt != nil
        id = change.id.uuidString
        at = change.at
        switch change.source {
        case .workout: title = String(localized: "After a workout")
        case .coach: title = String(localized: "By the coach")
        case .offer: title = String(localized: "An offer you took")
        }
        let names = (change.routinesAfter.isEmpty ? change.routinesBefore : change.routinesAfter).map(\.title)
            .filter { !$0.isEmpty }
        let shown = names.prefix(3).joined(separator: ", ")
        line = names.isEmpty ? String(localized: "Your training plan") : names.count > 3 ? shown + " …" : shown
    }
}

/// Strength training beside an endurance sport, as its page shows it before anything is saved.
struct StrengthEndurancePage: Encodable, Equatable {
    struct Session: Encodable, Equatable, Identifiable {
        let id: UUID
        let title: String
        let exercises: [String]
    }
    let phase: EnduranceStrength.Phase
    /// The phase the next race sets, and how far that race is.
    let ownPhase: EnduranceStrength.Phase
    let daysToRace: Int?
    let prescription: EnduranceStrength.Prescription
    let routines: [TrainingRoutine]
    let title: String
    let lines: [String]
    /// "Your race is in 40 days", nil without one.
    let race: String?
    let sessions: [Session]

    init(phase: EnduranceStrength.Phase, ownPhase: EnduranceStrength.Phase, daysToRace: Int?, routines: [TrainingRoutine],
         prescription: EnduranceStrength.Prescription, library: [String: TrainingExercise]) {
        self.phase = phase
        self.ownPhase = ownPhase
        self.daysToRace = daysToRace
        self.prescription = prescription
        self.routines = routines
        title = StrengthRoundText.phase(phase)
        lines = StrengthRoundText.prescription(prescription)
        race = daysToRace.map { String(localized: "Your race is in \($0) days") }
        sessions = routines.map { routine in
            Session(id: routine.id, title: routine.title,
                    exercises: routine.exercises.map { StrengthRoundText.exercise($0.exerciseId, in: library) })
        }
    }
}

/// What the picture of a workout says. Nothing from the body: no heart rate, no Charge, no place.
struct StrengthWorkoutPicture: Encodable, Equatable {
    struct Fact: Encodable, Equatable, Identifiable {
        let value: String
        let label: String
        var id: String { label }
    }
    struct Line: Encodable, Equatable, Identifiable {
        let id: String
        let title: String
        let detail: String
    }
    let title: String
    let day: String
    let facts: [Fact]
    let lines: [Line]
    /// "and 3 more", nil when every exercise is named.
    let more: String?
    /// The trained muscles with their share, for the body map.
    let muscles: [String: Double]

    static let shownLines = 6

    init(workout: NativeWorkout, exercises: [String: TrainingExercise], showsWeights: Bool) {
        let summary = NativeWorkoutEngine.summary(for: workout)
        title = workout.title
        day = StrengthRoundText.dayText(StrengthDraftBuilder.day(workout))
        var facts = [Fact(value: String(localized: "\(max(1, summary.activeDurationS / 60)) min"), label: String(localized: "Time")),
                     Fact(value: summary.workingSetCount.formatted(), label: String(localized: "Sets"))]
        if showsWeights, summary.loadedVolumeKg > 0 {
            facts.append(Fact(value: TrainingPreferences.formattedVolume(summary.loadedVolumeKg), label: String(localized: "Lifted")))
        }
        self.facts = facts
        let done = workout.exercises.compactMap { exercise -> Line? in
            let work = exercise.sets.filter { $0.phase == .work && $0.isCompleted }
            guard !work.isEmpty else { return nil }
            return Line(id: exercise.id.uuidString, title: StrengthRoundText.exercise(exercise.exerciseId, in: exercises),
                        detail: Self.detail(work, showsWeights: showsWeights))
        }
        lines = Array(done.prefix(Self.shownLines))
        more = done.count > Self.shownLines ? String(localized: "and \(done.count - Self.shownLines) more") : nil
        muscles = TrainingMuscleProjection.workout(workout, exercises: exercises)
    }

    private static func detail(_ sets: [NativeWorkoutSet], showsWeights: Bool) -> String {
        let count = sets.count == 1 ? String(localized: "1 set") : String(localized: "\(sets.count) sets")
        func reps(_ set: NativeWorkoutSet) -> Int { set.reps ?? max(set.leftReps ?? 0, set.rightReps ?? 0) }
        let best = sets.max { ($0.weightKg ?? 0, reps($0), $0.durationS ?? 0) < ($1.weightKg ?? 0, reps($1), $1.durationS ?? 0) }
        guard let best else { return count }
        if showsWeights, let kg = best.weightKg, kg > 0, reps(best) > 0 {
            return count + " · \(TrainingPreferences.formattedWeight(kg)) × \(reps(best))"
        }
        if reps(best) > 0 { return count + " · " + String(localized: "\(reps(best)) reps") }
        if let seconds = best.durationS, seconds > 0 { return count + " · " + String(localized: "\(seconds) s") }
        return count
    }
}

enum StrengthRoundText {
    static func exercise(_ id: String, in library: [String: TrainingExercise]) -> String {
        library[id].map { ExerciseTitles.title($0) } ?? id
    }

    static func way(_ choice: StrengthAdjustments.DayChoice) -> String {
        switch choice {
        case .fewerSets: return String(localized: "Fewer sets")
        case .lighterWeight: return String(localized: "Lighter weights")
        case .both: return String(localized: "Fewer sets with lighter weights")
        }
    }

    static func detail(_ way: StrengthDayOffer.Way) -> String {
        let lighter = Int(((1 - way.loadShare) * 100).rounded())
        switch way.choice {
        case .fewerSets: return String(localized: "\(way.setsThen) instead of \(way.setsNow) sets")
        case .lighterWeight: return String(localized: "Same sets, about \(lighter) % lighter")
        case .both: return String(localized: "\(way.setsThen) instead of \(way.setsNow) sets, about \(lighter) % lighter")
        }
    }

    static func reason(_ reason: StrengthDayOffer.Reason) -> String {
        switch reason {
        case .adviceEasy: return String(localized: "Today's advice is to go easy. Your routine stays as it is.")
        case .adviceRest: return String(localized: "Today's advice is to rest. If you train anyway, this is gentler.")
        }
    }

    static func reason(_ reason: VolumeRamp.Reason) -> String {
        switch reason {
        case .start: return String(localized: "As in your plan")
        case .rising: return String(localized: "Last week went well")
        case .held: return String(localized: "Same as last week")
        case .reduced: return String(localized: "Last week was too much once")
        case .lighterAtUpperBound: return String(localized: "Lighter after the highest week")
        case .lighterAfterSignals: return String(localized: "Lighter because it was too much twice")
        case .lighterWithPlan: return String(localized: "Lighter together with the others")
        }
    }

    static func dose(_ offer: MuscleDoseOffer) -> StrengthRoundCards.Dose {
        let muscle = TrainingDisplayNames.muscle(offer.muscleId)
        return offer.sets > 0
            ? .init(offer: offer, title: String(localized: "\(muscle): one set more a week?"),
                    line: String(localized: "You had more in you two sessions in a row."))
            : .init(offer: offer, title: String(localized: "\(muscle): one set less a week?"),
                    line: String(localized: "The last session was too much."))
    }

    static func follow(_ next: VolumeRamp.Dose, now: VolumeRamp.Dose?) -> String {
        let muscle = TrainingDisplayNames.muscle(next.muscleId)
        if next.isLighter { return String(localized: "\(muscle): a lighter week next, \(next.sets) sets") }
        guard let now, now.sets != next.sets else { return String(localized: "\(muscle): \(next.sets) sets next week, as now") }
        return String(localized: "\(muscle): \(next.sets) sets next week instead of \(now.sets)")
    }

    static func measured(_ performance: MuscleFeedback.Performance) -> String {
        switch performance {
        case .better: return String(localized: "Stronger than your last sessions")
        case .same: return String(localized: "Like your last sessions")
        case .worse: return String(localized: "Weaker than your last sessions")
        }
    }

    static func load(_ load: MuscleSessionFeedback.FeltLoad) -> String {
        switch load {
        case .couldDoMore: return String(localized: "Could do more")
        case .right: return String(localized: "About right")
        case .hard: return String(localized: "Hard")
        case .tooMuch: return String(localized: "Too much")
        }
    }

    static func pain(_ pain: MuscleSessionFeedback.JointPain) -> String {
        switch pain {
        case .none: return String(localized: "No pain")
        case .some: return String(localized: "A little")
        case .clear: return String(localized: "Clear pain")
        }
    }

    static func performance(_ performance: MuscleFeedback.Performance) -> String {
        switch performance {
        case .worse: return String(localized: "Weaker")
        case .same: return String(localized: "The same")
        case .better: return String(localized: "Stronger")
        }
    }

    /// Pump and soreness, 0 to 3.
    static func level(_ value: Int) -> String {
        switch value {
        case ..<1: return String(localized: "Not at all")
        case 1: return String(localized: "A little")
        case 2: return String(localized: "Quite")
        default: return String(localized: "Very")
        }
    }

    static func change(_ change: RoutineStructureUpdate.Change, exercise: (String) -> String) -> String {
        let old = change.exerciseId.map(exercise) ?? "", new = change.newExerciseId.map(exercise) ?? ""
        switch change.kind {
        case .swapped: return String(localized: "\(new) instead of \(old)")
        case .added: return String(localized: "Add \(new)")
        case .removed: return String(localized: "Leave out \(old)")
        case .sets: return String(localized: "\(old): \(change.setsAfter ?? 0) sets instead of \(change.setsBefore ?? 0)")
        case .order: return String(localized: "The order of today")
        }
    }

    static func signed(_ value: Int) -> String { value.formatted(.number.sign(strategy: .always())) }

    /// A stored day as "Fri 2 Jan" in the reader's language.
    static func dayText(_ day: String) -> String {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, let date = Calendar.current.gregorianForDayKeys.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
        else { return day }
        return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).locale(AppLanguage.activeLocale))
    }

    // MARK: Circuits

    static func circuit(_ kind: CircuitPlan.Kind) -> String {
        switch kind {
        case .roundsForTime: return String(localized: "Rounds against the clock")
        case .roundsInTime: return String(localized: "As many rounds as fit")
        case .onTheMinute: return String(localized: "A round at every start")
        case .intervals: return String(localized: "Work and rest")
        }
    }

    static func circuitLine(_ kind: CircuitPlan.Kind) -> String {
        switch kind {
        case .roundsForTime: return String(localized: "A set number of rounds. The clock shows how long you took.")
        case .roundsInTime: return String(localized: "A set time. You count the rounds you finish.")
        case .onTheMinute: return String(localized: "Each round starts on the signal. What is left of the time is your rest.")
        case .intervals: return String(localized: "One exercise at a time, with a short rest between.")
        }
    }

    /// "5 rounds", "12:00", "10 rounds, one every 1:00", "4 rounds of 0:20 work and 0:10 rest".
    static func circuitPlan(_ plan: CircuitPlan) -> String {
        switch plan.kind {
        case .roundsForTime:
            let rounds = plan.rounds == 1 ? String(localized: "1 round") : String(localized: "\(plan.rounds) rounds")
            guard let cap = plan.capSeconds else { return rounds }
            return rounds + " · " + String(localized: "at most \(clock(cap))")
        case .roundsInTime: return String(localized: "\(clock(plan.capSeconds ?? 600)) in total")
        case .onTheMinute: return String(localized: "\(plan.rounds) rounds, one every \(clock(plan.intervalSeconds))")
        case .intervals:
            return String(localized: "\(plan.rounds) rounds: \(clock(plan.workSeconds)) work, \(clock(plan.restSeconds)) rest")
        }
    }

    /// What a finished circuit came to, nil while it runs.
    static func circuitResult(_ run: CircuitRun) -> String? {
        guard let seconds = run.seconds else { return nil }
        let rounds = String(localized: "\(run.roundsDone) rounds in \(clock(seconds))")
        guard let extra = run.extraReps, extra > 0 else { return rounds }
        return rounds + " · " + String(localized: "\(extra) more reps")
    }

    /// "Rep 3: hold 4" while repetitions are held.
    static func hold(_ moment: RepetitionHold.Moment) -> String {
        if moment.isDone { return String(localized: "All repetitions done") }
        return moment.isHolding ? String(localized: "Rep \(moment.rep): hold \(moment.remaining)")
            : String(localized: "Rep \(moment.rep): move")
    }

    static func clock(_ seconds: Int) -> String {
        let s = max(0, seconds)
        return s >= 3_600 ? String(format: "%d:%02d:%02d", s / 3_600, s % 3_600 / 60, s % 60)
            : String(format: "%d:%02d", s / 60, s % 60)
    }

    // MARK: Progression

    static func method(_ policy: ProgressionPolicy) -> String {
        switch policy {
        case .off: return String(localized: "Off")
        case .linear: return String(localized: "Linear")
        case .doubleProgression: return String(localized: "Double progression")
        case .greyskullLP: return String(localized: "Greyskull LP")
        case .time: return String(localized: "Time progression")
        case .tripleProgression: return String(localized: "Triple progression")
        case .trainingMax: return String(localized: "Training max")
        }
    }

    /// What the method does next time, in one sentence.
    static func methodLine(_ policy: ProgressionPolicy) -> String {
        switch policy {
        case .off: return String(localized: "The weights stay as you set them.")
        case .linear: return String(localized: "A weight step after every session that went as planned.")
        case .doubleProgression: return String(localized: "First more repetitions, then more weight.")
        case .greyskullLP: return String(localized: "Two sets of five and a last one with as many clean repetitions as you have.")
        case .time: return String(localized: "Holds the position a little longer each time.")
        case .tripleProgression: return String(localized: "First more repetitions, then more sets, then more weight.")
        case .trainingMax: return String(localized: "Each week's weights are shares of one number, and that number grows with every round.")
        }
    }

    /// Where the numbers of the training max come from. They are a convention, and the page says so.
    static var trainingMaxSource: String {
        String(localized: "The shares are those of Jim Wendler's published 5/3/1 method. They are its rule, not a study result.")
    }

    static func backOff(_ backOff: TrainingMaxPlan.BackOff) -> String {
        switch backOff {
        case .none: return String(localized: "None")
        case .firstSet: return String(localized: "The first set's weight again")
        case .light: return String(localized: "Light, half of the training max")
        }
    }

    static func waveState(_ state: TrainingMaxPlan.State) -> String {
        let week = state.isLightWeek ? String(localized: "Round \(state.wave), lighter week")
            : String(localized: "Round \(state.wave), week \(state.week)")
        switch state.lastChange {
        case .raised: return week + ". " + String(localized: "The training max went up.")
        case .held: return week + ". " + String(localized: "The training max stayed.")
        case .lowered: return week + ". " + String(localized: "The training max went down to build up again.")
        case .none: return week
        }
    }

    /// "92 to 104 kg", or one weight when the range has no width in the unit shown.
    static func range(_ range: OneRepMaxRange) -> String {
        let low = TrainingPreferences.formattedVolume(range.lowKg), high = TrainingPreferences.formattedVolume(range.highKg)
        return low == high ? low : String(localized: "\(low) to \(high)")
    }

    static func planned(_ set: RoutineSetPlan) -> String {
        let reps = set.repsMin ?? set.repsMax ?? 0
        let count = set.intensifier == .amrap ? "\(reps)+" : "\(reps)"
        return set.targetWeightKg.map { TrainingPreferences.formattedWeight($0) + " × " + count } ?? count
    }

    static func sound(_ sound: RestTimerRules.Sound) -> String {
        switch sound {
        case .standard: return String(localized: "Standard")
        case .soft: return String(localized: "Soft")
        case .bell: return String(localized: "Bell")
        }
    }

    // MARK: Endurance

    static func phase(_ phase: EnduranceStrength.Phase) -> String {
        switch phase {
        case .transition: return String(localized: "Getting used to it")
        case .base: return String(localized: "Far from a race")
        case .build: return String(localized: "Building up to a race")
        case .specific: return String(localized: "Last weeks before a race")
        case .taper: return String(localized: "Two weeks before a race")
        case .raceWeek: return String(localized: "Race week")
        }
    }

    static func sport(_ sport: EnduranceStrength.Sport) -> String {
        switch sport {
        case .running: return String(localized: "For runners")
        case .cycling: return String(localized: "For cyclists")
        case .triathlon: return String(localized: "For triathletes")
        }
    }

    static func gear(_ gear: EnduranceStrength.Gear) -> String {
        switch gear {
        case .gym: return String(localized: "In the gym")
        case .dumbbells: return String(localized: "With dumbbells")
        case .none: return String(localized: "Without equipment")
        }
    }

    /// What a routine is called in the library, where nothing around it says which sport it belongs to.
    static func enduranceTitles(_ sport: EnduranceStrength.Sport) -> [String] {
        (1...2).map { number in
            switch sport {
            case .running: return String(localized: "Strength for running \(number)")
            case .cycling: return String(localized: "Strength for cycling \(number)")
            case .triathlon: return String(localized: "Strength for triathlon \(number)")
            }
        }
    }
    static func mobilityTitle(_ sport: EnduranceStrength.Sport) -> String {
        switch sport {
        case .running: return String(localized: "Loosen up after running")
        case .cycling: return String(localized: "Loosen up after cycling")
        case .triathlon: return String(localized: "Loosen up after training")
        }
    }

    /// What the page rests on, behind its info symbol.
    static var enduranceSource: String {
        String(localized: "Heavy strength work twice a week helped runners and cyclists in several reviews and trials. The choice of exercises, the sets and the easy weeks before a race are Forge's own rules of thumb. The loosening exercises are for comfort. They are not claimed to prevent injuries.")
    }

    /// Whether the week asks for less than the plan's sets, and what the switch in the plan does.
    static var risingLine: String {
        String(localized: "A muscle that copes gets one set more each week. At its highest week, or after two weeks that were too much, it takes a lighter one.")
    }
    static var risingSource: String {
        String(localized: "In studies, adding sets every two weeks brought more strength than always doing the same number. More muscle was not clearly shown. One set a week and the limits are Forge's own rule of thumb.")
    }

    /// The prescription in two short lines, one for the week without strength training.
    static func prescription(_ p: EnduranceStrength.Prescription) -> [String] {
        guard p.sessionsPerWeek > 0 else {
            return [String(localized: "No strength training this week. Your legs belong to the race.")]
        }
        let week = p.sessionsPerWeek == 1 ? String(localized: "One session a week")
            : String(localized: "\(p.sessionsPerWeek) sessions a week")
        return [week + " · " + String(localized: "\(p.sets) sets of \(p.repsMin) to \(p.repsMax)"),
                String(localized: "Stop with about \(Int(p.reserve)) repetitions left. The last session is \(p.daysBeforeRace) days before the race.")]
    }
}
