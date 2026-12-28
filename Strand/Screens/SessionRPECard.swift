import SwiftUI
import StrandDesign
import StrandCore
import WhoopStore
#if canImport(UserNotifications)
import UserNotifications
#endif

// MARK: - Whole-session perceived load
//
// This is deliberately a user input. Set-level RPE describes individual lifts; heart-rate Effort
// describes cardiovascular work. Neither is the athlete's answer to "how demanding was the whole
// session?". Asking once, on the session detail, keeps that third signal explicit and reviewable.

struct SessionRPECard: View {
    let startTs: Int
    let sport: String
    let durationS: Double?

    @EnvironmentObject private var repo: Repository
    @State private var saved: SessionRPEEntry?
    @State private var draft = 7.0
    @State private var editing = false
    @State private var saving = false
    @State private var canonicalSessionId: String?

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            SectionHeader("Session load", overline: "Your perception",
                          trailing: saved.flatMap(loadText))
            NoopCard(tint: StrandPalette.metricCyan) {
                VStack(alignment: .leading, spacing: NoopMetrics.space2) {
                    if editing {
                        editor
                    } else if let saved {
                        savedState(saved)
                    } else {
                        emptyState
                    }
                }
            }
        }
        .task(id: startTs) {
            canonicalSessionId = await repo.canonicalTrainingSession(containingStartTs: startTs)?.id
            if let canonicalSessionId, let byId = await repo.sessionRPE(sessionId: canonicalSessionId) {
                saved = byId
            } else {
                saved = await repo.sessionRPE(at: startTs)
            }
            if let saved { draft = saved.rpe }
            await repo.refreshSessionRatingReminders()
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            Text("How demanding did the whole session feel?")
                .font(StrandFont.headline)
                .foregroundStyle(StrandPalette.textPrimary)
            Text("Rate it from 1 to 10. NOOP multiplies your rating by the session duration and keeps it separate from heart-rate and strength load.")
                .font(StrandFont.subhead)
                .foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Rate this session") {
                draft = 7
                editing = true
            }
            .buttonStyle(NoopButtonStyle(.secondary, fullWidth: true))
        }
    }

    private func savedState(_ entry: SessionRPEEntry) -> some View {
        HStack(alignment: .center, spacing: NoopMetrics.space3) {
            VStack(alignment: .leading, spacing: 3) {
                Text(String(localized: "RPE \(rpeNumber(entry.rpe))"))
                    .font(StrandFont.number(26))
                    .foregroundStyle(StrandPalette.textPrimary)
                Text(loadExplanation(entry.rpe))
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(ratingTiming(entry))
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
            }
            Spacer(minLength: 8)
            Button("Edit") {
                draft = entry.rpe
                editing = true
            }
            .buttonStyle(.plain)
            .foregroundStyle(StrandPalette.accent)
        }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space3) {
            HStack(alignment: .firstTextBaseline) {
                Text("Whole-session RPE")
                    .font(StrandFont.headline)
                    .foregroundStyle(StrandPalette.textPrimary)
                Spacer()
                Text(String(localized: "\(rpeNumber(draft)) / 10"))
                    .font(StrandFont.number(22))
                    .foregroundStyle(StrandPalette.metricCyan)
                    .monospacedDigit()
            }
            Slider(value: $draft, in: 1...10, step: 0.5)
                .tint(StrandPalette.metricCyan)
                .accessibilityLabel("Whole-session RPE")
                .accessibilityValue(String(localized: "\(rpeNumber(draft)) out of 10"))
            HStack {
                Text("1")
                Spacer()
                Text("How the complete workout felt")
                Spacer()
                Text("10")
            }
            .font(StrandFont.caption)
            .foregroundStyle(StrandPalette.textTertiary)
            HStack(spacing: NoopMetrics.space2) {
                if saved != nil {
                    Button("Remove") { Task { await remove() } }
                        .buttonStyle(NoopButtonStyle(.secondary, fullWidth: true))
                        .disabled(saving)
                }
                Button("Save rating") { Task { await save() } }
                    .buttonStyle(NoopButtonStyle(.primary, fullWidth: true))
                    .disabled(saving)
            }
        }
    }

    private func loadText(_ entry: SessionRPEEntry) -> String? {
        guard let load = entry.load(durationS: durationS) else { return nil }
        return String(localized: "\(Int(load.rounded())) AU")
    }

    private func loadExplanation(_ rpe: Double) -> String {
        guard let minutes = durationMinutes else {
            return String(localized: "Rating saved · duration unavailable")
        }
        // Whole minutes: "2,85 min" was the arithmetic, not a duration anyone reads.
        return String(localized: "RPE \(rpeNumber(rpe)) × \(WorkoutDuration.displayedMinutes(seconds: minutes * 60)) min · sRPE load")
    }

    private func rpeNumber(_ value: Double) -> String {
        if value.rounded() == value {
            return String(Int(value.rounded()))
        }
        return value.formatted(.number.precision(.fractionLength(1)).locale(AppLanguage.activeLocale))
    }

    private var durationMinutes: Double? {
        SessionRPEEntry.durationMinutes(durationS)
    }

    @MainActor
    private func save() async {
        saving = true
        if await repo.recordSessionRPE(draft, startTs: startTs, sport: sport,
                                       sessionId: canonicalSessionId) {
            if let canonicalSessionId {
                saved = await repo.sessionRPE(sessionId: canonicalSessionId)
            } else {
                saved = await repo.sessionRPE(at: startTs)
            }
            editing = false
            SessionRPEReminder.cancel(startTs: startTs)
        }
        saving = false
    }

    @MainActor
    private func remove() async {
        saving = true
        if let entry = saved, await repo.deleteSessionRPE(id: entry.id) {
            saved = nil
            editing = false
        }
        saving = false
    }
}

private extension SessionRPECard {
    func ratingTiming(_ entry: SessionRPEEntry) -> String {
        switch entry.timing(durationS: durationS) {
        case .unknown: return String(localized: "Rating time unknown")
        case .about30Minutes: return String(localized: "Rated about 30 minutes after training")
        case .immediately: return String(localized: "Rated immediately after training")
        case .later: return String(localized: "Rated later")
        }
    }
}

#if canImport(UserNotifications)
/// The 1 to 10 question after a workout, outside the app (decision 3 of the app-wide review, 2026-12-17). A voice of the
/// ledger (`NotificationVoice.workoutRating`): planned for half an hour after the session, it asks whether the dial,
/// a pause or its switch lets it through then, and it yields when the app already asked about that session inside.
/// Five grouped answers write the same session rating the card writes, in the notification centre and on the watch
/// (which shows the phone's buttons and hands the answer back to it); a tap or "Rate exactly" opens this session's
/// rating. A rating given anywhere takes a pending reminder back (`dropAnswered`, run whenever the app comes forward
/// or goes back).
enum SessionRPEReminder {
    nonisolated static let category = "noop.sessionRating"
    nonisolated static let rateAction = "noop.rating.open"
    nonisolated static let idPrefix = "session-rpe-reminder-"
    nonisolated static let startKey = "sessionRatingStartTs"
    nonisolated static let sportKey = "sessionRatingSport"
    nonisolated static let sessionKey = "sessionRatingSessionId"
    nonisolated static let durationKey = "sessionRatingDurationS"

    /// The label of one answer button: the group's word and the rating it writes.
    static func title(_ answer: NotificationVoice.RatingAnswer) -> String {
        switch answer.key {
        case "easy": return String(localized: "Easy, \(answer.rpe)")
        case "moderate": return String(localized: "Moderate, \(answer.rpe)")
        case "hard": return String(localized: "Hard, \(answer.rpe)")
        case "very-hard": return String(localized: "Very hard, \(answer.rpe)")
        default: return String(localized: "All you had, \(answer.rpe)")
        }
    }

    /// Adds the rating category to the ones already registered, instead of replacing them.
    static func registerCategory() async {
        let answers = NotificationVoice.ratingAnswers.map {
            UNNotificationAction(identifier: NotificationVoice.ratingAction($0), title: title($0), options: [])
        }
        let open = UNNotificationAction(identifier: rateAction, title: String(localized: "Rate exactly"),
                                        options: [.foreground])
        let ours = UNNotificationCategory(identifier: category, actions: answers + [open], intentIdentifiers: [],
                                          options: [.customDismissAction])
        let centre = UNUserNotificationCenter.current()
        let existing = await centre.notificationCategories()
        centre.setNotificationCategories(existing.filter { $0.identifier != category }.union([ours]))
    }

    static func synchronize(_ candidates: [SessionRatingReminders.Candidate], now: Int) async {
        let centre = UNUserNotificationCenter.current()
        let pending = await centre.pendingNotificationRequests()
        let allowed = Set(candidates.map(\.id))
        centre.removePendingNotificationRequests(withIdentifiers: pending.filter {
            $0.identifier.hasPrefix(idPrefix) && !allowed.contains($0.identifier)
        }.map(\.identifier))
        let settings = await centre.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
        await registerCategory()
        let book = await VoiceGate.book()
        for candidate in candidates {
            let fire = Date(timeIntervalSince1970: Double(candidate.fireTs))
            let entry = NotificationVoice.ratingEntryID(startTs: candidate.startTs)
            // The dial, a pause running then, its switch, and the session's moment: when the app already asked about
            // this session inside, the reminder stays unsent.
            let may: Bool
            if let book {
                may = await book.mayPlan(.workoutRating, id: entry, fireDay: Repository.localDayKey(fire),
                                         fireAt: candidate.fireTs, momentKey: String(candidate.startTs))
            } else {
                may = VoiceGate.mayPlan(.workoutRating, at: fire)
            }
            guard may else {
                centre.removePendingNotificationRequests(withIdentifiers: [candidate.id])
                continue
            }
            let content = UNMutableNotificationContent()
            let sport = candidate.sport
            content.title = String(localized: "How did the session feel?")
            content.body = String(localized: "Rate \(sport) from 1 to 10 for your Session Load.")
            content.categoryIdentifier = category
            content.userInfo = [startKey: candidate.startTs, sportKey: sport, sessionKey: candidate.sessionId,
                                durationKey: candidate.endTs - candidate.startTs]
            VoiceGate.dress(content, .workoutRating, id: entry, planned: true)
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: Double(max(1, candidate.fireTs - now)), repeats: false)
            try? await centre.add(UNNotificationRequest(identifier: candidate.id, content: content, trigger: trigger))
        }
    }

    static func cancel(startTs: Int) {
        Task {
            let centre = UNUserNotificationCenter.current()
            let pending = await centre.pendingNotificationRequests()
            let ids = pending.filter {
                ($0.content.userInfo[startKey] as? Int) == startTs || $0.identifier == "\(idPrefix)\(startTs)"
            }.map(\.identifier)
            centre.removePendingNotificationRequests(withIdentifiers: ids)
            let delivered = await centre.deliveredNotifications().filter {
                ($0.request.content.userInfo[startKey] as? Int) == startTs
            }.map(\.request.identifier)
            centre.removeDeliveredNotifications(withIdentifiers: delivered)
        }
    }

    /// Takes back every pending reminder whose session got its rating since it was planned, wherever it was given
    /// (the card, the moment after a workout, "How was yesterday?", the watch, a shortcut).
    static func dropAnswered(store: WhoopStore) async {
        let centre = UNUserNotificationCenter.current()
        for request in await centre.pendingNotificationRequests() where request.identifier.hasPrefix(idPrefix) {
            guard let start = request.content.userInfo[startKey] as? Int else { continue }
            let rows = (try? await store.trainingSessionRatings(from: start, to: start)) ?? []
            if rows.contains(where: { $0.workoutStartTs == start }) {
                centre.removePendingNotificationRequests(withIdentifiers: [request.identifier])
            }
        }
    }

    /// The wearer answered the notification: a grouped answer is stored as the session's rating; a tap or "Rate
    /// exactly" opens this session's rating; a dismissal puts it away in the ledger.
    @MainActor
    static func handle(actionIdentifier: String, userInfo: [AnyHashable: Any], deliveredAt: Date) async {
        guard let start = userInfo[startKey] as? Int else { return }
        let sport = userInfo[sportKey] as? String ?? ""
        let entry = NotificationVoice.ratingEntryID(startTs: start)
        let book = await VoiceGate.book()
        // A planned notification is in the ledger once it arrived; record it before marking it.
        await book?.recordArrived(NotificationVoice.workoutRating.candidate(id: entry, momentKey: String(start)),
                                  day: Repository.localDayKey(deliveredAt), at: Int(deliveredAt.timeIntervalSince1970))
        if actionIdentifier == UNNotificationDismissActionIdentifier {
            await book?.putAway(entry)
            return
        }
        if let rpe = NotificationVoice.rating(action: actionIdentifier) {
            guard let repo = AppModel.shared?.repo ?? JournalReminder.repository else { return }
            if await repo.recordSessionRPE(Double(rpe), startTs: start, sport: sport,
                                           sessionId: userInfo[sessionKey] as? String) {
                await book?.answered(entry, answer: String(rpe))
            }
            return
        }
        await book?.acted(entry)
        YesterdayCheckCenter.shared.openRating(startTs: start, sport: sport, durationS: (userInfo[durationKey] as? Int).map(Double.init))
    }
}
#else
enum SessionRPEReminder {
    static func synchronize(_ candidates: [SessionRatingReminders.Candidate], now: Int) async {}
    static func cancel(startTs: Int) {}
}
#endif
