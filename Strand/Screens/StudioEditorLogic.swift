import Foundation
import StrandCore
import StrandTraining

// The Training Studio editors' rules, shared by the iPhone views (`StudioStrengthEditor`, `StudioSetRow`,
// `StudioEnduranceEditor`, `StudioStepSheet`, `StudioStrengthPrefsCard`, `StudioWhySheet`) and Android's core ops
// (`CoreStudioEditor`), so an edit changes a session the same way on both. Moved out of those views on 2026-12-11
// without a change in behaviour; the views keep only their drawing.
//
// Analysis migration required: no. Plans are input; every edit here is the wearer's.

/// What a SwiftUI `Stepper(value:in:step:)` does with one tap: a step up or down, held inside its range. Android's
/// steppers call this, so both platforms stop at the same bounds.
enum StudioStepperRule {
    static func next<V: Comparable & AdditiveArithmetic>(_ value: V, up: Bool, step: V, in range: ClosedRange<V>) -> V {
        min(max(up ? value + step : value - step, range.lowerBound), range.upperBound)
    }

    /// Whether the button toward `up` is enabled: SwiftUI disables it at the bound.
    static func can<V: Comparable>(_ value: V, up: Bool, in range: ClosedRange<V>) -> Bool {
        up ? value < range.upperBound : value > range.lowerBound
    }
}

// MARK: - Strength editor

/// The strength editor's edits (`StudioStrengthEditor`): exercises deleted, moved, added and swapped, sets added and
/// removed, rest and supersets.
enum StudioStrengthEdit {
    /// Rest between sets: 15 seconds to 10 minutes in 15-second steps.
    static let restRange = 15...600
    static let restStep = 15

    static func strength(_ session: StudioSession) -> StudioStrength {
        if case .strength(let s) = session.content { return s }
        return StudioStrength(exercises: [])
    }

    static func exercises(_ session: StudioSession) -> [StudioExercise] { strength(session).exercises }

    /// Writes the exercises back as the editor always has (a new `StudioStrength` holding only the exercises).
    static func set(_ items: [StudioExercise], in session: inout StudioSession) {
        session.content = .strength(StudioStrength(exercises: items))
    }

    static func delete(at index: Int, in session: inout StudioSession) {
        var copy = exercises(session)
        guard copy.indices.contains(index) else { return }
        copy.remove(at: index)
        set(copy, in: &session)
    }

    static func move(_ index: Int, by offset: Int, in session: inout StudioSession) {
        var copy = exercises(session)
        guard copy.indices.contains(index), copy.indices.contains(index + offset) else { return }
        copy.swapAt(index, index + offset)
        set(copy, in: &session)
    }

    /// A picked exercise at the end: three working sets of 8 to 12 with two in the tank, 90 seconds rest.
    static func add(exerciseId: String, in session: inout StudioSession) {
        var copy = exercises(session)
        copy.append(StudioExercise(id: "\(session.id)-add-\(UUID().uuidString.prefix(8))", exerciseId: exerciseId,
                                   sets: (0..<3).map { _ in StudioSet(kind: .working, repsMin: 8, repsMax: 12, rir: 2) },
                                   restSeconds: 90, why: [.chosen]))
        set(copy, in: &session)
    }

    /// The session in the sheet changes either way; a whole-plan swap also goes back through the caller.
    static func swap(entryId: String, to exerciseId: String, in session: inout StudioSession) {
        set(exercises(session).map { e in
            guard e.id == entryId else { return e }
            var out = e
            out.exerciseId = exerciseId
            out.variant = nil
            out.why = [.chosen]
            return out
        }, in: &session)
    }

    static func addSet(exercise index: Int, in session: inout StudioSession) {
        var copy = exercises(session)
        guard copy.indices.contains(index) else { return }
        copy[index].sets.append(copy[index].sets.last ?? StudioSet(repsMin: 8, repsMax: 10, rir: 2))
        set(copy, in: &session)
    }

    static func deleteSets(exercise index: Int, offsets: IndexSet, in session: inout StudioSession) {
        var copy = exercises(session)
        guard copy.indices.contains(index) else { return }
        for offset in offsets.sorted(by: >) where copy[index].sets.indices.contains(offset) {
            copy[index].sets.remove(at: offset)
        }
        set(copy, in: &session)
    }

    static func replaceSet(exercise index: Int, set s: Int, with value: StudioSet, in session: inout StudioSession) {
        var copy = exercises(session)
        guard copy.indices.contains(index), copy[index].sets.indices.contains(s) else { return }
        copy[index].sets[s] = value
        set(copy, in: &session)
    }

    static func setRest(exercise index: Int, seconds: Int, in session: inout StudioSession) {
        var copy = exercises(session)
        guard copy.indices.contains(index) else { return }
        copy[index].restSeconds = seconds
        set(copy, in: &session)
    }

    /// Whether this exercise and the next run as a superset.
    static func joined(_ exercises: [StudioExercise], at index: Int) -> Bool {
        guard exercises.indices.contains(index), exercises.indices.contains(index + 1) else { return false }
        let a = exercises[index], b = exercises[index + 1]
        return a.supersetGroup != nil && a.supersetGroup == b.supersetGroup
    }

    /// Joins this exercise with the next one, or parts them (the earlier one keeps a group it shares with its own
    /// predecessor).
    static func toggleSuperset(at index: Int, in session: inout StudioSession) {
        var copy = exercises(session)
        guard copy.indices.contains(index), copy.indices.contains(index + 1) else { return }
        if joined(copy, at: index) {
            copy[index + 1].supersetGroup = nil
            if !(index > 0 && copy[index - 1].supersetGroup == copy[index].supersetGroup) {
                copy[index].supersetGroup = nil
            }
        } else {
            let group = copy[index].supersetGroup ?? ((copy.compactMap(\.supersetGroup).max() ?? 0) + 1)
            copy[index].supersetGroup = group
            copy[index + 1].supersetGroup = group
        }
        set(copy, in: &session)
    }

    /// "3 × 6–8 · 2 in the tank · 2:30 rest"
    static func summary(_ exercise: StudioExercise, detailed: Bool) -> String {
        let working = exercise.sets.filter { $0.kind != .warmup }
        var parts: [String] = []
        if let first = working.first { parts.append("\(working.count) × \(StudioSetText.reps(first))") }
        if let rir = working.first?.rir { parts.append(StudioSetText.reserve(rir, detailed: detailed)) }
        parts.append(String(localized: "\(StudioStepText.length(.seconds(exercise.restSeconds))) rest"))
        return parts.joined(separator: " · ")
    }

    /// Exercises a joint report holds back for now (`ExerciseSwap.held`, 14 days), as in the old planner.
    static func held(now: Date = Date(), defaults: UserDefaults = .standard) -> Set<String> {
        let today = StrengthDraftBuilder.dayString(now)
        return ExerciseSwap.held(ExerciseSwap.decode(defaults.string(forKey: ExerciseSwap.settingsKey)), today: today)
    }
}

/// One set's edits (`StudioSetRow`): repetitions from and to stay ordered, reserve, share of the max and tempo.
enum StudioSetEdit {
    static let repsRange = 1...50
    static let rirRange = 0.0...5.0
    static let rirStep = 1.0
    static let percentRange = 0.3...1.0
    static let percentStep = 0.025

    static func repsMin(_ set: StudioSet) -> Int { set.repsMin ?? 8 }
    static func setRepsMin(_ value: Int, in set: inout StudioSet) {
        set.repsMin = value
        set.repsMax = max(value, set.repsMax ?? value)
    }

    static func repsMax(_ set: StudioSet) -> Int { set.repsMax ?? set.repsMin ?? 8 }
    static func setRepsMax(_ value: Int, in set: inout StudioSet) {
        set.repsMax = value
        set.repsMin = min(value, set.repsMin ?? value)
    }

    static func rir(_ set: StudioSet) -> Double { set.rir ?? 2 }
    static func rirText(_ set: StudioSet) -> String { rir(set).formatted(.number.precision(.fractionLength(0)).locale(AppLanguage.activeLocale)) }

    static func percent(_ set: StudioSet) -> Double { set.percent1RM ?? 0.75 }
    static func percentText(_ set: StudioSet) -> String {
        percent(set).formatted(.percent.precision(.fractionLength(0...1)))
    }

    static func setTempo(_ text: String, in set: inout StudioSet) { set.tempo = text.isEmpty ? nil : text }
}

/// The "Why this exercise" sheet's symbol for each reason.
enum StudioWhySymbol {
    static func symbol(_ r: StudioExerciseReason) -> String {
        switch r {
        case .mainLift: "star.fill"
        case .goalLift: "flag.fill"
        case .focus: "plus.circle.fill"
        case .spares: "bandage.fill"
        case .chosen: "hand.point.up.left.fill"
        case .style: "dumbbell.fill"
        case .rotated: "arrow.triangle.2.circlepath"
        case .pairedForTime: "link"
        case .programme: "book.closed.fill"
        case .supportsMainLifts: "square.stack.3d.up.fill"
        case .sport: "figure.run"
        }
    }
}

// MARK: - Strength preferences card

/// The builder's "Your strength sessions" card (`StudioStrengthPrefsCard`): what each choice reads when unset, whether
/// the card still matches the coach's suggestion, the reset to it and the extra-work regions.
enum StudioStrengthPrefsEdit {
    static let regions: [TrainingBodyRegion] = [.chest, .back, .shoulders, .arms, .legs, .core]

    static func style(_ p: StudioStrengthPrefs, _ r: StudioStrengthPrefs) -> StudioStrengthStyle { p.style ?? r.style ?? .mixed }
    static func length(_ p: StudioStrengthPrefs, _ r: StudioStrengthPrefs) -> StudioSessionLength { p.length ?? r.length ?? .standard }
    static func rotation(_ p: StudioStrengthPrefs, _ r: StudioStrengthPrefs) -> StudioRotation { p.rotation ?? r.rotation ?? .keep }
    static func supersets(_ p: StudioStrengthPrefs, _ r: StudioStrengthPrefs) -> StudioSupersetUse {
        p.supersets ?? r.supersets ?? .never
    }

    static func matchesRecommendation(_ p: StudioStrengthPrefs, _ r: StudioStrengthPrefs) -> Bool {
        style(p, r) == r.style && length(p, r) == r.length && rotation(p, r) == r.rotation
            && supersets(p, r) == r.supersets && (p.focus ?? []).isEmpty
    }

    /// "Recommended for you": the suggestion, keeping the wearer's pins, programme and progression.
    static func reset(_ p: StudioStrengthPrefs, to r: StudioStrengthPrefs) -> StudioStrengthPrefs {
        var reset = r
        reset.pins = p.pins
        reset.programme = p.programme
        reset.progression = p.progression
        return reset
    }

    static func focused(_ p: StudioStrengthPrefs, _ region: TrainingBodyRegion) -> Bool { (p.focus ?? []).contains(region) }

    static func toggleFocus(_ region: TrainingBodyRegion, in p: inout StudioStrengthPrefs) {
        var focus = p.focus ?? []
        if focused(p, region) { focus.removeAll { $0 == region } } else { focus.append(region) }
        p.focus = focus.isEmpty ? nil : focus
    }
}

// MARK: - Endurance editor

/// Where a step sits: top level, or inside a repeat group.
struct StudioStepRef: Identifiable, Hashable {
    let top: Int
    let child: Int?
    var id: String { "\(top)-\(child ?? -1)" }
}

/// The endurance editor's edits (`StudioEnduranceEditor`): steps appended before the cool-down, deleted, replaced,
/// repeat groups and their counts, and the session's minutes measured again after every change.
enum StudioEnduranceEdit {
    static let repeatsRange = 1...40

    static func steps(_ session: StudioSession) -> [StudioStep] {
        if case .endurance(let e) = session.content { return e.steps }
        return []
    }

    static func setSteps(_ steps: [StudioStep], in session: inout StudioSession) {
        session.content = .endurance(StudioEndurance(steps: steps))
        // Measured as the validator measures (`StudioDuration`): a swim's lengths at a swim's pace, not a run's.
        session.minutes = max(1, Int(StudioDuration.minutes(session, profile: nil).rounded()))
    }

    /// The step behind the n-th drawn bar (groups unrolled), so a tap on any repeat opens the step it repeats.
    static func ref(ofFlattened n: Int, in steps: [StudioStep]) -> StudioStepRef? {
        var count = 0
        for (top, step) in steps.enumerated() {
            if step.isGroup {
                let round = step.children.flatMap(\.flattened).count
                let span = round * step.repeats
                if n < count + span {
                    let inRound = (n - count) % max(round, 1)
                    var acc = 0
                    for (c, child) in step.children.enumerated() {
                        acc += child.flattened.count
                        if inRound < acc { return StudioStepRef(top: top, child: c) }
                    }
                    return StudioStepRef(top: top, child: 0)
                }
                count += span
            } else {
                if n == count { return StudioStepRef(top: top, child: nil) }
                count += 1
            }
        }
        return nil
    }

    /// The bar whose span holds `x` (0 to 1 across the profile).
    static func bar(at x: Double, in bars: [StudioProfileBar]) -> StudioProfileBar? {
        bars.first { x >= $0.start && x < $0.start + $0.width }
    }

    static func deleteChildren(group index: Int, offsets: IndexSet, in session: inout StudioSession) {
        var copy = steps(session)
        guard copy.indices.contains(index) else { return }
        for offset in offsets.sorted(by: >) where copy[index].children.indices.contains(offset) {
            copy[index].children.remove(at: offset)
        }
        if copy[index].children.isEmpty { copy.remove(at: index) }
        setSteps(copy, in: &session)
    }

    /// "Add a step to the set": two minutes of very easy recovery.
    static func addChild(group index: Int, in session: inout StudioSession) {
        var copy = steps(session)
        guard copy.indices.contains(index) else { return }
        copy[index].children.append(StudioStep(role: .recover, length: .seconds(120), target: .effort(.recovery)))
        setSteps(copy, in: &session)
    }

    static func setRepeats(group index: Int, _ value: Int, in session: inout StudioSession) {
        var copy = steps(session)
        guard copy.indices.contains(index) else { return }
        copy[index].repeats = max(1, min(value, repeatsRange.upperBound))
        setSteps(copy, in: &session)
    }

    /// "Repeat set": four times three minutes very hard with two minutes very easy between.
    static func repeatSet() -> StudioStep {
        StudioStep(role: .work, length: .seconds(180), children: [
            StudioStep(role: .work, length: .seconds(180), target: .effort(.hard)),
            StudioStep(role: .recover, length: .seconds(120), target: .effort(.recovery))
        ], repeats: 4)
    }

    /// A new step goes before the cool-down, where it belongs in almost every session.
    static func append(_ step: StudioStep, in session: inout StudioSession) {
        var copy = steps(session)
        if let last = copy.last, last.role == .cooldown, step.role != .cooldown {
            copy.insert(step, at: copy.count - 1)
        } else {
            copy.append(step)
        }
        setSteps(copy, in: &session)
    }

    static func delete(_ ref: StudioStepRef, in session: inout StudioSession) {
        var copy = steps(session)
        guard copy.indices.contains(ref.top) else { return }
        if let child = ref.child {
            guard copy[ref.top].children.indices.contains(child) else { return }
            copy[ref.top].children.remove(at: child)
            if copy[ref.top].children.isEmpty { copy.remove(at: ref.top) }
        } else {
            copy.remove(at: ref.top)
        }
        setSteps(copy, in: &session)
    }

    static func step(_ ref: StudioStepRef, in steps: [StudioStep]) -> StudioStep {
        guard ref.top < steps.count else { return StudioStep(role: .steady, length: .seconds(60)) }
        if let child = ref.child, child < steps[ref.top].children.count { return steps[ref.top].children[child] }
        return steps[ref.top]
    }

    static func replace(_ ref: StudioStepRef, with value: StudioStep, in session: inout StudioSession) {
        var copy = steps(session)
        guard ref.top < copy.count else { return }
        if let child = ref.child, child < copy[ref.top].children.count {
            copy[ref.top].children[child] = value
        } else {
            copy[ref.top] = value
        }
        setSteps(copy, in: &session)
    }

    /// The profile's spoken value: how many steps and minutes.
    static func profileValue(bars: Int, minutes: Int) -> String {
        String(localized: "\(bars) steps, \(minutes) minutes")
    }

    /// Hard steps carry the kind's colour, easy ones a step quieter.
    static func isHard(_ step: StudioStep) -> Bool { step.role == .work || step.role == .strides }

    /// A step's name in its row: a swim drill by its name, any other step by its role.
    static func title(_ step: StudioStep) -> String {
        step.role == .drill ? (StudioStepText.swimDrill(step.cue) ?? StudioStepText.role(step.role))
            : StudioStepText.role(step.role, cue: step.cue)
    }
}

// MARK: - Step sheet

/// One step's edits (`StudioStepSheet`): how long (time, distance, until the pulse is low, open) and what it aims for
/// (feeling, zone, pace, pulse, power), each with its default when chosen and its stepper's range and step.
enum StudioStepEdit {
    enum LengthKind: String, CaseIterable, Identifiable {
        case time, distance, heartRate, open
        var id: String { rawValue }
    }

    enum TargetKind: String, CaseIterable, Identifiable {
        case feeling, zone, pace, heartRate, power
        var id: String { rawValue }
    }

    static func usesPower(_ family: PlannedDay.Family) -> Bool { family == .cycling || family == .rowing }
    static func usesPace(_ family: PlannedDay.Family) -> Bool {
        [.running, .walking, .hiking, .swimming, .rowing].contains(family)
    }

    /// The length kinds the picker offers: by pulse only in Detailed.
    static func lengthKinds(detailed: Bool) -> [LengthKind] {
        LengthKind.allCases.filter { $0 != .heartRate || detailed }
    }

    /// The aims the picker offers (Detailed only): pace for kinds with a pace, power for cycling and rowing.
    static func targetKinds(_ family: PlannedDay.Family) -> [TargetKind] {
        TargetKind.allCases.filter { kind in
            switch kind {
            case .pace: return usesPace(family)
            case .power: return usesPower(family)
            default: return true
            }
        }
    }

    static func lengthKind(_ step: StudioStep) -> LengthKind {
        switch step.length {
        case .seconds: return .time
        case .meters: return .distance
        case .untilHeartRateBelow: return .heartRate
        case .open: return .open
        }
    }

    static func setLengthKind(_ kind: LengthKind, in step: inout StudioStep) {
        switch kind {
        case .time: step.length = .seconds(300)
        case .distance: step.length = .meters(1000)
        case .heartRate: step.length = .untilHeartRateBelow(bpm: 120, maxSeconds: 180)
        case .open: step.length = .open
        }
    }

    static func targetKind(_ step: StudioStep) -> TargetKind {
        switch step.target {
        case .zone: return .zone
        case .pace: return .pace
        case .heartRate: return .heartRate
        case .power: return .power
        default: return .feeling
        }
    }

    static func setTargetKind(_ kind: TargetKind, in step: inout StudioStep) {
        let effort = step.target?.effort ?? .easy
        switch kind {
        case .feeling: step.target = .effort(effort)
        case .zone: step.target = .zone(effort.zone)
        case .pace: step.target = .pace(fastS: 330, slowS: 360)
        case .heartRate: step.target = .heartRate(low: 130, high: 145)
        case .power: step.target = .power(low: 180, high: 210)
        }
    }

    /// The feeling the inline list ticks.
    static func effort(_ step: StudioStep) -> StudioEffort { step.target?.effort ?? .easy }

    // Length steppers.
    static let secondsRange = 5...14_400
    static func secondsStep(_ s: Int) -> Int { s < 120 ? 5 : (s < 600 ? 30 : 60) }
    static func setSeconds(_ value: Int, in step: inout StudioStep) { step.length = .seconds(max(5, value)) }

    static let metersRange = 50.0...100_000.0
    static func metersStep(_ m: Double) -> Double { m < 1000 ? 50 : (m < 5000 ? 100 : 500) }
    static func setMeters(_ value: Double, in step: inout StudioStep) { step.length = .meters(max(50, value)) }

    static let bpmRange = 80...170
    static let bpmStep = 5
    static let capRange = 30...600
    static let capStep = 15

    // Target steppers: the fastest pace stays at least five seconds ahead of the slowest, the pulse two beats apart,
    // the power five watts.
    static let paceFastRange = 120...900
    static let paceSlowRange = 125...905
    static let paceStep = 5
    static func setPaceFast(_ value: Int, slow: Int, in step: inout StudioStep) {
        step.target = .pace(fastS: value, slowS: max(value + 5, slow))
    }
    static func setPaceSlow(_ value: Int, fast: Int, in step: inout StudioStep) {
        step.target = .pace(fastS: min(fast, value - 5), slowS: value)
    }

    static let heartLowRange = 60...210
    static let heartHighRange = 62...212
    static func setHeartLow(_ value: Int, high: Int, in step: inout StudioStep) {
        step.target = .heartRate(low: value, high: max(value + 2, high))
    }
    static func setHeartHigh(_ value: Int, low: Int, in step: inout StudioStep) {
        step.target = .heartRate(low: min(low, value - 2), high: value)
    }

    static let powerLowRange = 30...1500
    static let powerHighRange = 35...1505
    static let powerStep = 5
    static func setPowerLow(_ value: Int, high: Int, in step: inout StudioStep) {
        step.target = .power(low: value, high: max(value + 5, high))
    }
    static func setPowerHigh(_ value: Int, low: Int, in step: inout StudioStep) {
        step.target = .power(low: min(low, value - 5), high: value)
    }
}
