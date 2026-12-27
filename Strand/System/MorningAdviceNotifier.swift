import Foundation
@preconcurrency import UserNotifications
import StrandAnalytics

/// The morning advice as one notification (Training Load plan, phase 2, Q16 and Q25): only when the wearer
/// switched it on, once a day, as soon as last night is scored, and never while the coach's morning brief is
/// on, which opens with the same advice. Default off, like every notification in the project.
@MainActor
enum MorningAdviceNotifier {
    static let identifier = "noop.morningAdvice"

    /// Posts today's advice when it is ready and has not gone out today. The text is the one Today shows.
    static func postIfDue(_ guidance: TrainingGuidanceReader.Snapshot, repo: any CoachDataReading,
                          defaults: UserDefaults = .standard) async {
        guard defaults.bool(forKey: TrainingGuidancePrefs.morningAdviceKey), !CoachBriefScheduler.isEnabled,
              guidance.advice.state == .ready,
              defaults.string(forKey: TrainingGuidancePrefs.morningAdviceDayKey) != guidance.today else { return }
        let now = Date()
        let hour = Calendar.current.component(.hour, from: now)
        guard hour >= 5, hour < 12 else { return }
        // Asked again after the read: another refresh may have sent it meanwhile.
        guard await repo.wearerIsUp(now: now, defaults: defaults),
              defaults.string(forKey: TrainingGuidancePrefs.morningAdviceDayKey) != guidance.today else { return }
        // The day's one training budget and the night decide (`TrainingNotificationPolicy`). Only a sent advice or
        // one the budget or the mode ruled out is done for the day; one the sleep window, the wind-down or the
        // quiet hours held back is asked again on the next pass (`Decision.settles`).
        let id = "morningAdvice-\(guidance.today)"
        let decision = TrainingNotificationGate.decide(.morningAdvice, id: id)
        guard decision.settles else { return }
        defaults.set(guidance.today, forKey: TrainingGuidancePrefs.morningAdviceDayKey)
        guard decision.sends else { return }
        TrainingNotificationGate.recordSent(.morningAdvice, id: id)
        let content = UNMutableNotificationContent()
        content.title = TrainingGuidanceText.headline(guidance.advice)
        content.body = TrainingGuidanceText.reason(guidance.advice)
        content.sound = nil
        content.userInfo = [TrainingNotificationGate.userInfoKey: id]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: identifier, content: content,
                                                                     trigger: nil),
                                               withCompletionHandler: nil)
    }
}
