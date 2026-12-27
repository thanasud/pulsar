import Foundation
import StrandAnalytics
import StrandTraining

/// Coaching in the gym (wave 2, package W2-1): during a logged strength session Forge helps the way a good trainer
/// would, quietly. Three rules, each a rule of thumb and labelled so on the screen, never a validated model:
///
/// 1. After a set, the next weight for that exercise, read from this exercise's own logged history (weight and
///    repetitions, and the effort when it was rated). Conservative: every set at a weight reached its repetitions
///    last time, and this set too, so one smallest step up; a set short of its repetitions keeps the weight; a set
///    clearly too hard goes back to last time's weight, or one step down.
/// 2. "Ready" between sets: the live heart rate came most of the way back from the set's peak to the session's own
///    low level. Without live heart rate there is no cue, only the rest timer.
/// 3. A lighter day at the start: these muscles rested two weeks or more, Charge is low, or last night was short.
///    Fewer sets at the same weights, offered with its reason; nothing changes without a tap.
///
/// Every suggestion needs this exercise's (or these muscles') logged history: with none, nothing is said. The
/// screens show what each suggestion rests on. Pure over plain values, so the iPhone, the Mac and Android (through
/// `NoopCoreJNI`) give one answer. The wearer's dial "How much should Forge say?" governs all three (`mayCoach`), and
/// the lighter-day card asks the conversation ledger like every other card the app shows by itself.
///
/// Analysis migration required: no. Nothing here is stored or derived from stored values.
public enum GymCoach {
    /// The ledger kind of this voice and its switch on the voices page.
    public static let voiceKind = "gymCoach"

    // MARK: - 1. The next weight

    /// One working set of an earlier session of the exercise.
    public struct PastSet: Equatable, Sendable {
        public let weightKg: Double?
        public let reps: Int?
        public let effort: TrainingEffortRating?

        public init(weightKg: Double?, reps: Int?, effort: TrainingEffortRating? = nil) {
            self.weightKg = weightKg; self.reps = reps; self.effort = effort
        }
    }

    /// An earlier session of the exercise: its working sets only (no warm-ups, no drop segments).
    public struct PastSession: Equatable, Sendable {
        public let startTs: Int
        public let sets: [PastSet]

        public init(startTs: Int, sets: [PastSet]) { self.startTs = startTs; self.sets = sets }

        /// The heaviest working weight, the one the rule compares against.
        var topWeightKg: Double? { sets.compactMap(\.weightKg).filter { $0 > 0 }.max() }

        /// The sets done at the top weight with their repetitions.
        var topSets: [PastSet] {
            guard let top = topWeightKg else { return [] }
            return sets.filter { ($0.weightKg.map { abs($0 - top) < weightTolerance } ?? false) && $0.reps != nil }
        }
    }

    public enum WeightMove: String, Codable, Sendable { case up, keep, down }

    /// Why the weight moves, so both phones word the reason the same way.
    public enum WeightReason: String, Codable, Sendable {
        /// Every set at this weight reached its repetitions last time, and this set too: one step up.
        case reachedLastTime
        /// This set fell short of its repetitions: stay at this weight.
        case shortToday
        /// This set fell well short, or went to the limit and short: back to last time's lighter weight.
        case backToLastTime
        /// The same, with last time no lighter: one step down.
        case wellShortToday
    }

    /// The offer for the next open working set of the exercise.
    public struct WeightHint: Equatable, Sendable, Encodable {
        /// The index of the set the offer is for, in the exercise's sets.
        public let setIndex: Int
        public let weightKg: Double
        public let move: WeightMove
        public let reason: WeightReason
        /// The weight the reason names: last time's for `reachedLastTime` and `backToLastTime`, this set's otherwise.
        public let referenceKg: Double
        /// The repetitions the set aimed for.
        public let targetReps: Int
        /// Earlier sessions the offer rests on (0: it rests on this set alone, the history only allowed it).
        public let pastSessions: Int

        public init(setIndex: Int, weightKg: Double, move: WeightMove, reason: WeightReason, referenceKg: Double,
                    targetReps: Int, pastSessions: Int) {
            self.setIndex = setIndex
            self.weightKg = weightKg
            self.move = move
            self.reason = reason
            self.referenceKg = referenceKg
            self.targetReps = targetReps
            self.pastSessions = pastSessions
        }
    }

    /// Earlier sessions the rule reads at most.
    public static let historySessions = 3
    /// A set this many repetitions short of its aim was clearly too hard.
    public static let wellShortReps = 2
    static let weightTolerance = 0.01

    /// Whether a rated effort left nothing in the tank (RIR 0, RPE 10).
    static func atLimit(_ effort: TrainingEffortRating?) -> Bool {
        guard let effort else { return false }
        let rir = effort.scale == .rir ? effort.value : 10 - effort.value
        return rir <= 0
    }

    /// The offer after set `index` of an exercise was logged, or nil when there is nothing worth saying.
    ///
    /// - `history`: earlier sessions of this exercise, newest first, before this session. None: nil.
    /// - `sets`: the exercise's sets in the running session, the logged one included.
    /// - `stepKg`: the smallest sensible step for its equipment (`WeightIncrement`, already in the wearer's unit).
    ///
    /// Only for loaded repetition work: the caller passes the sets of a weight-and-repetitions exercise.
    public static func nextWeight(history: [PastSession], sets: [NativeWorkoutSet], completed index: Int,
                                  stepKg: Double) -> WeightHint? {
        guard sets.indices.contains(index) else { return nil }
        let done = sets[index]
        guard done.phase == .work, done.isCompleted, !done.isClusterSegment,
              let w = done.weightKg, w > 0, let r = ProgressionReference.reps(of: done) else { return nil }
        guard let next = sets.indices.first(where: {
            $0 > index && sets[$0].phase == .work && !sets[$0].isCompleted && !sets[$0].isClusterSegment
        }) else { return nil }
        let past = Array(history.filter { !$0.topSets.isEmpty }.prefix(historySessions))
        guard let last = past.first, let lastTop = last.topWeightKg else { return nil }
        let target = ProgressionReference.reps(of: sets[next]) ?? r
        guard target >= 1 else { return nil }
        let planned = sets[next].weightKg ?? w
        let step = max(WeightIncrement.minimumStepKg, stepKg)

        let hint: WeightHint
        if r <= target - wellShortReps || (r < target && atLimit(done.effort)) {
            // Clearly too hard: back to last time's weight when it was lighter, otherwise one step down.
            if lastTop < w - weightTolerance {
                hint = WeightHint(setIndex: next, weightKg: lastTop, move: .down, reason: .backToLastTime,
                                  referenceKg: lastTop, targetReps: target, pastSessions: 1)
            } else {
                guard w - step > 0 else { return nil }
                hint = WeightHint(setIndex: next, weightKg: w - step, move: .down, reason: .wellShortToday,
                                  referenceKg: w, targetReps: target, pastSessions: 0)
            }
            guard hint.weightKg < planned - weightTolerance else { return nil }
        } else if r < target {
            // Short by one: stay. Said only where the next set was planned heavier.
            hint = WeightHint(setIndex: next, weightKg: w, move: .keep, reason: .shortToday,
                              referenceKg: w, targetReps: target, pastSessions: 0)
            guard hint.weightKg < planned - weightTolerance else { return nil }
        } else {
            // Reached: a step up only at last time's weight, when every set there reached its aim and none was at the
            // limit, and this set was not at the limit either.
            guard !atLimit(done.effort), abs(w - lastTop) < weightTolerance else { return nil }
            func reached(_ s: PastSession) -> Bool {
                s.topSets.allSatisfy { ($0.reps ?? 0) >= target && !atLimit($0.effort) }
            }
            guard reached(last) else { return nil }
            let run = past.prefix { s in
                s.topWeightKg.map { abs($0 - lastTop) < weightTolerance } == true && reached(s)
            }.count
            hint = WeightHint(setIndex: next, weightKg: WeightIncrement.adding(step, to: w), move: .up,
                              reason: .reachedLastTime, referenceKg: lastTop, targetReps: target, pastSessions: run)
            guard hint.weightKg > planned + weightTolerance else { return nil }
        }
        return hint
    }

    /// Takes an offer: the set gets the weight, and the open sets after it that rode along with it follow
    /// (`NativeWorkoutEngine.editSet`), so "62.5 kg for the next set" also moves the sets planned the same.
    public static func accept(_ hint: WeightHint, exerciseIndex: Int, in draft: inout WorkoutDraft) {
        guard draft.exercises.indices.contains(exerciseIndex),
              draft.exercises[exerciseIndex].sets.indices.contains(hint.setIndex),
              !draft.exercises[exerciseIndex].sets[hint.setIndex].isCompleted else { return }
        NativeWorkoutEngine.editSet(hint.setIndex, ofExercise: exerciseIndex, in: &draft) { $0.weightKg = hint.weightKg }
    }

    // MARK: - The one next-weight offer both phones show

    /// The single offer after a logged set, whichever rule made it. Both phones ask `nextSet` and draw this, so the
    /// iPhone and Android never suggest two different weights for the same set.
    public struct NextSet: Equatable, Sendable {
        public enum Source: Equatable, Sendable {
            /// The reserve the wearer logged for this set (RIR, or RPE read as 10 − RPE): `SessionRegulation.nextSetOffer`.
            case reserve
            /// This exercise's own logged history: `nextWeight`, with its reason and what it rests on.
            case history(WeightHint)
        }

        /// The index of the set the offer is for, in the exercise's sets.
        public let setIndex: Int
        public let weightKg: Double
        /// Up or down against what that set holds now; `keep` only from the history rule.
        public let move: WeightMove
        public let source: Source

        public init(setIndex: Int, weightKg: Double, move: WeightMove, source: Source) {
            self.setIndex = setIndex
            self.weightKg = weightKg
            self.move = move
            self.source = source
        }

        /// The history rule's hint, nil for the offer read from the logged reserve.
        public var hint: WeightHint? {
            if case .history(let hint) = source { return hint }
            return nil
        }
    }

    /// The offer after set `index` was logged, or nil. The reserve rule comes first: a set with its reserve logged
    /// that was clearly easier or harder than the target gets `SessionRegulation.nextSetOffer`. Without such an offer
    /// (no reserve logged, or one inside the reporting error) the history rule (`nextWeight`) speaks, but only when
    /// `history` is given: the caller passes nil when the dial keeps the gym coach quiet or the exercise is not loaded
    /// repetition work. `stepKg` is the exercise's step, used by both rules. Nothing is stored; the wearer decides.
    public static func nextSet(history: [PastSession]?, sets: [NativeWorkoutSet], completed index: Int,
                               stepKg: Double) -> NextSet? {
        if let offer = SessionRegulation.nextSetOffer(sets: sets, completed: index, weightStepKg: stepKg) {
            let current = sets[offer.setIndex].weightKg ?? sets[index].weightKg ?? 0
            return NextSet(setIndex: offer.setIndex, weightKg: offer.weightKg,
                           move: offer.weightKg > current ? .up : .down, source: .reserve)
        }
        guard let history, let hint = nextWeight(history: history, sets: sets, completed: index, stepKg: stepKg)
        else { return nil }
        return NextSet(setIndex: hint.setIndex, weightKg: hint.weightKg, move: hint.move, source: .history(hint))
    }

    /// Takes an offer for the set now at `setIndex` (found again by its id, since sets may have moved). The history
    /// rule's offer also moves the open sets that rode along with it (`accept(_:exerciseIndex:in:)`); the reserve
    /// offer, or a history offer whose set moved, sets that one set's weight only.
    public static func accept(_ next: NextSet, exerciseIndex e: Int, setIndex s: Int, in draft: inout WorkoutDraft) {
        guard draft.exercises.indices.contains(e), draft.exercises[e].sets.indices.contains(s) else { return }
        if let hint = next.hint, hint.setIndex == s {
            accept(hint, exerciseIndex: e, in: &draft)
        } else {
            draft.exercises[e].sets[s].weightKg = next.weightKg
        }
    }

    // MARK: - 2. Ready between sets

    /// One live heart-rate reading.
    public struct HeartSample: Equatable, Sendable {
        public let ts: Int
        public let bpm: Int
        public init(ts: Int, bpm: Int) { self.ts = ts; self.bpm = bpm }
    }

    public enum RestState: String, Codable, Sendable {
        /// No cue: no live heart rate, no session level yet, or the set did not lift the heart rate clearly.
        case none
        /// The heart rate is still on its way down.
        case settling
        /// Back most of the way: ready for the next set.
        case ready
    }

    public struct RestCue: Equatable, Sendable, Encodable {
        public let state: RestState
        /// The set's peak, the session's low level and the reading that counts as ready, when known.
        public let peak: Int?
        public let floor: Int?
        public let readyAt: Int?

        public static let none = RestCue(state: .none, peak: nil, floor: nil, readyAt: nil)
    }

    /// The share of the rise from the session's low level to the set's peak that has to come off (NOOP rule of thumb).
    public static let readyShare = 0.6
    /// A set must lift the heart rate this far above the session's low level, or there is nothing to read.
    public static let minimumRise = 20
    /// "Ready" is never said in the first half minute of a rest.
    public static let minimumRestSeconds = 30
    /// The newest reading must be this fresh, or the heart rate is not live.
    public static let liveFreshSeconds = 10
    /// The live value is the median of this many seconds of readings, so one low reading does not call it.
    public static let smoothingSeconds = 5
    /// The set's peak is looked for from this long before the rest started (the set itself).
    public static let peakLeadSeconds = 60
    /// The session's low level: this share from the bottom of its readings, from this many readings on.
    public static let floorPercentile = 0.10
    public static let floorMinimumSamples = 60

    /// The session's own low level from its heart-rate readings so far, nil while there are too few.
    public static func sessionFloor(_ bpm: [Int]) -> Int? {
        let valid = bpm.filter { $0 > 25 && $0 < 250 }.sorted()
        guard valid.count >= floorMinimumSamples else { return nil }
        return valid[Int(Double(valid.count - 1) * floorPercentile)]
    }

    /// The cue for a rest that started at `restStartedAt` (the set's end), from live readings and the session's level.
    public static func restCue(samples: [HeartSample], restStartedAt: Int, now: Int, floor: Int?) -> RestCue {
        guard let floor, let newest = samples.map(\.ts).max(), newest >= now - liveFreshSeconds,
              newest <= now + liveFreshSeconds else { return .none }
        let window = samples.filter { $0.ts >= restStartedAt - peakLeadSeconds && $0.ts <= now }
        guard let peak = window.map(\.bpm).max() else { return .none }
        let rise = peak - floor
        guard rise >= minimumRise else { return .none }
        let readyAt = floor + Int((Double(rise) * (1 - readyShare)).rounded())
        let recent = samples.filter { $0.ts > newest - smoothingSeconds && $0.ts <= newest }.map(\.bpm).sorted()
        guard !recent.isEmpty else { return .none }
        let current = recent[recent.count / 2]
        let ready = now - restStartedAt >= minimumRestSeconds && current <= readyAt
        return RestCue(state: ready ? .ready : .settling, peak: peak, floor: floor, readyAt: readyAt)
    }

    // MARK: - 3. A lighter day

    public enum LighterReason: String, Codable, Sendable {
        /// These muscles were last trained `breakDays` or more ago.
        case muscleBreak
        /// Today's Charge is under the morning advice's low mark.
        case lowCharge
        /// Last night's sleep was under `shortNightMinutes`.
        case shortNight
    }

    /// What the start of a session knows.
    public struct LighterDayInput: Equatable, Sendable {
        /// Days since any exercise working these muscles was last logged; nil without any history for them.
        public var daysSinceMuscles: Int?
        /// Today's Charge (0 to 100) from a scored night, nil otherwise.
        public var charge: Double?
        /// Last night's measured sleep in minutes, nil when none was measured.
        public var sleptMinutes: Double?
        /// The session is already lighter (the light week after a break, a hold of the safety layer).
        public var alreadyLighter: Bool
        /// A set was already logged: the start has passed.
        public var started: Bool

        public init(daysSinceMuscles: Int?, charge: Double?, sleptMinutes: Double?, alreadyLighter: Bool = false,
                    started: Bool = false) {
            self.daysSinceMuscles = daysSinceMuscles; self.charge = charge; self.sleptMinutes = sleptMinutes
            self.alreadyLighter = alreadyLighter; self.started = started
        }
    }

    public struct LighterDay: Equatable, Sendable, Encodable {
        public let reason: LighterReason
        public let daysSinceMuscles: Int?
        public let charge: Int?
        public let sleptMinutes: Int?
        /// Working sets still open now, and after taking the lighter day.
        public let setsNow: Int
        public let setsLighter: Int
    }

    /// Two weeks without these muscles reads as a break (NOOP rule of thumb; a whole break from training is
    /// `TrainingComeback`'s seven days, which already lightens a plan's sessions by itself).
    public static let breakDays = 14
    /// Under six hours of sleep reads as a short night.
    public static let shortNightMinutes = 360.0
    /// The share of the open working sets a lighter day keeps: the light week's share (`TrainingComeback`).
    public static let lighterSetShare = TrainingComeback.reentrySetShare

    /// The suggestion, or nil. The first reason that applies is the one named: a break, then Charge, then the night.
    public static func lighterDay(_ input: LighterDayInput, draft: WorkoutDraft) -> LighterDay? {
        guard !input.started, !input.alreadyLighter, let days = input.daysSinceMuscles else { return nil }
        let counts = lighterCounts(draft)
        guard counts.lighter < counts.now else { return nil }
        let reason: LighterReason
        if days >= breakDays {
            reason = .muscleBreak
        } else if let charge = input.charge, charge < MorningAdvice.lowCharge {
            reason = .lowCharge
        } else if let slept = input.sleptMinutes, slept > 0, slept < shortNightMinutes {
            reason = .shortNight
        } else {
            return nil
        }
        return LighterDay(reason: reason, daysSinceMuscles: days, charge: input.charge.map { Int($0.rounded()) },
                          sleptMinutes: input.sleptMinutes.map { Int($0.rounded()) },
                          setsNow: counts.now, setsLighter: counts.lighter)
    }

    /// The working sets an exercise keeps on a lighter day: about 60 %, at least one.
    public static func lighterSets(_ count: Int) -> Int {
        guard count > 1 else { return count }
        return max(1, Int((Double(count) * lighterSetShare).rounded(.up)))
    }

    /// Open working sets now and on a lighter day, across the session.
    public static func lighterCounts(_ draft: WorkoutDraft) -> (now: Int, lighter: Int) {
        draft.exercises.reduce((0, 0)) { total, exercise in
            let open = exercise.sets.filter { $0.phase == .work && !$0.isCompleted && !$0.isClusterSegment }.count
            return (total.0 + open, total.1 + lighterSets(open))
        }
    }

    /// Takes the lighter day: each exercise keeps `lighterSets` of its open working sets; the last ones go, with any
    /// drop segment hanging off them. Weights and repetitions stay as planned.
    public static func applyLighterDay(to draft: inout WorkoutDraft) {
        for e in draft.exercises.indices {
            let sets = draft.exercises[e].sets
            let open = sets.indices.filter { sets[$0].phase == .work && !sets[$0].isCompleted && !sets[$0].isClusterSegment }
            let surplus = open.count - lighterSets(open.count)
            guard surplus > 0 else { continue }
            NativeWorkoutEngine.dropLightestSets(surplus, ofExerciseAt: e, in: &draft)
            // Why there are fewer, so that nobody reads the count as a wish to change the routine
            // (`RoutineStructureUpdate.setsAreEased`).
            draft.exercises[e].progressionReason = .easierDay
        }
    }

    /// Takes the lighter day the way the wearer picked: fewer sets as above, a lighter weight at the same sets, or both
    /// (`StrengthAdjustments`, the same easing the morning's offer takes). `stepKg` and `loads` say what each
    /// exercise's equipment allows.
    public static func applyLighterDay(to draft: inout WorkoutDraft, choice: StrengthAdjustments.DayChoice,
                                       stepKg: (NativeWorkoutExercise) -> Double,
                                       loads: (NativeWorkoutExercise) -> [Double]? = { _ in nil }) {
        if choice.easesSets { applyLighterDay(to: &draft) }
        guard choice.easesWeight else { return }
        for e in draft.exercises.indices where draft.exercises[e].sets.contains(where: { !$0.isCompleted }) {
            StrengthAdjustments.ease(e, in: &draft, sets: false, weight: true, stepKg: stepKg(draft.exercises[e]),
                                     loads: loads(draft.exercises[e]))
            draft.exercises[e].progressionReason = .easierDay
        }
    }

    /// Whether the session is already lighter: by the plan's own rules (the light week, a hold) or because the wearer
    /// took the morning's offer or a lighter spell for one of its exercises.
    public static func alreadyLighter(_ draft: WorkoutDraft) -> Bool {
        let light: Set<ProgressionReason> = [.lightWeek, .lighterWeek, .heldBySafety, .easierDay, .exerciseEased]
        return draft.exercises.contains { $0.progressionReason.map(light.contains) == true }
    }

    // MARK: - The dial

    /// Whether the in-session hints may show: no pause running, the dial not on "quiet" and this voice not off. The
    /// lighter-day card asks the ledger itself (`ConversationLedger.Book.askLighterDay`).
    public static func mayCoach(_ p: ConversationLedger.Preferences, now: Int) -> Bool {
        if let until = p.pausedUntil, until > now { return false }
        if p.level == .quiet { return false }
        return !p.voicesOff.contains(voiceKind)
    }

    /// The ledger's view of the lighter-day card of the session that started at `sessionStart`.
    public static func lighterDayCandidate(sessionStart: Int) -> ConversationLedger.Candidate {
        ConversationLedger.Candidate(id: "\(voiceKind).lighterDay.\(sessionStart)", kind: voiceKind,
                                     topic: "\(voiceKind).lighterDay", moment: .day, channel: .card,
                                     priority: .progress, sort: .task)
    }
}

extension WeightIncrement {
    /// `weight` plus one step, keeping the weight's own offset (a machine's odd stack is not rounded to a grid).
    static func adding(_ step: Double, to weight: Double) -> Double {
        TrainingProgressionEngine.addingIncrement(weight, increment: step)
    }
}

extension ConversationLedger.Book {
    /// Whether the in-session hints may show now (`GymCoach.mayCoach`).
    public func gymCoachMayCoach(now: Int = Int(Date().timeIntervalSince1970)) async -> Bool {
        GymCoach.mayCoach(await preferences(), now: now)
    }

    /// Asks the ledger for the lighter-day card of a session, recorded when it may show. A card the wearer answered
    /// either way stays away.
    public func askLighterDay(sessionStart: Int, today: String,
                              now: Int = Int(Date().timeIntervalSince1970)) async -> Bool {
        await ask(GymCoach.lighterDayCandidate(sessionStart: sessionStart), today: today, now: now).speaks
    }

    /// The wearer's answer to the lighter-day card: taken (acted, then put away so it does not come back) or not.
    public func answerLighterDay(sessionStart: Int, took: Bool, now: Int = Int(Date().timeIntervalSince1970)) async {
        let id = GymCoach.lighterDayCandidate(sessionStart: sessionStart).id
        if took { await acted(id, now: now) }
        await putAway(id, now: now)
    }
}
