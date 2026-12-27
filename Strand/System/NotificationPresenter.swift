import Foundation
import UserNotifications

/// Foreground presentation delegate for the app's local notifications (wind-down nudge, smart-alarm
/// backup, battery/illness alerts).
///
/// Without a `UNUserNotificationCenterDelegate`, iOS/macOS suppress a notification's banner while the
/// app is in the FOREGROUND (the default). A user testing a reminder with the app open would see
/// nothing and conclude notifications are broken. Returning banner + sound + list here makes them
/// visible whether the app is open or not — matching what the user expects from a reminder.
///
/// Cross-platform (iOS + macOS). Register once at launch:
/// `UNUserNotificationCenter.current().delegate = NotificationPresenter.shared`.
final class NotificationPresenter: NSObject, UNUserNotificationCenterDelegate {

    static let shared = NotificationPresenter()

    private override init() { super.init() }

    /// Wired by the app root (`StrandApp` on the Mac, `StrandiOSApp` on iPhone) at launch: a tapped notification opens
    /// its page (`NotificationRoute`) through the shell's `NavRouter`. nil is a safe no-op.
    var onTapped: ((NotificationTap) -> Void)?

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        // The silent "strap not synced" reminder stays silent with NOOP open: into the list, no banner.
        if notification.request.identifier == SyncReminderPolicy.identifier {
            completionHandler([.list])
            return
        }
        // A stress check-in with NOOP open is already on screen as its card: into the list, no second banner.
        if notification.request.identifier == AppModel.stressCheckInNotificationId {
            completionHandler([.list])
            return
        }
        if let options = TrainingRestNotification.foregroundOptions(
            identifier: notification.request.identifier, loggerOnScreen: TrainingRestNotification.loggerOnScreen) {
            completionHandler(options)
            return
        }
        // A voice keeps its stage's loudness with NOOP open too (decision 3): information goes to the list only, a
        // voice without a sound shows its banner silently.
        let content = notification.request.content
        if content.userInfo[VoiceGate.voiceKey] != nil {
            if content.interruptionLevel == .passive {
                completionHandler([.list])
            } else {
                completionHandler(content.sound == nil ? [.banner, .list] : [.banner, .sound, .list])
            }
            return
        }
        completionHandler([.banner, .sound, .list])
    }

    /// Handle a tap: the notification opens its page (`NotificationRoute`, the table the message list reads too).
    /// Four kinds do something of their own first and keep it: the coach's daily check-in runs its check-in, the
    /// workout rating and the journal answer from their buttons, a noticed activity opens its sheet and a goal can be
    /// ticked. Swiping one away never opens anything.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        // Match on the CATEGORY, not the request id: the snoozed re-fire is a second request
        // ("coach-checkin-snoozed") and would otherwise open the app without running the check-in.
        let request = response.notification.request
        // Opened training notifications are not followed up (`TrainingNotificationPolicy`); dismissing is not opening.
        if response.actionIdentifier != UNNotificationDismissActionIdentifier {
            TrainingNotificationGate.markOpened(userInfo: request.content.userInfo)
        }
        let isCheckIn = request.identifier.hasPrefix("coach-checkin")
            || request.content.categoryIdentifier == CoachCheckIn.Action.category

        if isCheckIn, CoachFeaturePrefs.isEnabled {
            switch response.actionIdentifier {
            case CoachCheckIn.Action.snooze:
                // Handled entirely in the notification centre; the app is not brought forward.
                Task { @MainActor in CoachCheckIn.snooze() }
            case CoachCheckIn.Action.skipToday:
                break   // dismissed for today; tomorrow's repeating trigger is untouched
            default:
                // A tap (or the default action): open the coach and run the check-in. The request is
                // recorded first so a Coach screen created by this tap can still pick it up. The page is asked for
                // as well: when the tap starts the app, nothing listens to the event yet.
                Task { @MainActor in
                    CoachCheckIn.markPendingOpen()
                    NotificationCenter.default.post(name: .noopOpenCoachCheckIn, object: nil)
                }
                openPage(of: response)
            }
        } else if request.identifier.hasPrefix(SessionRPEReminder.idPrefix) {
            // A grouped answer is stored as the session's rating without opening the app; a tap or "Rate exactly"
            // opens this session's rating (`SessionRatingSheet`), not "How was yesterday?".
            let action = response.actionIdentifier
            let info = request.content.userInfo
            let delivered = response.notification.date
            Task { @MainActor in await SessionRPEReminder.handle(actionIdentifier: action, userInfo: info,
                                                                 deliveredAt: delivered) }
        } else if request.identifier.hasPrefix(JournalReminder.requestPrefix) {
            let action = response.actionIdentifier
            let info = request.content.userInfo
            if action.hasPrefix(JournalReminder.moodActionPrefix) {
                // A mood button answers in the notification centre; the app is not brought forward.
                Task { @MainActor in _ = await JournalReminder.handle(actionIdentifier: action, userInfo: info) }
            } else {
                openPage(of: response)
            }
        } else if request.content.categoryIdentifier.hasPrefix(ActivitySuggestionNotifier.categoryPrefix) {
            let action = response.actionIdentifier
            let info = request.content.userInfo
            // A tap opens the logging sheet wherever the app is (`ActivitySuggestionSheetHost`).
            Task { @MainActor in ActivitySuggestionNotifier.handle(actionIdentifier: action, userInfo: info) }
        } else if request.content.categoryIdentifier.hasPrefix("noop.goal") {
            let action = response.actionIdentifier
            let content = request.content
            if action == GoalEventNotifier.tickAction || action == GoalEventNotifier.snoozeAction {
                Task { @MainActor in
                    GoalEventNotifier.handle(actionIdentifier: action, userInfo: content.userInfo, content: content)
                }
            } else {
                openPage(of: response)
            }
        } else {
            openPage(of: response)
        }
        completionHandler()
    }

    private func openPage(of response: UNNotificationResponse) {
        guard response.actionIdentifier != UNNotificationDismissActionIdentifier else { return }
        let request = response.notification.request
        onTapped?(NotificationTap(identifier: request.identifier, userInfo: request.content.userInfo,
                                  lettersOn: CoachLetterMode.current() != .off))
    }
}
