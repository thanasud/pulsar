import Foundation
@preconcurrency import UserNotifications
import StrandAnalytics
import StrandCore

/// The evening journal reminder: one notification a day at a time the wearer picks, quiet on a day the
/// wearer already made an entry on. Off by default and on-device only, like every other reminder here.
///
/// Single dates rather than one repeating trigger, because a repeating one cannot skip a day. Opening the app and
/// the background refresh keep the window full.
///
/// Analysis migration required: no.
@MainActor
enum JournalReminder {
    nonisolated static let requestPrefix = "journal-daily"
    /// The notification's category: the day check's five mood steps as buttons, so the first answer needs no app.
    nonisolated static let category = "noop.journal.daycheck"
    nonisolated static let moodActionPrefix = "noop.journal.mood."
    nonisolated static let dayInfoKey = "journal.day"
    /// Where a mood button writes. Set once by the app model; weak, so the reminder never keeps a store alive.
    static weak var repository: Repository?
    private static let ahead = 14

    private enum K {
        static let enabled = "journal.reminder.enabled"
        static let minutes = "journal.reminder.minutes"
        /// The calendar day the last entry was made on.
        static let savedOn = "journal.reminder.savedOn"
    }

    enum Outcome { case scheduled, denied, off }

    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: K.enabled) }

    /// Minutes past midnight; 21:00 unless set.
    static var minutes: Int {
        get { min(max(UserDefaults.standard.object(forKey: K.minutes) as? Int ?? 21 * 60, 0), 24 * 60 - 1) }
        set { UserDefaults.standard.set(min(max(newValue, 0), 24 * 60 - 1), forKey: K.minutes) }
    }

    /// An answer was saved for `day`: tonight's reminder is taken back.
    static func noteLogged(day: String) {
        let today = Repository.localDayKey(Date())
        guard countsForTonight(day: day, today: today),
              UserDefaults.standard.string(forKey: K.savedOn) != today else { return }
        UserDefaults.standard.set(today, forKey: K.savedOn)
        refresh()
    }

    /// Today's entry and one made ahead for tomorrow both count for the day they are made on; a late answer for an
    /// earlier day does not. The day an entry is made on decides, not the day it is filed under: whoever fills in
    /// tomorrow every evening would otherwise be reminded only every other day.
    nonisolated static func countsForTonight(day: String, today: String) -> Bool { day >= today }

    /// Turns the reminder on or off. A refused permission is reported instead of arming what would never arrive.
    static func setEnabled(_ on: Bool) async -> Outcome {
        let center = UNUserNotificationCenter.current()
        guard on else {
            UserDefaults.standard.set(false, forKey: K.enabled)
            NotificationQueue.removePending(identifiers)
            return .off
        }
        var status = await center.notificationSettings().authorizationStatus
        if status == .notDetermined {
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
            status = granted ? .authorized : .denied
        }
        let allowed = status == .authorized || status == .provisional
        UserDefaults.standard.set(allowed, forKey: K.enabled)
        if allowed { refresh() }
        return allowed ? .scheduled : .denied
    }

    /// Re-arms the window. Safe on launch and after any change.
    static func refresh() {
        guard isEnabled else { return }
        NotificationQueue.removePending(identifiers)
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Journal")
        content.categoryIdentifier = category
        let logged = UserDefaults.standard.string(forKey: K.savedOn).map { Set([$0]) } ?? []
        let times = WeightTracker.reminderTimes(after: Date(), minutes: minutes, weekdays: [],
                                                weighedInDays: logged, count: ahead)
        for (i, time) in times.enumerated() {
            // The dial, a pause running at that time and the reminder's own switch (decision 3).
            guard VoiceGate.mayPlan(.journal, at: time) else { continue }
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: time)
            let content = content.mutableCopy() as? UNMutableNotificationContent ?? content
            let day = day(askedAt: time)
            content.userInfo = [dayInfoKey: day]
            VoiceGate.dress(content, .journal, id: "\(NotificationVoice.journal.rawValue).\(Repository.localDayKey(time))",
                            planned: true)
            content.body = day == Repository.localDayKey(time)
                ? String(localized: "How was today? Tap a face or open the journal.")
                : String(localized: "How was yesterday? Tap a face or open the journal.")
            NotificationQueue.add(UNNotificationRequest(
                identifier: "\(requestPrefix)-\(i)", content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
        }
    }

    private static var identifiers: [String] { (0..<ahead).map { "\(requestPrefix)-\($0)" } }

    /// The day a reminder asks about: the evening asks about today, a reminder before noon about yesterday.
    nonisolated static func day(askedAt time: Date) -> String {
        let hour = Calendar.current.component(.hour, from: time)
        let date = hour < 12 ? Calendar.current.date(byAdding: .day, value: -1, to: time) ?? time : time
        return Repository.localDayKey(date)
    }

    /// Adds the day-check category (five mood steps) to the ones already registered, instead of replacing them.
    static func registerCategory() {
        let steps = JournalBook.steps("mood", languageTag: JournalLanguage.tag)
        let actions = steps.map {
            UNNotificationAction(identifier: "\(moodActionPrefix)\($0.value)", title: "\($0.emoji) \($0.word)", options: [])
        }
        let ours = UNNotificationCategory(identifier: category, actions: actions, intentIdentifiers: [], options: [])
        let center = UNUserNotificationCenter.current()
        center.getNotificationCategories { existing in
            center.setNotificationCategories(existing.filter { $0.identifier != category }.union([ours]))
        }
    }

    /// A mood button was pressed: the day check's mood is written for the day the notification asked about.
    /// Returns false for any other action, which then opens the journal as a tap does.
    static func handle(actionIdentifier: String, userInfo: [AnyHashable: Any]) async -> Bool {
        guard actionIdentifier.hasPrefix(moodActionPrefix),
              let scale = Int(actionIdentifier.dropFirst(moodActionPrefix.count)) else { return false }
        guard let repo = repository, let store = await repo.storeHandle() else { return true }
        let day = userInfo[dayInfoKey] as? String ?? Repository.localDayKey(Date())
        try? await JournalBook.answer(store: store, day: day, id: "mood", answer: true, scale: scale)
        repo.journalWritten(day: day)
        return true
    }
}
