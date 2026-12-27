import Foundation
import StrandTraining
import StrandCore

enum TrainingEffortPreference: String, CaseIterable, Identifiable {
    case off, rir, rpe
    var id: String { rawValue }
}

enum TrainingMediaPresentation: String, CaseIterable, Identifiable {
    case large, small, hidden
    var id: String { rawValue }
}

enum TrainingWeightUnit: String, CaseIterable, Identifiable {
    case kilograms
    case pounds

    var id: String { rawValue }
    var system: UnitSystem { self == .pounds ? .imperial : .metric }
    var label: String { self == .pounds ? String(localized: "Pounds (lb)") : String(localized: "Kilograms (kg)") }
    var symbol: String { self == .pounds ? "lb" : "kg" }
}

enum TrainingPreferences {
    static let effortKey = "training.effortScale"
    static let sessionRatingPromptKey = "training.sessionRatingPrompt"
    static let defaultRestKey = "training.defaultRestSeconds"
    /// Working sets an exercise without history starts with when added to a running session.
    static let newExerciseSetsKey = "training.newExerciseSets"
    static let defaultNewExerciseSets = 3
    static let warmupRestKey = "training.warmupRestSeconds"
    static let restPauseKey = "training.restPauseSeconds"
    static let mediaPresentationKey = "training.mediaPresentation"
    static let soundKey = "training.timerSound"
    static let hapticsKey = "training.timerHaptics"
    static let timerFeedbackKey = "training.timerFeedback"
    static let strapDoubleTapKey = "training.strapDoubleTapLogsSet"
    /// Off until the wearer switches it on: the motion stream costs strap battery.
    static let recordMotionKey = "training.recordMotionWhileLifting"
    /// Set once the strap double-tap tip in a running session is dismissed or a set is logged from the strap.
    static let strapTapTipDoneKey = "training.strapTapTipDone"
    static let weekStartKey = "training.weekStartsOn"
    static let activeLayoutKey = "training.activeWorkout.layout"
    static let equipmentKey = "training.availableEquipment"
    static let weightIncrementKey = "training.weightIncrementKg"
    static let imperialWeightIncrementKey = "training.weightIncrementLbKg"
    static let weightUnitKey = "training.weightUnit"
    static let platePairsKey = "training.plateCalculator.available"
    /// Steps per kind of equipment (`WeightSteps`), one value per unit like the plates.
    static let weightStepsKey = "training.weightSteps"
    static let imperialWeightStepsKey = "training.weightSteps.imperial"
    static let imperialPlatePairsKey = "training.plateCalculator.availableLbKg"
    static let defaultPlatePairs = "25,20,15,10,5,2.5,1.25"
    static let defaultImperialPlatePairsKg = [55.0, 45, 35, 25, 10, 5, 2.5]
        .map { String($0 / UnitFormatter.poundsPerKilogram) }.joined(separator: ",")
    static let defaultWeightIncrementKg = 2.5
    static let defaultImperialWeightIncrementKg = 5 / UnitFormatter.poundsPerKilogram
    static let weightIncrementChoices: [Double] = [0.5, 1, 1.25, 2, 2.5, 5]
    static let imperialWeightIncrementChoicesKg: [Double] = [1, 2.5, 5, 10]
        .map { $0 / UnitFormatter.poundsPerKilogram }

    static let defaultRestSeconds = 120
    static let defaultWarmupRestSeconds = 60
    static let defaultRestPauseSeconds = 20
    static let knownEquipment = [
        "barbell", "dumbbell", "kettlebell", "cable", "machine", "band",
        "bench", "pull-up-bar", "squat-rack", "weight-belt", "bodyweight"
    ]

    static var effort: TrainingEffortPreference {
        TrainingEffortPreference(rawValue: UserDefaults.standard.string(forKey: effortKey) ?? "") ?? .rpe
    }
    static var sessionRatingPrompt: SessionRatingPrompt {
        SessionRatingPrompt(rawValue: UserDefaults.standard.string(forKey: sessionRatingPromptKey) ?? "")
            ?? .whenUseful
    }
    static var timerSoundEnabled: Bool {
        UserDefaults.standard.object(forKey: soundKey) as? Bool ?? true
    }
    static var timerFeedbackEnabled: Bool {
        UserDefaults.standard.object(forKey: timerFeedbackKey) as? Bool ?? true
    }
    /// Whether a strap double-tap completes the next set during a strength session. Default on; off hands
    /// the gesture back to the configured double-tap action for the whole session.
    static var strapDoubleTapLogsSet: Bool {
        UserDefaults.standard.object(forKey: strapDoubleTapKey) as? Bool ?? true
    }
    static var recordMotionWhileLifting: Bool {
        UserDefaults.standard.bool(forKey: recordMotionKey)
    }
    static var weekStart: TrainingWeekStart {
        TrainingWeekStart(rawValue: UserDefaults.standard.string(forKey: weekStartKey) ?? "") ?? .monday
    }
    /// The chosen training week start in `Calendar.firstWeekday` terms: 1 = Sunday, 2 = Monday.
    static var firstWeekday: Int { weekStart == .sunday ? 1 : 2 }
    /// The local calendar with the training week start applied. Goal weeks, the goal week grid and
    /// the weekly digest all cut their seven days with this, so one workout can never fall into
    /// different weeks on different screens.
    static var weekCalendar: Calendar {
        var calendar = Calendar.autoupdatingCurrent
        calendar.firstWeekday = firstWeekday
        return calendar
    }

    /// The wearer's regular rest days, as `Calendar` weekday numbers (1 = Sunday … 7 = Saturday).
    /// Set once in the training settings; every weekly goal leaves these days out of its pace unless
    /// the goal overrides them. Empty = no fixed rest days.
    static let restWeekdaysKey = "training.restWeekdays"
    static var restWeekdays: [Int] {
        GoalPrefs.restWeekdays
    }
    static func setRestWeekdays(_ days: [Int]) {
        UserDefaults.standard.set(Array(Set(days.filter { (1...7).contains($0) })).sorted(),
                                  forKey: restWeekdaysKey)
    }
    static var restPauseSeconds: Int {
        let value = UserDefaults.standard.integer(forKey: restPauseKey)
        return value > 0 ? value : defaultRestPauseSeconds
    }
    /// The unit lifts are shown in, read where no view is observing. See `resolveWeightUnit`.
    static var weightUnit: TrainingWeightUnit {
        resolveWeightUnit(storedRaw: UserDefaults.standard.string(forKey: weightUnitKey) ?? "",
                          systemRaw: UserDefaults.standard.string(forKey: UnitPrefs.systemKey) ?? "")
    }

    /// The one resolver for the training weight unit. An explicit choice in Settings › Training wins; with
    /// none, lifts follow the app's unit system, so a wearer who picked Imperial sees pounds without finding
    /// a second switch. It used to fall back to kilograms whatever the unit system said, which showed
    /// "0 kg" to an Imperial wearer in the workout header. Android's `strengthUnits()` already followed the
    /// unit system. The stored weights are kilograms either way, so this only changes what is shown.
    static func resolveWeightUnit(storedRaw: String, systemRaw: String) -> TrainingWeightUnit {
        if let explicit = TrainingWeightUnit(rawValue: storedRaw) { return explicit }
        return UnitSystem(rawValue: systemRaw) == .imperial ? .pounds : .kilograms
    }

    /// The plates on each side of a barbell for a load, from the plates and bar saved in the plate
    /// calculator (or the exercise's own bar). Nil when the load is the bar alone, below it, or cannot be
    /// made exactly with those plates: a line that names the wrong plates is worse than none.
    static func platesPerSide(totalKg: Double, barKg: Double? = nil) -> [Double]? {
        let unit = weightUnit
        let plateKey = unit == .pounds ? imperialPlatePairsKey : platePairsKey
        let barKey = unit == .pounds ? "training.plateCalculator.barLbKg" : "training.plateCalculator.barKg"
        let savedBar = UserDefaults.standard.object(forKey: barKey) as? Double
        let bar = barKg ?? savedBar ?? (unit == .pounds ? 45 / UnitFormatter.poundsPerKilogram : 20)
        let plates = (UserDefaults.standard.string(forKey: plateKey)
                      ?? (unit == .pounds ? defaultImperialPlatePairsKg : defaultPlatePairs))
            .split(separator: ",").compactMap { Double($0) }
        guard let loading = PlateCalculator.loading(totalKg: totalKg, barKg: bar, availablePairsKg: plates),
              loading.remainderKg < 0.01, !loading.platesPerSideKg.isEmpty else { return nil }
        return loading.platesPerSideKg
    }

    static func displayWeight(_ kilograms: Double, unit: TrainingWeightUnit? = nil) -> Double {
        LiftFormat.display(fromKilograms: kilograms, system: (unit ?? weightUnit).system)
    }

    static func kilograms(fromDisplay value: Double, unit: TrainingWeightUnit? = nil) -> Double {
        LiftFormat.kilograms(fromDisplay: value, system: (unit ?? weightUnit).system)
    }

    static func formattedWeight(_ kilograms: Double, unit: TrainingWeightUnit? = nil,
                                signed: Bool = false) -> String {
        let selected = unit ?? weightUnit
        // A kg value converted for read-only imperial summaries commonly lands on two noisy decimal
        // places (127.5 kg -> 281.09 lb). Half-pound precision is enough for plates and dumbbells;
        // editable fields still use LiftFormat.trim so a value the user typed can round-trip exactly.
        let maximumFractionDigits = selected == .pounds ? 1 : 2
        let style = FloatingPointFormatStyle<Double>.number
            .precision(.fractionLength(0...maximumFractionDigits))
            .sign(strategy: signed ? .always() : .automatic)
        return "\(displayWeight(kilograms, unit: selected).formatted(style)) \(selected.symbol)"
    }

    /// A load total such as a session's volume, rounded in the unit it is shown in: "281 lb", never the
    /// "281.1 lb" a kilogram total rounded before converting would read.
    static func formattedVolume(_ kilograms: Double, unit: TrainingWeightUnit? = nil) -> String {
        let selected = unit ?? weightUnit
        let whole = displayWeight(kilograms, unit: selected).rounded()
        return "\(whole.formatted(.number.precision(.fractionLength(0)))) \(selected.symbol)"
    }

    /// The usual selection, as chosen in Settings › Training.
    static var usualEquipment: Set<String> {
        Set((UserDefaults.standard.stringArray(forKey: equipmentKey) ?? []).map {
            $0.lowercased()
        })
    }

    /// The equipment in effect today: today's other place (Q73, `EquipmentProfiles`) when one was chosen, else the
    /// usual selection. An empty selection means that no equipment filter is active.
    static var availableEquipment: Set<String> {
        EquipmentProfiles.decode(UserDefaults.standard.string(forKey: EquipmentProfiles.settingsKey))
            .effective(usual: usualEquipment, today: TrainingBlockState.dayKey(Date()))
    }

    /// Whether every piece of equipment the exercise lists is available. An empty selection disables
    /// the filter, and bodyweight never has to be selected.
    static func exercise(_ exercise: TrainingExercise, matches available: Set<String>) -> Bool {
        TrainingEquipmentCatalog.matches(exercise.equipmentIds, available: available)
    }

    /// The − / + step for one exercise: two of the smallest saved plates for a barbell, otherwise the
    /// step chosen in Settings › Training.
    static func weightStep(for equipmentIds: [String]) -> Double {
        let unit = weightUnit
        let incrementKey = unit == .pounds ? imperialWeightIncrementKey : weightIncrementKey
        let plateKey = unit == .pounds ? imperialPlatePairsKey : platePairsKey
        return weightStep(for: equipmentIds, unit: unit,
                          configuredKg: UserDefaults.standard.double(forKey: incrementKey),
                          platePairs: UserDefaults.standard.string(forKey: plateKey), steps: weightSteps)
    }

    /// The one rule behind every weight step, from what a platform stores for the unit in force: the iPhone reads
    /// UserDefaults above, Android hands its stored values to the core (`training.coach.afterSet`). A missing or zero
    /// step and missing plates take the unit's defaults (2.5 kg or 5 lb; the standard plates); equipment ids are
    /// read in their canonical form.
    static func weightStep(for equipmentIds: [String], unit: TrainingWeightUnit, configuredKg: Double?,
                           platePairs: String?, steps: WeightSteps?) -> Double {
        let defaultIncrement = unit == .pounds ? defaultImperialWeightIncrementKg : defaultWeightIncrementKg
        let defaultPlates = unit == .pounds ? defaultImperialPlatePairsKg : defaultPlatePairs
        let plates = (platePairs ?? defaultPlates).split(separator: ",").compactMap {
            Double($0.trimmingCharacters(in: .whitespaces))
        }
        let configured = configuredKg ?? 0
        return WeightIncrement.step(equipmentIds: equipmentIds.map(TrainingDisplayNames.canonicalEquipment),
                                    platePairsKg: plates, steps: steps ?? WeightSteps(),
                                    fallbackKg: configured > 0 ? configured : defaultIncrement)
    }

    /// The steps the wearer set per kind of equipment, in the current unit. A kind left unset uses the weight step
    /// above, so nothing changes until a step is chosen.
    static var weightSteps: WeightSteps {
        let key = weightUnit == .pounds ? imperialWeightStepsKey : weightStepsKey
        return WeightSteps.decode(UserDefaults.standard.string(forKey: key)) ?? WeightSteps()
    }

    static func setWeightSteps(_ steps: WeightSteps) {
        let key = weightUnit == .pounds ? imperialWeightStepsKey : weightStepsKey
        UserDefaults.standard.set(steps.encoded(), forKey: key)
    }

    /// What the wearer accepted on top of their plan (`StrengthAdjustments`): easier days, lighter spells, sets.
    static var strengthAdjustments: StrengthAdjustments {
        StrengthAdjustments.decode(UserDefaults.standard.string(forKey: StrengthAdjustments.settingsKey))
    }
    static func setStrengthAdjustments(_ value: StrengthAdjustments) {
        UserDefaults.standard.set(value.encode(), forKey: StrengthAdjustments.settingsKey)
    }

    /// The rest timer's own rules (`RestTimerRules`): the timer behaves as it always did until one is chosen.
    static var restRules: RestTimerRules {
        RestTimerRules.decode(UserDefaults.standard.string(forKey: RestTimerRules.settingsKey))
    }

    static func setRestRules(_ rules: RestTimerRules) {
        UserDefaults.standard.set(rules.encode(), forKey: RestTimerRules.settingsKey)
    }

    /// The warm-up steps for every exercise without its own.
    static var warmupSteps: [WarmupStep] {
        WarmupSteps.decode(UserDefaults.standard.string(forKey: WarmupSteps.settingsKey))
    }
    static func setWarmupSteps(_ steps: [WarmupStep]) {
        UserDefaults.standard.set(WarmupSteps.encode(steps), forKey: WarmupSteps.settingsKey)
    }

    /// The weights the wearer has, by place and kind.
    static var ownedWeights: OwnedWeights {
        OwnedWeights.decode(UserDefaults.standard.string(forKey: OwnedWeights.settingsKey))
    }
    static func setOwnedWeights(_ weights: OwnedWeights) {
        UserDefaults.standard.set(weights.encode(), forKey: OwnedWeights.settingsKey)
    }

    /// The weights that exist where the wearer trains today, nil when they named none for this kind of equipment.
    static func ownedLoads(for equipmentIds: [String]) -> [Double]? {
        let profiles = EquipmentProfiles.decode(UserDefaults.standard.string(forKey: EquipmentProfiles.settingsKey))
        return OwnedWeights.decode(UserDefaults.standard.string(forKey: OwnedWeights.settingsKey))
            .loads(equipmentIds: equipmentIds.map(TrainingDisplayNames.canonicalEquipment),
                   place: profiles.override(on: TrainingBlockState.dayKey(Date())))
    }

    static func setEquipment(_ values: Set<String>) {
        UserDefaults.standard.set(values.sorted(), forKey: equipmentKey)
    }
}
