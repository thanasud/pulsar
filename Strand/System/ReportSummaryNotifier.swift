import Foundation
@preconcurrency import UserNotifications
import StrandCore
import StrandDesign
import WhoopStore

/// The morning and the workout summary, without a coach (2026-12-23). Android has sent both since #517; on Apple the
/// voices page offered their switches and nothing spoke. When each may go out is the core's (`ReportSummary`), its words
/// are `ReportSummaryText`; this reads what it decides over, posts, and keeps what was already said.
///
/// Both start off, as on Android. Analysis migration required: no.
@MainActor
enum ReportSummaryNotifier {
    /// The keys Android keeps the same choices under.
    nonisolated static let morningKey = "noop.report.morningRecap"
    nonisolated static let workoutKey = "noop.report.postWorkout"
    private static let lastDayKey = "noop.report.lastMorningDay"
    private static let coveredKey = "noop.report.workoutsCoveredUntil"

    private static var running = false

    nonisolated static func isAnyOn(_ d: UserDefaults = .standard) -> Bool {
        d.bool(forKey: morningKey) || d.bool(forKey: workoutKey)
    }

    /// Turning the workout summary on speaks of the workouts to come, never of one that is already there.
    static func workoutsTurnedOn(repo: Repository, defaults d: UserDefaults = .standard) async {
        let newest = await repo.workoutRows(days: 2, reconcileHrCap: 0).map(\.endTs).max() ?? 0
        d.set(max(newest, d.integer(forKey: coveredKey)), forKey: coveredKey)
    }

    /// Called after every read of the stored data; most calls find nothing due.
    static func runIfDue(repo: Repository, coach: AICoachEngine, now: Date = Date()) async {
        guard !running else { return }
        running = true
        defer { running = false }
        // Without the permission nothing is settled: the same night or workout still counts once it is given.
        guard await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .authorized,
              await repo.storeHandle() != nil else { return }
        let d = UserDefaults.standard
        if d.bool(forKey: morningKey) { await morning(repo: repo, coach: coach, now: now, defaults: d) }
        if d.bool(forKey: workoutKey) { await workout(repo: repo, coach: coach, now: now, defaults: d) }
    }

    private static func morning(repo: Repository, coach: AICoachEngine, now: Date, defaults d: UserDefaults) async {
        let today = Repository.localDayKey(now)
        guard d.string(forKey: lastDayKey) != today else { return }
        // The rings as Today draws them; a score carried over from an earlier night is not last night's.
        let snapshot = await TodaySnapshot.read(repo: repo, now: now)
        guard snapshot.todayRow?.day == today, snapshot.todayRow?.totalSleepMin != nil,
              let nightEnd = repo.sleeps.map(\.endTs).filter({ $0 <= Int(now.timeIntervalSince1970) }).max() else { return }
        var charge: Double?
        if case .scored(let pct) = snapshot.charge { charge = pct }
        guard let text = ReportSummaryText.morning(charge: charge, chargeName: DomainTheme.charge.productName,
                                                   rest: snapshot.restDay == today ? snapshot.rest : nil,
                                                   restName: DomainTheme.rest.productName) else { return }
        let clock = Calendar.current.dateComponents([.hour, .minute], from: now)
        let verdict = ReportSummary.morning(
            nightDay: today, today: today, lastDay: d.string(forKey: lastDayKey),
            minuteOfDay: (clock.hour ?? 0) * 60 + (clock.minute ?? 0),
            secondsAwake: Int(now.timeIntervalSince1970) - nightEnd,
            unsettled: await coach.unconfirmedWakeNeedingReview(now: now) != nil,
            quiet: QuietHoursReader.isQuiet(now), taken: VoiceGate.morningOwner(over: .morningReport, at: now) != nil)
        guard verdict != .wait else { return }
        d.set(today, forKey: lastDayKey)
        let id = "morning-report.\(today)"
        // The dial, a pause, its switch and a morning the app already spoke inside decide last (`ConversationLedger`).
        guard verdict == .send, await VoiceGate.ask(.morningReport, id: id, at: now) else { return }
        await post(text, voice: .morningReport, id: id, identifier: "noop.morningReport")
    }

    private static func workout(repo: Repository, coach: AICoachEngine, now: Date, defaults d: UserDefaults) async {
        // Switched on without the page having set the mark (a restored backup): start from here, not from history.
        guard d.object(forKey: coveredKey) != nil else { return await workoutsTurnedOn(repo: repo, defaults: d) }
        // Detected stretches are asked about, not logged (`ActivitySuggestionNotifier`).
        let rows = await repo.workoutRows(days: 2, reconcileHrCap: 0)
            .filter { WorkoutSource.classify($0.source) != .detected }
        guard let row = ReportSummary.workoutDue(rows, coveredUntil: d.integer(forKey: coveredKey),
                                                 now: Int(now.timeIntervalSince1970), start: { $0.startTs },
                                                 end: { $0.endTs }) else { return }
        let verdict = ReportSummary.workout(quiet: QuietHoursReader.isQuiet(now),
                                            coachSpeaks: coach.speaksAfterWorkout(row, now: now))
        guard verdict != .wait else { return }
        d.set(row.endTs, forKey: coveredKey)
        let id = "workout-summary.\(row.startTs)"
        guard verdict == .send, await VoiceGate.ask(.workoutSummary, id: id, at: now) else { return }
        let scale = UnitPrefs.currentEffortScale()
        let text = ReportSummaryText.workout(sport: WorkoutSource.localizedDisplaySport(row.sport),
                                             effort: row.strain.map { UnitFormatter.effortWithScale($0, scale: scale) },
                                             effortName: DomainTheme.effort.productName,
                                             seconds: row.durationS ?? Double(row.endTs - row.startTs), avgHr: row.avgHr)
        await post(text, voice: .workoutSummary, id: id, identifier: "noop.workoutSummary",
                   userInfo: [NotificationTap.workoutStartKey: row.startTs, NotificationTap.workoutSportKey: row.sport])
    }

    private static func post(_ text: (title: String, body: String), voice: NotificationVoice, id: String,
                             identifier: String, userInfo: [AnyHashable: Any] = [:]) async {
        let content = UNMutableNotificationContent()
        content.title = text.title
        content.body = text.body
        content.userInfo = userInfo
        VoiceGate.dress(content, voice, id: id)
        try? await UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
    }
}
