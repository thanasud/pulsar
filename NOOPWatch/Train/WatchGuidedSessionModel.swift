import Foundation
import Observation
import StrandDesign
import StrandTraining
import StrandWatchLink
#if canImport(HealthKit)
import HealthKit
#endif

// MARK: - The Studio's guided endurance session on the wrist
//
// The same session the phone guides (`StudioGuidedSessionView`), run inside the watch's one cardio recording so the
// workout is saved to Health and reaches the phone like any other cardio session. The core decides everything:
// `GuidedScript` turns the session into steps for this athlete and `GuidedPlayer` decides every step change and cue.
// This model only feeds the player from the recording, once a second: the recording's pause-aware elapsed time (the
// one clock), its distance, its heart rate and its pace, then buzzes and (into headphones) speaks what the player
// returns. A timer rather than the screen drives it, so cues keep coming with the wrist down.
//
// Analysis migration required: no.

@Observable
final class WatchGuidedSessionModel {
    static let shared = WatchGuidedSessionModel()

    /// The session being guided; nil when no guide runs.
    private(set) var session: StudioSession?
    private(set) var player = GuidedPlayer(steps: [])
    private(set) var lastCue: GuidedStep.Cue?
    /// Where the wearer is in what the step asks for, and against the plan (`LivePacing`); nil before the first
    /// second of the recording.
    private(set) var pacing: LivePacing?
    /// The recording the guide follows (`WatchSessionDescriptor.id`).
    private(set) var descriptorId: UUID?

    @ObservationIgnored private var timer: Timer?
    /// Whole seconds and metres of the recording already fed to the player.
    @ObservationIgnored private var fedSeconds = 0
    @ObservationIgnored private var fedMeters: Double = 0
    @ObservationIgnored private var ledger = LivePacing.Ledger()
    /// The start cue waits for the recording to run.
    @ObservationIgnored private var started = false

    private init() {}

    /// True while the guide follows `workout`'s recording.
    func isFollowing(_ workout: WatchWorkoutSession) -> Bool {
        descriptorId != nil && workout.descriptor?.id == descriptorId
    }

    // MARK: Starting and stopping

    /// Prepares the guide for `session` and the recording `descriptorId`; the caller starts the recording.
    func begin(_ session: StudioSession, profile: AthleteProfile?, descriptorId: UUID) {
        self.session = session
        self.descriptorId = descriptorId
        player = GuidedPlayer(steps: GuidedScript.make(session: session, profile: profile))
        lastCue = nil
        pacing = nil
        ledger = LivePacing.Ledger()
        fedSeconds = 0
        fedMeters = 0
        started = false
        timer?.invalidate()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.follow() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Stops guiding; the recording, if any, goes on as a plain cardio session.
    func clear() {
        timer?.invalidate()
        timer = nil
        session = nil
        descriptorId = nil
        player = GuidedPlayer(steps: [])
        lastCue = nil
        pacing = nil
    }

    // MARK: Controls

    /// Ends the current step now.
    func skip() {
        var copy = player
        let before = copy.current
        let events = copy.skip()
        player = copy
        handle(events, stepChanged: copy.current != before)
    }

    /// Pauses or resumes the recording; the guide follows its clock, so it pauses with it.
    func togglePause() {
        WatchWorkoutSession.shared.togglePause()
    }

    /// Ends the recording, which saves it and shows the summary.
    func finish() {
        WatchWorkoutSession.shared.end()
    }

    // MARK: Following the recording

    private func follow() {
        let workout = WatchWorkoutSession.shared
        guard session != nil else { clear(); return }
        // The recording ended or another one replaced it: the guide is done.
        guard isFollowing(workout), workout.phase != .saved else { clear(); return }
        guard workout.phase == .active || workout.phase == .paused else { return }

        var events: [GuidedPlayer.Event] = []
        if !started, workout.phase == .active, let first = player.startEvent() {
            started = true
            events.append(first)
        }
        var copy = player
        copy.setPaused(workout.phase == .paused)
        // The recording's pace is per kilometre or mile; the player's bands are seconds per kilometre.
        let pace = workout.currentPace.map { $0 * 1000 / WatchTrainFormat.metersPerUnit }
        let whole = Int(workout.liveElapsed())
        let seconds = whole - fedSeconds
        if seconds > 0, !copy.paused {
            let meters = workout.distanceMeters
            let moved = meters.map { max(0, $0 - fedMeters) } ?? 0
            // Second by second, so a step that ends inside a longer gap hands the rest to the next one.
            for _ in 0..<seconds {
                // Without a measured distance there is no ahead or behind.
                if meters != nil { ledger.add(seconds: 1, meters: moved / Double(seconds), step: copy.step) }
                events += copy.tick(seconds: 1, meters: moved / Double(seconds), heartRate: workout.bpm,
                                    paceSecondsPerKm: pace)
            }
            fedSeconds = whole
            if let meters { fedMeters = meters }
        }
        let before = player.current
        player = copy
        pacing = LivePacing.now(copy, reading: .init(paceSecondsPerKm: pace, heartRate: workout.bpm), ledger: ledger)
        handle(events, stepChanged: copy.current != before)
    }

    /// Buzzes the step's pattern on a step change (the event's own one for a cue inside a step) and speaks the last
    /// cue, as the phone does.
    private func handle(_ events: [GuidedPlayer.Event], stepChanged: Bool) {
        guard let last = events.last else { return }
        lastCue = last.cue
        WatchGuidedHaptics.play(stepChanged ? (player.step?.haptic ?? last.haptic) : last.haptic)
        WatchVoiceCoach.shared.say(WatchGuidedText.spoken(last.cue, step: player.step))
    }

    // MARK: The recording

    /// The cardio recording for `session`: the wearer's own sport of that kind when the phone listed one (outdoors
    /// first), else the session's family as it is, titled by the session.
    static func descriptor(for session: StudioSession, sports: [WatchCardioSport]) -> WatchSessionDescriptor {
        let raw = activityTypeRaw(session.family)
        let sport = sports.first { $0.activityTypeRaw == raw && $0.isOutdoor }
            ?? sports.first { $0.activityTypeRaw == raw }
        var descriptor = sport?.descriptor(outdoor: sport?.isOutdoor ?? true)
            ?? WatchSessionDescriptor(id: UUID(), purpose: .cardio, activityTypeRaw: raw,
                                      isOutdoor: tracksDistance(session.family), sportId: nil,
                                      title: WatchGuidedText.title(session), symbol: symbol(session.family),
                                      tracksDistance: tracksDistance(session.family),
                                      isWaterSport: session.family == .swimming, startedAt: Date())
        descriptor.title = WatchGuidedText.title(session)
        return descriptor
    }

    static func activityTypeRaw(_ family: PlannedDay.Family) -> UInt {
        #if canImport(HealthKit)
        let type: HKWorkoutActivityType
        switch family {
        case .running: type = .running
        case .cycling: type = .cycling
        case .walking: type = .walking
        case .hiking: type = .hiking
        case .swimming: type = .swimming
        case .rowing: type = .rowing
        case .hiit: type = .highIntensityIntervalTraining
        case .mobility: type = .flexibility
        case .strength: type = .functionalStrengthTraining
        case .other: type = .other
        }
        return type.rawValue
        #else
        return 0
        #endif
    }

    static func tracksDistance(_ family: PlannedDay.Family) -> Bool {
        [.running, .cycling, .walking, .hiking].contains(family)
    }

    /// The family's symbol, as the phone's Studio cards draw it.
    static func symbol(_ family: PlannedDay.Family) -> String {
        switch family {
        case .running: return "figure.run"
        case .walking: return "figure.walk"
        case .hiking: return "figure.hiking"
        case .cycling: return "figure.outdoor.cycle"
        case .strength: return "dumbbell.fill"
        case .swimming: return "figure.pool.swim"
        case .rowing: return "figure.rower"
        case .mobility: return "figure.flexibility"
        case .hiit: return "bolt.heart.fill"
        case .other: return "sportscourt.fill"
        }
    }
}

// MARK: - Haptics

/// The script's haptic patterns on the Taptic engine, through `StrandHaptic`.
enum WatchGuidedHaptics {
    static func play(_ haptic: GuidedStep.Haptic) {
        let pattern: [StrandHaptic]
        switch haptic {
        case .none: pattern = []
        case .tap: pattern = [.light]
        case .double: pattern = [.light, .light]
        case .long: pattern = [.commit]
        case .triple: pattern = [.success, .success, .success]
        }
        for (i, h) in pattern.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35 * Double(i)) { h.play() }
        }
    }
}

// MARK: - Words

/// The guided session's words on the wrist: the step, the big figure, the target in plain words (Simple mode, as the
/// phone's Studio says it) and the spoken cue. Mirrors the phone's `StudioGuidedText`, with the target as words.
enum WatchGuidedText {
    /// A Studio session's title in the wearer's language: the engine's names (`StudioSessionTitle`, matched in the
    /// core) worded from the watch's own catalogue as the phone's `StudioSessionText` words them; any other title
    /// as written.
    static func title(_ session: StudioSession) -> String {
        guard let name = StudioSessionTitle.match(session) else { return session.title }
        let sport = sportName(session.family)
        switch name {
        case .long: return session.family == .running ? String(localized: "Long run") : String(localized: "Long \(sport)")
        case .easy: return session.family == .running ? String(localized: "Easy run") : String(localized: "Easy \(sport)")
        case .brisk: return String(localized: "Brisk \(sport)")
        case .easyWithStrides: return String(localized: "Easy run with strides")
        case .threshold: return String(localized: "Threshold \(sport)")
        case .intervals: return String(localized: "studio.session.intervals", defaultValue: "Intervals")
        case .mobility: return String(localized: "studio.family.mobility", defaultValue: "Mobility")
        case .race: return String(localized: "studio.session.race", defaultValue: "Race")
        case .fieldTest: return String(localized: "Field test")
        case .balance: return String(localized: "studio.session.balance", defaultValue: "Balance")
        case .technique: return String(localized: "Technique swim")
        case .tempo: return String(localized: "Tempo ride")
        case .surges: return String(localized: "Threshold ride with surges")
        case .shortIntervals: return String(localized: "Short intervals")
        case .hardRepeats: return String(localized: "Hard repeats")
        case .sprints: return String(localized: "Sprint ride")
        case .heavyGear: return String(localized: "Heavy gear ride")
        case .strongFinish: return String(localized: "Long ride with a strong finish")
        case .fastLegs: return String(localized: "Easy ride with fast legs")
        case .hills: return String(localized: "Hill run")
        case .fartlek: return String(localized: "Fartlek run")
        case .progression: return String(localized: "Run that gets faster")
        case .offTheBike: return String(localized: "Run off the bike")
        case .openWater: return String(localized: "Open water swim")
        case .raceLeg:
            switch session.family {
            case .swimming: return String(localized: "Race swim")
            case .cycling: return String(localized: "Race ride")
            default: return String(localized: "Race run")
            }
        }
    }

    private static func sportName(_ family: PlannedDay.Family) -> String {
        switch family {
        case .running: return String(localized: "studio.family.running", defaultValue: "Running")
        case .walking: return String(localized: "Walking")
        case .hiking: return String(localized: "Hiking")
        case .cycling: return String(localized: "Cycling")
        case .swimming: return String(localized: "Swimming")
        case .rowing: return String(localized: "Rowing")
        default: return String(localized: "Sport")
        }
    }

    static func title(_ step: GuidedStep) -> String {
        switch step.role {
        case .warmup: return String(localized: "Warm up")
        case .work: return String(localized: "Work")
        case .recover: return String(localized: "Recover")
        case .cooldown: return String(localized: "Cool down")
        case .steady: return String(localized: "studio.step.steady", defaultValue: "Steady")
        case .strides: return String(localized: "Strides")
        case .drill: return String(localized: "studio.step.drill", defaultValue: "Drill")
        case nil: return String(localized: "studio.step.next", defaultValue: "Next")
        }
    }

    /// An effort in plain words, as the phone's Studio cards and step sheet say it.
    static func effortWord(_ effort: StudioEffort) -> String {
        switch effort {
        case .recovery: return String(localized: "Very easy")
        case .easy: return String(localized: "Easy, you can talk")
        case .steady: return String(localized: "studio.effort.steady", defaultValue: "Steady")
        case .tempo: return String(localized: "Comfortably hard")
        case .threshold: return String(localized: "Hard, short sentences")
        case .hard: return String(localized: "Very hard")
        case .sprint: return String(localized: "All out")
        }
    }

    /// Time left in a timed step, distance left in a distance step, else the time into the step.
    static func big(_ player: GuidedPlayer) -> String {
        if let left = player.secondsLeft { return WatchTrainFormat.clock(TimeInterval(left)) }
        if let meters = player.metersLeft {
            return "\(WatchTrainFormat.distanceValue(meters)) \(WatchTrainFormat.distanceUnit)"
        }
        return WatchTrainFormat.clock(TimeInterval(player.stepSeconds))
    }

    /// The target in plain words.
    static func aim(_ step: GuidedStep) -> String? {
        if case .untilHeartRateBelow(let bpm, _) = step.length {
            return String(localized: "Until your pulse is below \(bpm)")
        }
        return step.effort.map(effortWord)
    }

    /// The pace band in the wearer's unit (5'10"–5'40" /km), per 100 m in a swim, when the step has one.
    static func paceLine(_ step: GuidedStep) -> String? {
        guard let band = step.paceBand else { return nil }
        let swim = step.swim == true
        let perUnit = swim ? 0.1 : WatchTrainFormat.metersPerUnit / 1000
        guard let fast = WatchTrainFormat.pace(secondsPerUnit: Double(band.lowerBound) * perUnit),
              let slow = WatchTrainFormat.pace(secondsPerUnit: Double(band.upperBound) * perUnit) else { return nil }
        return "\(fast)–\(slow) \(swim ? "/100 m" : WatchTrainFormat.paceUnit)"
    }

    /// The pace now in the wearer's unit, while the step is held by pace and one is measured.
    static func paceNow(_ pacing: LivePacing?) -> String? {
        guard let pacing, !pacing.paused, pacing.band?.measure == .pace, let value = pacing.value else { return nil }
        let perUnit = pacing.swim ? 0.1 : WatchTrainFormat.metersPerUnit / 1000
        return WatchTrainFormat.pace(secondsPerUnit: Double(value) * perUnit)
    }

    /// Ahead of the planned pace or behind it, while a pace is measured.
    static func standing(_ pacing: LivePacing?) -> String? {
        guard paceNow(pacing) != nil, let pacing, let standing = pacing.standing else { return nil }
        let time = WatchTrainFormat.clock(TimeInterval(pacing.standingSeconds ?? 0))
        switch standing {
        case .ahead: return String(localized: "\(time) ahead of the plan")
        case .behind: return String(localized: "\(time) behind the plan")
        case .onPlan: return String(localized: "On plan")
        }
    }

    /// The pulse band the step is held in: its heart-rate band, or below a recovery's target.
    static func pulseBand(_ step: GuidedStep) -> ClosedRange<Int>? {
        if case .untilHeartRateBelow(let target, _) = step.length { return 60...max(60, target) }
        return step.heartRateBand
    }

    /// A step's length for the step list.
    static func length(_ length: StudioStepLength) -> String {
        switch length {
        case .seconds(let s): return WatchTrainFormat.clock(TimeInterval(s))
        case .meters(let m): return "\(WatchTrainFormat.distanceValue(m)) \(WatchTrainFormat.distanceUnit)"
        case .untilHeartRateBelow(let bpm, _): return String(localized: "until < \(bpm) bpm")
        case .open: return String(localized: "open")
        }
    }

    static func spoken(_ cue: GuidedStep.Cue, step: GuidedStep?) -> String {
        switch cue {
        case .start, .next, .nextExercise, .setReady, .restOver:
            guard let step else { return "" }
            return [title(step), aim(step)].compactMap { $0 }.joined(separator: ". ")
        case .halfway: return String(localized: "Halfway")
        case .tenSecondsLeft: return String(localized: "Ten seconds")
        case .lastOne: return String(localized: "Last one")
        case .slowDown: return String(localized: "Ease off a little")
        case .speedUp: return String(localized: "A little faster")
        case .holdIt: return String(localized: "Good, hold this")
        case .recoverUntilHeartRate: return String(localized: "Recover until your pulse comes down")
        case .done: return String(localized: "Done. Well trained.")
        }
    }
}
