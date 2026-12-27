import Foundation
@preconcurrency import UserNotifications
import StrandAnalytics

// MARK: - Training load alert (P6)
//
// Opt-in, default OFF. Posts once when a lane's last seven days move into "well above your usual" — the
// band the Training Load screen and Today already show — and not again until that lane has left the band.
// A week that stays high is one alert, not seven. It describes load only: whether the load is working or
// is too much is what the Training Load statement decides from performance and recovery.
enum TrainingLoadNotifier {
    private static func activeKey(_ lane: TrainingLaneKind) -> String { "behavior.trainingLoadAlert.\(lane.rawValue).active" }

    /// Pure, testable policy.
    enum Policy {
        /// Whether to post for a lane, and the lane's new episode state. An episode opens when the band
        /// reaches "well above" and closes as soon as it reads anything else, including no band at all.
        static func decide(enabled: Bool, band: RelativeLoadBand?, episodeOpen: Bool) -> (notify: Bool, episodeOpen: Bool) {
            TrainingLoadAlert.decide(enabled: enabled, band: band, episodeOpen: episodeOpen)
        }

        static func copy(_ lane: TrainingLaneKind) -> (title: String, body: String) {
            switch lane {
            case .strength:
                return (String(localized: "Strength load well above your usual"),
                        String(localized: "Your last seven days of lifting are well above your usual. This describes the load only — Training Load shows what it rests on."))
            case .cardio:
                return (String(localized: "Cardio load well above your usual"),
                        String(localized: "Your last seven days of cardio are well above your usual. This describes the load only — Training Load shows what it rests on."))
            }
        }
    }

    /// Runs the policy for each lane of a freshly read context. The episode state is tracked even while the
    /// alert is off, so turning it on during a high week does not post for a week already under way.
    static func onLoadContext(_ context: ReadinessLoadContext?, enabled: Bool) {
        guard let context else { return }
        let defaults = UserDefaults.standard
        for lane in context.lanes {
            let key = activeKey(lane.kind)
            let decision = Policy.decide(enabled: enabled, band: lane.band, episodeOpen: defaults.bool(forKey: key))
            guard decision.notify else {
                defaults.set(decision.episodeOpen, forKey: key)
                continue
            }
            // The night and the mode decide when (`TrainingNotificationPolicy`), the ledger whether (`VoiceGate`). An
            // alert that went out, or that the mode ruled out, opens the episode and is not asked again while the
            // band stays; one the sleep window, the wind-down or the quiet hours held back leaves the episode
            // closed, so the next read asks again (`Decision.settles`).
            let id = "training-load-\(lane.kind.rawValue)-\(Repository.localDayKey(Date()))"
            let gate = TrainingNotificationGate.decide(.trainingLoad, id: id)
            guard gate.settles else { continue }
            defaults.set(decision.episodeOpen, forKey: key)
            guard gate.sends else { continue }
            let copy = Policy.copy(lane.kind)
            let requestId = "training-load-\(lane.kind.rawValue)"
            Task { @MainActor in
                // The dial and the day's one budget across every voice (decision 3).
                guard await VoiceGate.ask(.trainingLoad, id: id) else { return }
                let center = UNUserNotificationCenter.current()
                center.getNotificationSettings { settings in
                    guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
                    else { return }
                    TrainingNotificationGate.recordSent(.trainingLoad, id: id)
                    let content = UNMutableNotificationContent()
                    content.title = copy.title
                    content.body = copy.body
                    content.userInfo = [TrainingNotificationGate.userInfoKey: id]
                    VoiceGate.dress(content, .trainingLoad)
                    center.add(UNNotificationRequest(identifier: requestId, content: content, trigger: nil))
                }
            }
        }
    }
}
