import Foundation
#if canImport(UserNotifications)
@preconcurrency import UserNotifications

/// The one way the reminders talk to the notification centre from the main thread.
///
/// `removePendingNotificationRequests`, `removeDeliveredNotifications` and `add` each wait for an answer from another
/// process. Most reminders are planned again at launch, so a slow centre held the main thread and the app stood still
/// (seen 2026-12-25: `GoalNotifier.reschedule` waiting while Today was on screen). Here the caller returns at once.
/// One serial queue for all of them keeps the order asked: a reminder taken back and planned again stays planned.
/// So every call for one identifier goes through here, not only the removal.
///
/// Not for a notification button's answer that plans something (a snooze): iOS may suspend the app as soon as the
/// answer is handled, before the queue got to it.
enum NotificationQueue {
    private static let queue = DispatchQueue(label: "noop.notifications", qos: .userInitiated)

    static func run(_ work: @escaping @Sendable (UNUserNotificationCenter) -> Void) {
        queue.async { work(UNUserNotificationCenter.current()) }
    }

    static func removePending(_ identifiers: [String]) {
        run { $0.removePendingNotificationRequests(withIdentifiers: identifiers) }
    }

    static func removeDelivered(_ identifiers: [String]) {
        run { $0.removeDeliveredNotifications(withIdentifiers: identifiers) }
    }

    /// Returns once everything asked so far is done. A background task waits here before it says it is finished: iOS may
    /// suspend the app right after, with a reminder taken back and not yet planned again.
    static func drain() async {
        await withCheckedContinuation { done in queue.async { done.resume() } }
    }

    static func add(_ request: UNNotificationRequest) {
        run { $0.add(request) }
    }
}
#endif
