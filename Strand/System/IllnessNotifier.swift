import Foundation
import StrandCore
@preconcurrency import UserNotifications

/// Surfaces the illness early-warning as a macOS user notification when the banner transitions
/// from clear to raised — today it is silent unless the window is open (the menu-bar extra keeps
/// NOOP alive). Rate-limited to once per local calendar day; the in-app banner stays the live
/// surface. On-device only; the summary is APPROXIMATE — informational, not a diagnosis.
enum IllnessNotifier {
    private static let lastDayKey = "behavior.illnessLastNotifiedDay"
    /// Whether the last evaluation was raised. Persisted because the caller's previous state lives in
    /// memory and starts clear on every launch, so a cold start turned a still-raised alert into a fresh
    /// clear-to-raised edge and the day gate let it notify again (upstream #2586, fixed there on Android
    /// only in d1bee8bd7). Global, not per device: the signal describes the wearer.
    static let wasRaisedKey = "behavior.illnessWasRaised"

    /// Notify only on a genuine clear-to-raised transition, at most once a day. Pure, so the edge is
    /// testable without UserDefaults. Twin of Android `IllnessAlertPolicy.shouldNotify`.
    static func shouldNotify(raised: Bool, previouslyRaised: Bool,
                             lastNotifiedDay: String?, today: String) -> Bool {
        raised && !previouslyRaised && lastNotifiedDay != today
    }

    /// Report every evaluation, raised or clear, and post on the persisted edge. Recording the cleared
    /// evaluations is what lets a later genuine transition be recognised. The flag is written only when
    /// it changes, since this runs on every days republish.
    static func report(raised: Bool, message: String) {
        let defaults = UserDefaults.standard
        let wasRaised = defaults.bool(forKey: wasRaisedKey)
        let notify = shouldNotify(raised: raised, previouslyRaised: wasRaised,
                                  lastNotifiedDay: defaults.string(forKey: lastDayKey), today: dayKey(Date()))
        if wasRaised != raised { defaults.set(raised, forKey: wasRaisedKey) }
        guard notify else { return }
        post(message)
    }

    /// Post the early-warning, at most once per local calendar day.
    static func post(_ message: String) {
        let day = dayKey(Date())
        let d = UserDefaults.standard
        guard d.string(forKey: lastDayKey) != day else { return }
        // Mark the day up front so the once-per-day limit holds even if the user declined
        // notifications or delivery is deferred — the in-app banner stays the live surface either
        // way, and we never re-prompt or retry on every transition.
        d.set(day, forKey: lastDayKey)
        // One list and one budget: the page shows it, and as an urgent message it may notify outside the day's three.
        AppMessageNotifier.raise(.illness, words: AppMessageText.Words(title: String(localized: "Early warning: take it easy"),
                                                                       body: message))
    }

    private static func dayKey(_ date: Date) -> String { StoreReader.localDayKey(date) }
}
