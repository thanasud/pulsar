import Foundation
import StrandAnalytics
import WhoopProtocol
import WhoopStore
import StrandCore
import StrandTraining

/// The measured cardiovascular work attached to one canonical training session. TRIMP is additive;
/// Effort is its familiar 0–100 presentation and must never be summed across sessions.
extension Repository {

    /// Resolve exactly one HR source per session. A sufficiently complete NOOP-band trace wins; only
    /// when it is absent do workout-associated HealthKit samples fill the session. Sources are never
    /// stitched, because a seam can double-count time or hide a recording gap.
    ///
    /// Overlapping sessions are priced ONCE. Two components the wearer has not yet ruled on stay
    /// separate on purpose (that is the duplicate review), but they describe the same minutes of heart
    /// rate, so adding both would double that day's cardio load until the review is answered.
    ///
    /// A final ledger row (`trainingSessionLoad`) answers without reading heart rate. Everything else is
    /// computed within the budget and written back, so the next read — and the long-term history — find it.
    func cardioLoads(for sessions: [UnifiedTrainingSession]) async -> TrainingCardioLoadResolution {
        await priceCardioSessions(sessions, budget: CardioLoadPricing.cardioLoadSessionBudget, recompute: false).resolution
    }

    /// Computes up to `limit` sessions of the whole history that the ledger does not yet hold, newest
    /// first, and returns how many it computed. Resumable by construction: the rows it writes are what
    /// the next call skips, so calling it until it returns 0 fills the ledger.
    @discardableResult
    func backfillCardioLoadLedger(limit: Int = 200) async -> Int {
        let sessions = await trainingSessions(days: TrainingHistoryWindow.allDays).sessions
        return await priceCardioSessions(sessions, budget: limit, recompute: false).computed
    }

    /// Fills the ledger in portions at low priority, once at a time. Safe to call from every screen that
    /// reads cardio load; a call while a run is in flight joins nothing and returns.
    func scheduleCardioLoadBackfill() {
        guard cardioLoadBackfillTask == nil else { return }
        cardioLoadBackfillTask = Task(priority: .background) { [weak self] in
            while let self, !Task.isCancelled, await self.backfillCardioLoadLedger(limit: 200) > 0 {
                await Task.yield()
            }
            self?.cardioLoadBackfillTask = nil
        }
    }

    /// Re-reads the lanes behind `readinessLoadContext`, at most one read at a time: a request while one
    /// runs is remembered and served once it ends, so a burst of refreshes costs two reads, not many.
    func scheduleReadinessLoadContextRefresh() {
        guard readinessLoadContextTask == nil else {
            readinessLoadContextStale = true
            return
        }
        readinessLoadContextTask = Task(priority: .utility) { [weak self] in
            repeat {
                self?.readinessLoadContextStale = false
                await self?.refreshReadinessLoadContext()
            } while self?.readinessLoadContextStale == true && !Task.isCancelled
            self?.readinessLoadContextTask = nil
        }
    }

    /// The lanes' store reads (`TrainingLoadLanes.history`: the stored WHO minutes and each lane's first history
    /// day) over the `days` days up to now, the one resolver every lane reader uses.
    func trainingLaneHistory(days: Int) async -> TrainingLoadLanes.History {
        guard let store = await storeHandle() else { return .none }
        return await TrainingLoadLanes.history(reader: storeReader(store), days: days)
    }

    /// Reads the lanes over exactly the history a reading depends on (`TrainingLoadLanes.lookbackDays`),
    /// and publishes only a changed context, so Today does not re-derive on an identical answer.
    func refreshReadinessLoadContext() async {
        let days = TrainingLoadLanes.lookbackDays
        async let fusedRead = trainingSessions(days: days)
        async let strengthRead = resolvedStrengthHistory(days: days)
        let sessions = await fusedRead.sessions
        let resolution = await cardioLoads(for: sessions)
        let workouts = await strengthRead.workouts
        let today = Repository.localDayKey(Date())
        let offset = TimeZone.current.secondsFromGMT()
        let laneHistory = await trainingLaneHistory(days: days)
        let context = await Task.detached(priority: .utility) {
            TrainingLoadLanes.readinessContext(
                strengthWorkouts: workouts,
                cardio: TrainingLoadLanes.cardioSeries(sessions: sessions, resolution: resolution,
                                                       tzOffsetSeconds: offset, history: laneHistory),
                today: today, tzOffsetSeconds: offset, history: laneHistory)
        }.value
        guard !Task.isCancelled else { return }
        if context != readinessLoadContext { readinessLoadContext = context }
        // The guidance reads the same sessions and loads, already priced with the repo's own memo.
        await refreshTrainingGuidance(precomputed: .init(sessions: sessions, resolution: resolution,
                                                         strength: await strengthRead))
    }

    /// The wearer's settings and models as the guidance reads them, the same options Android passes to
    /// `training.guidance`.
    func trainingGuidanceOptions() async -> TrainingGuidanceReader.Options {
        let d = UserDefaults.standard
        var o = TrainingGuidanceReader.Options(maxHR: cardioLoadMaxHR, sex: strainProfileSex)
        o.dismissedWorkoutSpans = dismissedDetectedWorkoutSpans
        o.chosenFocus = TrainingGuidancePrefs.chosenFocus(d)
        let own = OwnWeeklyGoal.decode(d.string(forKey: OwnWeeklyGoal.settingsKey))
        o.ownWeeklyMinutes = own.minutes
        o.ownStrengthDays = own.strengthDays
        o.pulseUnreliable = d.bool(forKey: TrainingGuidancePrefs.pulseUnreliableKey)
        o.safety = TrainingSafety.Settings.decode(d.string(forKey: TrainingSafety.settingsKey))
        o.detailModeStored = d.string(forKey: TrainingDetailMode.settingKey)
        o.detailModeOffered = d.string(forKey: TrainingDetailMode.offerKey)
        o.walksByPlan = d.string(forKey: LadderPlan.Kind.walk.settingsKey) != nil
        o.bodyCare = BodyCare.decode(d.string(forKey: BodyCare.settingsKey))
        let age = Int(ProfileStore.persistedAnalyticsProfile.age)
        o.age = age > 0 ? age : nil
        let status = ActivityStatusStore.load().state
        o.unwell = TrainingGuidancePrefs.illnessRaised || status == .sick || status == .injured
        o.goals = await MainActor.run { TrainingGuidanceReader.focusGoals(CoachGoalStore.shared.activeGoals) }
        if let plan = DietPlan.decode(d.string(forKey: DietPlan.storageKey)) {
            o.dietDirection = TrainingGuidanceReader.dietDirection(plan.goal)
            o.dietStartDay = plan.startDay
        }
        // Today's planned session is read by the guidance itself from the one plan (`PlannedWeek`).
        o.firstWeekday = TrainingWeekStart.stored(d).firstWeekday
        // The weight trend is read in the core (`TrainingGuidanceReader.weightTrend`), the same on both platforms.
        return o
    }

    /// Reads the guidance and publishes it. `precomputed` is the lanes' own read, when the caller just made it.
    func refreshTrainingGuidance(precomputed: TrainingGuidanceReader.Precomputed? = nil) async {
        guard let store = await storeHandle() else { return }
        let options = await trainingGuidanceOptions()
        let reader = storeReader(store)
        var input = precomputed
        if input == nil {
            let lookback = TrainingGuidanceReader.lookbackDays
            async let fused = trainingSessions(days: lookback)
            async let strength = resolvedStrengthHistory(days: lookback)
            let sessions = await fused.sessions
            input = .init(sessions: sessions, resolution: await cardioLoads(for: sessions), strength: await strength)
        }
        let momentsBefore = TrainingMoments.today(Repository.localDayKey(Date()))
        let feeling = DayFeelingStore.load(day: Repository.localDayKey(Date()))
        let snapshot = await TrainingGuidanceReader.read(reader: reader, days: days, options: options, precomputed: input)
        guard !Task.isCancelled else { return }
        // The wearer said how they feel while this read ran: its answer is already old, so read once more.
        if DayFeelingStore.load(day: Repository.localDayKey(Date())) != feeling {
            return await refreshTrainingGuidance(precomputed: precomputed)
        }
        // After a data refresh (`precomputed`) an identical answer is not published again: that would redraw every
        // observer of the repository. A new moment counts as a change, Momentum reads it with the guidance. After
        // the wearer's own change it is always published, since a screen may show the setting itself.
        if precomputed == nil || snapshot != trainingGuidance
            || TrainingMoments.today(snapshot.today) != momentsBefore {
            trainingGuidance = snapshot
        }
        await MorningAdviceNotifier.postIfDue(snapshot, repo: self, store: store)
        // The walking and running plans' coming days in the one plan, held while the safety layer holds
        // progression and one step down in the light week after a break (`LadderPlanSync`).
        await LadderPlanSync.syncAll(store: store, today: snapshot.today,
                                     holdProgression: snapshot.safety.noProgression,
                                     lightWeek: snapshot.comeback.lightWeek,
                                     noCelebrations: snapshot.safety.noCelebrations) { UserDefaults.standard.string(forKey: $0) }
        // The Training Studio's active plan: its current week and the next ones in the one plan (`StudioPlanSync`).
        _ = try? await StudioPlanSync.refresh(store: store, today: snapshot.today)
    }

    /// The cardio lane's daily load up to yesterday, in the unit the Training Load screen and the Studio's forecast
    /// share (`TrainingLoadEngine.DailyLoad`): priced load per day, zero for a day without cardio, nil for a day whose
    /// training could not be priced. Days before the wearer's first cardio workout are left out, so they never
    /// read as rest.
    func cardioLaneDailyLoads() async -> [TrainingLoadEngine.DailyLoad] {
        let days = TrainingLoadLanes.lookbackDays
        let sessions = await trainingSessions(days: days).sessions
        let resolution = await cardioLoads(for: sessions)
        let laneHistory = await trainingLaneHistory(days: days)
        let series = TrainingLoadLanes.cardioSeries(sessions: sessions, resolution: resolution,
                                                    tzOffsetSeconds: TimeZone.current.secondsFromGMT(),
                                                    history: laneHistory)
        return TrainingLoadLanes.cardioDailyLoads(byDay: series.byDay, unknownDays: series.unknownDays,
                                                  firstCardio: laneHistory.start.cardio,
                                                  today: Repository.localDayKey(Date()), days: days)
    }

    /// The cardio lane's room today (`LaneOutlook.headroom`), read over exactly the history a reading
    /// depends on — what the Coach checks a planned session against.
    func cardioRoomToday() async -> LaneHeadroom? {
        let sessions = await trainingSessions(days: TrainingLoadLanes.lookbackDays).sessions
        let resolution = await cardioLoads(for: sessions)
        let offset = TimeZone.current.secondsFromGMT()
        let laneHistory = await trainingLaneHistory(days: TrainingLoadLanes.lookbackDays)
        let series = TrainingLoadLanes.cardioSeries(sessions: sessions, resolution: resolution, tzOffsetSeconds: offset,
                                                    history: laneHistory)
        return LaneOutlook.headroom(dailyByDay: series.byDay, unknownDays: series.unknownDays,
                                    activity: series.activity, lane: .cardio, today: Repository.localDayKey(Date()))
    }

    /// Ledger rows priced with a different HR maximum than the current one — what the "recalculate
    /// history" action would change. A changed HR max never rewrites history on its own.
    func cardioLoadRowsWithOtherHRmax() async -> Int {
        guard let store = await storeHandle() else { return 0 }
        let current = Self.cardioLoadMaxHR(strainProfile)
        let rows = (try? await store.trainingSessionLoads(
            from: 0, to: Int.max, method: CardioLoadPricing.cardioLoadMethod,
            methodVersion: CardioLoadPricing.cardiovascularLoadRecipeVersion)) ?? []
        return rows.filter { $0.trimp != nil && abs($0.hrmaxUsed - current) >= 0.5 }.count
    }

    /// Recomputes every stored load with the current HR maximum, wherever the heart rate is still
    /// there. A session whose raw heart rate is gone keeps its row as it was: history that cannot be
    /// recomputed is never thrown away.
    func recomputeCardioLoadHistory() async {
        let sessions = await trainingSessions(days: TrainingHistoryWindow.allDays).sessions
        _ = await priceCardioSessions(sessions, budget: Int.max, recompute: true)
        await cardioLoadCache.removeAll()
    }

    /// Fills the whole ledger with the current method, newest first — the migration for analysis recipe
    /// AI-9. Resumable by construction: an interrupted run leaves the rows it wrote, and the next run
    /// computes only what is still missing. Rows of the former method are left in place, unread.
    func fillCardioLoadLedger() async {
        while !Task.isCancelled, await backfillCardioLoadLedger(limit: 200) > 0 {
            await Task.yield()
        }
        scheduleReadinessLoadContextRefresh()
    }

    nonisolated static func cardioLoadMaxHR(_ profile: StrainProfile?) -> Double {
        // A missing strain profile must not blank the whole lane: the population default is what every
        // other unprofiled Effort path uses, and the figure is a comparison against the wearer's own
        // recent level rather than an absolute claim.
        profile?.hrMax ?? Double(StrainScorer.defaultMaxHR())
    }

    /// The shared pricing pass (`CardioLoadPricing.price`). `recompute` ignores the ledger's answers (while
    /// keeping any row whose raw heart rate can no longer be read); otherwise final rows answer and only the
    /// rest is computed.
    private func priceCardioSessions(_ sessions: [UnifiedTrainingSession], budget initialBudget: Int,
                                     recompute: Bool) async -> (resolution: TrainingCardioLoadResolution, computed: Int) {
        let maxHR = Self.cardioLoadMaxHR(strainProfile)
        let sex = strainProfile?.sex ?? ""
        let reader = await storeHandle().map(storeReader)
        return await CardioLoadPricing.price(sessions, reader: reader, maxHR: maxHR, sex: sex,
                                             dataRevision: refreshSeq, cache: cardioLoadCache,
                                             budget: initialBudget, recompute: recompute)
    }

    // MARK: - Ledger rows

    /// Time in each heart-rate zone across a set of sessions, in minutes (`CardioLoadPricing`). Zones come from
    /// the CALLER's zone set (`ProfileStore.hrZoneSet`); nil when nothing in the window carried a usable trace.
    func sessionZoneMinutes(for sessions: [UnifiedTrainingSession], zoneSet: HRZoneSet,
                            duplicates: Set<String> = []) async -> CardioZoneSplit? {
        let reader = await storeHandle().map(storeReader)
        return await CardioLoadPricing.sessionZoneMinutes(for: sessions, reader: reader, zoneSet: zoneSet,
                                                          duplicates: duplicates)
    }

}
