import Foundation
@preconcurrency import UserNotifications
import StrandAnalytics
import StrandCore
import WhoopStore

/// The Apple side of "every notification is a voice" (decision 3 of the app-wide review, 2026-12-17): each notifier
/// asks here before it posts, so the dial "How much should Forge say?" (quiet, important only, companion; a week's
/// pause; each voice on, rarer or off) governs every notification the app posts by itself. The rules are the core's
/// (`NotificationVoice`, `ConversationLedger`); this file reads the store, keeps a copy of the wearer's choices for
/// the reminders planned ahead, and dresses a notification for its stage (passive, active, time-sensitive).
///
/// Three ways to ask:
/// - `ask` for a notification posted now: the ledger answers and records it, so the next voice of the same moment
///   sees it.
/// - `mayPlan` for a reminder planned ahead: the dial, a pause running at its time and its switch, and for a voice
///   planned one date at a time ("rarer" applies to it, `NotificationVoice.offersRarer`) also "rarer", a resting
///   topic and the day's budget from the copy of the ledger `refresh` keeps. A repeating trigger must not hang on one
///   day's ledger, so those voices are asked without it. A planned one counts in the ledger once it has arrived
///   (`refresh`).
/// - `morningOwner` for a morning voice planned ahead: one of the switched-on morning voices says the morning.
///
/// Not voices, and never asked: the smart alarm, the rest timer and live workout warnings (`NotificationExemption`).
enum VoiceGate {
    /// The voice a notification speaks for, in its `userInfo`.
    static let voiceKey = "noop.voice"
    /// The ledger id of a single planned notification; a repeating one is recorded per day it arrives.
    static let entryKey = "noop.voiceEntry"
    /// Marks a notification planned ahead, which the arrival sweep records.
    static let plannedKey = "noop.voicePlanned"

    private static let preferencesKey = "noop.voice.preferences"
    private static let signatureKey = "noop.voice.dialSignature"

    /// The ledger's window as last read (`refresh`, and after each `ask` that spoke), for the synchronous `mayPlan`.
    private final class LedgerCopy: @unchecked Sendable {
        private let lock = NSLock()
        private var rows: [ConversationEntryRow] = []
        var entries: [ConversationEntryRow] { lock.lock(); defer { lock.unlock() }; return rows }
        func keep(_ new: [ConversationEntryRow]) { lock.lock(); rows = new; lock.unlock() }
    }
    private static let ledgerCopy = LedgerCopy()

    /// Reads the ledger's window into the copy `mayPlan` reads.
    private static func keepLedger(_ book: ConversationLedger.Book, now: Date) async {
        ledgerCopy.keep(await book.recent(days: ConversationLedger.windowDays, today: Repository.localDayKey(now)))
    }

    // MARK: - Asking

    /// The book over the app's store, nil before the store is open (the first moments after launch).
    @MainActor
    static func book() async -> ConversationLedger.Book? {
        guard let store = await AppModel.shared?.repo.storeHandle() else { return nil }
        return ConversationLedger.Book(store: store)
    }

    /// Whether a notification of `voice` may go out now, recorded in the ledger when it may. Without a store yet it
    /// may (as on Android without the core): a reminder is never lost to a launch race; an urgent one always may.
    @MainActor
    static func ask(_ voice: NotificationVoice, id: String, momentKey: String? = nil,
                    moment: ConversationLedger.Moment? = nil, priority: ConversationLedger.Priority? = nil,
                    factKey: String? = nil, at date: Date = Date()) async -> Bool {
        guard let book = await book() else { return mayPlan(voice, at: date, priority: priority) }
        let c = voice.candidate(id: id, momentKey: momentKey, moment: moment, priority: priority, factKey: factKey)
        let speaks = await book.ask(c, today: Repository.localDayKey(date), now: Int(date.timeIntervalSince1970)).speaks
        if speaks { await keepLedger(book, now: Date()) }
        return speaks
    }

    /// Whether a notification of `voice` planned for `date` may be scheduled: the dial, a pause still running then
    /// and its switch, from the copy of the wearer's choices `refresh` keeps; for a voice planned one date at a time
    /// also "rarer", a resting topic and the day's budget, from the copy of the ledger (`NotificationVoice.mayPlan`,
    /// the rule Android's planned reminders ask too). Synchronous, so a scheduler that plans on the main thread can
    /// ask for each date it arms.
    static func mayPlan(_ voice: NotificationVoice, at date: Date, priority: ConversationLedger.Priority? = nil) -> Bool {
        let c = voice.candidate(id: "\(voice.rawValue).plan", priority: priority)
        // A voice without "rarer" is planned on a repeating trigger or for several days at once: one day's ledger
        // (a morning already taken, a spent budget) must not keep it unplanned for every day after.
        let entries = voice.offersRarer ? ledgerCopy.entries : []
        return ConversationLedger.admit(c, entries: entries, preferences: preferences,
                                        today: Repository.localDayKey(date), now: Int(date.timeIntervalSince1970)).speaks
    }

    /// The switched-on morning voice that holds the morning over `voice`, nil when `voice` may say it
    /// (`NotificationVoice.morningOwner`). A voice the dial, a pause or its switch silences holds nothing; the core
    /// drops it, as for Android.
    @MainActor
    static func morningOwner(over voice: NotificationVoice, at date: Date = Date()) -> NotificationVoice? {
        var on: Set<NotificationVoice> = [voice]
        if CoachFeaturePrefs.isEnabled, CoachDailyLetters.isExpected(.morning) { on.insert(.morningLetter) }
        if CoachBriefScheduler.isEnabled { on.insert(.coachBrief) }
        if CoachCheckIn.isEnabled { on.insert(.coachCheckIn) }
        if UserDefaults.standard.bool(forKey: TrainingGuidancePrefs.morningAdviceKey) { on.insert(.morningAdvice) }
        return NotificationVoice.morningOwner(over: voice, enabled: on, day: Repository.localDayKey(date),
                                              at: Int(date.timeIntervalSince1970), preferences: preferences)
    }

    // MARK: - Dressing

    /// Sets the loudness of the voice's stage and the tags the arrival sweep reads: information arrives without a
    /// sound and without lighting the screen, the ordinary ones as usual, and only urgent ones as time-sensitive.
    /// `priority` overrides the voice's own for one notification (an app message keeps its own).
    static func dress(_ content: UNMutableNotificationContent, _ voice: NotificationVoice, id: String? = nil,
                      priority: ConversationLedger.Priority? = nil, planned: Bool = false) {
        let delivery = NotificationVoice.delivery(priority ?? voice.profile.priority)
        switch delivery.interruption {
        case .passive: content.interruptionLevel = .passive
        case .active: content.interruptionLevel = .active
        // Without the time-sensitive entitlement the system treats it as active, so asking is safe.
        case .timeSensitive: content.interruptionLevel = .timeSensitive
        }
        content.sound = delivery.sound ? .default : nil
        var info = content.userInfo
        info[voiceKey] = voice.rawValue
        if let id { info[entryKey] = id }
        if planned { info[plannedKey] = true }
        content.userInfo = info
    }

    // MARK: - The wearer's choices

    /// The copy of the wearer's choices the planned reminders read; the store's own until `refresh` ran once.
    static var preferences: ConversationLedger.Preferences {
        let stored = UserDefaults.standard.dictionary(forKey: preferencesKey) as? [String: String] ?? [:]
        return ConversationLedger.Preferences(stored: stored)
    }

    /// What decides the planned reminders: the dial, whether a pause runs now and the switches. A pause that ends
    /// changes it too, so the reminders it held come back.
    static func signature(_ p: ConversationLedger.Preferences, now: Int) -> String {
        let paused = (p.pausedUntil ?? 0) > now
        return [p.level.rawValue, paused ? "paused" : "", p.voicesOff.sorted().joined(separator: ","),
                p.voicesRarer.sorted().joined(separator: ",")].joined(separator: "|")
    }

    /// Reads the wearer's choices from the store, plans every reminder again when they changed (the dial page saved a
    /// new level, a pause began or ended), and records the planned notifications that have arrived. Called when the
    /// app comes to the front or goes to the back, and from the background refresh.
    @MainActor
    static func refresh(now: Date = Date()) async {
        guard let book = await book() else { return }
        let stored = (try? await book.store.conversationPreferences()) ?? [:]
        UserDefaults.standard.set(stored, forKey: preferencesKey)
        // The arrived ones first, so the ledger copy the plans below read holds them.
        await recordArrived(book: book)
        await keepLedger(book, now: now)
        let signature = signature(ConversationLedger.Preferences(stored: stored), now: Int(now.timeIntervalSince1970))
        if UserDefaults.standard.string(forKey: signatureKey) != signature {
            UserDefaults.standard.set(signature, forKey: signatureKey)
            await replanAll()
        }
        #if canImport(UserNotifications)
        // A workout rated inside the app (the card, its moment, the yesterday check) takes its reminder back.
        await SessionRPEReminder.dropAnswered(store: book.store)
        #endif
    }

    /// Plans every reminder that is planned ahead again under the wearer's current choices.
    @MainActor
    static func replanAll() async {
        CoachCheckIn.replan()
        WindDownNudge.applyLetterSwitch()
        JournalReminder.refresh()
        BodyMeasurementReminder.refresh()
        FertileReminder.replan()
        if let model = AppModel.shared { await model.repo.refreshSessionRatingReminders() }
        #if os(iOS)
        if let model = AppModel.shared {
            model.rearmSyncReminder()
            await FoodReminders.replan(repo: model.repo, profile: Repository.analyticsProfile(model.profile))
            await StudioReminderScheduler.replan(repo: model.repo)
        }
        #endif
    }

    /// The planned notifications delivered since the last look, recorded as said on the day they arrived, so a voice
    /// posted later that morning sees the moment taken.
    @MainActor
    private static func recordArrived(book: ConversationLedger.Book) async {
        let delivered = await UNUserNotificationCenter.current().deliveredNotifications()
        for n in delivered {
            let info = n.request.content.userInfo
            guard info[plannedKey] as? Bool == true, let raw = info[voiceKey] as? String,
                  let voice = NotificationVoice(rawValue: raw) else { continue }
            let day = Repository.localDayKey(n.date)
            let id = info[entryKey] as? String ?? "\(raw).\(day)"
            await book.recordArrived(voice.candidate(id: id), day: day, at: Int(n.date.timeIntervalSince1970))
        }
    }
}
