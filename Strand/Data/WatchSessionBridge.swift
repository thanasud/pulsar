#if os(iOS)
import Foundation
import Combine
import WatchConnectivity
import StrandAnalytics
import StrandCore
import StrandDesign
import StrandTraining
import StrandWatchLink
import WhoopStore   // DailyMetric (the anchor row's recovery / strain / sleep fields)

/// The PHONE side of the watch link. The iPhone is the brain: it computes Charge / Effort / Rest and every
/// other value, and the watch draws them. This bridge gathers what the phone has ALREADY computed into one
/// `WatchStateBundle` (Packages/StrandWatchLink) and pushes it to the watch; it stores the wearer's watch
/// entries through the phone's own write paths and acknowledges them; it sends the training pack and, with
/// the wearer's consent, small exercise animations as files; and it stores workouts finished on the watch.
///
/// Transport:
/// - `updateApplicationContext` (latest state, no queue) carries the bundle under `WatchLinkKey.bundle`,
///   beside the legacy `WatchScoreSnapshot` key and the strength companion key, so an older watch app
///   keeps working off the same context.
/// - `transferUserInfo` carries acks (queued, survives the watch being away).
/// - `transferFile` carries the training pack, the media items and their manifest.
///
/// Nothing here computes a score. Every number comes from a builder the phone's own screens and widgets
/// use: the score snapshot from `buildSnapshot`, the fitness and goal payloads as the widget publishers
/// stored them in the App Group, the Sleep tab's model for last night, the Charge breakdown's drivers.
/// A value without a clean existing source is left nil, and the watch shows "needs more data" for it.
@MainActor
final class WatchSessionBridge: NSObject, ObservableObject {

    /// The most recent snapshot built + sent, surfaced for debug / a Settings "watch sync" readout.
    @Published private(set) var lastSent: WatchScoreSnapshot?
    /// The most recent bundle actually handed to WatchConnectivity.
    @Published private(set) var lastBundle: WatchStateBundle?
    /// Whether a paired watch with the NOOP app is reachable right now. Application context still queues
    /// for delivery when the watch is briefly away, so this is informational, not a gate on sending.
    @Published private(set) var isWatchReachable = false
    /// Whether an Apple Watch is paired with this iPhone, so Settings shows the Apple Watch page only
    /// to someone who has one.
    @Published private(set) var hasPairedWatch = false
    /// NOOP's watch app is installed on the paired watch (`WCSession.isWatchAppInstalled`).
    @Published private(set) var isWatchAppInstalled = false
    /// The session has activated once, so `hasPairedWatch` and `isWatchAppInstalled` are known facts.
    @Published private(set) var watchStateKnown = false

    /// An unchanged bundle is sent again at most this often (so the watch's "as of" age stays honest);
    /// a bundle whose content changed goes at once. Application context is not budgeted like complication
    /// transfers, and identical contexts are coalesced by the system anyway.
    static let minPushInterval: TimeInterval = 5 * 60
    /// How often the training pack is rebuilt to look for a new revision, unless a push is forced.
    static let packCheckInterval: TimeInterval = 5 * 60
    /// How long today's journal page is reused before being read again (a write from the watch clears it).
    static let journalCacheInterval: TimeInterval = 30 * 60
    /// The watch lists at most this many journal questions.
    static let maxJournalQuestions = 40

    private let session: WCSession?
    private var strengthWorkoutState: StrengthWorkoutCompanionState?
    private let applier = WatchWriteApplier()
    /// Which watch workouts are stored already. A file whose ack got lost comes again; storing it again would undo
    /// what the wearer has corrected here since, or bring back a workout they deleted.
    private let workoutIntake = WatchSessionBridge.makeWorkoutIntake()
    /// Whether the Health import runs here, so a workout the watch saved to Health arrives by itself.
    var importsHealthWorkouts: () -> Bool = { false }
    /// The Sleep tab's own presentation cache, so last night is the night the Sleep tab shows.
    private let sleepPresentation = SleepPresentationStore()

    private var lastPushedAt: Date?
    /// The last sent bundle with its ticking parts blanked (`comparable`), for the change gate.
    private var lastComparable: WatchStateBundle?
    private var pushInFlight = false
    private var queuedPush = false
    private var queuedForce = false

    private var packCheckedAt: Date?
    private var lastPack: WatchTrainingPackBuilder.Output?
    private var journalCache: (at: Date, page: JournalBook.DayPage)?
    private var mediaJob: Task<Void, Never>?
    private var lastMediaInputs: String?
    private var cancellables: Set<AnyCancellable> = []
    private var observing = false

    // UserDefaults keys for what has been sent, so a relaunch does not resend unchanged files.
    private static let sentPackRevisionKey = "noop.watch.sentPackRevision"
    private static let sentMediaRevisionKey = "noop.watch.sentMediaRevision"
    private static let sentMediaNamesKey = "noop.watch.sentMediaNames"
    /// The manifest revision recorded once the "media withdrawn" manifest went out.
    private static let mediaDisabledRevision = "disabled"

    override init() {
        // WCSession is only meaningful where the framework is supported (a real device, not every
        // simulator combination). When unsupported we keep a live object that simply no-ops every send,
        // so callers never need to branch.
        self.session = WCSession.isSupported() ? WCSession.default : nil
        super.init()
    }

    /// Activate the session. Safe to call more than once (WCSession ignores a redundant activate). The
    /// app calls this once at startup, alongside the other session-scoped services.
    func activate() {
        guard let session else { return }
        session.delegate = self
        if session.activationState != .activated {
            session.activate()
        }
        observeIfNeeded()
    }

    /// Phone-side entries that never bump `refreshSeq` (water, caffeine) and the media consent switch
    /// reach the watch through these, the same way they reach Today's cards.
    private func observeIfNeeded() {
        guard !observing, let model = AppModel.shared else { return }
        observing = true
        model.repo.$hydrationSeq.dropFirst()
            .merge(with: CaffeineLogStore.shared.$intakes.dropFirst().map { _ in 0 })
            .debounce(for: .seconds(2), scheduler: RunLoop.main)
            .sink { [weak self, weak model] _ in
                guard let self, let model else { return }
                Task { @MainActor in await self.pushLatest(from: model) }
            }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: WatchWorkoutPrefs.changedNotification)
            .debounce(for: .seconds(1), scheduler: RunLoop.main)
            .sink { [weak self, weak model] _ in
                guard let self, let model else { return }
                Task { @MainActor in await self.pushLatest(from: model, force: true) }
            }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: WatchMediaPrefs.changedNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self, weak model] _ in
                guard let self, let model else { return }
                Task { @MainActor in
                    self.lastMediaInputs = nil
                    await self.pushLatest(from: model, force: true)
                }
            }
            .store(in: &cancellables)
    }

    // MARK: - Live heart rate (WatchLiveHeartRateLink)

    /// Repeats the phone's request for the watch's heart rate. Dropped when the watch app is not reachable:
    /// a request that arrives late asks for nothing, and the watch's own timeout covers a gap.
    func sendLiveHeartRateKeepAlive(workout: Bool) {
        guard let session, session.activationState == .activated, session.isPaired, session.isReachable else { return }
        session.sendMessage([WatchLiveHeartRateLink.keepAliveKey: workout], replyHandler: nil, errorHandler: nil)
    }

    /// Nothing on the phone wants the heart rate any more. When the watch is out of reach the message is
    /// lost and the watch ends the session after `WatchLiveHeartRateLink.keepAliveTimeout` on its own.
    func sendLiveHeartRateStop(save: Bool) {
        guard let session, session.activationState == .activated, session.isPaired, session.isReachable else { return }
        session.sendMessage([WatchLiveHeartRateLink.stopKey: save], replyHandler: nil, errorHandler: nil)
    }

    func sendStrengthWorkoutState(_ state: StrengthWorkoutCompanionState?) {
        // How a session ended stays until the next one runs: a watch out of reach has not read it yet.
        if state == nil, let last = strengthWorkoutState, !last.isRunning { return }
        strengthWorkoutState = state
        guard let session, session.activationState == .activated else { return }
        var context = session.applicationContext
        if let state, let data = try? JSONEncoder().encode(state) {
            context[StrengthWorkoutCompanionState.contextKey] = data
        } else {
            context.removeValue(forKey: StrengthWorkoutCompanionState.contextKey)
        }
        try? session.updateApplicationContext(context)
    }

    // MARK: - Pushing the state

    /// Build the bundle off `model` and push it. The entrypoint the iOS app calls from the SAME refreshes
    /// that republish the Home-screen widget (scenePhase active, after a Health sync, on a refreshSeq
    /// bump), so the wrist updates in lockstep with the widget. Self-gated: an unchanged bundle goes at
    /// most every `minPushInterval`; `force` (after applying watch entries, on the watch's request) skips
    /// the spacing and rebuilds the training pack. Calls that arrive while a build runs are folded into
    /// one more build afterwards.
    func pushLatest(from model: AppModel, force: Bool = false) async {
        if pushInFlight {
            queuedPush = true
            queuedForce = queuedForce || force
            return
        }
        pushInFlight = true
        var nextForce = force
        repeat {
            queuedPush = false
            await pushOnce(from: model, force: nextForce)
            nextForce = queuedForce
            queuedForce = false
        } while queuedPush
        pushInFlight = false
    }

    /// Alias kept for callers that read better with "send".
    func sendLatest(from model: AppModel) async {
        await pushLatest(from: model)
    }

    private func pushOnce(from model: AppModel, force: Bool) async {
        let now = Date()
        let scores = await Self.buildScores(from: model, now: now)
        // A cold launch races the first repo refresh: `days` is still empty and every score nil. Pushing
        // then would stomp the watch's last REAL data with the empty state, so wait for the repository.
        let snap = scores.snapshot
        let contentless = snap.scoreDay == nil && snap.charge == nil && snap.effort == nil
            && snap.rest == nil && snap.sleepSummary.isEmpty
        if contentless && !model.repo.loaded { return }

        // Without NOOP on a paired watch nothing leaves the phone, so the bundle and the training pack are not built
        // either: they were, on every refresh, because a push that sends nothing never starts its spacing. The scores
        // still go to the shared group. Installing the watch app pushes with `force` and builds everything.
        guard let session, session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else {
            mirror(snap)
            return
        }

        await checkTrainingPack(model: model, now: now, force: force)
        let bundle = await buildBundle(model: model, scores: scores, now: now)
        let comparable = Self.comparable(bundle)
        let changed = comparable != lastComparable
        if !force, !changed, let at = lastPushedAt, now.timeIntervalSince(at) < Self.minPushInterval { return }
        guard send(bundle, snapshot: snap, comparable: comparable) else { return }
        lastPushedAt = now
        lastComparable = comparable
    }

    /// Hands the bundle (and the legacy snapshot) to WatchConnectivity. False when nothing was sent, so
    /// the gate state is not advanced by a push that never left the phone.
    /// The key the watch reads its wake window under (`WatchSmartAlarm.messageKey` on the watch).
    static let watchAlarmKey = "smartAlarmWindow"

    /// The next alarm as a window for the watch, only while the Apple Watch is the active device: a strap
    /// wearer's alarm buzzes on the strap, and one alarm must not ring twice. Resolved through the same
    /// `NextStrapAlarm.date` the Alarms screen and Today read, "Use the phone's alarm" included.
    private func watchWakeWindow(now: Date = Date()) -> [Double]? {
        guard let model = AppModel.shared,
              model.deviceRegistry?.activeDeviceId == HealthPlatformDevice.appleWatch else { return nil }
        return NextStrapAlarm.watchWindow(fire: NextStrapAlarm.date(
            enabled: model.behavior.smartAlarmEnabled, willArm: true,
            minutes: model.behavior.smartAlarmMinutes, weekdays: model.behavior.smartAlarmWeekdays,
            overrides: WindDownNudge.perDayWakeOverrides,
            followsPhone: followsPhoneAlarm(model), phoneAlarmEpoch: model.behavior.phoneAlarmEpoch, from: now))
    }

    /// "Use the phone's alarm", as the Alarms screen reads it, so the watch rings when the screen says it will.
    private func followsPhoneAlarm(_ model: AppModel) -> Bool {
        #if os(iOS)
        model.behavior.smartAlarmFollowsPhone
        #else
        false
        #endif
    }

    /// The scores in the shared group, which the phone's own widgets and a cold start read, watch or not.
    private func mirror(_ snap: WatchScoreSnapshot) {
        lastSent = snap
        snap.save()
        UserDefaults(suiteName: WatchScoreSnapshot.appGroupId)?
            .set(ForgeDesignPrefs.isEnabled(), forKey: WatchScoreSnapshot.forgeDesignKey)
    }

    @discardableResult
    private func send(_ bundle: WatchStateBundle, snapshot snap: WatchScoreSnapshot,
                      comparable: WatchStateBundle) -> Bool {
        mirror(snap)
        let forgeDesign = ForgeDesignPrefs.isEnabled()

        guard let session, session.activationState == .activated else { return false }
        isWatchReachable = session.isReachable
        guard session.isPaired, session.isWatchAppInstalled else { return false }
        do {
            let bundleData = try bundle.encodedWithinBudget()
            var context = session.applicationContext
            context[WatchLinkKey.bundle] = bundleData
            context[WatchScoreSnapshot.contextKey] = try JSONEncoder().encode(snap)
            context[WatchScoreSnapshot.forgeDesignKey] = forgeDesign
            // Said before the session was activated, it never reached the context (`sendStrengthWorkoutState`).
            if let state = strengthWorkoutState, let data = try? JSONEncoder().encode(state) {
                context[StrengthWorkoutCompanionState.contextKey] = data
            }
            // The watch alarm (`WatchSmartAlarm` on the watch) for a wearer whose active device is the watch.
            if let window = watchWakeWindow() {
                context[Self.watchAlarmKey] = window
            } else {
                context.removeValue(forKey: Self.watchAlarmKey)
            }
            try session.updateApplicationContext(context)
            // The complication budget (~50 a day) is spent only when something a complication draws moved.
            if session.isComplicationEnabled,
               comparable.headlineDiffers(from: lastComparable),
               session.remainingComplicationUserInfoTransfers > 0 {
                _ = session.transferCurrentComplicationUserInfo([WatchLinkKey.bundle: bundleData])
            }
            lastBundle = bundle
            return true
        } catch {
            // Non-fatal: the next refresh tries again.
            return false
        }
    }

    /// The bundle with the parts that tick on their own blanked: build time, the snapshot's `asOf` and
    /// live heart rate, the widget payloads' `updated` stamps, the heart-rate trace and the decaying
    /// caffeine. What is left changes only when a value the wearer would notice changes.
    static func comparable(_ bundle: WatchStateBundle) -> WatchStateBundle {
        var c = bundle
        let epoch = Date(timeIntervalSince1970: 0)
        c.generatedAt = epoch
        c.hrTrace = nil
        c.caffeine?.activeMg = nil
        if let data = c.scoreSnapshot, var s = try? JSONDecoder().decode(WatchScoreSnapshot.self, from: data) {
            s.asOf = epoch
            s.hr = nil
            c.scoreSnapshot = try? JSONEncoder().encode(s)
        }
        if let data = c.fitness, var f = try? JSONDecoder().decode(FitnessWidgetSnapshot.self, from: data) {
            f.updated = epoch
            c.fitness = try? JSONEncoder().encode(f)
        }
        if let data = c.goals, var g = try? JSONDecoder().decode(GoalWidgetSnapshot.self, from: data) {
            g.updated = epoch
            c.goals = try? JSONEncoder().encode(g)
        }
        return c
    }

    // MARK: - Scores (the legacy snapshot, shared with the bundle)

    struct Scores {
        let snapshot: WatchScoreSnapshot
        /// The night Charge describes: the carried one, else today's own row (Today's "What shaped it" row).
        let anchor: DailyMetric?
        /// Today's Rest, as the snapshot carries it.
        let restScore: Double?
        /// Rest by day, for the trend strip.
        let restByDay: [String: Double]
    }

    /// The legacy snapshot alone, for callers that only want the scores.
    static func buildSnapshot(from model: AppModel) async -> WatchScoreSnapshot {
        await buildScores(from: model, now: Date()).snapshot
    }

    /// Build the scores off the app state. Pure read; no side effects.
    static func buildScores(from model: AppModel, now: Date) async -> Scores {
        // The three rings are Today's own (`TodaySnapshot`), the block the Today page and the home screen widget
        // read, so the wrist cannot show another Charge, Rest or Effort than the phone: a carried Charge only by
        // Today's rule (never from before a recalibration), the calibrating state where Today says Calibrating,
        // Today's Rest and Today's Effort with its live figure. `anchor` is the night Charge describes, the row
        // Today's own "What shaped it" rows read (the carried night, else today's), for the drivers and resting HR.
        let days = model.repo.days
        let rings = await TodaySnapshot.read(repo: model.repo, now: now)
        let day = rings.carriedRow(in: days) ?? rings.todayRow
        let restScore = rings.rest
        // Rest by day for the trend strip, merged imported and on-device as Today's series.
        var restByDay: [String: Double] = [:]
        if !days.isEmpty {
            let restSeries = await model.repo.exploreSeries(key: "sleep_performance", source: Repository.whoopSource)
            restByDay = Dictionary(restSeries.map { ($0.day, $0.value) }, uniquingKeysWith: { _, last in last })
        }

        // The honesty rule: "no number" is calibrating only when there is some day data to calibrate FROM. With no
        // day at all the flags stay false and the watch shows its neutral "open NOOP on your iPhone" state instead.
        let hasAnyDay = rings.metricRow != nil
        let charge = rings.charge.pct
        let chargeCalibrating: Bool = { if case .calibrating = rings.charge { return true } else { return false } }()
        let effort = rings.effort(live: await LiveEffort.today(repo: model.repo, profile: model.profile, now: now))
        let rest = restScore

        let snap = WatchScoreSnapshot(
            charge: charge,
            chargeCalibrating: chargeCalibrating,
            effort: effort,
            effortCalibrating: hasAnyDay && effort == nil,
            rest: rest,
            restCalibrating: hasAnyDay && rest == nil,
            // The one live resolver (`LiveHeartRateHub`): a strap or a streaming watch, never an old Health figure.
            hr: model.liveHeartRate.live?.bpm,
            sleepSummary: sleepSummary(for: rings.metricRow),
            asOf: now,
            // The day the rings are ABOUT, the day Today shows them for, so the watch labels recency by it.
            scoreDay: hasAnyDay ? (rings.todayRow?.day ?? rings.logicalKey) : nil,
            goals: Self.watchGoals(),
            effortShown: effort.flatMap { stored in
                UnitPrefs.currentEffortScale() == .whoop
                    ? String(format: "%.1f", UnitFormatter.effortValue(stored, scale: .whoop)) : nil
            }
        )
        return Scores(snapshot: snap, anchor: day, restScore: restScore, restByDay: restByDay)
    }

    /// Whether the headline content of `next` differs from `last` (scores with their calibrating flags,
    /// the sleep line, the day, the goals). `hr` and `asOf` are not headline.
    static func headlineChanged(from last: WatchScoreSnapshot?, to next: WatchScoreSnapshot) -> Bool {
        guard let last else { return true }
        return last.charge != next.charge
            || last.chargeCalibrating != next.chargeCalibrating
            || last.effort != next.effort
            || last.effortCalibrating != next.effortCalibrating
            || last.effortShown != next.effortShown
            || last.rest != next.rest
            || last.restCalibrating != next.restCalibrating
            || last.sleepSummary != next.sleepSummary
            || last.scoreDay != next.scoreDay
            || last.goals != next.goals
    }

    /// The weekly goals for the watch's goal complication: the ones needing attention first, worded
    /// exactly as on the phone.
    static func watchGoals() -> [WatchScoreSnapshot.Goal]? {
        let week = GoalTrackingStore.shared.periodSnapshots.filter { $0.goal.status == .active && $0.goal.period == .week }
        guard !week.isEmpty else { return nil }
        let ordered = week.filter { GoalStatusStyle.needsAttention($0.state) } + week.filter { !GoalStatusStyle.needsAttention($0.state) }
        return ordered.prefix(3).map { s in
            let headline: String = s.state == .achieved ? s.style.wordText
                : (s.goal.metric.aggregation == .average ? GoalFormat.amount(s.result.current, s.goal.metric)
                   : String(localized: "\(GoalFormat.number(s.result.remaining, s.goal.metric)) to go"))
            return .init(name: GoalFormat.shortName(s.goal), symbol: s.goal.metric.icon,
                         progress: GoalFormat.progress(s), headline: headline, stateWord: s.style.wordText,
                         fraction: s.result.fraction)
        }
    }

    /// A one line sleep summary for the glance, formatted on the phone (the watch never recomputes it).
    /// "7h 12m · 81%" when both are present; empty when neither is known. Same catalog keys as the Sleep
    /// screens, so the wrist shows the phone's language.
    static func sleepSummary(for day: DailyMetric?) -> String {
        guard let day else { return "" }
        var parts: [String] = []
        if let mins = day.totalSleepMin, mins > 0 {
            let h = Int(mins) / 60
            let m = Int(mins) % 60
            parts.append(String(localized: "\(h)h \(m)m"))
        }
        if let eff = day.efficiency, eff > 0 {
            // Stored as a fraction in some paths and as a percent in others; render a whole percent.
            let pct = eff <= 1.0 ? eff * 100 : eff
            parts.append(String(localized: "\(Int(pct.rounded()))%"))
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - The bundle

    private func buildBundle(model: AppModel, scores: Scores, now: Date) async -> WatchStateBundle {
        let repo = model.repo
        let today = Repository.localDayKey(now)
        let group = UserDefaults(suiteName: WidgetSnapshot.suiteName)
        // The glance widget's payload as `WidgetSnapshot.publish` stored it: stress, heart rate, energy.
        let glance = WidgetSnapshot.load()

        var bundle = WatchStateBundle(day: today, generatedAt: now)
        bundle.scoreSnapshot = try? JSONEncoder().encode(scores.snapshot)
        // The fitness and goal widgets' payloads, byte for byte as their publishers stored them.
        bundle.fitness = group?.data(forKey: FitnessWidgetSnapshot.storageKey)
        bundle.goals = group?.data(forKey: GoalWidgetSnapshot.storageKey)
        if let glance {
            let stress: [(ts: Int64, value: Double?)] = glance.stressCurve(now: now).map { (ts: $0.ts, value: $0.level) }
            bundle.stressTrace = Self.trace(stress, fallbackStep: 3_600)
            let hrPoints = HrTrace.prune(glance.hrSeries ?? [], nowSec: Int64(now.timeIntervalSince1970))
            let hr: [(ts: Int64, value: Double?)] = hrPoints.map { (ts: $0.ts, value: Double($0.bpm)) }
            bundle.hrTrace = Self.trace(hr, fallbackStep: 60)
            if let energy = glance.energy, energy.day == today {
                // Intake is not in the glance payload and has no single phone-side figure to reuse yet.
                bundle.energy = WatchStateBundle.Energy(activeKcal: energy.activeKcal.map(Double.init),
                                      totalKcal: energy.totalKcal.map(Double.init), intakeKcal: nil)
            }
        }
        bundle.trend = Self.trend(days: repo.days, scores: scores, now: now)
        bundle.chargeDrivers = Self.chargeDrivers(repo: repo, scores: scores)
        bundle.sleepNight = await sleepNight(repo: repo, now: now)
        bundle.hydration = await Self.hydration(model: model, day: today, now: now)
        bundle.caffeine = Self.caffeine(day: today, now: now)
        bundle.mood = await repo.mood(day: today)
        bundle.activityStatusId = ActivityStatusStore.load(now: now).state.rawValue
        bundle.statusOptions = ActivityStatus.State.allCases.map {
            WatchStateBundle.StatusOption(id: $0.rawValue, name: $0.displayName, symbol: $0.symbolName)
        }
        // Momentum's feed is resolved inside Today's view from live inputs; there is no stored figure to
        // reuse, so it stays nil rather than being worked out a second way here.
        bundle.momentum = nil
        if let routine = lastPack?.openToday.first {
            bundle.nextSession = WatchStateBundle.NextSession(title: routine.title, symbol: "dumbbell.fill", at: nil,
                                       routineId: routine.id, sportKey: nil)
        }
        bundle.cycle = model.cycleCurrent.map {
            WatchStateBundle.Cycle(dayOfCycle: $0.cycleDay, phase: $0.phase.rawValue)
        }
        // The next alarm is left nil: the phone has no single resolver for "the alarm that will fire" to
        // reuse, and a second resolution would be a second readout that can disagree with the Alarms screen.
        bundle.strap = WatchStateBundle.Strap(batteryPercent: WidgetSnapshot.activeBatteryPct(from: model).map(Double.init),
                             connected: model.live.connected, nextAlarm: nil)
        bundle.journal = await journalQuestions(repo: repo, today: today)
        bundle.profile = Self.profile(model: model, anchor: scores.anchor)
        bundle.workoutSettings = WatchWorkoutPrefs.current()
        bundle.trainingPackRevision = UserDefaults.standard.string(forKey: Self.sentPackRevisionKey)
        let mediaRevision = UserDefaults.standard.string(forKey: Self.sentMediaRevisionKey)
        bundle.mediaRevision = mediaRevision == Self.mediaDisabledRevision ? nil : mediaRevision
        bundle.appliedWriteIds = applier.recentIds
        return bundle
    }

    /// An evenly spaced trace from timestamped points: the smallest gap between points is the step, and
    /// a slot without a point is a gap. Thinned to `Trace.maxPoints`.
    static func trace(_ points: [(ts: Int64, value: Double?)], fallbackStep: TimeInterval) -> WatchStateBundle.Trace? {
        let sorted = points.sorted { $0.ts < $1.ts }
        guard let first = sorted.first, let last = sorted.last else { return nil }
        let gaps = zip(sorted, sorted.dropFirst()).map { $1.ts - $0.ts }.filter { $0 > 0 }
        let step = gaps.min().map { TimeInterval($0) } ?? fallbackStep
        guard step > 0 else { return nil }
        let count = Int((TimeInterval(last.ts - first.ts) / step).rounded()) + 1
        guard count > 0, count <= 20_000 else { return nil }
        var values = [Double?](repeating: nil, count: count)
        for point in sorted {
            let i = Int((TimeInterval(point.ts - first.ts) / step).rounded())
            if values.indices.contains(i) { values[i] = point.value }
        }
        return WatchStateBundle.Trace(start: Date(timeIntervalSince1970: TimeInterval(first.ts)), step: step,
                                      values: values).thinned()
    }

    /// The last seven days. The anchor day takes the snapshot's own figures, so the strip and the rings
    /// can never show two values for one day.
    static func trend(days: [DailyMetric], scores: Scores, now: Date) -> [WatchStateBundle.TrendDay] {
        let byDay = Dictionary(days.map { ($0.day, $0) }, uniquingKeysWith: { _, last in last })
        let calendar = Calendar.current
        let keys = (0..<7).reversed().compactMap { offset in
            calendar.date(byAdding: .day, value: -offset, to: now).map(Repository.localDayKey)
        }
        return keys.map { key -> WatchStateBundle.TrendDay in
            if key == scores.snapshot.scoreDay {
                return WatchStateBundle.TrendDay(day: key, charge: scores.snapshot.charge,
                                                 effort: scores.snapshot.effort, rest: scores.snapshot.rest)
            }
            let row = byDay[key]
            return WatchStateBundle.TrendDay(day: key, charge: row?.recovery, effort: row?.strain,
                                             rest: scores.restByDay[key])
        }
    }

    /// The "What shaped it" rows for the anchor day, composed exactly as the Charge detail composes them.
    static func chargeDrivers(repo: Repository, scores: Scores) -> [WatchStateBundle.ChargeDriver] {
        guard let row = scores.anchor,
              let breakdown = ChargeBreakdownFormat.compute(row: row, baselines: repo.chargeBaselines(forDay: row.day),
                                                            restScore: scores.restScore) else { return [] }
        return breakdown.drivers.map { driver -> WatchStateBundle.ChargeDriver in
            // The labels come from the analytics package in English; the catalog carries their translations.
            WatchStateBundle.ChargeDriver(id: driver.label,
                  name: Bundle.main.localizedString(forKey: driver.label, value: driver.label, table: nil),
                  valueText: ForgeToday.driverValue(driver.valueText),
                  direction: driver.deltaPoints.signum())
        }
    }

    /// Last night as the Sleep tab shows it: its window, its stager segments (only when they are the real
    /// timeline, never the synthesized architecture of an imported night) and the sleep-debt balance.
    private func sleepNight(repo: Repository, now: Date) async -> WatchStateBundle.SleepNight? {
        guard let presentation = try? await sleepPresentation.presentation(
            repo: repo, revision: SleepPresentationRevision(repo: repo)),
            let model = presentation.model else { return nil }
        let ledger = model.sleepDebtLedger
        let debt: Double? = ledger.nightCount > 0 ? max(0, -ledger.balanceMin) : nil
        let night = model.night
        let wake = Date(timeIntervalSince1970: TimeInterval(night.session.endTs))
        // Only a night that ended within the last day and a half is "last night".
        guard !model.isStubNight, now.timeIntervalSince(wake) < 36 * 3_600 else {
            return debt.map { WatchStateBundle.SleepNight(bedtime: nil, wake: nil, segments: [], debtMin: $0) }
        }
        let bedtime = night.onsetDate
        var segments: [WatchStateBundle.SleepSegment] = []
        if model.isPersistedHypnogram || (night.realSegments?.count ?? 0) >= 2 {
            let intervals = model.intervals.sorted { $0.start < $1.start }
            let origin = intervals.first?.start ?? 0
            segments = intervals.map { interval -> WatchStateBundle.SleepSegment in
                WatchStateBundle.SleepSegment(stage: interval.stage.rawValue,
                      start: bedtime.addingTimeInterval(interval.start - origin),
                      end: bedtime.addingTimeInterval(interval.end - origin))
            }
        }
        return WatchStateBundle.SleepNight(bedtime: bedtime, wake: wake, segments: segments, debtMin: debt)
    }

    /// `day` is the watch's own calendar day, which the watch matches the block against; the total is the water of
    /// the phone's 04:00 day (`HydrationRead.day`), the figure Today and the hydration page show, so between 00:00 and
    /// 04:00 the wrist keeps the evening's water as the phone does instead of an empty new day.
    static func hydration(model: AppModel, day: String, now: Date) async -> WatchStateBundle.Hydration {
        let repo = model.repo
        let custom = UserDefaults.standard.object(forKey: HydrationStore.customSizeKey) as? Int ?? HydrationStore.localCupML
        let presets = Array(Set([HydrationGoal.sipML, HydrationStore.localCupML, HydrationGoal.bottleML, custom]))
            .filter { $0 > 0 }.sorted().map(Double.init)
        let total = await repo.hydrationTotal(day: HydrationRead.day(of: now))
        return WatchStateBundle.Hydration(day: day, totalMl: total,
                                          goalMl: Double(repo.hydrationGoalML(profileSex: model.profile.sex)),
                                          presetsMl: presets)
    }

    /// Today's caffeine from the one intake store. The phone keeps no drink catalogue of its own, so
    /// `drinks` is empty; the cutoff is only sent while the wearer has the bedtime cutoff switched on.
    static func caffeine(day: String, now: Date) -> WatchStateBundle.Caffeine {
        let store = CaffeineLogStore.shared
        let todays = store.intakes.filter { Repository.localDayKey($0.at) == day }
        let total = todays.reduce(0.0) { $0 + ($1.mg ?? 0) }
        let active = store.estimate().totalRemainingMg.map { $0.rounded() }
        var cutoff: Date?
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: CaffeineLogCard.cutoffEnabledKey) {
            let bedtime = defaults.object(forKey: CaffeineLogCard.bedtimeMinutesKey) as? Int ?? 23 * 60
            let minutes = CaffeineDecay.cutoffMinutesSinceMidnight(bedtimeMinutes: bedtime)
            cutoff = Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: now)
        }
        return WatchStateBundle.Caffeine(day: day, totalMg: total, activeMg: active, cutoff: cutoff, drinks: [])
    }

    /// The wearer's journal for today as the journal page lists it (`JournalBook.dayPage`), with today's answers.
    /// The feeling scales stay on the phone: the watch has its own mood entry. An id is a behaviour id, which
    /// `WatchWriteApplier` writes back through the journal book.
    private func journalQuestions(repo: Repository, today: String) async -> [WatchStateBundle.JournalQuestion] {
        guard let page = await journalPage(repo: repo, day: today) else { return [] }
        let entries = Dictionary(page.entries.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let rows = page.groups.flatMap(\.rows) + page.mostlySame
        return rows.compactMap { row -> WatchStateBundle.JournalQuestion? in
            guard let entry = entries[row.id], !entry.isFeeling, entry.active else { return nil }
            let answered = row.state == "answered"
            return WatchStateBundle.JournalQuestion(
                id: row.id, text: entry.name, style: entry.captures.contains("amount") ? "numeric" : "yesNo",
                answeredYes: answered ? row.answer : nil, value: answered ? row.amount : nil)
        }
        .prefix(Self.maxJournalQuestions).map { $0 }
    }

    /// Today's journal page, read again at most every `journalCacheInterval` unless a write cleared it.
    private func journalPage(repo: Repository, day: String) async -> JournalBook.DayPage? {
        if let cache = journalCache, cache.page.day == day, Date().timeIntervalSince(cache.at) < Self.journalCacheInterval {
            return cache.page
        }
        guard let store = await repo.storeHandle() else { return nil }
        let page = await JournalBook.dayPage(reader: repo.storeReader(store), day: day,
                                             today: day, languageTag: JournalLanguage.tag)
        journalCache = (Date(), page)
        return page
    }

    /// HR max and zones from the profile's one resolver (`hrZoneSet`), resting HR from the anchor row the
    /// Charge ring reads, the body-weight unit and the profile weight (which follows the weight series).
    static func profile(model: AppModel, anchor: DailyMetric?) -> WatchStateBundle.Profile {
        let profile = model.profile
        let zones = profile.hrZoneSet.zones.map {
            WatchStateBundle.Zone(index: $0.number, lowerBpm: Int($0.lower.rounded()), upperBpm: Int($0.upper.rounded()))
        }
        let system = UnitSystem(rawValue: UserDefaults.standard.string(forKey: UnitPrefs.systemKey) ?? "") ?? .metric
        return WatchStateBundle.Profile(hrMax: profile.hrMax > 0 ? profile.hrMax : nil, restingHr: anchor?.restingHr, zones: zones,
                     weightUnit: system == .imperial ? "lb" : "kg",
                     latestWeightKg: profile.weightKg > 0 ? profile.weightKg : nil,
                     distanceUnit: UnitPrefs.resolveDistance(
                        system: system, override: UserDefaults.standard.string(forKey: UnitPrefs.distanceSystemKey) ?? "")
                        == .imperial ? "mi" : "km")
    }

    // MARK: - Training pack

    /// Rebuilds the pack at most every `packCheckInterval` (always when forced) and sends it as a file
    /// when its revision differs from the one last sent. Then looks at the exercise media.
    private func checkTrainingPack(model: AppModel, now: Date, force: Bool) async {
        if !force, let at = packCheckedAt, now.timeIntervalSince(at) < Self.packCheckInterval { return }
        packCheckedAt = now
        let output = await WatchTrainingPackBuilder.build(repo: model.repo, now: now)
        lastPack = output
        sendPackIfNeeded(output.pack)
        syncMedia(order: output.mediaOrder, packRevision: output.pack.revision)
    }

    private func sendPackIfNeeded(_ pack: WatchTrainingPack) {
        guard let session, session.activationState == .activated, session.isPaired, session.isWatchAppInstalled,
              UserDefaults.standard.string(forKey: Self.sentPackRevisionKey) != pack.revision,
              let data = try? WatchLinkCoder.encode(WatchEnvelope(kind: WatchTrainingPack.kind, payload: pack)),
              let url = Self.outgoingFile("training-pack-\(pack.revision).json", data: data) else { return }
        // An older pack still in flight is superseded.
        for transfer in session.outstandingFileTransfers
        where transfer.file.metadata?[WatchLinkKey.fileKind] as? String == WatchFileKind.trainingPack.rawValue {
            transfer.cancel()
        }
        session.transferFile(url, metadata: [WatchLinkKey.fileKind: WatchFileKind.trainingPack.rawValue,
                                             WatchLinkKey.fileRevision: pack.revision])
        UserDefaults.standard.set(pack.revision, forKey: Self.sentPackRevisionKey)
    }

    /// Outgoing files live until their transfer finishes (`didFinish`).
    private static var outgoingDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("WatchOutgoing", isDirectory: true)
    }

    private static func outgoingFile(_ name: String, data: Data) -> URL? {
        let dir = outgoingDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        return (try? data.write(to: url, options: .atomic)) != nil ? url : nil
    }

    // MARK: - Exercise media

    /// Sends the exercise animations the watch should hold, only with the wearer's consent and an
    /// installed media pack, off the main thread; withdraws them (a manifest with `enabled == false`) when
    /// the consent is taken back or the pack is gone. Runs again only when its inputs changed.
    private func syncMedia(order: [TrainingExercise], packRevision: String) {
        guard mediaJob == nil, let session, session.activationState == .activated,
              session.isPaired, session.isWatchAppInstalled else { return }
        let store = ExerciseMediaStore.shared
        let enabled = WatchMediaPrefs.isEnabled && store.isAvailable
        let sentRevision = UserDefaults.standard.string(forKey: Self.sentMediaRevisionKey)
        let inputs = "\(enabled)|\(packRevision)|\(store.providerId)"
        guard inputs != lastMediaInputs || (enabled && sentRevision == nil) else { return }
        lastMediaInputs = inputs

        guard enabled else {
            // Withdraw only what was sent; a watch that never got media needs no manifest.
            if let sentRevision, sentRevision != Self.mediaDisabledRevision {
                sendMediaManifest(WatchMediaManifest(revision: Self.mediaDisabledRevision, items: [], enabled: false))
                UserDefaults.standard.set(Self.mediaDisabledRevision, forKey: Self.sentMediaRevisionKey)
                UserDefaults.standard.removeObject(forKey: Self.sentMediaNamesKey)
            }
            return
        }
        let sources: [WatchMediaTranscoder.Source] = order.compactMap { exercise in
            guard let url = store.mediaURL(for: exercise, variant: .animation),
                  ExerciseMedia(url: url).kind != .video else { return nil }
            return WatchMediaTranscoder.Source(exerciseId: exercise.id, url: url)
        }
        mediaJob = Task { [weak self] in
            let outputs = await Task.detached(priority: .utility) { WatchMediaTranscoder.transcode(sources) }.value
            self?.finishMedia(outputs)
            self?.mediaJob = nil
        }
    }

    private func finishMedia(_ outputs: [WatchMediaTranscoder.Output]) {
        guard let session, session.activationState == .activated else { return }
        let selected = WatchMediaManifest.selecting(outputs.map(\.item))
        let revision = WatchMediaTranscoder.revision(of: selected)
        let defaults = UserDefaults.standard
        guard defaults.string(forKey: Self.sentMediaRevisionKey) != revision else { return }
        var sent = Set(defaults.stringArray(forKey: Self.sentMediaNamesKey) ?? [])
        let urls = Dictionary(outputs.map { ($0.item.fileName, $0.fileURL) }, uniquingKeysWith: { first, _ in first })
        let inFlight = Set(session.outstandingFileTransfers.compactMap { $0.file.metadata?[WatchLinkKey.fileName] as? String })
        for item in selected where !sent.contains(item.fileName) && !inFlight.contains(item.fileName) {
            guard let url = urls[item.fileName] else { continue }
            session.transferFile(url, metadata: [WatchLinkKey.fileKind: WatchFileKind.mediaItem.rawValue,
                                                 WatchLinkKey.fileName: item.fileName])
            sent.insert(item.fileName)
        }
        // The watch deletes what the manifest no longer lists; the phone forgets those names too.
        sent.formIntersection(selected.map(\.fileName))
        defaults.set(Array(sent), forKey: Self.sentMediaNamesKey)
        sendMediaManifest(WatchMediaManifest(revision: revision, items: selected, enabled: true))
        defaults.set(revision, forKey: Self.sentMediaRevisionKey)
    }

    private func sendMediaManifest(_ manifest: WatchMediaManifest) {
        guard let session,
              let data = try? WatchLinkCoder.encode(WatchEnvelope(kind: WatchMediaManifest.kind, payload: manifest)),
              let url = Self.outgoingFile("media-manifest-\(manifest.revision).json", data: data) else { return }
        session.transferFile(url, metadata: [WatchLinkKey.fileKind: WatchFileKind.mediaManifest.rawValue,
                                             WatchLinkKey.fileRevision: manifest.revision])
    }

    /// A transfer that failed is sent again on a later check; a finished pack or manifest file is removed.
    private func fileTransferFinished(kind: String?, revision: String?, name: String?, failed: Bool, url: URL) {
        let defaults = UserDefaults.standard
        switch kind.flatMap(WatchFileKind.init(rawValue:)) {
        case .trainingPack?:
            if failed, let revision, defaults.string(forKey: Self.sentPackRevisionKey) == revision {
                defaults.removeObject(forKey: Self.sentPackRevisionKey)
                packCheckedAt = nil
            }
            try? FileManager.default.removeItem(at: url)
        case .mediaManifest?:
            if failed, let revision, defaults.string(forKey: Self.sentMediaRevisionKey) == revision {
                defaults.removeObject(forKey: Self.sentMediaRevisionKey)
                lastMediaInputs = nil
            }
            try? FileManager.default.removeItem(at: url)
        case .mediaItem?:
            // Media files stay in the transcoder's cache; a failed one is offered again.
            if failed, let name {
                var sent = Set(defaults.stringArray(forKey: Self.sentMediaNamesKey) ?? [])
                sent.remove(name)
                defaults.set(Array(sent), forKey: Self.sentMediaNamesKey)
                defaults.removeObject(forKey: Self.sentMediaRevisionKey)
                lastMediaInputs = nil
            }
        case .completedWorkout?, nil:
            break
        }
    }

    /// A watch app that was removed lost its files; forget what was sent so it all goes again.
    private func forgetSentFiles() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: Self.sentPackRevisionKey)
        defaults.removeObject(forKey: Self.sentMediaRevisionKey)
        defaults.removeObject(forKey: Self.sentMediaNamesKey)
        packCheckedAt = nil
        lastMediaInputs = nil
    }

    // MARK: - Entries from the watch

    /// Applies a batch of watch entries, answers with one ack, then pushes a fresh bundle so the watch's
    /// own totals come back from the phone. Without a running app model nothing is acked, and the watch's
    /// outbox sends the entries again later.
    private func handle(writes: [WatchWrite]) async {
        guard let model = AppModel.shared, !writes.isEmpty else { return }
        var ack = WatchAck()
        for write in writes {
            if case .rawUtterance(let text, let locale) = write.kind {
                guard write.isPlausible else {
                    ack.rejected.append(WatchAck.Rejection(id: write.id, reason: "implausible"))
                    continue
                }
                let words = await vocabulary(model: model)
                let proposals = await WatchUtteranceReader.proposals(
                    for: write, text: text, locale: locale, vocabulary: words, coach: model.coach)
                if proposals.isEmpty {
                    ack.rejected.append(WatchAck.Rejection(id: write.id, reason: "unreadable"))
                } else {
                    ack.utteranceProposals.append(WatchAck.UtteranceProposal(utteranceId: write.id, proposals: proposals))
                }
                continue
            }
            if case .journal = write.kind { journalCache = nil }
            // An entry that did not reach the store stays out of the ack; the watch sends it again.
            let outcome = await applier.apply(write, repo: model.repo)
            ack.add(outcome, for: write.id)
        }
        sendAck(ack)
        await pushLatest(from: model, force: true)
    }

    private func vocabulary(model: AppModel) async -> WatchUtteranceReader.Vocabulary {
        let questions = await journalQuestions(repo: model.repo, today: Repository.localDayKey(Date()))
        let system = UnitSystem(rawValue: UserDefaults.standard.string(forKey: UnitPrefs.systemKey) ?? "") ?? .metric
        let journal: [(id: String, display: String)] = questions.map { (id: $0.id, display: $0.text) }
        return WatchUtteranceReader.Vocabulary(journal: journal, weightUnit: system == .imperial ? "lb" : "kg")
    }

    private func sendAck(_ ack: WatchAck) {
        guard let session, session.activationState == .activated,
              !ack.applied.isEmpty || !ack.rejected.isEmpty || !ack.utteranceProposals.isEmpty,
              let data = try? WatchLinkCoder.encode(WatchEnvelope(kind: WatchAck.kind, payload: ack)) else { return }
        // Queued delivery survives the watch being away; the message, when it is in reach, is just faster.
        session.transferUserInfo([WatchLinkKey.ack: data])
        if session.isReachable {
            session.sendMessage([WatchLinkKey.ack: data], replyHandler: nil, errorHandler: nil)
        }
    }

    /// A workout finished on the watch. Strength goes through the same idempotent completion the phone's
    /// own logger uses (`finishNativeWorkout`, keyed by the workout id), then its physiology is linked;
    /// cardio the watch saved to Health arrives through the Health import, and is stored from the file only
    /// where that import cannot bring it. Each id is stored once (`workoutIntake`). A store that is not open yet
    /// is not acked, so the watch sends the file again.
    private func handle(completed workout: WatchCompletedWorkout) async {
        guard let model = AppModel.shared else { return }
        var refused = false
        let outcome = await workoutIntake.apply(workout.id, now: Date()) {
            switch await self.store(workout, model: model) {
            case .stored: return true
            case .unavailable: return false
            case .refused:
                refused = true
                return false
            }
        }
        var ack = WatchAck()
        switch outcome {
        case .applied, .duplicate: ack.applied.append(workout.id)
        case .rejected, .notStored, .inProgress:
            guard refused else { return }
            ack.rejected.append(WatchAck.Rejection(id: workout.id, reason: "invalid"))
        }
        sendAck(ack)
        // The "last time" values changed: rebuild the pack now.
        if outcome == .applied { await pushLatest(from: model, force: true) }
    }

    private enum WorkoutStoreResult { case stored, unavailable, refused }

    private func store(_ workout: WatchCompletedWorkout, model: AppModel) async -> WorkoutStoreResult {
        guard let strength = workout.strength else { return await storeCardio(workout, model: model) }
        var saved = strength
        do {
            try await model.repo.finishNativeWorkout(saved)
        } catch Repository.RepositoryTrainingError.storeUnavailable {
            return .unavailable
        } catch {
            // The one other refusal is the session rating (out of range, or a different rating
            // already stored for that start). The sets matter more than the rating: store without it.
            saved.sessionRPE = nil
            saved.sessionRPEOrigin = nil
            do {
                try await model.repo.finishNativeWorkout(saved)
            } catch {
                // Without its rating nothing in a workout is refused, so this is the store (a full disk): the watch
                // keeps the workout and sends it again.
                return .unavailable
            }
        }
        let linked = saved
        Task { await model.repo.linkNativeWorkoutPhysiology(linked) }
        return .stored
    }

    /// A cardio workout the Health import will not bring (no Health access here, or the watch could not save it
    /// to Health) is stored from what the watch measured. It takes the import's own key and names, so the import
    /// updates this row instead of adding a second one if access is given later.
    private func storeCardio(_ workout: WatchCompletedWorkout, model: AppModel) async -> WorkoutStoreResult {
        if workout.healthKitWorkoutId != nil, importsHealthWorkouts() { return .stored }
        guard let cardio = workout.cardio else { return .refused }
        guard let store = await model.repo.storeHandle() else { return .unavailable }
        let start = Int(workout.start.timeIntervalSince1970)
        let end = max(Int(workout.end.timeIntervalSince1970), start)
        let type = HealthKitBridge.activityType(forSport: cardio.sportId)
        let row = WorkoutRow(startTs: start, endTs: end,
                             sport: HealthWorkoutActivityCatalog.descriptor(for: type).storedName,
                             source: HealthKitBridge.appleWorkoutSource,
                             durationS: cardio.durationS ?? Double(end - start), energyKcal: cardio.activeKcal,
                             avgHr: cardio.avgHr.map { Int($0.rounded()) }, maxHr: cardio.maxHr.map { Int($0.rounded()) },
                             strain: nil, distanceM: cardio.distanceMeters, zonesJSON: nil, notes: nil, steps: nil)
        do {
            _ = try await store.upsertWorkouts([row], deviceId: model.appleDeviceId)
        } catch {
            return .unavailable
        }
        await model.repo.refresh()
        return .stored
    }

    private static func makeWorkoutIntake(defaults: UserDefaults = .standard) -> WatchWriteIntake {
        let key = "noop.watch.storedWorkoutRegistry"
        let registry = defaults.data(forKey: key)
            .flatMap { try? WatchLinkCoder.decoder().decode(WatchAppliedWriteRegistry.self, from: $0) }
        return WatchWriteIntake(registry: registry ?? WatchAppliedWriteRegistry()) { registry in
            if let data = try? WatchLinkCoder.encoder().encode(registry) { defaults.set(data, forKey: key) }
        }
    }
}

// MARK: - WCSessionDelegate

extension WatchSessionBridge: WCSessionDelegate {
    nonisolated func session(_ session: WCSession,
                             activationDidCompleteWith activationState: WCSessionActivationState,
                             error: Error?) {
        let installed = session.isWatchAppInstalled
        let paired = session.isPaired
        Task { @MainActor in
            self.isWatchReachable = session.isReachable
            self.hasPairedWatch = paired
            self.isWatchAppInstalled = installed
            self.watchStateKnown = true
            if !installed { self.forgetSentFiles() }
            self.observeIfNeeded()
            if let model = AppModel.shared { await self.pushLatest(from: model, force: true) }
        }
    }

    // The watch can re-pair to a different phone; iOS requires both of these to be present, and a
    // re-activate so the link stays live for the new pairing.
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        let installed = session.isWatchAppInstalled
        let paired = session.isPaired
        Task { @MainActor in
            self.hasPairedWatch = paired
            self.isWatchAppInstalled = installed
            self.watchStateKnown = true
            if !installed {
                self.forgetSentFiles()
            } else if let model = AppModel.shared {
                await self.pushLatest(from: model, force: true)
            }
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in
            self.isWatchReachable = session.isReachable
        }
    }

    /// Entries from the watch: one `WatchWrite` envelope per transfer. Decoded here, on WatchConnectivity's
    /// queue, so only Sendable values cross to the main actor.
    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        guard let data = userInfo[WatchLinkKey.write] as? Data else { return }
        let write: WatchWrite
        do {
            write = try WatchLinkCoder.decode(WatchWrite.self, kind: WatchWrite.kind, from: data).payload
        } catch WatchLinkDecodeError.newerSchema {
            // From a newer watch app: left unacknowledged, so the watch keeps it until this app is updated.
            return
        } catch {
            // Unreadable: nothing to store. Refuse it by the envelope's id when that can be read, rather
            // than leaving the watch waiting forever.
            if let header = try? WatchLinkCoder.decoder().decode(EnvelopeId.self, from: data) {
                let ack = WatchAck(rejected: [WatchAck.Rejection(id: header.id, reason: "unreadable")])
                Task { @MainActor in self.sendAck(ack) }
            }
            return
        }
        Task { @MainActor in await self.handle(writes: [write]) }
    }

    private struct EnvelopeId: Decodable { var id: UUID }

    /// A message with a reply handler: the strength companion's commands and telemetry, and the watch's
    /// "send me the latest" request, answered with the current context dictionary.
    nonisolated func session(_ session: WCSession,
                             didReceiveMessage message: [String: Any],
                             replyHandler: @escaping ([String: Any]) -> Void) {
        if let data = message[StrengthWorkoutCompanionState.commandKey] as? Data,
           let command = try? JSONDecoder().decode(StrengthWorkoutCompanionCommand.self, from: data) {
            Task { @MainActor in
                let answer = await AppModel.shared?.strengthWorkoutWatchCommandHandler?(command)
                    ?? StrengthWorkoutCompanionCommand.Answer.unknownSession
                replyHandler(["accepted": true, StrengthWorkoutCompanionCommand.answerKey: answer.rawValue])
            }
            return
        }
        if let data = message[StrengthWorkoutCompanionTelemetry.messageKey] as? Data,
           let telemetry = try? JSONDecoder().decode(StrengthWorkoutCompanionTelemetry.self, from: data) {
            Task { @MainActor in
                AppModel.shared?.strengthWorkoutWatchTelemetryHandler?(telemetry)
                AppModel.shared?.liveHeartRate.receiveWatchSample(bpm: telemetry.bpm)
                replyHandler(["accepted": true])
            }
            return
        }
        if let data = message[WatchLiveHeartRateLink.sampleKey] as? Data,
           let sample = try? JSONDecoder().decode(WatchLiveHeartRateSample.self, from: data) {
            Task { @MainActor in
                AppModel.shared?.liveHeartRate.receiveWatchSample(bpm: sample.bpm)
                replyHandler([:])
            }
            return
        }
        guard message[WatchLinkKey.requestLatest] != nil || message[WatchScoreSnapshot.requestLatestKey] != nil else {
            replyHandler([:])
            return
        }
        // The context last set holds the bundle, the legacy snapshot and the companion state. Before the
        // first push of this process it is empty; the app-group snapshot then answers for the scores.
        var reply = session.applicationContext
        if reply[WatchScoreSnapshot.contextKey] == nil, let snap = WatchScoreSnapshot.load(),
           let data = try? JSONEncoder().encode(snap) {
            reply[WatchScoreSnapshot.contextKey] = data
        }
        let answer = reply
        Task { @MainActor in
            var final = answer
            if let state = self.strengthWorkoutState, let data = try? JSONEncoder().encode(state) {
                final[StrengthWorkoutCompanionState.contextKey] = data
            }
            replyHandler(final)
            if let model = AppModel.shared { await self.pushLatest(from: model) }
        }
    }

    /// The same messages sent without a reply handler (the watch's companion buttons and its "entries
    /// waiting" nudge). A request for the latest state answers with a forced push.
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        if let data = message[StrengthWorkoutCompanionState.commandKey] as? Data,
           let command = try? JSONDecoder().decode(StrengthWorkoutCompanionCommand.self, from: data) {
            Task { @MainActor in _ = await AppModel.shared?.strengthWorkoutWatchCommandHandler?(command) }
            return
        }
        if let data = message[StrengthWorkoutCompanionTelemetry.messageKey] as? Data,
           let telemetry = try? JSONDecoder().decode(StrengthWorkoutCompanionTelemetry.self, from: data) {
            Task { @MainActor in
                AppModel.shared?.strengthWorkoutWatchTelemetryHandler?(telemetry)
                // The companion's heart rate is the wrist's too: the same figure on every live surface.
                AppModel.shared?.liveHeartRate.receiveWatchSample(bpm: telemetry.bpm)
            }
            return
        }
        // A live sample from any session running on the watch, while the phone asks for it.
        if let data = message[WatchLiveHeartRateLink.sampleKey] as? Data,
           let sample = try? JSONDecoder().decode(WatchLiveHeartRateSample.self, from: data) {
            Task { @MainActor in AppModel.shared?.liveHeartRate.receiveWatchSample(bpm: sample.bpm) }
            return
        }
        if message[WatchLinkKey.requestLatest] != nil || message[WatchScoreSnapshot.requestLatestKey] != nil {
            Task { @MainActor in
                if let model = AppModel.shared { await self.pushLatest(from: model, force: true) }
            }
        }
    }

    /// A finished workout from the watch. The file is deleted when this returns, so it is read and decoded
    /// here, synchronously.
    nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
        guard file.metadata?[WatchLinkKey.fileKind] as? String == WatchFileKind.completedWorkout.rawValue,
              let data = try? Data(contentsOf: file.fileURL) else { return }
        let envelope: WatchEnvelope<WatchCompletedWorkout>
        do {
            envelope = try WatchLinkCoder.decode(WatchCompletedWorkout.self, kind: WatchCompletedWorkout.kind, from: data)
        } catch WatchLinkDecodeError.newerSchema {
            // From a newer watch app: not refused, so the watch keeps the workout until this app is updated.
            return
        } catch {
            if let raw = file.metadata?[WatchLinkKey.fileRevision] as? String, let id = UUID(uuidString: raw) {
                let ack = WatchAck(rejected: [WatchAck.Rejection(id: id, reason: "unreadable")])
                Task { @MainActor in self.sendAck(ack) }
            }
            return
        }
        let workout = envelope.payload
        Task { @MainActor in await self.handle(completed: workout) }
    }

    nonisolated func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        let metadata = fileTransfer.file.metadata
        let kind = metadata?[WatchLinkKey.fileKind] as? String
        let revision = metadata?[WatchLinkKey.fileRevision] as? String
        let name = metadata?[WatchLinkKey.fileName] as? String
        let url = fileTransfer.file.fileURL
        let failed = error != nil
        Task { @MainActor in
            self.fileTransferFinished(kind: kind, revision: revision, name: name, failed: failed, url: url)
        }
    }
}
#endif
