#if os(iOS)
import Foundation
@preconcurrency import UserNotifications

/// Keeps the one pending "strap not synced" notification where `SyncReminderPolicy` says: moved ahead at every
/// completed sync and every move on or off screen, withdrawn when the switch is off. Each call replaces the same
/// request (`SyncReminderPolicy.identifier`), so there is never more than one. Without notification permission
/// iOS simply never shows it; NOOP does not ask for permission here (the Settings switch does, when turned on).
@MainActor
enum SyncReminder {

    /// Said once per run: the first arm is the evidence a tester's log needs, and the re-arms after every sync
    /// would only repeat it.
    private static var armLogged = false

    /// The notification centre answers each call from another process, and a busy phone kept the main thread waiting for
    /// it at launch. One serial queue keeps the order of the calls.
    private nonisolated static let queue = DispatchQueue(label: "noop.sync-reminder", qos: .utility)

    static func rearm(enabled: Bool, lastSyncedAt: TimeInterval?, log: (String) -> Void) {
        // The dial, a pause running then and the reminder's own switch hold it too (decision 3, `VoiceGate`).
        guard let fire = SyncReminderPolicy.fireDate(enabled: enabled, lastSyncedAt: lastSyncedAt, now: Date()),
              VoiceGate.mayPlan(.syncReminder, at: fire) else {
            queue.async {
                UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [SyncReminderPolicy.identifier])
            }
            return
        }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Strap not synced")
        content.body = String(localized: "NOOP hasn't synced your strap in the last 3 hours. Open NOOP to resume syncing.")
        // Information: passive and without a sound, as before.
        VoiceGate.dress(content, .syncReminder, id: "sync.\(Int(fire.timeIntervalSince1970))", planned: true)
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, fire.timeIntervalSinceNow), repeats: false)
        let request = UNNotificationRequest(identifier: SyncReminderPolicy.identifier, content: content, trigger: trigger)
        queue.async { UNUserNotificationCenter.current().add(request) }
        if !armLogged {
            armLogged = true
            let time = fire.formatted(date: .omitted, time: .shortened)
            log("Sync reminder: armed for \(time); every sync moves it 3 h ahead, so it shows only if syncing stops")
        }
    }

    /// NOOP is on screen: a reminder already delivered describes a gap that is over.
    static func clearDelivered() {
        queue.async {
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [SyncReminderPolicy.identifier])
        }
    }
}
#endif
