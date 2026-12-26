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

struct TrainingLoadView: View {
    /// Which half of the page to show (design round 2026-12-02): the week's load, or what it builds, opened from
    /// the Training tab as "Fitness & progress". One model, so the two pages never read the data two ways.
    enum Page { case load, fitness }
    var page: Page = .load
    @EnvironmentObject private var repo: Repository
    @StateObject private var model = TrainingLoadModel()
    @State private var shownVO2: Double = 0
    @State private var openSummary: SummaryDetail?
    @State private var adviceBounce = 0
    @State private var confirmRecompute = false
    @State private var settingsOpen = false
    @State private var selectedWeek: TrainingWeek?
    @AppStorage(TrainingGuidancePrefs.labInstrumentsKey) private var labInstruments = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum SummaryDetail: String, Identifiable {
        case adaptation, recovery, history, session
        var id: String { rawValue }
    }

    var body: some View {
        ScreenScaffold(title: page == .fitness ? "Fitness & progress" : "Training Load",
                       subtitle: page == .fitness ? nil
                                                  : classicOnlySubtitle("Your last seven days, compared with your own training history."),
                       onRefresh: { await model.load(repo: repo) }) {
            LoadingFade(loaded: model.loaded) {
                VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                    HStack(spacing: NoopMetrics.space3) {
                        RoundedRectangle(cornerRadius: NoopMetrics.cardRadius, style: .continuous)
                            .fill(StrandPalette.surfaceRaised)
                            .frame(height: 116)
                        RoundedRectangle(cornerRadius: NoopMetrics.cardRadius, style: .continuous)
                            .fill(StrandPalette.surfaceRaised)
                            .frame(height: 116)
                    }
                    RoundedRectangle(cornerRadius: NoopMetrics.cardRadius, style: .continuous)
                        .fill(StrandPalette.surfaceRaised)
                        .frame(height: 220)
                    RoundedRectangle(cornerRadius: NoopMetrics.cardRadius, style: .continuous)
                        .fill(StrandPalette.surfaceRaised)
                        .frame(height: 100)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("Loading your sessions…"))
            } content: {
                VStack(alignment: .leading, spacing: 20) {
                    if page == .fitness {
                        fitnessBody
                    } else if NoopVisualStyle.skin == .forge {
                        forgeBody
                    } else {
                        // Named sections for `--demo-scroll-to` screenshot QA (DEBUG only; ids are inert otherwise).
                        hero.id("hero")
                        statementCard.trainingCardEntrance().id("advice")
                        roomCard
                        maturityLine
                        duplicateReviewCard
                        sustainedCard
                        summaryGrid.trainingCardEntrance().id("statement")
                        TrainingHistoryLink(focus: .all) {
                            TrainingHistoryRow(subtitle: String(localized: "Strength, cardio and session load over months and years"))
                        }
                        developmentCards.trainingCardEntrance().id("lifts")
                        shapeCard.trainingCardEntrance().id("shape")
                        explainers.trainingCardEntrance().id("method")
                    }
                }
            }
        }
        // Keep the Forge header quiet so the calendar is the first visual focus.
        .environment(\.pagePicture, NoopVisualStyle.skin == .forge ? nil
                     : PagePicture(symbol: page == .fitness ? "chart.line.uptrend.xyaxis" : "chart.bar.fill",
                                   accent: page == .fitness ? "heart.fill" : "dumbbell.fill",
                                   // The Training tab's own orange in the new design (design round 2026-12-05).
                                   tint: page == .fitness ? StrandPalette.metricCyan
                                       : (NoopVisualStyle.skin == .forge ? StrandPalette.forgeTrainingAccent
                                                                         : StrandPalette.effortColor),
                                   forgeUsesBanner: false))
        // Plain symbols and status words on both pages, no tile or capsule behind each (design round 2026-12-02).
        .environment(\.forgeQuietSymbols, true)
        .task(id: repo.refreshSeq) { await model.load(repo: repo) }
        .sheet(item: $openSummary) { detail in summarySheet(detail) }
        .sheet(isPresented: $settingsOpen) { TrainingSettingsSheet() }
    }

    @ViewBuilder private var duplicateReviewCard: some View {
        if let candidates = model.ambiguousSessions.first, candidates.count >= 2 {
            TrainingWashCard(color: StrandPalette.statusWarning, watermark: "rectangle.on.rectangle") {
                VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                    Text("Are these the same session?")
                        .font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(candidates) { component in
                            HStack(spacing: 8) {
                                Circle().fill(StrandPalette.statusWarning.opacity(0.75))
                                    .frame(width: 6, height: 6)
                                Text(WorkoutSource.localizedDisplaySport(component.row.sport))
                                    .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                                // The start time is what makes this answerable: two records of one ride
                                // begin minutes apart, two genuine rides do not. Without it the card asks
                                // the wearer to choose between two identical lines.
                                Text(Date(timeIntervalSince1970: TimeInterval(component.row.startTs)),
                                     format: .dateTime.hour().minute())
                                    .font(StrandFont.captionNumber)
                                    .foregroundStyle(StrandPalette.textSecondary)
                                Spacer(minLength: 8)
                                Text(sourceName(component.row.source))
                                    .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                            }
                        }
                    }
                    HStack {
                        Button("Keep separate") {
                            Task { await model.resolve(candidates, merge: false, repo: repo) }
                        }.buttonStyle(.bordered)
                        if NoopVisualStyle.skin == .forge {
                            // Filled in the Training orange (design round 2026-12-05): drawn like "Keep separate",
                            // the two answers read as one kind of button and neither as the likely one.
                            Button("Merge") {
                                Task { await model.resolve(candidates, merge: true, repo: repo) }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(StrandPalette.forgeTrainingAccent)
                            .foregroundStyle(StrandPalette.forgeOnTrainingAccent)
                        } else {
                            Button("Merge") {
                                Task { await model.resolve(candidates, merge: true, repo: repo) }
                            }.buttonStyle(.noopProminent)
                        }
                    }
                }
            }
        }
    }

    private func sourceName(_ source: String) -> String {
        switch WorkoutSource.classify(source) {
        case .apple: return String(localized: "Apple Health")
        case .hevy: return "Hevy"
        case .lifting: return String(localized: "Imported file")
        case .activityFile: return String(localized: "Activity file")
        case .manual: return "NOOP"
        case .detected, .confirmed, .whoop: return String(localized: "NOOP band")
        case .oura: return String(localized: "Oura")
        }
    }

    // MARK: - The two lanes

    /// Strength and cardio side by side, each in its own unit and colour. Never one combined figure: the
    /// two lanes are measured differently, and a blended score would need an invented exchange rate.
    // MARK: - New design

    /// The rolling totals provide context; the selectable calendar explains where the load came from.
    @ViewBuilder private var forgeBody: some View {
        forgeWeekSummary.id("hero")
        #if os(iOS)
        ForgeLoadCalendar(selectedWeek: $selectedWeek)
        #endif
        Text(advice.text)
            .font(StrandFont.subhead)
            .foregroundStyle(StrandPalette.textPrimary)
            .frame(maxWidth: .infinity, alignment: .leading)
        duplicateReviewCard
        sustainedCard
        NoopCard {
            DisclosureGroup("Your usual range") {
                forgeStandingCard
                roomCard
                maturityLine
            }
            .font(StrandFont.headline)
            .tint(StrandPalette.textSecondary)
        }
        if repo.trainingGuidance?.detailMode != .simple {
            NoopCard {
                DisclosureGroup("Load history") {
                    historyCard
                    shapeCard.id("shape")
                    TrainingHistoryLink(focus: .all) {
                        TrainingHistoryRow(subtitle: String(localized: "Strength, cardio and session load over months and years"))
                    }
                }
                .font(StrandFont.headline)
                .tint(StrandPalette.textSecondary)
            }
            NoopCard {
                DisclosureGroup("Development") { forgeDevelopment.id("lifts") }
                    .font(StrandFont.headline)
                    .tint(StrandPalette.textSecondary)
            }
            if labInstruments { TrainingInstrumentsCard() }
        }
        #if os(macOS)
        if let guidance = repo.trainingGuidance { TrainingEnoughCard(guidance: guidance) }
        Button(TrainingFlagshipText.trainingSettings) { settingsOpen = true }
            .buttonStyle(.bordered)
        #endif
        explainers.id("method")
    }

    private var forgeWeekSummary: some View {
        let historicalWeek: TrainingWeek? = {
            guard let chosen = selectedWeek, !chosen.days.contains(where: \.isToday) else { return nil }
            return chosen
        }()
        let title: String = {
            #if os(iOS)
            if let historicalWeek, let interval = ForgeLoadCalendar.weekInterval(historicalWeek) {
                return interval
            }
            #endif
            return String(localized: "Last 7 days")
        }()
        return VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            Text(title)
                .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: NoopMetrics.space3) {
                    if let historicalWeek {
                        forgeWeekTile(.strength, week: historicalWeek)
                        forgeWeekTile(.cardio, week: historicalWeek)
                    } else {
                        forgeSummaryTile(.strength, lane: model.strength)
                        forgeSummaryTile(.cardio, lane: model.cardio)
                    }
                }
                VStack(spacing: NoopMetrics.space3) {
                    if let historicalWeek {
                        forgeWeekTile(.strength, week: historicalWeek)
                        forgeWeekTile(.cardio, week: historicalWeek)
                    } else {
                        forgeSummaryTile(.strength, lane: model.strength)
                        forgeSummaryTile(.cardio, lane: model.cardio)
                    }
                }
            }
        }
    }

    private func forgeWeekTile(_ kind: TrainingLane, week: TrainingWeek) -> some View {
        let values = kind == .strength
            ? week.days.compactMap(\.strengthLoad)
            : week.days.compactMap(\.cardioLoad)
        let hasValues = !values.isEmpty
        let total = values.reduce(0, +)
        let amount: String = {
            guard hasValues else { return "—" }
            if kind == .strength { return total.formatted(.number.precision(.fractionLength(1))) }
            return Int(total.rounded()).formatted()
        }()
        let usual = kind == .strength ? week.strength : week.cardio
        let tint = kind == .strength ? StrandPalette.forgeTrainingAccent : StrandPalette.metricCyan
        return laneLink(to: kind) {
            NoopCard {
                VStack(alignment: .leading, spacing: NoopMetrics.space1) {
                    HStack(spacing: NoopMetrics.space2) {
                        Circle().fill(tint).frame(width: NoopMetrics.space2, height: NoopMetrics.space2)
                        Text(kind.title).font(StrandFont.headline)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.textTertiary)
                    }
                    Text(amount)
                        .font(StrandFont.title1.monospacedDigit())
                    Text(kind == .strength ? String(localized: "weighted sets") : String(localized: "cardio points"))
                        .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                    Text(!hasValues ? String(localized: "Not measured")
                         : usual.band?.label ?? String(localized: "No comparison yet"))
                        .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                }
                .foregroundStyle(StrandPalette.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func forgeSummaryTile(_ kind: TrainingLane, lane: TrainingLoadModel.Lane?) -> some View {
        let missing = lane == nil || (kind == .cardio && lane?.isLowerBound == true
                                     && lane?.sevenDayTotal == 0 && cardioCaveat != nil)
        let tint = kind == .strength ? StrandPalette.forgeTrainingAccent : StrandPalette.metricCyan
        return laneLink(to: kind) {
            NoopCard {
                VStack(alignment: .leading, spacing: NoopMetrics.space1) {
                    HStack(spacing: NoopMetrics.space2) {
                        Circle().fill(tint).frame(width: NoopMetrics.space2, height: NoopMetrics.space2)
                        Text(kind.title).font(StrandFont.headline)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.textTertiary)
                    }
                    Text(missing ? "—" : lane.map { Self.laneAmount(kind, $0) } ?? "—")
                        .font(StrandFont.title1.monospacedDigit())
                    Text(kind == .strength ? String(localized: "weighted sets") : String(localized: "cardio points"))
                        .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                    Text(missing ? String(localized: "Not measured")
                         : lane?.relative.band?.label ?? String(localized: "No comparison yet"))
                        .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                }
                .foregroundStyle(StrandPalette.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// "Fitness & progress": your fitness and tests, what works and the key values (iPhone), then strength and
    /// VO₂max with the performance evidence the verdicts rest on.
    @ViewBuilder private var fitnessBody: some View {
        // Progress leads (owner 2026-12-02): the few lifts and sports the wearer chose, the rest one tap away. Its list
        // replaces the strength development card, which named five lifts of its own choosing.
        if NoopVisualStyle.skin == .forge { TrainingProgressSection() }
        #if os(iOS)
        ForgeFitnessProgressCards()
        #endif
        if NoopVisualStyle.skin == .forge { vo2maxCard } else { developmentCards }
    }

    /// Both lanes on their own usual range.
    private var forgeStandingCard: some View {
        NoopCard {
            VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                laneLink(to: .strength) {
                    forgeLaneRow(.strength, lane: model.strength, verdict: model.strengthVerdict,
                                 goal: model.goalReadings?.strength,
                                 foodNote: model.goalReadings?.proteinHint == true ? TrainingGuidanceText.proteinLow : nil,
                                 figure: model.strength.map { String(localized: "\($0.sevenDayWorkingSets) working sets") },
                                 evidence: strengthEvidence,
                                 caveat: strengthCaveat, note: provisionalNote ?? capNote(model.strength))
                }
                Divider().overlay(StrandPalette.hairline)
                laneLink(to: .cardio) {
                    forgeLaneRow(.cardio, lane: model.cardio, verdict: model.cardioVerdict,
                                 goal: model.goalReadings?.cardio,
                                 foodNote: repo.trainingGuidance?.food.ateOverPlan == true ? TrainingGuidanceText.ateOverPlan : nil,
                                 figure: nil, evidence: cardioEvidence,
                                 caveat: cardioCaveat, note: capNote(model.cardio))
                }

            }
        }
    }

    private func forgeLaneRow(_ laneKind: TrainingLane, lane: TrainingLoadModel.Lane?, verdict: LaneVerdict?,
                              goal: LaneGoalReading? = nil, foodNote: String? = nil,
                              figure: String?, evidence: String?, caveat: String?, note: String?) -> some View {
        let headline: String = {
            if let goal, goal.noteIsHeadline, let n = goal.note { return TrainingGuidanceText.note(n) }
            return (goal.map { $0.note == .goalTooNew ? $0.verdict : verdict } ?? verdict)?.label ?? "—"
        }()
        // Laid out like Health (design round 2026-12-02, third pass): the lane and its verdict, the week's amount as the
        // one large figure, the bar with its scale named under it, then the change and what it rests on in one line.
        let details = [figure, evidence].compactMap { $0 }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            HStack(alignment: .firstTextBaseline) {
                Text(laneKind.title).font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                Spacer(minLength: NoopMetrics.space2)
                // The verdict in quiet text (critique 2026-12-02): drawn in the lane colour, a good Cardio verdict read
                // as an alarm in pink. The bar below carries the lane's colour.
                Text(headline)
                    .font(StrandFont.subhead.weight(.semibold))
                    .foregroundStyle(StrandPalette.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            if let lane, !(laneKind == .cardio && lane.isLowerBound && lane.sevenDayTotal == 0 && caveat != nil) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: Self.laneAmount(laneKind, lane))
                        .font(StrandFont.number(28))
                        .foregroundStyle(StrandPalette.textPrimary)
                        .contentTransition(.numericText())
                    Text(laneKind == .strength ? String(localized: "weighted sets") : String(localized: "cardio points"))
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textSecondary)
                }
                .accessibilityElement(children: .combine)
            }
            if let range = lane?.relative.personalRange, let total = lane?.sevenDayTotal {
                let top = max(range.usualUpperBound * 1.35, total, 1)
                let typical = (range.usualLowerBound / top)...(range.usualUpperBound / top)
                VStack(spacing: NoopMetrics.space1) {
                    GeometryReader { geometry in
                        let width = geometry.size.width
                        let point = min(max(total / top, 0), 1)
                        ZStack(alignment: .leading) {
                            Capsule().fill(StrandPalette.surfaceInset).frame(height: 6)
                            Capsule().fill(StrandPalette.textSecondary.opacity(0.25))
                                .frame(width: max(8, width * (typical.upperBound - typical.lowerBound)), height: 10)
                                .offset(x: width * typical.lowerBound)
                            Circle().fill(laneKind == .strength ? StrandPalette.forgeTrainingAccent : StrandPalette.metricCyan).frame(width: 14, height: 14)
                                .offset(x: max(0, min(width - 14, width * point - 7)))
                        }
                        .frame(height: 14)
                    }
                    .frame(height: 14)
                    LaneScaleLabels(usualCentre: (typical.lowerBound + typical.upperBound) / 2)
                }
                .accessibilityHidden(true)
            }
            // The load change in words (owner 2026-12-02): a bare "−69 %" beside "holding" read as a contradiction,
            // though the verdict is about the body and the percent about the week's training.
            if let trend = lane?.trend {
                Text(TrainingGuidanceText.loadChange(trend.percentChange))
                    .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !details.isEmpty {
                Text(details).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let goal, !goal.noteIsHeadline, let n = goal.note {
                Text(TrainingGuidanceText.note(n)).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let foodNote {
                Text(foodNote).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let caveat {
                Label {
                    Text(caveat).foregroundStyle(StrandPalette.textPrimary)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(StrandPalette.statusWarningForeground)
                }
                .font(StrandFont.caption)
                .fixedSize(horizontal: false, vertical: true)
            }
            if let note {
                Label(note, systemImage: "info.circle")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .contentShape(Rectangle())
    }

    /// The week's amount as the lane's large figure: weighted sets to one decimal, cardio points whole, with "≥" when
    /// some sessions had no usable heart rate and the total is a lower bound.
    static func laneAmount(_ kind: TrainingLane, _ lane: TrainingLoadModel.Lane) -> String {
        if kind == .strength { return lane.sevenDayTotal.formatted(.number.precision(.fractionLength(1))) }
        let total = Int(lane.sevenDayTotal.rounded()).formatted()
        return lane.isLowerBound ? "≥ \(total)" : total
    }

    /// What the load is doing to the body, each line opening its full reading.
    @ViewBuilder private var forgeDevelopment: some View {
        ForgeSectionHeading("Development")
        NoopCard {
            VStack(spacing: NoopMetrics.space2) {
                // A titled row like the two under it, the lanes as its subtitle lines (design check 2026-12-02):
                // the untitled centred pair read as a fragment.
                Button { openSummary = .adaptation } label: {
                    HStack(spacing: NoopMetrics.space3) {
                        // A plain symbol like the rows under it, no tile (design round 2026-12-02).
                        Image(systemName: "chart.line.uptrend.xyaxis")
                            .font(StrandFont.headline)
                            .foregroundStyle(adaptationPresentation(model.strengthAdaptation).2)
                            .frame(width: 28)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Adaptation")
                                .font(StrandFont.subhead.weight(.semibold))
                                .foregroundStyle(StrandPalette.textPrimary)
                            adaptationMini(.strength, model.strengthAdaptation)
                            adaptationMini(.cardio, model.cardiovascularAdaptation)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(StrandFont.caption.weight(.semibold))
                            .foregroundStyle(StrandPalette.textTertiary)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(LiquidPressStyle())
                // No Recovery row (owner 2026-12-05): the morning Charge and its training advice already show how
                // recovered the wearer is, and the seven nights feed this page's verdict and its overreaching warning.
                // The row only repeated that sentence, and its sheet showed the latest night beside a count of
                // nights without saying which was which.
                // Session load only once there is a session to weigh: a row reading "—" said nothing.
                if let session = model.session, session.measuredCount > 0 {
                    Divider().overlay(StrandPalette.hairline)
                    Button { openSummary = .session } label: {
                        ForgeTileRow(symbol: "person.fill.checkmark", tint: StrandPalette.forgeTrainingAccent,
                                     title: String(localized: "Session load"),
                                     subtitle: String(localized: "\(Int(session.sevenDayTotal.rounded())) points from how hard and how long you trained, last seven days"),
                                     showsChevron: true) { EmptyView() }
                    }
                    .buttonStyle(LiquidPressStyle())
                }
            }
        }
    }

    private var hero: some View {
        // Analysis migration required: no. This is an adaptive presentation of the same lane readings.
        // Half-width cards remain useful in a wide detail column; on a phone, each lane gets the full
        // width so its status, measured amount, data quality and baseline chart form one readable story.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: NoopMetrics.gap) {
                strengthHero(compact: true)
                cardioHero(compact: true)
            }
            .frame(minWidth: 680)

            VStack(spacing: NoopMetrics.gap) {
                strengthHero(compact: false)
                cardioHero(compact: false)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func strengthHero(compact: Bool) -> some View {
        laneLink(to: .strength) {
            LoadHeroCard(lane: .strength, percent: model.strength?.trend?.percentChange,
                         state: LoadPillState.of(model.strength,
                                                 provisional: model.provisionalStrengthRing != nil),
                         figure: strengthFigure, trend: model.ratios.compactMap(\.strength),
                         coverage: strengthEvidence, caveat: strengthCaveat,
                         note: provisionalNote ?? capNote(model.strength), compact: compact)
        }
    }

    private func cardioHero(compact: Bool) -> some View {
        laneLink(to: .cardio) {
            LoadHeroCard(lane: .cardio, percent: model.cardio?.trend?.percentChange,
                         state: LoadPillState.of(model.cardio), figure: cardioFigure,
                         trend: model.ratios.compactMap(\.cardio), coverage: cardioEvidence,
                         caveat: cardioCaveat, note: capNote(model.cardio), compact: compact)
        }
    }

    /// On iOS a lane opens its own screen. The macOS detail column has no navigation stack to push onto,
    /// and both screens sit in its sidebar anyway.
    @ViewBuilder private func laneLink<Label: View>(to lane: TrainingLane,
                                                     @ViewBuilder label: () -> Label) -> some View {
        #if os(iOS)
        NavigationLink {
            if lane == .strength { StrengthView() } else { CardioView() }
        } label: {
            label()
        }
        .buttonStyle(.plain)
        .strandPressable()
        #else
        label()
        #endif
    }

    /// Before a personal comparison exists the strength lane can still say roughly how much the week was.
    private var provisionalNote: String? {
        guard model.strength?.reading?.band == nil, let reading = model.provisionalStrengthRing else { return nil }
        let amount: String
        switch reading.band {
        case .low: amount = String(localized: "Low")
        case .moderate: amount = String(localized: "Moderate")
        case .high: amount = String(localized: "High")
        case .veryHigh: amount = String(localized: "Very high")
        }
        return "\(amount) · \(String(localized: "provisional seven-day amount"))"
    }

    /// Said whenever the low-volume guard shaped the band, so "above usual" is never read as the most the
    /// scale can say about a real jump.
    private func capNote(_ lane: TrainingLoadModel.Lane?) -> String? {
        guard lane?.reading?.guardState == .lowVolumeCap else { return nil }
        return String(localized: "Your usual training is below the WHO weekly minimum, so this reads at most “above usual”.")
    }

    @ViewBuilder private var maturityLine: some View {
        if currentMaturity != .personalBaseline {
            HStack(alignment: .top, spacing: NoopMetrics.space2) {
                Image(systemName: maturitySymbol)
                    .font(StrandFont.caption.weight(.semibold))
                    .foregroundStyle(NoopVisualStyle.skin == .forge ? StrandPalette.textSecondary : StrandPalette.metricCyan)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(maturityTitle)
                        .font(StrandFont.caption.weight(.semibold))
                        .foregroundStyle(StrandPalette.textPrimary)
                    Text(maturityDetail)
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, NoopMetrics.space1)
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: - At a glance

    private var summaryGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: NoopMetrics.gap),
                            GridItem(.flexible(), spacing: NoopMetrics.gap)],
                  spacing: NoopMetrics.gap) {
            SummaryTile(symbol: "chart.line.uptrend.xyaxis", tint: StrandPalette.statusPositive,
                        title: String(localized: "Adaptation"), headline: nil,
                        action: { openSummary = .adaptation }) {
                VStack(alignment: .leading, spacing: 6) {
                    adaptationMini(.strength, model.strengthAdaptation)
                    adaptationMini(.cardio, model.cardiovascularAdaptation)
                }
            }
            SummaryTile(symbol: "moon.zzz.fill", tint: recoveryTint, title: String(localized: "Recovery"),
                        headline: nil, detail: recoverySummary, action: { openSummary = .recovery }) {
                recoveryDots
            }
            SummaryTile(symbol: "calendar", tint: StrandPalette.metricCyan,
                        title: String(localized: "Last 8 weeks"), headline: nil,
                        action: { openSummary = .history }) {
                VStack(alignment: .leading, spacing: 6) {
                    historyStrip(.strength)
                    historyStrip(.cardio)
                }
            }
            SummaryTile(symbol: "person.fill.checkmark", tint: StrandPalette.metricCyan,
                        title: String(localized: "Session load"), headline: sessionText(model.session),
                        detail: [model.session?.trend.map {
                            "\(signedPercent($0.percentChange)) · \(comparisonText($0.percentChange))"
                        } ?? String(localized: "Needs two weeks of measured history"),
                                 sessionQuota].compactMap { $0 }.joined(separator: "\n"),
                        action: { openSummary = .session }) {
                EmptyView()
            }
        }
    }

    private func adaptationMini(_ lane: TrainingLane, _ reading: TrainingAdaptationReading?) -> some View {
        let presentation = adaptationPresentation(reading)
        return HStack(spacing: 6) {
            Image(systemName: lane.symbol)
                .font(StrandFont.caption)
                .foregroundStyle(lane.color)
                .frame(width: 14)
            Label(presentation.1, systemImage: presentation.0)
                .font(StrandFont.caption)
                .foregroundStyle(presentation.2)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var recoveryTint: Color {
        switch model.recovery?.state {
        case .strained: return StrandPalette.statusWarning
        case .holding: return StrandPalette.statusPositive
        default: return StrandPalette.textTertiary
        }
    }

    private var recoveryDots: some View {
        HStack(spacing: NoopMetrics.space2) {
            recoveryDot("HRV", key: "hrv")
            recoveryDot("Resting HR", key: "rhr")
            recoveryDot("Breathing", key: "respRate")
        }
    }

    private func recoveryDot(_ title: LocalizedStringKey, key: String) -> some View {
        let read = model.recovery?.readOnLatestNight.contains(key) ?? false
        let flagging = model.recovery?.flaggingOnLatestNight.contains(key) ?? false
        let color = !read ? StrandPalette.textTertiary
            : (flagging ? StrandPalette.statusWarning : StrandPalette.statusPositive)
        return HStack(spacing: 4) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary).lineLimit(1)
        }
        .minimumScaleFactor(0.7)
    }

    /// Eight weeks for one lane, oldest first: stronger colour for a week further above that lane's usual.
    private func historyStrip(_ lane: TrainingLane) -> some View {
        let weeks = Array(model.history.suffix(8))
        return HStack(spacing: 3) {
            Image(systemName: lane.symbol)
                .font(StrandFont.caption)
                .foregroundStyle(lane.color)
                .frame(width: 14)
            ForEach(weeks.indices, id: \.self) { index in
                let band = lane == .strength ? weeks[index].strength : weeks[index].cardio
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(band.map { lane.color.opacity(historyOpacity($0)) } ?? StrandPalette.surfaceInset)
                    .frame(height: 14)
            }
        }
        .accessibilityHidden(true)
    }

    private func historyOpacity(_ band: RelativeLoadBand) -> Double {
        switch band {
        case .below: return 0.3
        case .usual: return 0.55
        case .higher: return 0.8
        case .muchHigher: return 1
        }
    }

    private func summarySheet(_ detail: SummaryDetail) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: NoopMetrics.gap) {
                    switch detail {
                    case .adaptation: adaptationCard
                    case .recovery: recoveryCard
                    case .history: historyCard
                    case .session: sessionCard
                    }
                }
                .padding(NoopMetrics.screenPadding)
            }
            .background(StrandPalette.surfaceBase.ignoresSafeArea())
            // A sheet starts a new environment: the page's quiet symbols are set again here.
            .environment(\.forgeQuietSymbols, true)
            .navigationTitle(summaryTitle(detail))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { openSummary = nil } }
            }
        }
    }

    private func summaryTitle(_ detail: SummaryDetail) -> String {
        switch detail {
        case .adaptation: return String(localized: "Adaptation")
        case .recovery: return String(localized: "Recovery")
        case .history: return String(localized: "Last 8 weeks")
        case .session: return String(localized: "Session load")
        }
    }

    private var developmentCards: some View {
        AdaptiveTwoColumn {
            strengthSummaryCard
        } trailing: {
            vo2maxCard
        }
    }

    private var explainers: some View {
        ExplainerRows(items: [
            // Short subtitles that say what opens (design check 2026-12-02): the long detail was cut off, and
            // "Data coverage" and "Transparent by design" said nothing.
            ExplainerItem(id: "maturity", symbol: maturitySymbol, title: maturityTitle,
                          subtitle: String(localized: "How your usual range is set"), text: maturityDetail),
            ExplainerItem(id: "basis", symbol: "checkmark.seal", title: String(localized: "What it rests on"),
                          subtitle: String(localized: "How much of each figure was measured")) { basisRows },
            ExplainerItem(id: "method", symbol: "function", title: String(localized: "What each number means"),
                          subtitle: String(localized: "The method and its sources")) {
                              VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                                  ExplainerLoadBand(tint: StrandPalette.effortColor)
                                  methodRows
                              }
                          },
        ])
    }

    /// How thin the measurement under a verdict is — carried WITH the verdict rather than in a card
    /// below the fold.
    ///
    /// Shown only when coverage is poor. A well-measured lane says nothing extra, so the warning keeps
    /// its meaning instead of becoming furniture the reader learns to skip; and it is a sentence, not a
    /// percentage the reader has to turn into doubt themselves.
    private var strengthCaveat: String? {
        guard let lane = model.strength, let share = coverageShare(lane),
              share < TrainingLoad.trustedRatedShare else { return nil }
        return String(localized: "Only \(lane.measuredCount) of \(lane.possibleCount) sets carry an RPE, so most of this rests on the default weighting")
    }

    private var cardioCaveat: String? {
        guard let lane = model.cardio, lane.possibleCount > 0 else { return nil }
        if !model.cardioMeasured {
            return String(localized: "No usable heart-rate trace in this window, so cardiovascular load is not estimated")
        }
        guard let share = coverageShare(lane), share < TrainingLoad.trustedRatedShare else { return nil }
        return String(localized: "Only \(lane.measuredCount) of \(lane.possibleCount) sessions are complete; the measured total is a lower bound")
    }

    private var strengthFigure: String? {
        guard let lane = model.strength else { return nil }
        let raw = String(localized: "\(lane.sevenDayWorkingSets) working sets")
        let estimated = weightedSetText(lane)
        return "\(raw) · \(estimated)"
    }

    private var cardioFigure: String? {
        guard let lane = model.cardio else { return nil }
        return lane.isLowerBound ? String(localized: "at least \(effortText(lane))") : effortText(lane)
    }

    /// What the strength verdict rests on — a below-usual run, the lifts, or an honest "load only".
    private var strengthEvidence: String? {
        guard let lane = model.strength else { return nil }
        if lane.reading?.guardState == .tooFewSessions {
            return String(localized: "Fewer than 3 sessions in the comparison window yet")
        }
        guard let reading = lane.reading, reading.band != nil else {
            return String(localized: "\(lane.measuredCount) of \(lane.possibleCount) working sets rated · comparison available after 21 complete days")
        }
        if reading.band == .below, reading.daysBelowUsual > 0 { return belowSinceText(reading.daysBelowUsual, through: reading.day) }
        return String(localized: "\(lane.measuredCount) of \(lane.possibleCount) working sets rated · compared only with your strength history")
    }

    private var cardioEvidence: String? {
        guard let lane = model.cardio else { return nil }
        if lane.reading?.guardState == .tooFewSessions {
            return String(localized: "Fewer than 3 sessions in the comparison window yet")
        }
        guard let reading = lane.reading, reading.band != nil else {
            return String(localized: "\(lane.measuredCount) of \(lane.possibleCount) sessions complete · comparison available after 21 complete days")
        }
        if reading.band == .below, reading.daysBelowUsual > 0 { return belowSinceText(reading.daysBelowUsual, through: reading.day) }
        return String(localized: "\(lane.measuredCount) of \(lane.possibleCount) sessions complete · compared only with your cardiovascular history")
    }

    private var currentMaturity: TrainingLoadMaturity {
        let values = [model.strength?.relative.maturity, model.cardio?.relative.maturity].compactMap { $0 }
        if values.contains(.immediate) { return .immediate }
        if values.contains(.earlyEstimate) { return .earlyEstimate }
        if values.contains(.baselineGrowing) { return .baselineGrowing }
        return values.isEmpty ? .immediate : .personalBaseline
    }

    private var maturitySymbol: String {
        switch currentMaturity {
        case .immediate: return "chart.bar.fill"
        case .earlyEstimate: return "sparkles"
        case .baselineGrowing: return "chart.line.uptrend.xyaxis"
        case .personalBaseline: return "person.crop.circle.badge.checkmark"
        }
    }

    private var maturityTitle: String {
        switch currentMaturity {
        case .immediate: return String(localized: "Current load")
        case .earlyEstimate: return String(localized: "Early estimate")
        case .baselineGrowing: return String(localized: "Baseline growing")
        case .personalBaseline: return String(localized: "Personal baseline")
        }
    }

    private var maturityDetail: String {
        switch currentMaturity {
        case .immediate:
            return String(localized: "Your measured load is available now. A first personal comparison appears after 21 complete days.")
        case .earlyEstimate:
            return String(localized: "The last 7 days are compared with the preceding 14. Treat this as an early estimate while your baseline grows.")
        case .baselineGrowing:
            return String(localized: "The last 7 days are compared with the preceding 28. Personal variation bands need eight complete weeks.")
        case .personalBaseline:
            return String(localized: "Your usual range is based on the robust variation in your own complete training weeks.")
        }
    }

    private var adaptationCard: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            // The sheet's own title already names it; the new design does not repeat it above the card.
            if NoopVisualStyle.skin != .forge { SectionHeader("Adaptation", overline: "Performance evidence") }
            NoopCard {
                VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                    adaptationRow(symbol: "figure.strengthtraining.traditional", title: "Strength",
                                  lane: .strength, reading: model.strengthAdaptation)
                    Divider().overlay(StrandPalette.hairline)
                    adaptationRow(symbol: "heart.fill", title: "Cardiovascular",
                                  lane: .cardio, reading: model.cardiovascularAdaptation)
                    Text("Load describes how much you trained. Adaptation is shown only when performance data supports a direction.")
                        .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// Symbol, words and colour for one lane's adaptation reading.
    private func adaptationPresentation(_ reading: TrainingAdaptationReading?) -> (String, String, Color) {
        switch reading?.state ?? .notEnoughData {
        case .improving:
            // The performance direction only, never the verdict's word: a lane can hold below its usual while its
            // lifts still rise, and "productive" beside "holding" read as a contradiction (design check 2026-12-02).
            return ("arrow.up.right", String(localized: "Performance improving"), StrandPalette.statusPositive)
        case .declining:
            return ("arrow.down.right", String(localized: "Performance trending down"), StrandPalette.statusWarning)
        case .stable:
            return ("equal", String(localized: "Performance stable"), StrandPalette.metricCyan)
        case .unclear:
            return ("minus", String(localized: "No clear direction"), StrandPalette.textSecondary)
        case .notEnoughData:
            return ("hourglass", String(localized: "Adaptation not assessable yet"), StrandPalette.textTertiary)
        }
    }

    private func adaptationRow(symbol: String, title: LocalizedStringKey, lane: TrainingLane,
                               reading: TrainingAdaptationReading?) -> some View {
        let presentation = adaptationPresentation(reading)
        return HStack(spacing: NoopMetrics.space3) {
            // The lane's own colour on its symbol in the new design, as on the page that opens this sheet; the
            // direction keeps its colour on the line beside it.
            StatusBadge(symbol: symbol, color: NoopVisualStyle.skin == .forge ? lane.color : presentation.2, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(StrandFont.subhead.weight(.semibold)).foregroundStyle(StrandPalette.textPrimary)
                Label(presentation.1, systemImage: presentation.0)
                    .font(StrandFont.caption).foregroundStyle(presentation.2)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// "Below your usual since 3 Sep" — a date rather than "N days", which needs no plural forms and
    /// says when the dip started, the thing the 21-day strength rule counts from.
    private func belowSinceText(_ days: Int, through day: String) -> String {
        let since = WeeklyDigestEngine.addDays(day, -(days - 1))
        return String(localized: "Below your usual since \(StatusHistoryStrip.shortDate(since))")
    }

    // MARK: - What the two lanes say together

    private struct Advice {
        let symbol: String
        let color: Color
        let text: String
        /// A second colour for a statement that speaks about BOTH lanes at once — the card then runs
        /// from the lane that is falling behind to the one that is ahead.
        var secondary: Color? = nil
        /// Whether the card may be painted in the colour itself rather than washed with it. Yellow is
        /// the exception: white text on it fails to read.
        var filled = true
    }

    /// The page's one statement, dressed. The DECISION is pure and lives in
    /// `TrainingStatusModel.statement(strength:cardio:recovery:)`, where every pair of verdicts is
    /// resolved and covered by tests; this only chooses the words, the glyph and the colours.
    private var advice: Advice {
        switch model.statement {
        case .noHistory:
            return Advice(symbol: "hourglass", color: StrandPalette.textTertiary,
                          text: String(localized: "After two weeks of training this shows whether it is building, holding or too much."),
                          filled: false)

        case let .laneOnly(lane, verdict):
            return Advice(symbol: verdict.symbol, color: verdict.color,
                          text: sentence(for: verdict, lane: lane) + " "
                              + String(localized: "The other lane needs two more weeks of measured history."),
                          filled: verdict != .status(.unproductive))

        case let .aligned(verdict):
            // "Aligned" can mean one lane building while the other only holds, below its usual (design check
            // 2026-12-02): the sentence then names the lane it is about rather than claiming both are at usual.
            let pairs: [(TrainingStatusModel.TrainingStatementLane, LaneVerdict?)] =
                [(.strength, model.strengthVerdict), (.cardio, model.cardioVerdict)]
            let matching = pairs.filter { $0.1 == verdict }.map(\.0)
            return Advice(symbol: verdict.symbol, color: verdict.color,
                          text: sentence(for: verdict, lane: matching.count == 1 ? matching.first : nil),
                          filled: verdict != .status(.unproductive))

        case let .oneBehind(lane):
            return Advice(symbol: TrainingStatus.detraining.symbol, color: laneColor(lane),
                          text: lane == .strength
                            ? String(localized: "Your strength work is below your usual while your cardio holds steady.")
                            : String(localized: "Your cardio is below your usual while your strength work holds steady."))

        case let .split(low, high, severity):
            let text: String
            switch (low, severity) {
            case (.strength, .mild):
                text = String(localized: "Plenty of cardio, little strength: your endurance is carrying this block while your lifting loses ground.")
            case (.strength, .sharp):
                text = String(localized: "Much more cardio than usual while your strength work has fallen away. Bring the lifting back before the cardio goes higher.")
            case (.cardio, .mild):
                text = String(localized: "Plenty of strength work, little cardio: your lifting is carrying this block while your endurance loses ground.")
            case (.cardio, .sharp):
                text = String(localized: "Much more strength work than usual while your cardio has fallen away. Bring the cardio back before the lifting goes higher.")
            }
            // The surface itself splits: it runs from the lane that is behind to the one that is ahead.
            return Advice(symbol: "arrow.left.arrow.right", color: laneColor(high), text: text,
                          secondary: laneColor(low))

        case let .excessive(lane, strained):
            let text: String
            if lane == .strength {
                text = strained
                    ? String(localized: "Much more strength work than usual, and your recovery is dropping. Take a few easier days before adding more.")
                    : String(localized: "Much more strength work than usual. Hold here until your usual level catches up.")
            } else {
                text = String(localized: "Much more cardio than usual. Hold here until your usual level catches up.")
            }
            return Advice(symbol: TrainingStatus.overreaching.symbol, color: TrainingStatus.overreaching.color,
                          text: text)

        case .bothExcessive:
            return Advice(symbol: TrainingStatus.overreaching.symbol, color: TrainingStatus.overreaching.color,
                          text: String(localized: "Both lanes are well above your usual. Fine for a short block, but not both at once for long."))

        case let .spinning(lane, otherAlsoHigh):
            // Both facts, side by side. That the other lane's block is what costs this one its progress is
            // plausible and unmeasured, so the card does not say it.
            let text: String
            switch (lane, otherAlsoHigh) {
            case (.strength, true):
                text = String(localized: "Plenty of strength work without the lifts improving, and your cardio is well above your usual too. Decide which of the two to ease first.")
            case (.strength, false):
                text = String(localized: "Plenty of strength work, but your lifts are not improving. More volume will not fix that: look at sleep, recovery or the programme.")
            case (.cardio, true):
                text = String(localized: "Plenty of cardio without your endurance improving, and your strength work is well above your usual too. Decide which of the two to ease first.")
            case (.cardio, false):
                text = String(localized: "Plenty of cardio, but your endurance is not improving. More volume will not fix that: look at sleep, recovery or how the sessions are built.")
            }
            return Advice(symbol: TrainingStatus.unproductive.symbol, color: TrainingStatus.unproductive.color,
                          text: text, filled: false)

        case .bothSpinning:
            return Advice(symbol: TrainingStatus.unproductive.symbol, color: TrainingStatus.unproductive.color,
                          text: String(localized: "Both lanes are trained at or above your usual while performance falls in each. Ease the load and look at sleep and recovery before adding more."),
                          filled: false)

        case .strainedRecovery:
            return Advice(symbol: "moon.zzz.fill", color: TrainingStatus.unproductive.color,
                          text: String(localized: "Your recovery signals flagged on several recent nights. Hold your load rather than raising it."),
                          filled: false)
        }
    }

    /// The lane's own colour — the same one its band carries.
    private func laneColor(_ lane: TrainingStatusModel.TrainingStatementLane) -> Color {
        let verdict = lane == .strength ? model.strengthVerdict : model.cardioVerdict
        return verdict?.color ?? StrandPalette.textTertiary
    }

    /// One verdict in a sentence, for the cases that speak about a single state. A description — no
    /// performance evidence — says what the load did and nothing about what it achieved.
    private func sentence(for verdict: LaneVerdict, lane: TrainingStatusModel.TrainingStatementLane?) -> String {
        switch verdict {
        case .status(.detraining):
            return String(localized: "You have been training well below your usual level. If this is not a planned break, restart with a few easy sessions.")
        case .status(.recovering):
            return String(localized: "A lighter stretch after a hard phase. Good timing to let strength and fitness settle.")
        case .status(.maintaining):
            return String(localized: "You are holding your level. To build, raise the load in small steps.")
        case .status(.productive):
            let keepingUp = model.recovery?.state == .holding
            switch lane {
            case .strength?:
                return keepingUp
                    ? String(localized: "Your strength build is working: load at or above your usual, and your recovery is keeping up.")
                    : String(localized: "Your strength build is working: load at or above your usual, and it is paying off.")
            case .cardio?:
                return keepingUp
                    ? String(localized: "Your cardio build is working: load at or above your usual, and your recovery is keeping up.")
                    : String(localized: "Your cardio build is working: load at or above your usual, and it is paying off.")
            case nil:
                return keepingUp
                    ? String(localized: "Your build is working: load at or above your usual, and your recovery is keeping up.")
                    : String(localized: "Your build is working: load at or above your usual, and it is paying off.")
            }
        case .status(.unproductive):
            return lane == .cardio
                ? String(localized: "Plenty of cardio, but your endurance is not improving. More volume will not fix that: look at sleep, recovery or how the sessions are built.")
                : String(localized: "Plenty of strength work, but your lifts are not improving. More volume will not fix that: look at sleep, recovery or the programme.")
        case .status(.overreaching):
            return lane == .cardio
                ? String(localized: "Much more cardio than usual. Hold here until your usual level catches up.")
                : String(localized: "Much more strength work than usual. Hold here until your usual level catches up.")
        case .loadOnly(.below):
            return String(localized: "Less training than usual. Whether it costs fitness shows once there is performance data.")
        case .loadOnly(.usual):
            return String(localized: "Training at your usual level. Performance data will show whether it is building or holding.")
        case .loadOnly(.higher):
            return String(localized: "More training than usual. Whether it pays off shows once there is performance data.")
        case .loadOnly(.muchHigher):
            return String(localized: "Much more training than usual. Watch your recovery; whether it pays off shows once there is performance data.")
        }
    }

    private var statementCard: some View {
        let advice = advice
        // Analysis migration required: no. The same tested statement and lane verdicts are presented
        // in a calmer compact card; no load, adaptation, or recovery decision changes.
        return NoopCard(tint: advice.color) {
            VStack(alignment: .leading, spacing: NoopMetrics.space2) {
                Text("What it means")
                    .strandOverline()
                HStack(alignment: .top, spacing: NoopMetrics.space2) {
                    StatusBadge(symbol: advice.symbol, color: advice.color, size: 40,
                                bounceTrigger: adviceBounce)
                    Text(advice.text)
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                HStack(spacing: NoopMetrics.space2) {
                    verdictTile("Strength", verdict: model.strengthVerdict, lane: model.strength, filled: false)
                    verdictTile("Cardio", verdict: model.cardioVerdict, lane: model.cardio, filled: false)
                }
            }
        }
        .task(id: advice.text) {
            guard !reduceMotion else { return }
            try? await Task.sleep(nanoseconds: 900_000_000)
            adviceBounce += 1
        }
    }

    /// One lane's verdict and change inside the statement card, so the sentence above it is answerable
    /// without scrolling back to the hero.
    private func verdictTile(_ title: LocalizedStringKey, verdict: LaneVerdict?, lane: TrainingLoadModel.Lane?,
                             filled: Bool) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(StrandFont.caption)
                .foregroundStyle(filled ? StrandPalette.onDarkSecondary : StrandPalette.textSecondary)
            Text(verdict?.label ?? "—")
                .font(StrandFont.subhead.weight(.semibold))
                .foregroundStyle(filled ? StrandPalette.onDarkPrimary : StrandPalette.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if let trend = lane?.trend {
                Text(verbatim: LoadFormat.signedPercent(trend.percentChange))
                    .font(StrandFont.captionNumber)
                    .foregroundStyle(filled ? StrandPalette.onDarkSecondary : StrandPalette.textSecondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(filled ? StrandPalette.onDarkPrimary.opacity(0.18) : StrandPalette.surfaceInset))
        .accessibilityElement(children: .combine)
    }

    // MARK: - Lasting overreaching

    /// Shown only when overreaching has lasted three week-ends with that lane's performance falling and
    /// recovery strained — the pattern of non-functional overreaching (Meeusen et al. 2013). It says in
    /// so many words that it is not a diagnosis of overtraining.
    // MARK: - Room today (P6)

    /// What each lane can still take today before the week reads above usual, and when a high lane
    /// settles with rest. Load only: it says where the edges are, never that they should be reached.
    @ViewBuilder private var roomCard: some View {
        let outlook = model.outlook
        if !outlook.isEmpty {
            NoopCard {
                VStack(alignment: .leading, spacing: NoopMetrics.space2) {
                    // No label over the title in the new design (design check 2026-12-02).
                    if NoopVisualStyle.skin != .forge { Text("Personal range").strandOverline() }
                    HStack(alignment: .center) {
                        Text("Room today").font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                        if NoopVisualStyle.skin == .forge {
                            Spacer(minLength: NoopMetrics.space2)
                            // The note behind the info symbol in the new design (design round 2026-12-02).
                            ExplainerInfoButton(title: String(localized: "Room today"), text: Self.roomNote) { EmptyView() }
                                .padding(.vertical, -NoopMetrics.space3)
                        }
                    }
                    if NoopVisualStyle.skin == .forge {
                        // Two figures side by side (design round 2026-12-02, third pass): how much more each lane takes
                        // before the week reads above usual, read at a glance instead of in two sentences.
                        Text("Up to this much more today keeps your week within your usual range")
                            .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(alignment: .top, spacing: NoopMetrics.space3) {
                            roomTile(.strength, room: outlook.strengthRoom, settles: outlook.strengthSettles,
                                     unit: String(localized: "weighted sets"))
                            roomTile(.cardio, room: outlook.cardioRoom, settles: outlook.cardioSettles,
                                     unit: String(localized: "cardio points"))
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    } else {
                        roomRow(.strength, room: outlook.strengthRoom, settles: outlook.strengthSettles,
                                unit: String(localized: "weighted sets"))
                        roomRow(.cardio, room: outlook.cardioRoom, settles: outlook.cardioSettles, unit: String(localized: "cardio points"))
                    }
                    if NoopVisualStyle.skin != .forge {
                        Text(Self.roomNote)
                            .font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .trainingCardEntrance()
            .id("room")
        }
    }

    static var roomNote: String {
        String(localized: "Where the edges of your usual week lie, in each lane's own unit. Not a target.")
    }

    @ViewBuilder private func roomRow(_ lane: TrainingLane, room: LaneHeadroom?, settles: String?,
                                      unit: String) -> some View {
        if room != nil || settles != nil {
            HStack(alignment: .top, spacing: NoopMetrics.space2) {
                Image(systemName: lane.symbol)
                    .font(StrandFont.caption.weight(.semibold))
                    .foregroundStyle(lane.color)
                    .frame(width: 20)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: NoopMetrics.space1) {
                    if let room { Text(Self.roomText(room, unit: unit)).font(StrandFont.subhead) }
                    if let settles {
                        Text(Self.settlesText(settles))
                            .font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.textSecondary)
                    }
                }
                .foregroundStyle(StrandPalette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text(lane.title))
        }
    }

    /// One lane's room as a figure: "+8 weighted sets" while there is room, else the words for where the week stands,
    /// and when a high lane settles. The same amounts and rounding as `roomText`, only laid out as a figure.
    private func roomTile(_ lane: TrainingLane, room: LaneHeadroom?, settles: String?, unit: String) -> some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space1) {
            // A fixed height, so the two figures line up although the symbols differ in height.
            HStack(spacing: 6) {
                Image(systemName: lane.symbol)
                    .font(StrandFont.subhead.weight(.semibold))
                    .foregroundStyle(lane.color)
                    .frame(height: 20)
                    .accessibilityHidden(true)
                Text(lane.title).font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
            }
            if let room, room.beforeAbove > 0 {
                // The unit on its own line: beside a three-digit figure it pushed the figure onto two lines.
                Text(verbatim: "+" + Self.roomAmount(room.beforeAbove))
                    .font(StrandFont.number(28))
                    .foregroundStyle(StrandPalette.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.7)
                Text(unit).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let room {
                Text(Self.roomText(room, unit: unit))
                    .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(verbatim: "—").font(StrandFont.number(28)).foregroundStyle(StrandPalette.textTertiary)
            }
            if let settles {
                Text(Self.settlesText(settles))
                    .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(NoopMetrics.space3)
        .background(StrandPalette.surfaceInset, in: RoundedRectangle(cornerRadius: NoopMetrics.groupedRadius, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(lane.title))
        .accessibilityValue(Text(room.map { Self.roomText($0, unit: unit) } ?? ""))
    }

    /// Rounded down: a figure rounded up would put the edge itself one step past it.
    static func roomAmount(_ value: Double) -> String {
        Int(value.rounded(.down)).formatted()
    }

    static func roomText(_ room: LaneHeadroom, unit: String) -> String {
        let above = roomAmount(room.beforeAbove)
        switch (room.beforeAbove > 0, room.beforeWellAbove) {
        case (true, .some(let well)):
            return String(localized: "Up to \(above) \(unit) more stays within your usual week; \(roomAmount(well)) before well above usual.")
        case (true, .none):
            return String(localized: "Up to \(above) \(unit) more stays within your usual week.")
        case (false, .some(let well)) where well > 0:
            return String(localized: "Already above your usual week; \(roomAmount(well)) \(unit) more before well above usual.")
        default:
            return String(localized: "Already past the edge of your usual week.")
        }
    }

    static func settlesText(_ day: String) -> String {
        guard let date = TrainingHistoryDates.date(day) else { return day }
        let text = date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))
        return String(localized: "With rest days, back within your usual on \(text).")
    }

    @ViewBuilder private var sustainedCard: some View {
        if let warning = model.sustainedOverreaching {
            TrainingWashCard(color: TrainingStatus.overreaching.color, watermark: "exclamationmark.octagon.fill") {
                VStack(alignment: .leading, spacing: NoopMetrics.space2) {
                    HStack(spacing: NoopMetrics.space2) {
                        StatusBadge(symbol: "exclamationmark.octagon.fill", color: TrainingStatus.overreaching.color,
                                    size: 34, pulses: !reduceMotion)
                        Text("Persistent overload pattern")
                            .font(StrandFont.headline)
                            .foregroundStyle(StrandPalette.textPrimary)
                    }
                    Text(sustainedText(warning))
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("This is not a diagnosis of overtraining. That can only be made by a doctor, over months and after ruling out other causes. If your performance and how you feel stay down for weeks, get checked.")
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func sustainedText(_ warning: SustainedOverreaching) -> String {
        let lanes: String
        switch (warning.lanes.contains(.strength), warning.lanes.contains(.cardio)) {
        case (true, true): lanes = String(localized: "Strength and cardio")
        case (true, false): lanes = String(localized: "Strength")
        default: lanes = String(localized: "Cardio")
        }
        return String(localized: "Load was repeatedly well above usual for \(warning.weeks) weeks (\(lanes)), while performance fell and recovery signals were strained. Plan several easy or rest days now.")
    }

    // MARK: - Recovery

    private var recoveryCard: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            if NoopVisualStyle.skin != .forge { SectionHeader("Recovery", overline: "Last seven nights") }
            NoopCard {
                VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                    HStack(spacing: NoopMetrics.space2) {
                        recoveryTile("HRV", symbol: "waveform.path.ecg", key: "hrv")
                        recoveryTile("Resting HR", symbol: "heart.fill", key: "rhr")
                        recoveryTile("Breathing", symbol: "lungs.fill", key: "respRate")
                    }
                    if let reading = model.recovery, reading.nightsRead > 0 {
                        NightsMeter(strained: reading.strainedNights, read: reading.nightsRead,
                                    total: TrainingStatusModel.recoveryNights)
                    }
                    Text(recoverySummary)
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func recoveryTile(_ title: LocalizedStringKey, symbol: String, key: String) -> some View {
        let read = model.recovery?.readOnLatestNight.contains(key) ?? false
        let flagging = model.recovery?.flaggingOnLatestNight.contains(key) ?? false
        let color = !read ? StrandPalette.textTertiary
            : (flagging ? StrandPalette.statusWarning : StrandPalette.statusPositive)
        let state = !read ? String(localized: "No data")
            : (flagging ? String(localized: "Flagging") : String(localized: "Normal"))
        return VStack(spacing: 6) {
            // A filled badge when there is a reading — pulsing while it flags; a missing reading stays
            // neutral so it never looks like a verdict.
            if read {
                StatusBadge(symbol: symbol, color: color, size: 44, pulses: flagging && !reduceMotion)
            } else {
                ZStack {
                    Circle().fill(StrandPalette.surfaceInset)
                    Image(systemName: symbol)
                        .font(StrandFont.rounded(18, weight: .semibold))
                        .foregroundStyle(StrandPalette.textTertiary)
                }
                .frame(width: 44, height: 44)
            }
            Text(title)
                .font(StrandFont.caption.weight(.semibold))
                .foregroundStyle(StrandPalette.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(state)
                .font(StrandFont.caption)
                .foregroundStyle(StrandPalette.textSecondary)
        }
        .padding(.vertical, NoopMetrics.space3)
        .frame(maxWidth: .infinity)
        // A neutral tile in the new design: the state's colour stays on the symbol, not on the whole tile.
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(NoopVisualStyle.skin == .forge ? StrandPalette.surfaceInset : color.opacity(read ? 0.13 : 0.05)))
        .accessibilityElement(children: .combine)
    }

    private var recoverySummary: String {
        guard let reading = model.recovery, reading.state != .unknown else {
            return String(localized: "Too few nights with recovery data to judge yet.")
        }
        return reading.state == .strained
            ? String(localized: "Recovery signals were strained on \(reading.strainedNights) of \(reading.nightsRead) measured nights.")
            // "Stable" beside "3 of 7 nights flagged" read as an alarm in green (design check 2026-12-02): the
            // sentence now says why it is still fine.
            : reading.strainedNights == 0
                ? String(localized: "Keeping up: no signal stood out this week.")
                : String(localized: "Keeping up. Nights where a signal stood out: \(reading.strainedNights) of \(reading.nightsRead), too few to call it strained.")
    }

    // MARK: - History

    @ViewBuilder private var historyCard: some View {
        if NoopVisualStyle.skin == .forge {
            ForgeLoadHistoryCard(points: model.ratios, history: model.history)
        } else {
            classicHistoryCard
        }
    }

    private var classicHistoryCard: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            if NoopVisualStyle.skin == .forge {
                ForgeSectionHeading("Last 8 weeks")
            } else {
                SectionHeader("Last 8 weeks", overline: "Status history")
            }
            NoopCard {
                VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                    LoadRatioChart(points: model.ratios)
                    Divider().overlay(StrandPalette.hairline)
                    StatusHistoryStrip(history: model.history)
                    Text("Each week is judged with that week's own data, as the screen would have shown it then.")
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: - Strength and cardio development

    /// The lifts' verdict in one bar: how many of the evaluated lifts rise, stay unclear or fall. This is
    /// the evidence behind the strength status; each lift's own line lives on the Strength screen.
    private var strengthSummaryCard: some View {
        let response = model.strengthResponse
        return VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            SectionHeader("Strength development", overline: "Last six weeks")
            NoopCard {
                VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                    if let response, response.evaluated > 0 {
                        liftDirections(response)
                        Text("Each lift's estimated one-rep max over the last six weeks. A direction counts only when the sessions agree on it; the line for every lift is on the Strength screen.")
                            .font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("Log a lift at least four times within six weeks to see which way it is moving.")
                            .font(StrandFont.subhead)
                            .foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    /// A donut with the counts beside it; a bar with the counts under it before macOS 14.
    /// Erased rather than `@ViewBuilder`: with the iOS 27 SDK a builder `if #available … else` types the
    /// fallback as `TupleContent`, a View only from iOS 26, which would fail on iOS 17/18 at run time.
    private func liftDirections(_ response: StrengthResponseReading) -> AnyView {
        if #available(iOS 17.0, macOS 14.0, *) {
            return AnyView(HStack(spacing: NoopMetrics.space4) {
                LiftDirectionDonut(rising: response.rising, unclear: response.unclear, falling: response.falling)
                    .frame(width: 116, height: 116)
                VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                    directionCounts(response)
                }
                Spacer(minLength: 0)
            })
        }
        return AnyView(VStack(alignment: .leading, spacing: NoopMetrics.space3) {
            DirectionBar(rising: response.rising, unclear: response.unclear, falling: response.falling)
            HStack(spacing: NoopMetrics.space4) {
                directionCounts(response)
            }
        })
    }

    @ViewBuilder private func directionCounts(_ response: StrengthResponseReading) -> some View {
        countLabel(response.rising, symbol: "arrow.up.right", color: StrandPalette.statusPositive, title: "Rising")
        countLabel(response.unclear, symbol: "minus", color: StrandPalette.textTertiary, title: "Unclear")
        countLabel(response.falling, symbol: "arrow.down.right", color: StrandPalette.statusCritical, title: "Falling")
    }

    private func countLabel(_ count: Int, symbol: String, color: Color, title: LocalizedStringKey) -> some View {
        HStack(spacing: 8) {
            StatusBadge(symbol: symbol, color: color, size: 26)
            Text(verbatim: "\(count)")
                .font(StrandFont.number(20))
                .foregroundStyle(StrandPalette.textPrimary)
            Text(title)
                .font(StrandFont.caption)
                .foregroundStyle(StrandPalette.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }

    /// Cardio's "is it working". Two things, kept apart: the VO₂max headline — the measured value
    /// (`MeasuredVO2`) with its date — and the performance EVIDENCE the cardio verdict reads, which is never
    /// NOOP's estimate (it is partly built from the load it would judge).
    private var vo2maxCard: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            if NoopVisualStyle.skin == .forge {
                ForgeSectionHeading("Cardio development")
            } else {
                SectionHeader("Cardio development", overline: "Measured VO₂max")
            }
            NoopCard {
                VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                    // Without a measured VO₂max the evidence the page does have leads, and the missing value is a
                    // tip under it rather than the first thing read (design check 2026-12-02).
                    if NoopVisualStyle.skin == .forge, model.vo2display?.primary == nil {
                        evidenceRow
                        Divider().overlay(StrandPalette.hairline)
                        Label("No measured VO₂max yet. Enter a test result in your profile, or let Apple Watch measure it during outdoor walks and runs.",
                              systemImage: "lungs")
                            .font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let experimental = model.exerciseVO2max {
                            Divider().overlay(StrandPalette.hairline)
                            exerciseVO2maxRow(experimental)
                        }
                    } else {
                        classicVO2Content
                    }
                }
            }
        }
    }

    @ViewBuilder private var classicVO2Content: some View {
                    if let display = model.vo2display, let latest = display.primary {
                        HStack(alignment: .firstTextBaseline, spacing: NoopMetrics.space2) {
                            TrainingCountUp(value: shownVO2, decimals: 1)
                                .font(StrandFont.number(40, weight: .bold))
                                .foregroundStyle(StrandPalette.textPrimary)
                                .accessibilityLabel(Text(latest.value, format: .number.precision(.fractionLength(1))))
                                .task(id: latest.value) {
                                    if reduceMotion {
                                        shownVO2 = latest.value
                                    } else {
                                        withAnimation(StrandMotion.drawIn) { shownVO2 = latest.value }
                                    }
                                }
                            Text(verbatim: "ml/kg/min")
                                .font(StrandFont.caption)
                                .foregroundStyle(StrandPalette.textTertiary)
                            Spacer(minLength: NoopMetrics.space2)
                        }
                        if display.line.readings.count >= 2 {
                            VO2maxSparkline(readings: display.line.readings, color: StrandPalette.effortColor)
                        }
                        Text(vo2SourceText(latest))
                            .font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let apple = display.appleLatest {
                            Label(appleLatestText(apple), systemImage: "applewatch")
                                .font(StrandFont.caption)
                                .foregroundStyle(StrandPalette.textTertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        Text("No measured VO₂max yet. Enter a test result in your profile, or let Apple Watch measure it during outdoor walks and runs.")
                            .font(StrandFont.subhead)
                            .foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let experimental = model.exerciseVO2max {
                        Divider().overlay(StrandPalette.hairline)
                        exerciseVO2maxRow(experimental)
                    }
                    Divider().overlay(StrandPalette.hairline)
                    evidenceRow
    }

    /// The experimental instrument, labelled as one: its latest weekly value, what it rests on, the stated
    /// departure from the published method, and how it compares with Apple Watch so far.
    private func exerciseVO2maxRow(_ reading: TrainingLoadModel.ExerciseVO2maxReading) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: NoopMetrics.space2) {
                Image(systemName: "flask").foregroundStyle(StrandPalette.textTertiary).accessibilityHidden(true)
                Text("Training-based VO₂max (experimental)")
                    .font(StrandFont.subhead.weight(.semibold))
                    .foregroundStyle(StrandPalette.textPrimary)
            }
            if let latest = reading.weekly.last {
                let value = latest.value.formatted(.number.precision(.fractionLength(1)))
                Text("\(value) ml/kg/min in the week of \(StatusHistoryStrip.shortDate(latest.mondayKey)) · \(reading.sessionsUsed) of \(reading.sessionsOnFoot) sessions on foot usable")
                    .font(StrandFont.captionNumber)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("No usable session yet: a run above 8 km/h or a walk of 3–6 km/h, at least 20 minutes, with distance and a measured heart-rate trace.")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            gradeLine(reading.weekly.last)
                .font(StrandFont.caption)
                .foregroundStyle(StrandPalette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            // AI-26: the lab check behind keeping this out of AgeLess and the VO₂max goal.
            Text("A rough estimate: at walking pace it barely followed measured VO₂max in a lab check, and a pulse raised by medication or a meal reads as effort. AgeLess and goals do not use it.")
                .font(StrandFont.caption)
                .foregroundStyle(StrandPalette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            Text(validationText(reading.report))
                .font(StrandFont.caption)
                .foregroundStyle(StrandPalette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    /// Whether the latest week's sessions carried their measured climb (AI-25) or were counted as level.
    private func gradeLine(_ week: ExerciseVO2max.WeeklyEstimate?) -> Text {
        guard let week, week.sessionsWithGrade > 0 else {
            return Text("Grade assumed flat. Not used as performance evidence.")
        }
        if week.sessionsWithGrade == week.sessions {
            return Text("Measured climbs included. Not used as performance evidence.")
        }
        return Text("Measured climb in \(week.sessionsWithGrade) of \(week.sessions) sessions, the rest counted as flat. Not used as performance evidence.")
    }

    private func validationText(_ report: ExerciseVO2max.ValidationReport) -> String {
        let needed = ExerciseVO2max.validationMinimumPairs
        guard report.pairs >= needed, let mae = report.meanAbsoluteError else {
            return String(localized: "Compared with Apple Watch: \(report.pairs) of \(needed) week pairs needed.")
        }
        let error = mae.formatted(.number.precision(.fractionLength(1)))
        let agreement = Int(((report.directionAgreement ?? 0) * 100).rounded())
        return report.passes
            ? String(localized: "Compared with Apple Watch over \(report.pairs) weeks: \(error) ml/kg/min apart on average, direction agrees \(agreement) %. Meets the rule fixed in advance.")
            : String(localized: "Compared with Apple Watch over \(report.pairs) weeks: \(error) ml/kg/min apart on average, direction agrees \(agreement) %. Does not meet the rule fixed in advance.")
    }

    /// What the cardio verdict rests on, in one line: its direction and where it came from.
    private var evidenceRow: some View {
        let evidence = model.cardioEvidence
        let direction = evidence?.evidence ?? LaneEvidence.none
        let color: Color
        let symbol: String
        switch direction {
        case .rising: color = StrandPalette.statusPositive; symbol = "arrow.up.right"
        case .falling: color = StrandPalette.statusCritical; symbol = "arrow.down.right"
        case .unclear: color = StrandPalette.textSecondary; symbol = "minus"
        case .none: color = StrandPalette.textTertiary; symbol = "hourglass"
        }
        let forge = NoopVisualStyle.skin == .forge
        return HStack(alignment: .top, spacing: NoopMetrics.space3) {
            if forge {
                Image(systemName: symbol)
                    .font(StrandFont.headline)
                    .foregroundStyle(color)
                    .frame(width: 28)
                    .accessibilityHidden(true)
            } else {
                StatusBadge(symbol: symbol, color: color, size: 26)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(forge ? String(localized: "What your heart shows") : String(localized: "Performance evidence"))
                    .font(StrandFont.subhead.weight(.semibold))
                    .foregroundStyle(StrandPalette.textPrimary)
                Text(evidenceText(evidence))
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func evidenceText(_ evidence: CardioEvidenceReading?) -> String {
        let direction: String
        switch evidence?.evidence ?? LaneEvidence.none {
        case .rising: direction = String(localized: "improving")
        case .falling: direction = String(localized: "declining")
        case .unclear: direction = String(localized: "no clear direction")
        case .none: direction = ""
        }
        switch evidence?.source {
        case .appleVO2max:
            return String(localized: "Measured VO₂max from Apple Watch: \(direction).")
        case .heartRateEfficiency:
            // In words, without the method's name (plain language, design check 2026-12-02).
            let sport = evidence?.efficiency.map { WorkoutSource.localizedDisplaySport($0.sport) } ?? ""
            switch evidence?.evidence ?? LaneEvidence.none {
            case .rising:
                return String(localized: "\(sport): your heart now beats less often per kilometre than it used to.")
            case .falling:
                return String(localized: "\(sport): your heart now beats more often per kilometre than it used to.")
            case .unclear, .none:
                return String(localized: "\(sport): your heart beats about as often per kilometre as before.")
            }
        case .some(.none), nil:
            return String(localized: "No performance evidence yet: a fresh Apple Watch VO₂max, or at least four endurance sessions with distance and heart rate. Until then the statement only describes the load.")
        }
    }

    /// "Apple Watch last: 41.2 · 5 weeks ago" — the date is what keeps an old reading from passing as today's.
    private func appleLatestText(_ reading: VO2maxReading) -> String {
        let value = reading.value.formatted(.number.precision(.fractionLength(1)))
        return String(localized: "Apple Watch last measured \(value) on \(StatusHistoryStrip.shortDate(reading.day))")
    }

    /// Where the measured headline came from (`MeasuredVO2`); NOOP's estimate never heads this card.
    private func vo2SourceText(_ latest: VO2maxReading) -> String {
        switch latest.segment {
        case MeasuredVO2.manualSegment:
            return String(localized: "Entered by you from a test, on \(StatusHistoryStrip.shortDate(latest.day)).")
        case MeasuredVO2.healthConnectSegment:
            return String(localized: "Measured by another device, on \(StatusHistoryStrip.shortDate(latest.day)).")
        default:
            // No word on how a watch compares with a lab test until a source backs it (`MeasuredVO2.watchNoteVerified`).
            return String(localized: "Measured by Apple Watch during outdoor walks and runs, on \(StatusHistoryStrip.shortDate(latest.day)).")
        }
    }

    // MARK: - Session lane and coverage

    private var sessionCard: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            if NoopVisualStyle.skin != .forge { SectionHeader("Session load", overline: "Your own rating") }
            laneCard(icon: "person.fill.checkmark", title: "Session load", lane: model.session,
                     value: sessionText,
                     tint: NoopVisualStyle.skin == .forge ? StrandPalette.forgeTrainingAccent : StrandPalette.metricCyan,
                     coverage: sessionCoverage)
        }
    }

    /// Two things the seven-day mean throws away on purpose: how the week was DISTRIBUTED, and how it
    /// compares with the week before rather than with a 28-day baseline.
    ///
    /// Neither is a verdict, and the card says so in as many words. Monotony and strain (Foster 1998)
    /// describe a week's shape — 600 units in one session is not 100 units on six days — and week over
    /// week is the comparison a training plan is actually written in: no threshold to look up, and no
    /// overlap between the two windows it compares, which the load ratio cannot say of itself.
    @ViewBuilder private var shapeCard: some View {
        if hasShapeData, NoopVisualStyle.skin == .forge {
            forgeShapeCard
        } else if hasShapeData {
            VStack(alignment: .leading, spacing: NoopMetrics.gap) {
                SectionHeader("Shape of the week", overline: "Spread and ramp")
                NoopCard {
                    VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                        shapeRow(symbol: "figure.strengthtraining.traditional", title: "Strength",
                                 lane: model.strength)
                        Divider().overlay(StrandPalette.hairline)
                        shapeRow(symbol: "heart.fill", title: "Cardiovascular", lane: model.cardio)
                        Text("Monotony is how evenly the week was spread — higher means flatter, much the same load every day. Strain is the week's total multiplied by it. Both describe the shape of a week; neither judges it.")
                            .font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    /// The week's shape in everyday words (design check 2026-12-02): the change against last week and whether
    /// the week had easier days, with monotony and strain as figures behind the info symbol only.
    private var forgeShapeCard: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            ForgeSectionHeading("Shape of the week")
            NoopCard {
                VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                    ForgeTileRow(symbol: TrainingLane.strength.symbol, tint: TrainingLane.strength.color,
                                 title: TrainingLane.strength.title, subtitle: plainShapeText(model.strength)) {
                        EmptyView()
                    }
                    Divider().overlay(StrandPalette.hairline)
                    ForgeTileRow(symbol: TrainingLane.cardio.symbol, tint: TrainingLane.cardio.color,
                                 title: TrainingLane.cardio.title, subtitle: plainShapeText(model.cardio)) {
                        EmptyView()
                    }
                }
            }
        }
    }

    /// "50 % less than last week. Easier days in between." One sentence per fact, no figure without a unit.
    private func plainShapeText(_ lane: TrainingLoadModel.Lane?) -> String {
        guard let lane else { return String(localized: "Nothing recorded yet") }
        var parts: [String] = []
        if let ramp = lane.weekOverWeek {
            let percent = Int(abs(ramp).rounded())
            if percent < 5 {
                parts.append(String(localized: "About as much as last week."))
            } else if ramp > 0 {
                parts.append(String(localized: "\(percent) % more than last week."))
            } else {
                parts.append(String(localized: "\(percent) % less than last week."))
            }
        }
        if let shape = lane.distribution {
            parts.append(shape.monotony >= ReadinessEngine.monotonyWatchThreshold
                         ? String(localized: "Almost the same load every day, few easier days.")
                         : String(localized: "Spread with easier days in between."))
        }
        return parts.isEmpty
            ? String(localized: "Not enough known days yet to describe this week's shape")
            : parts.joined(separator: " ")
    }

    /// The method and the figures, for whoever wants them.
    private var shapeExplainer: String {
        var text = String(localized: "How evenly the week's load fell across its days. Training science calls this monotony: the daily average divided by how much the days differ. From 2 on, almost every day carries the same load and easier days are missing. Strain is the week's total multiplied by monotony. Neither judges the week.")
        for (title, lane) in [(TrainingLane.strength.title, model.strength), (TrainingLane.cardio.title, model.cardio)] {
            if let shape = lane?.distribution {
                let monotony = String(format: "%.1f", shape.monotony)
                let strain = String(format: "%.0f", shape.strain)
                text += "\n\n" + String(localized: "\(title): monotony \(monotony), strain \(strain).")
            }
        }
        return text
    }

    private var hasShapeData: Bool {
        [model.strength, model.cardio].contains { $0?.distribution != nil || $0?.weekOverWeek != nil }
    }

    private func shapeRow(symbol: String, title: LocalizedStringKey,
                          lane: TrainingLoadModel.Lane?) -> some View {
        HStack(alignment: .top, spacing: NoopMetrics.space3) {
            StatusBadge(symbol: symbol, color: lane?.reading?.band?.color ?? StrandPalette.textTertiary,
                        size: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(StrandFont.subhead.weight(.semibold))
                    .foregroundStyle(StrandPalette.textPrimary)
                Text(shapeText(lane))
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func shapeText(_ lane: TrainingLoadModel.Lane?) -> String {
        guard let lane else { return String(localized: "Nothing recorded yet") }
        var parts: [String] = []
        if let ramp = lane.weekOverWeek {
            parts.append(String(localized: "\(signedPercent(ramp)) against last week"))
        }
        if let shape = lane.distribution {
            let monotony = String(format: "%.1f", shape.monotony)
            let strain = String(format: "%.0f", shape.strain)
            parts.append(String(localized: "Monotony \(monotony) · Strain \(strain)"))
        }
        return parts.isEmpty
            ? String(localized: "Not enough known days yet to describe this week's shape")
            : parts.joined(separator: " · ")
    }

    private var basisRows: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space3) {
            basisRow(symbol: "figure.strengthtraining.traditional", share: coverageShare(model.strength),
                     text: strengthCoverage(model.strength))
            Divider().overlay(StrandPalette.hairline)
            basisRow(symbol: "heart.fill", share: coverageShare(model.cardio),
                     text: cardioCoverage(model.cardio))
        }
    }

    /// The measured share of a lane's figure, nil when there is nothing to measure.
    private func coverageShare(_ lane: TrainingLoadModel.Lane?) -> Double? {
        guard let lane, lane.possibleCount > 0 else { return nil }
        return Double(lane.measuredCount) / Double(lane.possibleCount)
    }

    private func basisRow(symbol: String, share: Double?, text: String) -> some View {
        let color = share.map { $0 >= TrainingLoad.trustedRatedShare ? StrandPalette.statusPositive
                                                                      : StrandPalette.statusWarning }
            ?? StrandPalette.textTertiary
        return HStack(alignment: .center, spacing: NoopMetrics.space3) {
            CoverageRing(fraction: share ?? 0, color: color, symbol: symbol)
            Text(text)
                .font(StrandFont.subhead)
                .foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func laneCard(icon: String, title: LocalizedStringKey, lane: TrainingLoadModel.Lane?,
                          value: @escaping (TrainingLoadModel.Lane?) -> String, tint: Color,
                          coverage: @escaping (TrainingLoadModel.Lane?) -> String) -> some View {
        // An untinted card in the new design, the colour left to the symbol (design round 2026-12-05).
        NoopCard(tint: NoopVisualStyle.skin == .forge ? nil : tint) {
            VStack(alignment: .leading, spacing: NoopMetrics.space2) {
                HStack {
                    Image(systemName: icon).foregroundStyle(tint).accessibilityHidden(true)
                    Text(title).font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                    Spacer()
                    if let trend = lane?.trend {
                        Text(signedPercent(trend.percentChange))
                            .font(StrandFont.number(18))
                            .foregroundStyle(abs(trend.percentChange) < 15 || NoopVisualStyle.skin == .forge
                                             ? StrandPalette.textSecondary : StrandPalette.metricCyan)
                    }
                }
                Text(value(lane))
                    .font(StrandFont.number(28))
                    .foregroundStyle(StrandPalette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                Text(lane?.trend.map { comparisonText($0.percentChange) }
                     ?? String(localized: "Needs two weeks of measured history"))
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textSecondary)
                Text(coverage(lane))
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Legend and method

    private var methodRows: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space3) {
            // The lane titles, not bare "Strength/Cardio/Session": the method rows explain the three
            // cards above and have to name them the same way in every language.
            methodRow("Strength load", "Working sets weighted by proximity to failure. Tonnage remains a training statistic, not the load.")
            Divider().overlay(StrandPalette.hairline)
            methodRow("Cardiovascular load", "Every minute counts by how far into your heart-rate reserve it went, rising steeply towards the top, with the resting heart rate of that week and a coefficient for your profile. NOOP band data wins; workout-associated Health data fills only when the band trace is incomplete.")
            Divider().overlay(StrandPalette.hairline)
            methodRow("Session load", "Your whole-session RPE × duration. Add it from any workout detail; missing ratings are never guessed.")
            Divider().overlay(StrandPalette.hairline)
            methodRow("How comparison works", "NOOP compares the last 7 days with an earlier, non-overlapping baseline: through today once you have trained today, through yesterday before that. A day whose training could not be measured leaves both windows while at least 5 of the 7 days and three quarters of the baseline are known; otherwise there is no comparison. For the first eight weeks, below usual starts under −25 % and well above over +44 % — Polar's thresholds on these windows — with usual up to +15 %; after that your own robust weekly variation sets the range, with well above starting between +15 % and +44 % and below usual no earlier than −10 %. A band changes only once the change clears its edge by 5 points. With fewer than 3 sessions in the baseline there is no band, and a baseline under the WHO weekly minimum reads at most above usual.")
            Divider().overlay(StrandPalette.hairline)
            methodRow("Load and adaptation", "Relative load is descriptive. A verdict such as productive, maintaining or unproductive needs a clear performance trend: estimated one-rep max for strength or VO₂max within one consistent measurement method for cardiovascular training. Without one, the statement only describes the load.")
            Divider().overlay(StrandPalette.hairline)
            if model.hrmaxMismatchCount > 0 {
                Divider().overlay(StrandPalette.hairline)
                recomputeHistoryRow
            }
            Divider().overlay(StrandPalette.hairline)
            methodRow("Sources", "Edwards 1993 · Banister 1991 · Foster 2001 · Mujika & Padilla 2000 · Bosquet et al. 2013 · Meeusen et al. 2013 · WHO 2020 · Polar Training Load Pro 2025 · Pelland et al. 2024 · Robinson et al. 2024")
        }
    }

    /// Offered only when stored loads were priced with another HR maximum: a changed profile never
    /// rewrites history on its own, and this is the one deliberate way to do it.
    private var recomputeHistoryRow: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            Text("Recalculate cardio history")
                .font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
            Text("\(model.hrmaxMismatchCount) stored sessions were priced with a different maximum heart rate. Recalculating uses your current one wherever the heart rate is still stored; sessions whose heart rate is gone keep their load.")
                .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                confirmRecompute = true
            } label: {
                if model.recomputingHistory {
                    ProgressView()
                } else {
                    Text("Recalculate")
                }
            }
            .buttonStyle(.bordered)
            .disabled(model.recomputingHistory)
            .confirmationDialog("Recalculate cardio history", isPresented: $confirmRecompute, titleVisibility: .visible) {
                Button("Recalculate") { Task { await model.recomputeHistory(repo: repo) } }
                Button("Cancel", role: .cancel) {}
            }
        }
    }

    private func methodRow(_ title: LocalizedStringKey, _ detail: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
            Text(detail).font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Formatting

    private func signedPercent(_ value: Double) -> String {
        let magnitude = Int(abs(value).rounded())
        // A change that rounds to zero has no direction; "+0 %" or "−0 %" would imply one.
        guard magnitude > 0 else { return "0 %" }
        return "\(value > 0 ? "+" : "−")\(magnitude) %"
    }

    private func comparisonText(_ value: Double) -> String {
        if value >= 15 { return String(localized: "Above your usual") }
        if value <= -15 { return String(localized: "Below your usual") }
        return String(localized: "About your usual")
    }

    private func weightedSetText(_ lane: TrainingLoadModel.Lane) -> String {
        let number = lane.sevenDayTotal.formatted(.number.precision(.fractionLength(1)))
        return String(localized: "\(number) weighted sets")
    }

    private func effortText(_ lane: TrainingLoadModel.Lane) -> String {
        let total = Int(lane.sevenDayTotal.rounded())
        return String(localized: "\(total) TRIMP")
    }

    private func sessionText(_ lane: TrainingLoadModel.Lane?) -> String {
        guard let lane, lane.measuredCount > 0 else { return "—" }
        return String(localized: "\(Int(lane.sevenDayTotal.rounded())) AU")
    }

    /// How much of the effort weighting is measured rather than the unrated default. Counted, not a
    /// percentage, so a share that rests on a handful of sets reads as a handful of sets.
    private func strengthCoverage(_ lane: TrainingLoadModel.Lane?) -> String {
        guard let lane, lane.possibleCount > 0 else {
            return String(localized: "No working sets in the last 7 days")
        }
        let rated = lane.measuredCount
        let total = lane.possibleCount
        if rated == total {
            return String(localized: "All \(total) working sets in the last 7 days carry an RPE")
        }
        if Double(rated) / Double(total) < TrainingLoad.trustedRatedShare {
            return String(localized: "Only \(rated) of \(total) working sets in the last 7 days carry an RPE, so most of the weighting is estimated")
        }
        return String(localized: "\(rated) of \(total) working sets in the last 7 days carry an RPE; the rest use your recent median when available")
    }

    private func cardioCoverage(_ lane: TrainingLoadModel.Lane?) -> String {
        guard let lane, lane.possibleCount > 0 else { return String(localized: "No cardiovascular sessions yet") }
        if lane.measuredCount < lane.possibleCount {
            return String(localized: "\(lane.measuredCount) of \(lane.possibleCount) sessions fully measured; partial days do not enter your comparison")
        }
        return String(localized: "All \(lane.possibleCount) sessions have enough heart-rate data")
    }

    /// The rating quota on the tile itself: how much of the week the figure rests on.
    private var sessionQuota: String? {
        guard let lane = model.session, lane.possibleCount > 0 else { return nil }
        return String(localized: "\(lane.measuredCount) of \(lane.possibleCount) sessions rated")
    }

    private func sessionCoverage(_ lane: TrainingLoadModel.Lane?) -> String {
        guard let lane, lane.possibleCount > 0 else { return String(localized: "Open a workout to add your first session rating") }
        return String(localized: "\(lane.measuredCount) of \(lane.possibleCount) sessions rated in the last 7 days")
    }
}

/// The scale under a lane's bar: "Less" and "More" at its ends, "Usual" under the middle of the usual range, so the
/// hatched band names itself (design round 2026-12-02, third pass).
struct LaneScaleLabels: View {
    /// The middle of the usual range as a 0…1 share of the bar.
    let usualCentre: Double

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            // Kept clear of the end labels so the three never overlap on a narrow phone.
            let x = min(max(width * usualCentre, width * 0.3), width * 0.78)
            ZStack(alignment: .topLeading) {
                Text("Less").frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                Text("More").frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                Text("Usual level (chart line)")
                    .fixedSize()
                    .position(x: x, y: geo.size.height / 2)
            }
        }
        .font(StrandFont.caption)
        .foregroundStyle(StrandPalette.textTertiary)
        .frame(height: 16)
    }
}
