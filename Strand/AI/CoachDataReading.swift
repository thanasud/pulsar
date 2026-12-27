import Foundation
import StrandAnalytics
import StrandCore
import StrandTraining
import WhoopProtocol
import WhoopStore

/// The reads and writes the coach makes on the wearer's data (Android parity plan, Coach step 1). Apple's
/// `Repository` answers them (`CoachDataReading+Repository.swift`); the Android core is meant to answer them over its
/// `StoreReader`, the way `GoalInputReading` already does for the goals, so `AICoach` can move into a package that
/// does not see `Repository`. Requirements carry no default arguments; the defaults Repository's methods have live
/// in the extension below, so call sites read the same as before.
@MainActor
protocol CoachDataReading: AnyObject {
    var days: [DailyMetric] { get }
    var sleeps: [CachedSleepSession] { get }
    var loaded: Bool { get }
    var deviceId: String { get }
    /// The maximum heart rate the cardio lane prices with, and the profile's sex for the TRIMP coefficient.
    var cardioLoadMaxHR: Double { get }
    var strainProfileSex: String { get }
    var readinessLoadContext: ReadinessLoadContext? { get }
    /// The morning advice every surface shows (Training Load plan, phase 2, Q23): the coach follows it.
    var trainingGuidance: TrainingGuidanceReader.Snapshot? { get }
    /// The baselines `day`'s Charge was scored against (AI-34: the nights before it, `ChargeBaselines`), the
    /// one funnel every Charge explanation reads. nil for a nil day or before the first load.
    func chargeBaselines(forDay day: String?) -> ChargeBaselines.Resolved?
    /// The stored traits each night's Rest was scored with (`RestTraitLookup`, AI-34).
    var restTraits: RestTraitLookup { get }

    func storeHandle() async -> WhoopStore?
    func refresh(days nDays: Int) async

    /// The workouts the coach may speak about and send to its provider, Strava's held back (`CoachWorkouts`, G8). The
    /// only reader of workouts for anything that reaches a prompt; `workoutRows` below is its rows.
    func coachWorkouts(days: Int, reconcileHrCap: Int?) async -> CoachWorkouts
    /// Every workout, for matching the plan to what was trained on this device. Never put these into a prompt.
    func planMatchingWorkouts(days: Int) async -> [WorkoutRow]
    func workoutZoneMinutes(from: Int, to: Int, zoneSet: HRZoneSet, source: String) async -> [Double]?
    func strapSessionEnergy(for rows: [WorkoutRow], maxDays: Int) async -> [String: Double]
    func resolvedStrengthHistory(days: Int) async -> ResolvedStrengthHistory
    func nativeTrainingExercises() async -> [TrainingExercise]
    func cardioRoomToday() async -> LaneHeadroom?
    /// The VO₂max the wearer entered and the day it was measured (`MeasuredVO2`'s first source); nil without one.
    func enteredVO2max() -> (day: String, value: Double)?

    func series(key: String, source: String, days: Int, fullHistory: Bool) async -> [(day: String, value: Double)]
    func exploreSeries(key: String, source: String, days: Int, fullHistory: Bool) async
        -> [(day: String, value: Double)]
    func resolvedSeries(key: String, source preferredSource: String, days: Int, fullHistory: Bool) async
        -> MetricSeriesResolution
    func availableKeys(source: String) async -> [String]
    func metricSources(key: String) async -> [String]
    func metricCatalog() async -> [MetricCatalogEntry]

    func hrSamples(from: Int, to: Int, limit: Int) async -> [HRSample]
    func rrIntervals(from: Int, to: Int, limit: Int) async -> [RRInterval]
    func stepSamplesFromBusiestSource(from: Int, to: Int) async -> [StepSample]
    /// Today's hourly stress, resolved the way the Stress screen, Today and the widget resolve it (one lens,
    /// one motion gate, one reading): `StressDayCurve` on Apple, `CoreStress` on the core host. `.empty` when
    /// nothing can be scored.
    func daytimeStressToday() async -> DaytimeStress.Result
    func latestHRSampleTs() async -> Int?
    func restingHrByDay(fromDay: String, toDay: String) async -> [String: Double]
    func sleepSessions(from: Int, to: Int, limit: Int) async -> [CachedSleepSession]
    func allSleepSessions(days: Int) async -> [CachedSleepSession]
    func habitualWakeSec(days: Int) async -> Int?
    func habitualMidsleepSec(days: Int) async -> Int?

    func todayEnergy(profile: UserProfile) async -> DailyEnergySummary?
    func energySummaries(days: Int, profile: UserProfile) async -> [DailyEnergySummary]
    func energyPeakMETByDay(fromDay: String, toDay: String) async -> [String: Double]
    func activeEnergyByDay(days: Int) async -> [String: Double]
    func adaptiveExpenditureEstimate(asOf: Date) async -> AdaptiveExpenditureEstimate?

    func weightSeries(days: Int) async -> [WeightPoint]
    func bodyMetrics(days: Int) async -> BodyMetrics
    func moodSeries(days: Int) async -> [(day: String, value: Double)]
    func hydrationHistory(days: Int, now: Date) async -> [(day: String, value: Double)]
    func hydrationGoalML(profileSex: String) -> Int
    func journalEntries(days: Int) async -> [JournalEntry]
    /// The journal for the coach: English names, private entries registered with the sensitivity policy.
    func coachJournalEntries(days: Int) async -> [JournalEntry]
    /// The last year in words for the memory (`DayPicture.memoryPictures`), with the journal answers the caller may
    /// pass on.
    func dayPictures(journal: [JournalEntry]) async -> [DayPicture.Picture]
    /// The journal's entries as the wearer has them, named in the app's language.
    func journalBookEntries() async -> [JournalBook.Entry]
    func logWeight(kg: Double, at: Date, note: String?, source: WeightSource) async -> BodyWeightRow?
    /// Removes a weigh-in NOOP owns; false for an unknown id. The undo of a weigh-in the coach logged.
    @discardableResult
    func deleteWeight(id: String) async -> Bool

    /// The wearer's profile as the coach reads it (Apple's `ProfileStore`, Android's preferences).
    func coachProfile() -> CoachProfile

    /// Host hooks: work the coach starts that the host still owns (the check-in notification schedule, and
    /// the Training Load screen's reading rendered through `CoachTrainingLoadBrief`).
    func refreshCoachCheckIn() async
    func trainingLoadBrief() async -> String

    /// Answers whether the answer was stored, so a screen that let the question go can bring it back (wave 3).
    @discardableResult
    func saveJournalAnswer(day: String, question: String, answeredYes: Bool, notes: String?) async -> Bool
    /// Answers whether the answer was stored.
    @discardableResult
    func saveJournalNumeric(day: String, question: String, value: Double, notes: String?) async -> Bool
}

/// Repository's default arguments, for callers holding the protocol.
extension CoachDataReading {
    func refresh() async { await refresh(days: 120) }
    func workoutRows(days: Int, reconcileHrCap: Int?) async -> [WorkoutRow] {
        await coachWorkouts(days: days, reconcileHrCap: reconcileHrCap).rows
    }
    func workoutRows(days: Int = 4000) async -> [WorkoutRow] { await workoutRows(days: days, reconcileHrCap: nil) }
    func workoutZoneMinutes(from: Int, to: Int, zoneSet: HRZoneSet) async -> [Double]? {
        await workoutZoneMinutes(from: from, to: to, zoneSet: zoneSet, source: "")
    }
    func strapSessionEnergy(for rows: [WorkoutRow]) async -> [String: Double] {
        await strapSessionEnergy(for: rows, maxDays: 120)
    }
    func resolvedStrengthHistory() async -> ResolvedStrengthHistory { await resolvedStrengthHistory(days: 4_000) }
    func series(key: String, source: String, days: Int = 4000) async -> [(day: String, value: Double)] {
        await series(key: key, source: source, days: days, fullHistory: false)
    }
    func exploreSeries(key: String, source: String, days: Int = 4000) async -> [(day: String, value: Double)] {
        await exploreSeries(key: key, source: source, days: days, fullHistory: false)
    }
    func resolvedSeries(key: String, source: String, days: Int = 4000) async -> MetricSeriesResolution {
        await resolvedSeries(key: key, source: source, days: days, fullHistory: false)
    }
    func hrSamples(from: Int, to: Int) async -> [HRSample] { await hrSamples(from: from, to: to, limit: 8000) }
    func rrIntervals(from: Int, to: Int) async -> [RRInterval] { await rrIntervals(from: from, to: to, limit: 8000) }
    func sleepSessions(from: Int, to: Int) async -> [CachedSleepSession] {
        await sleepSessions(from: from, to: to, limit: 100)
    }
    func habitualWakeSec() async -> Int? { await habitualWakeSec(days: 4000) }
    func habitualMidsleepSec() async -> Int? { await habitualMidsleepSec(days: 4000) }
    func energySummaries(profile: UserProfile) async -> [DailyEnergySummary] {
        await energySummaries(days: 30, profile: profile)
    }
    func adaptiveExpenditureEstimate() async -> AdaptiveExpenditureEstimate? {
        await adaptiveExpenditureEstimate(asOf: Date())
    }
    func weightSeries() async -> [WeightPoint] { await weightSeries(days: 4000) }
    func bodyMetrics() async -> BodyMetrics { await bodyMetrics(days: 4_000) }
    func moodSeries() async -> [(day: String, value: Double)] { await moodSeries(days: 4000) }
    func hydrationHistory(days: Int = 7) async -> [(day: String, value: Double)] {
        await hydrationHistory(days: days, now: Date())
    }
    func journalEntries() async -> [JournalEntry] { await journalEntries(days: 4000) }
    func coachJournalEntries() async -> [JournalEntry] { await coachJournalEntries(days: 4000) }
    @discardableResult
    func logWeight(kg: Double, at: Date = Date()) async -> BodyWeightRow? {
        await logWeight(kg: kg, at: at, note: nil, source: .manual)
    }
    @discardableResult
    func saveJournalAnswer(day: String, question: String, answeredYes: Bool) async -> Bool {
        await saveJournalAnswer(day: day, question: question, answeredYes: answeredYes, notes: nil)
    }
    @discardableResult
    func saveJournalNumeric(day: String, question: String, value: Double) async -> Bool {
        await saveJournalNumeric(day: day, question: question, value: value, notes: nil)
    }

    /// Whether the wearer is up after today's main night ended. Confirmation ("I'm up" or wake confirmed)
    /// returns immediately without reading the store; no main night ending today counts as up.
    func wearerIsUp(now: Date = Date(), defaults: UserDefaults = .standard) async -> Bool {
        let today = LogicalDay.key(now)
        if CoachBriefStamp.upConfirmed(today: today, defaults: defaults)
            || CoachBriefStamp.wakeConfirmed(today: today, defaults: defaults) {
            return true
        }
        let sessions = await allSleepSessions(days: 2)
        let offset = TimeZone.current.secondsFromGMT()
        let habitual = await habitualMidsleepSec()
        let wakeTs = SleepNight.days(sessions)
            .compactMap { SleepNight.main($0, offsetSec: offset, habitualMidsleepSec: habitual)?.wake }
            .filter { LogicalDay.key(Date(timeIntervalSince1970: TimeInterval($0))) == today }
            .max()
        guard let wakeTs else { return true }
        let nowTs = Int(now.timeIntervalSince1970)
        let steps = await stepSamplesFromBusiestSource(from: wakeTs, to: nowTs)
        return MorningWake.isUp(sleepEndTs: wakeTs, steps: steps, nowTs: nowTs, confirmed: false)
    }
}

/// What the coach reads from the wearer's profile: a value, so it links without Apple's `ProfileStore`.
struct CoachProfile {
    var sex: String
    var age: Int
    var heightCm: Double
    var weightKg: Double
    var hrMax: Int
    var hrZoneSet: HRZoneSet
    /// The profile as the energy and analytics paths take it (`Repository.analyticsProfile`).
    var analytics: UserProfile
}
