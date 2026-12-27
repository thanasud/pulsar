#if os(iOS)
import Foundation
import AppIntents
import StrandAnalytics
import StrandCore
import StrandDesign

/// Queue of actions requested by an App Intent while the app may be suspended. Intents can't reach
/// into the running `AppModel` directly (BLE only lives in the foreground app), so they enqueue here
/// and the app drains the queue when it next becomes active.
@MainActor
enum PendingIntents {
    typealias Action = PendingIntentQueue.Action
    private static var queue: PendingIntentQueue {
        PendingIntentQueue(defaults: UserDefaults(suiteName: WidgetSnapshot.suiteName))
    }

    @discardableResult
    static func append(_ action: Action, at date: Date? = nil) -> Bool {
        queue.append(action, at: date)
    }

    /// Set by `OpenGoalsIntent`; the shell consumes it when it becomes active and opens the goals.
    static var openGoalsRequested: Bool {
        get { UserDefaults(suiteName: WidgetSnapshot.suiteName)?.bool(forKey: "noop.pendingOpenGoals") ?? false }
        set { UserDefaults(suiteName: WidgetSnapshot.suiteName)?.set(newValue, forKey: "noop.pendingOpenGoals") }
    }

    static func appendAskCoach(question: String, at date: Date? = nil) {
        queue.appendAskCoach(question: question, at: date)
    }

    static func consumeCoachQuestion() -> String? { queue.consumeCoachQuestion() }
    static func drain() -> [PendingIntentQueue.Request] { queue.drain() }
}

/// Record a timestamped "moment" — the iOS analogue of the strap double-tap "mark a moment" action.
struct MarkMomentIntent: AppIntent {
    static let title: LocalizedStringResource = "Mark a Moment"
    static let description = IntentDescription("Record a timestamped moment in NOOP.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        PendingIntents.append(.markMoment, at: Date())
        return .result(dialog: "Moment marked.")
    }
}

/// The typed sleep mark selected by a Shortcut; these choices match the existing Sleep card.
enum SleepMarkShortcutType: String, AppEnum {
    case bedtime, wake
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Sleep Mark"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .bedtime: "Bedtime", .wake: "Wake"
    ]
    var action: PendingIntents.Action { self == .bedtime ? .markBedtime : .markWake }
}

enum SleepMarkShortcutError: Error, CustomLocalizedStringResourceConvertible {
    case queueUnavailable
    var localizedStringResource: LocalizedStringResource {
        "NOOP couldn't queue the sleep mark. Open NOOP and try again."
    }
}

/// Capture the invocation time without foregrounding NOOP; the existing active-scene drain saves it.
struct LogSleepMarkIntent: AppIntent {
    static let title: LocalizedStringResource = "Log Sleep Mark"
    static let description = IntentDescription("Queue a bedtime or wake mark. NOOP saves it when the app next becomes active.")
    static let openAppWhenRun = false

    @Parameter(title: "Sleep Mark", default: .bedtime)
    var markType: SleepMarkShortcutType

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard PendingIntents.append(markType.action, at: Date()) else {
            throw SleepMarkShortcutError.queueUnavailable
        }
        return .result(dialog: "Sleep mark queued for the next time NOOP becomes active.")
    }
}

/// Send a confirming haptic buzz to the strap. Opens the app so the live BLE link can deliver it.
struct BuzzStrapIntent: AppIntent {
    static let title: LocalizedStringResource = "Buzz Strap"
    static let description = IntentDescription("Send a haptic buzz to your WHOOP strap.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        PendingIntents.append(.buzz)
        return .result()
    }
}

/// "Use the phone's alarm" on an iPhone: apps cannot read the Clock app's alarms, so a personal Shortcuts automation
/// reads them ("Get All Alarms") and hands the time over here. The time is turned into the moment it means by the core
/// (`PhoneAlarmFollow.epoch(forShortcutTime:)`) and stored; the strap is armed from the one resolver the Alarms screen
/// and Today read (`NextStrapAlarm`). Runs inside NOOP's own process without opening it, like Sync Strap; when NOOP is
/// not running yet, the stored time is armed at the next connect.
enum StrapAlarmShortcut {
    @MainActor
    static func store(_ epoch: Int?) {
        if let model = AppModel.shared {
            model.behavior.phoneAlarmEpoch = epoch
            model.applySmartAlarm()
        } else if let epoch {
            UserDefaults.standard.set(epoch, forKey: BehaviorStore.phoneAlarmEpochKey)
        } else {
            UserDefaults.standard.removeObject(forKey: BehaviorStore.phoneAlarmEpochKey)
        }
    }

    /// Setting up the automation is the wearer's choice to follow the phone alarm, so handing a time over turns
    /// "Use the phone's alarm" on; clearing leaves the switch alone.
    @MainActor
    static func turnOnFollowing() {
        if let model = AppModel.shared {
            model.behavior.smartAlarmFollowsPhone = true
        } else {
            UserDefaults.standard.set(true, forKey: BehaviorStore.followsPhoneKey)
        }
    }
}

enum StrapAlarmShortcutError: Error, CustomLocalizedStringResourceConvertible {
    case unreadableTime
    var localizedStringResource: LocalizedStringResource {
        "NOOP couldn't read that alarm time."
    }
}

/// Hand the phone alarm's time to NOOP, so the strap buzzes then.
struct SetStrapAlarmIntent: AppIntent {
    static let title: LocalizedStringResource = "Set Strap Alarm"
    static let description = IntentDescription("Set the time your strap buzzes, from your phone's alarm. Turns on \"Use the phone's alarm\" in NOOP's Alarms.")
    static let openAppWhenRun = false

    @Parameter(title: "Alarm time")
    var time: Date

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let epoch = PhoneAlarmFollow.epoch(forShortcutTime: time, now: Date()) else {
            throw StrapAlarmShortcutError.unreadableTime
        }
        StrapAlarmShortcut.turnOnFollowing()
        StrapAlarmShortcut.store(epoch)
        return .result(dialog: "Strap alarm set.")
    }
}

/// Tell NOOP the phone has no alarm, so the strap stays quiet.
struct ClearStrapAlarmIntent: AppIntent {
    static let title: LocalizedStringResource = "Clear Strap Alarm"
    static let description = IntentDescription("Tell NOOP there is no phone alarm, so the strap stays quiet.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        StrapAlarmShortcut.store(nil)
        return .result(dialog: "Strap alarm cleared.")
    }
}

/// "How's my recovery?" (redesign briefing §9). A READ, unlike the other two intents: it answers straight
/// from the last-published `WidgetSnapshot` (the same App Group data the widgets read), so it works without
/// opening the app or touching BLE — Siri can answer even with NOOP backgrounded or the strap disconnected.
/// `openAppWhenRun` stays false; there's nothing for the foreground app to do.
struct RecoveryStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "Recovery Status"
    static let description = IntentDescription("Hear today's recovery score.")

    /// The answer in the score's name the wearer chose (`DomainTheme.productName`, as Today and the widgets say it),
    /// and the day it is from when it is not today's (`WidgetSnapshot.chargeAge`, the widgets' and the watch's rule).
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let name = DomainTheme.charge.productName
        let now = Date()
        guard let stored = WidgetSnapshot.load(), let recovery = stored.forDisplay(now: now).recovery else {
            return .result(dialog: "No \(name) score yet today.")
        }
        if let age = stored.chargeAge(now: now) {
            return .result(dialog: "Your last \(name) is \(recovery) percent (\(age)).")
        }
        return .result(dialog: "Your \(name) is \(recovery) percent.")
    }
}

/// Pull the strap's stored history now: the Shortcuts twin of the "Sync now" button, run WITHOUT opening NOOP.
/// iOS runs an in-app intent inside NOOP's own process (launching or resuming it in the background), where the
/// strap link lives under the bluetooth-central background mode, so the offload carries on after this returns.
/// The spoken/shown reply reports only what this path observed about the sync starting.
///
/// `LiveActivityIntent`, not plain `AppIntent`: that is what lets it START the strap-sync Live Activity
/// (the Dynamic Island "Connecting… / Syncing… N chunks" readout) from the background. A plain intent
/// running in a background-launched app is refused by ActivityKit.
struct SyncStrapIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Sync Strap"
    static let description = IntentDescription("Pull your WHOOP strap's stored history into NOOP now.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        switch await AppModel.startStrapSyncFromShortcut() {
        case .started:               return .result(dialog: "Syncing your strap.")
        case .alreadyRunning:        return .result(dialog: "Your strap is already syncing.")
        case .willSyncWhenConnected: return .result(dialog: "NOOP is connecting to your strap and will sync as soon as it's ready.")
        case .strapNotReady:         return .result(dialog: "Your strap isn't connected to NOOP yet, so the sync didn't start.")
        case .notStarted:            return .result(dialog: "NOOP couldn't start the sync. Open NOOP to see the strap log.")
        }
    }
}

/// K9: Ask the Coach a question via Siri. Queues the question and opens the app, which sends it
/// to the configured provider and surfaces the response. The question is spoken or typed in Siri;
/// the app handles the actual network call using the user's saved key.
struct AskCoachIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask Coach"
    static let description = IntentDescription("Ask your NOOP Coach a question about your recovery, sleep, or training.")
    static let openAppWhenRun = true

    /// The question to ask, populated by Siri from the user's spoken phrase.
    @Parameter(title: "Question")
    var question: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        PendingIntents.appendAskCoach(question: question, at: Date())
        return .result(dialog: "Opening Coach with your question: \(question)")
    }
}

/// "How are my goals?" (goals plan §13). A read from the last-published goal snapshot, like Recovery
/// Status: Siri answers with NOOP in the background, in the same words the app shows.
struct GoalsStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "Goals Status"
    static let description = IntentDescription("Hear how your weekly and monthly goals stand.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let snap = GoalWidgetSnapshot.load(), !snap.goals.isEmpty else {
            return .result(dialog: "You have no weekly or monthly goals yet.")
        }
        let lines = snap.goals.prefix(3).map { "\($0.name): \($0.stateWord), \($0.remaining)" }
        return .result(dialog: "\(snap.summary). \(lines.joined(separator: ". ")).")
    }
}

/// Opens the goals overview.
struct OpenGoalsIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Goals"
    static let description = IntentDescription("Open your goals overview in NOOP.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        PendingIntents.openGoalsRequested = true
        return .result()
    }
}

/// "Log food from text" (plan "Topf aus Zutaten", Q9): a food block from a chat app, handed to NOOP from the share
/// sheet or a Shortcuts automation. The app opens on the Food page with the block in its preview; nothing is logged
/// before the preview says so (a sure block only with the wearer's switch on).
struct LogFoodTextIntent: AppIntent {
    static let title: LocalizedStringResource = "Log Food from Text"
    static let description = IntentDescription("Open a pre-formatted food block from your AI app in NOOP's food preview.")
    static let openAppWhenRun = true

    @Parameter(title: "Food block")
    var text: String

    @MainActor
    func perform() async throws -> some IntentResult {
        FoodBlockInbox.put(text)
        return .result()
    }
}

enum QuickLogShortcutError: Error, CustomLocalizedStringResourceConvertible {
    case notRunning
    case implausible
    case noRecentSession
    case notSaved

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .notRunning: return "NOOP is still starting. Try again in a moment."
        case .implausible: return "That value looks wrong, so nothing was logged."
        case .noRecentSession: return "No workout ended in the last day and a half."
        case .notSaved: return "NOOP could not save it. Open NOOP and try again."
        }
    }
}

/// One tap of water outside the app (the Action button, a Shortcut, Siri), as the watch's Water button logs it:
/// the same quick-add the Log sheet's water button writes (`Repository.logHydration`).
struct LogWaterIntent: AppIntent {
    static let title: LocalizedStringResource = "Log Water"
    static let description = IntentDescription("Log water you drank, in millilitres.")
    static let openAppWhenRun = false

    @Parameter(title: "Amount (ml)", default: 250)
    var amount: Int

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        // The watch's plausibility bounds for one drink.
        guard (1...3000).contains(amount) else { throw QuickLogShortcutError.implausible }
        guard let repo = await BackupDataIntent.repository() else { throw QuickLogShortcutError.notRunning }
        let total = await repo.logHydration(amountMl: amount)
        return .result(dialog: "Logged \(amount) ml of water. Today: \(Int(total.rounded())) ml.")
    }
}

/// The 1 to 10 question after a workout, answered outside the app: the rating is stored for the session that ended
/// last (`SessionRatingReminders.latestToRate`, within a day and a half), as the card and the notification write it.
struct RateWorkoutIntent: AppIntent {
    static let title: LocalizedStringResource = "Rate Workout"
    static let description = IntentDescription("Rate your last workout from 1 (very easy) to 10 (all you had).")
    static let openAppWhenRun = false

    @Parameter(title: "Rating (1 to 10)", inclusiveRange: (1, 10))
    var rating: Int

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard (1...10).contains(rating) else { throw QuickLogShortcutError.implausible }
        guard let repo = await BackupDataIntent.repository() else { throw QuickLogShortcutError.notRunning }
        let now = Int(Date().timeIntervalSince1970)
        let sessions = await repo.trainingSessions(from: now - SessionRatingReminders.shortcutWindowSeconds - 86_400,
                                                   to: now)
        guard let session = SessionRatingReminders.latestToRate(sessions.sessions, now: now) else {
            throw QuickLogShortcutError.noRecentSession
        }
        guard await repo.recordSessionRPE(Double(rating), startTs: session.row.startTs, sport: session.row.sport,
                                          sessionId: session.id) else { throw QuickLogShortcutError.notSaved }
        // The reminder for this session has nothing left to ask.
        SessionRPEReminder.cancel(startTs: session.row.startTs)
        let sport = session.row.sport
        return .result(dialog: "Rated \(sport) \(rating) out of 10.")
    }
}

/// Surfaces NOOP's intents to Siri, Spotlight, and the Shortcuts gallery without any user setup. The system takes ten
/// App Shortcuts at most and this list holds ten; "Log Water" and "Rate Workout" are in the Shortcuts app and on the
/// Action button as actions of their own, without a phrase here.
struct NOOPShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: SyncStrapIntent(),
                    phrases: [
                        "Sync my \(.applicationName) strap",
                        "Sync \(.applicationName)",
                    ],
                    shortTitle: "Sync Strap",
                    systemImageName: "arrow.triangle.2.circlepath")
        AppShortcut(intent: MarkMomentIntent(),
                    phrases: ["Mark a moment in \(.applicationName)"],
                    shortTitle: "Mark a Moment",
                    systemImageName: "mappin.and.ellipse")
        AppShortcut(intent: LogSleepMarkIntent(),
                    phrases: ["Log a sleep mark in \(.applicationName)"],
                    shortTitle: "Log Sleep Mark",
                    systemImageName: "bed.double")
        AppShortcut(intent: BuzzStrapIntent(),
                    phrases: ["Buzz my \(.applicationName) strap"],
                    shortTitle: "Buzz Strap",
                    systemImageName: "waveform.path")
        AppShortcut(intent: RecoveryStatusIntent(),
                    phrases: ["How's my recovery in \(.applicationName)", "What's my recovery in \(.applicationName)"],
                    shortTitle: "Recovery Status",
                    systemImageName: "bolt.heart.fill")
        AppShortcut(intent: GoalsStatusIntent(),
                    phrases: ["How are my goals in \(.applicationName)", "How am I doing on my \(.applicationName) goals"],
                    shortTitle: "Goals Status",
                    systemImageName: "target")
        AppShortcut(intent: OpenGoalsIntent(),
                    phrases: ["Open my goals in \(.applicationName)", "Show my \(.applicationName) goals"],
                    shortTitle: "Open Goals",
                    systemImageName: "target")
        AppShortcut(intent: LogFoodTextIntent(),
                    phrases: ["Log food from text in \(.applicationName)"],
                    shortTitle: "Log Food from Text",
                    systemImageName: "text.badge.plus")
        // The automatic backup a Shortcuts automation can run (Discord 2026-11-14): the file goes where the
        // next step saves it.
        AppShortcut(intent: BackupDataIntent(),
                    phrases: ["Back up \(.applicationName)", "Back up my \(.applicationName) data"],
                    shortTitle: "Back Up Data",
                    systemImageName: "externaldrive.badge.checkmark")
        // K9: "Ask Coach" via Siri — opens Coach with the question and sends it. The question
        // parameter is provided via the Shortcuts app or Siri prompts for it when the phrase fires.
        AppShortcut(intent: AskCoachIntent(),
                    phrases: [
                        "Ask \(.applicationName) about my recovery",
                        "Ask \(.applicationName) how I'm doing",
                        "Ask \(.applicationName) Coach",
                    ],
                    shortTitle: "Ask Coach",
                    systemImageName: "sparkles")
    }
}
#endif
