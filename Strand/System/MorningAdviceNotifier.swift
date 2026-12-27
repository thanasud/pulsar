import Foundation
@preconcurrency import UserNotifications
import StrandAnalytics
import StrandCore
import WhoopStore

/// The morning advice as one notification (Training Load plan, phase 2, Q16 and Q25): only when the wearer
/// switched it on, once a day, as soon as last night is scored, and never while a morning voice before it (the
/// coach's letter, its brief or its check-in, `NotificationVoice.morningOrder`) is on, which says the same morning.
/// Default off, like every notification in the project.
@MainActor
enum MorningAdviceNotifier {
    static let identifier = "noop.morningAdvice"

    /// Posts today's advice when it is ready and has not gone out today. The text is the one Today shows.
<<<<<<< HEAD
    static func postIfDue(_ guidance: TrainingGuidanceReader.Snapshot, repo: any CoachDataReading,
                          defaults: UserDefaults = .standard) async {
        guard defaults.bool(forKey: TrainingGuidancePrefs.morningAdviceKey), !CoachBriefScheduler.isEnabled,
=======
    static func postIfDue(_ guidance: TrainingGuidanceReader.Snapshot, store: WhoopStore,
                          defaults: UserDefaults = .standard) async {
        guard defaults.bool(forKey: TrainingGuidancePrefs.morningAdviceKey), VoiceGate.morningOwner(over: .morningAdvice) == nil,
>>>>>>> v13.2.0-dx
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
        // One voice outside the app each morning, none once the app spoke inside (plan "lebendig",
        // `ConversationLedger`): a morning the letter or the morning talk already holds needs no advice push.
        let book = ConversationLedger.Book(store: store)
        let candidate = NotificationVoice.morningAdvice.candidate(id: id)
        guard await book.peek(candidate, today: guidance.today).speaks else {
            defaults.set(guidance.today, forKey: TrainingGuidancePrefs.morningAdviceDayKey)
            return
        }
        let decision = TrainingNotificationGate.decide(.morningAdvice, id: id)
        guard decision.settles else { return }
        defaults.set(guidance.today, forKey: TrainingGuidancePrefs.morningAdviceDayKey)
        guard decision.sends else { return }
        TrainingNotificationGate.recordSent(.morningAdvice, id: id)
        _ = await book.ask(candidate, today: guidance.today)
        let content = UNMutableNotificationContent()
        content.title = TrainingGuidanceText.headline(guidance.advice)
        content.body = TrainingGuidanceText.reason(guidance.advice)
        content.userInfo = [TrainingNotificationGate.userInfoKey: id]
<<<<<<< HEAD
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: identifier, content: content,
                                                                     trigger: nil),
                                               withCompletionHandler: nil)
=======
        VoiceGate.dress(content, .morningAdvice)
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: identifier, content: content,
                                                                               trigger: nil))
>>>>>>> v13.2.0-dx
    }
}
