import Foundation
import StrandCore
import StrandAnalytics
import StrandTraining
import WhoopStore

// The rules behind the Training Studio's session screens, shared by the iPhone and Android (moved out of the iPhone
// views 2026-12-11 so the Android core runs the same code instead of a second copy): the running guided session around
// the core's `GuidedPlayer`, the completion screen's minutes, the reminder sheet's weekdays, times and intention, an
// AgeLess lever's dose added to the followed plan, and the weight card's share. Words stay with `StudioTexts.swift`
// and the screens; nothing here draws.
//
// Analysis migration required: no. Nothing derived changes; plans and answers are the wearer's input.

/// The open sessions of the followed Studio plan by day, named as the plan names them, for the pages that list a week
/// next to the routines and the coach's sessions ("This week's plan"). A Studio plan lives beside the other plans, so
/// its days belong in every list of the week; the iPhone and Android read them through this one function. The walking
/// and running plans' days stand after them: their rows keep a step id for a title ("run-7"), so the list names them
/// by plan and minutes instead, as the plan screen does.
enum StudioWeekSessions {
    static func titles(store: WhoopStore, from: String, to: String) async -> [String: [String]] {
        var out: [String: [String]] = [:]
        if let rows = try? await store.plannedDays(from: from, to: to, source: .studio) {
            for row in rows.sorted(by: { $0.id < $1.id }) where row.status.isOpen {
                out[row.day, default: []].append(StudioMaterialize.session(of: row).map(StudioSessionText.title) ?? row.title)
            }
        }
        for source in [PlannedDay.Source.walkPlan, .runPlan] {
            guard let rows = try? await store.plannedDays(from: from, to: to, source: source) else { continue }
            for row in rows.sorted(by: { $0.id < $1.id }) where row.status.isOpen && row.intent != .rest {
                out[row.day, default: []].append(ladderTitle(row))
            }
        }
        return out
    }

    /// "Running plan · 30 min": the plan's name and the session's length, which is all a ladder day has to say.
    static func ladderTitle(_ row: PlannedDay) -> String {
        let plan = TrainingFlagshipText.planName(row.source == .walkPlan ? .walk : .run)
        guard let minutes = row.durationMin else { return plan }
        return "\(plan) · \(String(localized: "\(minutes) min"))"
    }
}

/// A guided session while it runs: the player, the wall-clock window it really ran and the profile bar each step lights.
/// The screens feed it one-second ticks and the strap's pulse, then show, buzz and speak what it returns.
struct StudioGuidedRun: Equatable {
    let session: StudioSession
    let bars: [StudioProfileBar]
    private(set) var player: GuidedPlayer
    private(set) var lastCue: GuidedStep.Cue?
    /// Wall-clock moments of the first running second and of the end, so the recorded workout covers the minutes the
    /// session really ran (pauses and the completion screen left out of neither end).
    private(set) var startedAt: Date?
    private(set) var finishedAt: Date?
    /// Bar index of each guided step (endurance only; strength steps draw no profile).
    private let barOfStep: [Int: Int]
    /// The sensors around this session are recorded for it and not for a workout running beside it.
    private(set) var ownsSensors = false
    /// Ahead or behind so far, and what the last ticks measured.
    private var ledger = LivePacing.Ledger()
    private var reading = LivePacing.Reading()
    private let criticalPower: Double?
    /// The last speeds in metres per second. One reading of a foot pod jumps, ten seconds of them do not.
    private var speeds: [Double] = []

    init(session: StudioSession, profile: AthleteProfile?) {
        self.session = session
        criticalPower = profile?.criticalPower?.value
        let steps = GuidedScript.make(session: session, profile: profile)
        let player = GuidedPlayer(steps: steps)
        if case .endurance(let e) = session.content {
            bars = StudioProfileBar.bars(for: session, profile: profile)
            barOfStep = Dictionary(uniqueKeysWithValues: steps.indices.filter { $0 < e.flattened.count }.map { ($0, $0) })
        } else {
            bars = []
            barOfStep = [:]
        }
        lastCue = player.startEvent()?.cue
        self.player = player
    }

    var currentBar: Int? { barOfStep[player.current] }

    /// One second on: the events to show and say, in order.
    /// `seconds` is the wall-clock time since the last tick: 1 under the iPhone's fixed-rate timer, more when a host's
    /// ticks arrive late (Android waits for each core call), so the session keeps real time instead of stretching.
    /// `sensors` is what the power meter, foot pod or treadmill says now; its speed also counts the metres of a step.
    mutating func tick(heartRate: Int?, sensors: SensorRecorder.Live? = nil, seconds: Int = 1,
                       now: Date = Date()) -> [GuidedPlayer.Event] {
        let seconds = max(seconds, 1)
        if startedAt == nil, !player.paused, !player.isFinished {
            startedAt = now.addingTimeInterval(-TimeInterval(seconds))
        }
        // One second at a time, so a step that ends inside a late tick hands its remaining seconds to the next step.
        var events: [GuidedPlayer.Event] = []
        let speed = note(sensors, heartRate: heartRate)
        for _ in 0..<seconds where !player.isFinished {
            // Without a speed there is no ahead or behind: time alone would only ever read as behind.
            if let speed, !player.paused { ledger.add(seconds: 1, meters: speed, step: player.step) }
            events += player.tick(seconds: 1, meters: speed ?? 0, heartRate: heartRate, paceSecondsPerKm: reading.paceSecondsPerKm)
        }
        noteEnd(now)
        if let last = events.last { lastCue = last.cue }
        return events
    }

    /// Takes in the latest values and returns the measured speed. One counted from a wheel of unknown size is no pace.
    private mutating func note(_ sensors: SensorRecorder.Live?, heartRate: Int?) -> Double? {
        let speed = sensors?.speedFromWheel == true ? nil : sensors?.speed
        speeds = speed.map { Array((speeds + [$0]).suffix(10)) } ?? []
        let mean = speeds.isEmpty ? 0 : speeds.reduce(0, +) / Double(speeds.count)
        reading = LivePacing.Reading(watts: sensors?.watts.map { Int($0.rounded()) },
                                     paceSecondsPerKm: mean > 0.5 ? 1000 / mean : nil, heartRate: heartRate)
        return speed
    }

    /// What to hold now and where the wearer is in it (`LivePacing`).
    var pacing: LivePacing { LivePacing.now(player, reading: reading, ledger: ledger, criticalPower: criticalPower) }

    /// Ends the current step now (the wearer pressed Skip).
    mutating func next(now: Date = Date()) -> [GuidedPlayer.Event] {
        let events = player.skip()
        noteEnd(now)
        if let last = events.last { lastCue = last.cue }
        return events
    }

    mutating func togglePause() {
        player.setPaused(!player.paused)
        if ownsSensors { SensorRecording.shared.setPaused(player.paused, at: Date().timeIntervalSince1970) }
    }

    /// Records the sensors for this session, unless a workout already does.
    mutating func recordSensors() {
        guard !ownsSensors, !SensorRecording.shared.isRecording else { return }
        SensorRecording.shared.begin(startTs: Int(Date().timeIntervalSince1970), file: nil)
        ownsSensors = true
    }

    /// The session was left without saving.
    func dropSensors() { if ownsSensors { SensorRecording.shared.discard() } }

    private mutating func noteEnd(_ now: Date) {
        guard player.isFinished, finishedAt == nil else { return }
        finishedAt = now
        // What comes while the wearer answers the questions belongs to no session.
        if ownsSensors { SensorRecording.shared.setPaused(true, at: now.timeIntervalSince1970) }
    }

    /// What is said for the last of `events`, or nil when nothing happened.
    func spoken(_ events: [GuidedPlayer.Event]) -> String? {
        guard let last = events.last else { return nil }
        return StudioGuidedText.spoken(last.cue, step: player.step)
    }

    /// How the session ended, for the caller that records it.
    func finish(_ answers: StudioCompletionAnswers = StudioCompletionAnswers(), now: Date = Date()) -> StudioGuidedFinish {
        let end = finishedAt ?? now
        return StudioGuidedFinish(seconds: player.totalSeconds,
                                  startTs: Int((startedAt ?? end).timeIntervalSince1970),
                                  endTs: Int(end.timeIntervalSince1970), effort: answers.effort,
                                  feeling: answers.feeling, length: answers.length, sore: answers.sore,
                                  liked: answers.liked, sensors: ownsSensors)
    }

    /// The share of a timed step that has run; nil for a step that ends by distance or by hand.
    static func progress(_ player: GuidedPlayer) -> Double? {
        switch player.step?.length {
        case .seconds(let n) where n > 0: return min(1, Double(player.stepSeconds) / Double(n))
        case .untilHeartRateBelow(_, let cap) where cap > 0: return min(1, Double(player.stepSeconds) / Double(cap))
        default: return nil
        }
    }

    /// The pulse band the gauge shows for a step: a recovery's target from 60, else the step's own band.
    static func band(_ step: GuidedStep) -> ClosedRange<Int>? {
        if case .untilHeartRateBelow(let target, _) = step.length { return 60...target }
        return step.heartRateBand
    }

    /// Where `bpm` sits on the gauge for `band`, 0 to 1: the band with 20 beats either side, no pulse at its low end.
    static func gauge(bpm: Int?, band: ClosedRange<Int>) -> Double {
        let low = Double(band.lowerBound - 20), high = Double(band.upperBound + 20)
        let value = Double(min(max(bpm ?? band.lowerBound, band.lowerBound - 20), band.upperBound + 20))
        return high > low ? (value - low) / (high - low) : 0
    }
}

/// The completion screen's rules.
enum StudioCompletionLogic {
    /// The recap's minutes when it timed the session (a guided player), else the session's own length: the recap of a
    /// logged workout has no player and counts zero.
    static func minutes(recap: StudioSessionRecap?, seconds: Int) -> Int {
        minutes(recapMinutes: recap?.minutes, seconds: seconds)
    }

    static func minutes(recapMinutes: Int?, seconds: Int) -> Int {
        if let timed = recapMinutes, timed > 0 { return timed }
        return Int((Double(seconds) / 60).rounded())
    }

    /// The heaviest completed work set of a logged workout, kilograms and repetitions; nil without a loaded one.
    static func bestSet(_ workout: NativeWorkout) -> (kg: Double, reps: Int)? {
        let sets = workout.exercises.flatMap(\.sets).filter { $0.isCompleted && $0.phase == .work }
        guard let best = sets.filter({ ($0.weightKg ?? 0) > 0 && ($0.reps ?? 0) > 0 })
            .max(by: { ($0.weightKg ?? 0, $0.reps ?? 0) < ($1.weightKg ?? 0, $1.reps ?? 0) }),
              let kg = best.weightKg, let reps = best.reps else { return nil }
        return (kg, reps)
    }

    /// The session of the followed plan a logged routine stood for, first routine that has one.
    static func session(ofRoutines ids: [UUID], in plan: StudioPlan) -> (week: Int, session: StudioSession)? {
        for id in ids {
            if let found = StudioMaterialize.session(ofRoutine: id, in: plan) { return found }
        }
        return nil
    }

    /// The feelings offered, worst to best.
    static let feelingValues = [-2, -1, 0, 1, 2]
}

/// The reminder sheet's rules: which weekdays it asks a time for, the times it starts with and the intention it saves.
enum StudioRemindersLogic {
    /// The weekdays the plan's current week trains on (the first week before the start).
    static func weekdays(_ plan: StudioPlan, currentWeek: Int?) -> [TrainingWeekday] {
        let week = plan.week(currentWeek ?? 0)
        return Set(week.filter { if case .rest = $0.content { return false }; return true }.map(\.weekday))
            .sorted { $0.rawValue < $1.rawValue }
    }

    /// The time the sheet starts with for each weekday: the plan's own, the availability's, the usual start, or 18:00.
    static func prefill(_ weekdays: [TrainingWeekday], plan: StudioPlan,
                        profile: AthleteProfile?) -> [TrainingWeekday: Int] {
        var times: [TrainingWeekday: Int] = [:]
        for weekday in weekdays {
            times[weekday] = StudioReminders.suggestedTime(weekday, plan: plan, profile: profile) ?? 18 * 60
        }
        return times
    }

    /// The plan with the sheet's times and place, or nil when its intention stays as it was.
    static func saving(_ plan: StudioPlan, times: [TrainingWeekday: Int], place: PlanIntent.Place?,
                       now: Date = Date()) -> StudioPlan? {
        let intention = StudioIntention(times: times, place: place,
                                        leadMinutes: plan.intention?.leadMinutes ?? StudioIntention().leadMinutes)
        guard intention != plan.intention else { return nil }
        var changed = plan
        changed.intention = intention
        changed.updatedAt = Int(now.timeIntervalSince1970)
        return changed
    }
}

/// An AgeLess lever "Into my plan" (round-2 plan C.P2.3): which levers have a Studio dose and the plan it makes.
enum StudioAddDoseLogic {
    /// The dose for a lever, nil for one the Studio cannot plan.
    static func component(_ lever: HealthspanEngine.Component) -> StudioAddDose.Component? {
        switch lever {
        case .zone13: return .zone13
        case .zone45: return .zone45
        case .strength: return .strength
        default: return nil
        }
    }

    /// The followed plan with the step added from next week, after the validator's repairs; nil when nothing fits.
    @MainActor
    static func added(_ component: StudioAddDose.Component, studio: StudioController,
                      limits: PlanLimits) -> (plan: StudioPlan, week: Int)? {
        guard let plan = studio.active else { return nil }
        let next = (studio.currentWeekIndex(of: plan) ?? -1) + 1
        guard let p = StudioAddDose.add(component, to: plan, fromWeek: next, catalog: studio.exercises) else { return nil }
        return (studio.validated(p, limits: limits).plan, next)
    }
}

/// The weight card's rules.
enum StudioWeightCardLogic {
    /// Training's share of the weekly deficit as whole percent, each end rounded to 5.
    static func sharePercents(_ share: ClosedRange<Double>) -> (low: Int, high: Int) {
        (Int((share.lowerBound * 100 / 5).rounded()) * 5, Int((share.upperBound * 100 / 5).rounded()) * 5)
    }
}
