import Foundation
import StrandAnalytics
import StrandCore
import WhoopStore

/// Momentum for the Android app (parity plan 1.2): the feed the iOS Today card and dashboards show, assembled the
/// way `DashboardMomentum` assembles it from what a screen without Today's full state can supply, then built,
/// ranked and worded by the shared `MomentumResolver` and `MomentumBuilder`. Texts arrive in the wearer's language
/// through `CoreLocalization`.
///
/// The host supplies what only it holds, as `DashboardMomentum.LiveInput` does on Apple: the health alert in its own
/// banner's words, the strap's remaining runtime and the cycle phase (only when cycle tracking is on). Today's steps
/// are measured when the strap or Apple Health counted them, else the strap estimate flagged as one. Left nil as on
/// the Apple dashboards: the explicit sick or injured status and the calibration copy.
public enum CoreMomentum {
    public struct Message: Encodable {
        public var kind: String, tone: String, headline: String, detail: String, actionLine: String?
        public var progress: Double?, progressLabel: String?, progressChip: String?, deltaText: String?
        /// `MomentumMessage.compactDelta`: the figure a one-line row shows, nil where the headline already says it.
        public var compactDelta: String?
        public var actionTitle: String?, destination: String?
        /// A lively moment's answers (`MomentumMessage.answers`): the morning talk's, a workout's "How did it feel?".
        public var answers: [Answer] = []
        public var answerKey: String?
        public var answered: Int?
    }

    public struct Answer: Encodable { public var value: Int, title: String }

    public struct Output: Encodable { public var messages: [Message] }

    /// The ranked feed for today. `snoozedRaw`, `lastKind` and `lastAt` are the dwell bookkeeping Android keeps
    /// under the same keys as the Apple screens (`DashboardMomentum.Keys`).
    @MainActor
    public static func feed(reader: StoreReader, settings: CoreGoals.Settings, hrvEpoch: Double,
                            recoveryEpoch: Double, snoozedRaw: String, lastKind: String, lastAt: Double,
                            healthAlertCopy: String? = nil, strapHoursRemaining: Double? = nil,
                            cyclePhase: String? = nil, cycleDayLow: Int? = nil, cycleDayHigh: Int? = nil,
                            dismissedWorkouts: [String] = [], patternsShown: Bool? = nil,
                            distanceSystem: String? = nil, inbox: String? = nil, ratingPrompt: String? = nil,
                            now: Date = Date()) async throws -> Output {
        let todayKey = LogicalDay.key(now)
        let from = StoreReader.localDayKey(now.addingTimeInterval(-60 * 86_400))
        let to = StoreReader.localDayKey(now.addingTimeInterval(86_400))
        let imported = await reader.unionDailyMetrics(from: from, to: to)
        let computed = await reader.unionComputedDailyMetrics(from: from, to: to)
        let days = StoreReader.mergeDaily(imported: imported, computed: computed).filter { $0.day <= todayKey }
        let display = days.last { $0.day == todayKey }
        let nowTs = Int(now.timeIntervalSince1970)
        let anchor = AnalyticsEngine.dayString(nowTs, offsetSec: TimeZone.current.secondsFromGMT(for: now))
        // Today's Charge baseline reads the `ChargeBaselines.windowDays` nights before today (AI-34), a longer
        // reach than the 60 days the momentum context shows.
        let chargeFrom = StoreReader.localDayKey(now.addingTimeInterval(-Double(ChargeBaselines.windowDays + 1) * 86_400))
        let baselines = ChargeBaselines.resolve(imported: await reader.unionDailyMetrics(from: chargeFrom, to: to),
                                                own: await reader.unionComputedDailyMetrics(from: chargeFrom, to: to),
                                                scoredDay: anchor, hrvEpoch: hrvEpoch, recoveryEpoch: recoveryEpoch)
        let appleSteps = ((try? await PhoneHealthReads.daily(store: reader.store, from: todayKey, to: todayKey)) ?? [])
            .first { $0.day == todayKey }?.steps

        var c = MomentumBuilder.Context()
        // The morning talk and an honoured workout, worded and checked against repeats (`LivelyMomentsText`).
        c.moments = await LivelyMomentsText.messages(reader: reader, now: now, dismissedDetectedSpans: dismissedWorkouts,
                                                     patternsShown: patternsShown,
                                                     distance: distanceSystem.flatMap(UnitSystem.init(rawValue:)),
                                                     inbox: AppMessageInbox.decode(inbox),
                                                     ratingPrompt: ratingPrompt.flatMap(SessionRatingPrompt.init(rawValue:)))
        c.displayDay = display
        c.allDays = days
        c.hrvBaseline = baselines.hrv
        c.restTraits = await reader.restTraits(from: from, to: to)
        c.dayKey = todayKey
        c.isToday = true
        let lastScored = CarriedRecovery.lastScored(days: days, selectedDayKey: todayKey, isToday: true,
                                                    todayScored: display?.recovery != nil, isCalibrating: false)
        c.lastScoredDay = lastScored
        c.carriedCaption = lastScored.map { CarriedRecovery.caption(priorDayKey: $0.day, todayKey: todayKey) }
        // `DailyStepsReading.resolve`: the strap's own count, else Apple Health's for the same day, else the strap
        // estimate for the day, which the builder only reads qualitatively.
        if let steps = display?.steps ?? appleSteps {
            c.measuredSteps = steps
        } else if let estimate = await reader.exploreSeries(key: "steps_est", source: MetricResolver.whoopSource,
                                                            from: todayKey, to: todayKey, dailyRows: days,
                                                            suppressedSleepWakeDays: []).last(where: { $0.day == todayKey }) {
            c.estimatedSteps = Int(estimate.value.rounded())
        }
        c.healthAlertCopy = healthAlertCopy
        c.strapHoursRemaining = strapHoursRemaining
        // The one resolved phase (`CycleCurrentPhase`: period, follicular, shift, luteal) as the iPhone names it; an
        // engine phase from an older caller is still understood.
        if let phase = cyclePhase.flatMap(CyclePagePhase.init(rawValue:)) {
            c.cyclePhaseTitle = MomentumCopy.cyclePhaseTitle(resolved: phase)
            c.cycleDayRange = MomentumCopy.cycleDayRange(low: cycleDayLow, high: cycleDayHigh)
        } else if let phase = cyclePhase.flatMap(CyclePhaseEngine.Phase.init(rawValue:)) {
            c.cyclePhaseTitle = MomentumCopy.cyclePhaseTitle(phase)
            c.cycleDayRange = MomentumCopy.cycleDayRange(low: cycleDayLow, high: cycleDayHigh)
        }
        // A session agreed for today and not yet recorded, through the selector the plan card uses
        // (`DashboardMomentum.context`).
        if let next = PlanTodaySelection.next(from: CoachPlanStore.shared.proposals, today: todayKey, now: now),
           next.day == todayKey, PlanTodaySelection.shouldFlagInMomentum(next, now: now),
           (display?.exerciseCount ?? 0) == 0 {
            c.openPlannedSessionToday = next.sport
        }

        let source = try await CoreGoals.source(reader: reader, settings: settings, now: now)
        return try await CoreGoalState.read(store: reader.store) { context in
            c.stepGoal = context.actions.dailyStepGoal.flatMap { action -> Int? in
                if case .steps(let minimum) = action.requirement { return minimum } else { return nil }
            } ?? 0
            let model = CoreGoals.evaluate(source: source, context: context, now: now)
            let messages = MomentumResolver.feed(context: c, snoozedRaw: snoozedRaw, lastKind: lastKind,
                                                 lastAt: lastAt, retrospective: false,
                                                 periodSnapshots: model.periodSnapshots,
                                                 longTerm: model.snapshots, now: now)
            return Output(messages: messages.map { m in
                Message(kind: m.kind.rawValue, tone: m.tone.rawValue, headline: m.headline, detail: m.detail,
                        actionLine: m.actionLine, progress: m.progress?.fraction, progressLabel: m.progress?.label,
                        progressChip: m.progress?.chipText, deltaText: m.deltaText, compactDelta: m.compactDelta, actionTitle: m.action?.title,
                        destination: m.action?.destination.rawValue,
                        answers: m.answers.map { Answer(value: $0.value, title: $0.title) },
                        answerKey: m.answerKey, answered: m.answered)
            })
        }
    }

    /// Stores a tapped answer of a lively moment (`LivelyMomentsText.answer`).
    public static func answer(store: WhoopStore, kind: String, key: String, value: Int) async {
        guard let kind = MomentumKind(rawValue: kind) else { return }
        await LivelyMomentsText.answer(store: store, kind: kind, key: key, value: value)
    }

    /// The snoozed kinds after hiding one for the rest of the logical day (`MomentumResolver.snoozing`).
    @MainActor
    public static func snooze(kind: String, snoozedRaw: String, now: Date = Date()) -> String {
        guard let kind = MomentumKind(rawValue: kind) else { return snoozedRaw }
        return MomentumResolver.snoozing(kind, into: snoozedRaw, now: now)
    }
}
