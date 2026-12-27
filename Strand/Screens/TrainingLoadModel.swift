import SwiftUI
import StrandDesign
import StrandAnalytics
import WhoopStore
import StrandCore

// MARK: - Three loads, three units — and whether the training is doing anything
//
// A single combined score would need an invented exchange rate between a hard set, a heart-rate load
// and the athlete's own perception. This screen keeps all three visible in their real units and gives
// each the same useful comparison: the rolling seven days against the person's preceding level. That
// baseline grows with the history available and tops out at 28 days, without containing the week it
// is being used to judge.
//
// Relative load remains descriptive. Adaptation is a separate reading and needs performance evidence:
// e1RM for strength, VO₂max for cardiovascular training. Session Load remains the athlete's own view.

@MainActor
final class TrainingLoadModel: ObservableObject {
    typealias Lane = TrainingLoadPreparation.Lane
    typealias RatioPoint = TrainingLoadPreparation.RatioPoint
    typealias Outlook = TrainingLoadPreparation.Outlook
    typealias Prepared = TrainingLoadPreparation.Prepared
    typealias SessionSeries = TrainingLoadPreparation.SessionSeries

    private static let historyDays = TrainingLoadPreparation.historyDays

    @Published private(set) var strength: Lane?
    @Published private(set) var cardio: Lane?
    @Published private(set) var session: Lane?
    /// Which way the lifts of the last six weeks are moving — strength adaptation evidence.
    @Published private(set) var strengthResponse: StrengthResponseReading?
    /// Each exercise template's name, for the lifts listed under strength development.
    @Published private(set) var liftNames: [String: String] = [:]
    /// The VO₂max the card shows: NOOP's estimate as the headline, Apple's latest reading beside it.
    @Published private(set) var vo2display: VO2maxDisplay?
    /// The cardio lane's performance evidence — fresh Apple VO₂max, else heart-rate efficiency, else none.
    @Published private(set) var cardioEvidence: CardioEvidenceReading?
    /// The experimental training-based VO₂max, nil while its Experimental switch is off.
    @Published private(set) var exerciseVO2max: ExerciseVO2maxReading?

    /// What the experimental instrument read, and how it compares with Apple Watch.
    struct ExerciseVO2maxReading: Sendable {
        let weekly: [ExerciseVO2max.WeeklyEstimate]
        let sessionsUsed: Int
        let sessionsOnFoot: Int
        let report: ExerciseVO2max.ValidationReport
    }
    /// Overreaching that has lasted with performance falling and recovery strained, if present.
    @Published private(set) var sustainedOverreaching: SustainedOverreaching?
    /// How recovery has held over the last seven nights.
    @Published private(set) var recovery: RecoveryReading?
    /// Each lane's band at the end of each of the last eight weeks, oldest first.
    @Published private(set) var history: [TrainingStatusModel.WeeklyLoadBands] = []
    /// Each lane's verdict (`LaneEngine.verdict`): a judgement only where performance evidence allows one.
    @Published private(set) var strengthVerdict: LaneVerdict?
    @Published private(set) var cardioVerdict: LaneVerdict?
    /// What the two verdicts say together — the page's single statement.
    @Published private(set) var statement: TrainingStatusModel.TrainingStatement = .noHistory
    /// Each of the last 56 days' ratio per lane — the same comparison the dials show, day by day.
    @Published private(set) var ratios: [RatioPoint] = []
    @Published private(set) var loaded = false
    /// Each lane's verdict after the goal has spoken (Training Load plan, phase 2).
    @Published private(set) var goalReadings: TrainingGuidanceReader.GoalReadings?
    /// Stored cardio loads priced with another HR maximum than the current one (Q15: history is only
    /// recomputed on request).
    @Published private(set) var hrmaxMismatchCount = 0
    @Published private(set) var recomputingHistory = false
    @Published private(set) var ambiguousSessions: [[TrainingSessionComponent]] = []
    /// True when the cardiovascular lane has at least one session priced from measured heart rate.
    @Published private(set) var cardioMeasured = false
    @Published private(set) var strengthAdaptation: TrainingAdaptationReading?
    @Published private(set) var cardiovascularAdaptation: TrainingAdaptationReading?
    /// Ring-only estimate used before a personal comparison exists. It never becomes a lane status.
    @Published private(set) var provisionalStrengthRing: ProvisionalStrengthRingReading?
    /// Room left today and the settling day per lane.
    @Published private(set) var outlook = Outlook()

    /// Everything the screen reads, with no side effects — what the Coach's `get_training_load` reads too,
    /// so the Coach can never describe another week than the one this screen shows.
    struct Snapshot: Sendable {
        let prepared: Prepared
        let fusion: TrainingSessionFusionResult
        let rpeEntries: [SessionRPEEntry]
        /// The experimental training-based VO₂max, nil while its Experimental switch is off.
        var exerciseVO2max: ExerciseVO2maxReading? = nil
        /// The lifts the six-week strength trend reads (Training Load plan, phase 2, Q39).
        var strengthWorkouts: [HevyWorkout] = []
        var strengthTemplates: [String: HevyExerciseTemplate] = [:]
    }

    static func snapshot(repo: Repository, now: Int = Int(Date().timeIntervalSince1970)) async -> Snapshot {
        let from = now - Self.historyDays * 86_400
        let offset = TimeZone.current.secondsFromGMT()

        async let fusedSessions = repo.trainingSessions(days: Self.historyDays)
        async let ratings = repo.sessionRPEEntries(from: from, to: now + 86_400)
        async let strengthHistoryRead = repo.resolvedStrengthHistory(days: Self.historyDays)
        let strengthHistory = await strengthHistoryRead
        let fusion = await fusedSessions
        let unified = fusion.sessions
        let cardioResolution = await repo.cardioLoads(for: unified)
        let rpeEntries = await ratings
        let dailyRows = repo.days
        let vo2 = await Self.vo2maxReadings(repo: repo)
        let exerciseInputs: (resting: [String: Double], apple: [VO2maxReading])? = PuffinExperiment.exerciseVO2maxEnabled
            ? (await repo.restingHrByDay(fromDay: Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(from))),
                                         toDay: Repository.localDayKey(Date())),
               await repo.exploreSeries(key: "vo2max", source: Repository.appleHealthSource, days: Self.historyDays)
                   .map { VO2maxReading(day: $0.day, value: $0.value, segment: Repository.appleHealthSource) })
            : nil
        let maxHR = Repository.cardioLoadMaxHR(repo.strainProfile)
        let elevations = exerciseInputs == nil ? [:] : await repo.workoutElevations(from: from - 86_400, to: now)

        let today = Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(now)))
        let laneHistory = await repo.trainingLaneHistory(days: Self.historyDays)
        let prepared = await Task.detached(priority: .userInitiated) { () -> Prepared in
            TrainingLoadPreparation.prepare(strengthHistory: strengthHistory, unified: unified,
                         cardioResolution: cardioResolution, rpeEntries: rpeEntries,
                         dailyRows: dailyRows, vo2Estimates: vo2.estimates, vo2Apple: vo2.apple,
                         vo2Manual: Repository.enteredVO2max(),
                         today: today, now: now, offset: offset, laneHistory: laneHistory)
        }.value
        let exerciseVO2max = exerciseInputs.map { inputs in
            Self.exerciseVO2max(sessions: unified, resolution: cardioResolution, restingByDay: inputs.resting,
                                maxHR: maxHR, apple: inputs.apple, offset: offset, elevations: elevations)
        }
        return Snapshot(prepared: prepared, fusion: fusion, rpeEntries: rpeEntries, exerciseVO2max: exerciseVO2max,
                        strengthWorkouts: strengthHistory.workouts, strengthTemplates: strengthHistory.templates)
    }

    func load(repo: Repository) async {
        let now = Int(Date().timeIntervalSince1970)
        let snapshot = await Self.snapshot(repo: repo, now: now)
        let prepared = snapshot.prepared
        let fusion = snapshot.fusion

        guard !Task.isCancelled else { return }
        await repo.refreshSessionRatingReminders(now: now)
        // Training Load plan, phase 2: the two verdicts after the goal has spoken, from the same snapshot Today reads.
        if repo.trainingGuidance == nil { await repo.refreshTrainingGuidance() }
        if let guidance = repo.trainingGuidance {
            let options = await repo.trainingGuidanceOptions()
            goalReadings = TrainingGuidanceReader.goalReadings(prepared: prepared, guidance: guidance,
                                                               strengthWorkouts: snapshot.strengthWorkouts,
                                                               templates: snapshot.strengthTemplates, options: options)
        }
        strength = prepared.strength
        cardio = prepared.cardio
        session = prepared.session
        strengthResponse = prepared.response
        liftNames = snapshot.strengthTemplates.mapValues(\.title)
        vo2display = prepared.vo2display
        cardioEvidence = prepared.cardioEvidence
        exerciseVO2max = snapshot.exerciseVO2max
        sustainedOverreaching = prepared.sustained
        recovery = prepared.recovery
        history = prepared.history
        ratios = prepared.ratios
        strengthVerdict = prepared.strengthVerdict
        cardioVerdict = prepared.cardioVerdict
        statement = prepared.statement
        ambiguousSessions = fusion.ambiguous
        cardioMeasured = prepared.cardioMeasured
        strengthAdaptation = prepared.strengthAdaptation
        cardiovascularAdaptation = prepared.cardiovascularAdaptation
        provisionalStrengthRing = prepared.provisionalStrengthRing
        outlook = prepared.outlook
        #if DEBUG
        applyDemoStatusOverride()
        #endif
        loaded = true
        hrmaxMismatchCount = await repo.cardioLoadRowsWithOtherHRmax()
        // Fill the long-term cardio load history in the background, a portion at a time.
        repo.scheduleCardioLoadBackfill()
    }

    /// Recomputes the stored cardio load history with the current HR maximum, then reloads.
    func recomputeHistory(repo: Repository) async {
        guard !recomputingHistory else { return }
        recomputingHistory = true
        await repo.recomputeCardioLoadHistory()
        recomputingHistory = false
        await load(repo: repo)
    }

    func resolve(_ components: [TrainingSessionComponent], merge: Bool, repo: Repository) async {
        await repo.decideTrainingSessionPair(components, merge: merge)
        await load(repo: repo)
    }

    #if DEBUG
    /// Screenshot QA for the statement matrix. The seeded demo history cannot produce a split, so
    /// `--demo-status split-sharp|split-mild|both-high` overrides the two verdicts and bands after a
    /// normal load. Display only: nothing is stored, and every figure beneath the statement still comes
    /// from the seeded data.
    private func applyDemoStatusOverride() {
        let args = CommandLine.arguments
        guard let index = args.firstIndex(of: "--demo-status"), index + 1 < args.count else { return }
        let pair: (strength: (LaneVerdict, RelativeLoadBand), cardio: (LaneVerdict, RelativeLoadBand))
        switch args[index + 1] {
        case "split-sharp": pair = ((.status(.detraining), .below), (.status(.overreaching), .muchHigher))
        case "split-mild":  pair = ((.status(.productive), .higher), (.status(.detraining), .below))
        case "both-high":   pair = ((.status(.overreaching), .muchHigher), (.status(.overreaching), .muchHigher))
        default: return
        }
        func overridden(_ lane: Lane?, band: RelativeLoadBand) -> Lane? {
            guard let lane else { return nil }
            return Lane(sevenDayTotal: lane.sevenDayTotal, sevenDayWorkingSets: lane.sevenDayWorkingSets,
                        trend: lane.trend, relative: lane.relative, isLowerBound: lane.isLowerBound,
                        distribution: lane.distribution, weekOverWeek: lane.weekOverWeek,
                        measuredCount: lane.measuredCount, possibleCount: lane.possibleCount,
                        reading: lane.reading?.replacingBand(band))
        }
        strength = overridden(strength, band: pair.strength.1)
        cardio = overridden(cardio, band: pair.cardio.1)
        strengthVerdict = pair.strength.0
        cardioVerdict = pair.cardio.0
        statement = TrainingStatusModel.statement(strength: strengthVerdict, cardio: cardioVerdict,
                                                  recovery: recovery?.state ?? .unknown)
    }
    #endif

    /// The experimental training-based VO₂max over the loaded history: every on-foot session with a
    /// measured heart-rate trace through `ExerciseVO2max`, weekly medians, and the pre-registered comparison
    /// with Apple Watch's readings.
    nonisolated static func exerciseVO2max(sessions: [UnifiedTrainingSession], resolution: TrainingCardioLoadResolution,
                                           restingByDay: [String: Double], maxHR: Double,
                                           apple: [VO2maxReading], offset: Int,
                                           elevations: [WorkoutKey: WorkoutElevationRow] = [:]) -> ExerciseVO2maxReading {
        // The one estimator AgeLess reads too (TrainingVO2maxEstimates.swift).
        let (estimates, onFoot) = Repository.trainingVO2maxEstimates(sessions: sessions, resolution: resolution,
                                                                     restingByDay: restingByDay, maxHR: maxHR,
                                                                     offset: offset, elevations: elevations)
        let weekly = ExerciseVO2max.weekly(estimates)
        return ExerciseVO2maxReading(weekly: weekly, sessionsUsed: estimates.count, sessionsOnFoot: onFoot,
                                     report: ExerciseVO2max.validate(weekly: weekly, apple: apple))
    }

    /// Both VO₂max series, each reading tagged with where it came from: NOOP's weekly estimate (by its
    /// estimator, Nes 2011 or Uth 2004, so no line is drawn across a change of method) and Apple Watch's
    /// measured Cardio Fitness. `CardioEvidence` decides what each is used for.
    private static func vo2maxReadings(repo: Repository) async -> (estimates: [VO2maxReading], apple: [VO2maxReading]) {
        // A year of Apple readings: the measured headline (`MeasuredVO2`) is the latest one, however old, shown
        // with its date.
        let appleSeries = await repo.exploreSeries(key: "vo2max", source: Repository.appleHealthSource, days: 365)
        let apple = appleSeries.map { VO2maxReading(day: $0.day, value: $0.value, segment: Repository.appleHealthSource) }
        let resolution = await repo.resolvedSeries(key: "vo2max_est", source: Repository.whoopSource, days: 90)
        var estimates: [VO2maxReading] = []
        for point in resolution.points {
            let tag = await repo.scoreProvenanceTag(resolvedSource: point.source, day: point.day,
                                                    metricKey: "vo2max_est")
            estimates.append(VO2maxReading(day: point.day, value: point.value, segment: tag ?? point.source))
        }
        return (estimates, apple)
    }
}
