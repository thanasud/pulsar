import Foundation
@preconcurrency import UserNotifications
import StrandAnalytics
import StrandCore
import WhoopStore

/// Raises a message from the app's one list (`AppMessages.swift`) on Apple: it lands on the page, and when its
/// priority allows a notification, the night and the quiet hours (`TrainingNotificationGate`) decide whether it goes
/// out now or waits for the morning, and the conversation ledger (`VoiceGate`, decision 3) whether it may go out at
/// all: the dial, a pause, its voice's switch and the day's one budget across every voice. Android does the same
/// through `messages.post`, `notify.decide` and `conversation.voice`.
enum AppMessageNotifier {
    /// Raises `kind` under `id` (default: one per kind and day). Only a message new to the list may notify: a check
    /// that repeats the same finding refreshes the page and stays quiet. `mayNotify` false keeps it on the page only;
    /// `notBefore` holds the notification until then (the budget is asked for that time), and `onNotified` runs once
    /// it is sent or scheduled.
    static func raise(_ kind: AppMessageKind, words: AppMessageText.Words, numbers: [String: Double] = [:],
                      id: String? = nil, now: Date = Date(), mayNotify: Bool = true, notBefore: Date? = nil,
                      onNotified: (@MainActor () -> Void)? = nil) {
        let id = id ?? AppMessageInbox.dayID(kind, now: Int(now.timeIntervalSince1970))
        Task { @MainActor in
            let isNew = UpdateStore.shared.postMessage(kind, id: id, title: words.title, body: words.body,
                                                       numbers: numbers, now: now)
            // A topic switched off stays on the page only (`AppMessageTopics`).
            guard isNew, mayNotify, !UserDefaults.standard.bool(forKey: AppMessageTopics.offKey(kind.topic)) else { return }
            if await notify(kind, words: words, id: id, now: now, notBefore: notBefore) { onNotified?() }
        }
    }

    /// A daily letter the coach just wrote (`CoachDailyLetters`): on the page with its words and question, and as a
    /// notification with its first sentence under the same budget as every message.
    @MainActor
    static func raiseLetter(_ draft: CoachDailyLetters.Draft, now: Date = Date(), push: Bool = true) {
        let kind = draft.kind.messageKind
        guard UpdateStore.shared.postDailyLetter(draft, now: now), push,
              !UserDefaults.standard.bool(forKey: AppMessageTopics.offKey(kind.topic)) else { return }
        // `letterMayPush` already asked the ledger for this push and recorded it.
        Task { @MainActor in
            await notify(kind, words: AppMessageText.Words(title: draft.title, body: draft.headline), id: draft.id,
                         now: now, ledgerAsked: true)
        }
    }

    /// Whether a daily letter may also go out as a notification (`ConversationLedger`): one voice outside the app per
    /// moment, none once the app spoke inside. Records the push when it may, so the next morning voice sees it.
    static func letterMayPush(_ draft: CoachDailyLetters.Draft, store: WhoopStore?, now: Date) async -> Bool {
        guard let store,
              !UserDefaults.standard.bool(forKey: AppMessageTopics.offKey(draft.kind.messageKind.topic)) else { return store == nil }
        let voice: NotificationVoice = draft.kind == .morning ? .morningLetter : .eveningLetter
        return await ConversationLedger.Book(store: store).ask(voice.candidate(id: "letter.\(draft.id)"),
                                                                today: StoreReader.localDayKey(now),
                                                                now: Int(now.timeIntervalSince1970)).speaks
    }

    /// Takes every message of `kind` back off the page, with its notification, for a fact that stopped being true.
    @MainActor
    static func withdraw(_ kind: AppMessageKind) {
        UpdateStore.shared.removeMessages(kind)
        NotificationQueue.removePending([kind.rawValue])
        NotificationQueue.removeDelivered([kind.rawValue])
    }

    /// The voice a message speaks for and its priority in the ledger's scale (`NotificationVoice.forMessage`).
    static func voiceOf(_ kind: AppMessageKind) -> (voice: NotificationVoice, priority: ConversationLedger.Priority) {
        (NotificationVoice.forMessage(kind: kind.rawValue, topic: kind.topic),
         NotificationVoice.priority(message: kind.priority.rawValue))
    }

    /// Whether it went out or was scheduled. `ledgerAsked`: the caller asked the ledger for this push already.
    @MainActor @discardableResult
    private static func notify(_ kind: AppMessageKind, words: AppMessageText.Words, id: String, now: Date,
                               notBefore: Date? = nil, ledgerAsked: Bool = false) async -> Bool {
        guard let budgetKind = kind.priority.notificationKind else { return false }
        let at = max(now, notBefore ?? now)
        let decision = TrainingNotificationGate.decide(budgetKind, id: id, at: at)
        let fireAt: Date?
        switch decision {
        case .send: fireAt = at > now ? at : nil
        case .hold(let until): fireAt = Date(timeIntervalSince1970: TimeInterval(until))
        case .drop: return false
        }
        // The dial, a pause, the voice's switch and the day's one budget (decision 3), asked for the day it goes out.
        let (voice, priority) = voiceOf(kind)
        if !ledgerAsked, !(await VoiceGate.ask(voice, id: "message.\(id)", priority: priority, at: fireAt ?? now)) {
            return false
        }
        TrainingNotificationGate.recordSent(budgetKind, id: id,
                                            at: Date(timeIntervalSince1970: TimeInterval(decision.countsAt(Int(at.timeIntervalSince1970)))))
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized else { return }
            let content = UNMutableNotificationContent()
            content.title = words.title
            content.body = words.body
            if kind == .illness {
                content.subtitle = String(localized: "On-device estimate (approximate), not a diagnosis.")
            }
            content.userInfo = [TrainingNotificationGate.userInfoKey: id]
            // The stage's loudness: an urgent one may break through a sleep Focus in the hour before bed, the one
            // time it still helps; information arrives quietly.
            VoiceGate.dress(content, voice, priority: priority)
            let trigger = fireAt.map {
                UNTimeIntervalNotificationTrigger(timeInterval: max(60, $0.timeIntervalSinceNow), repeats: false)
            }
            NotificationQueue.add(UNNotificationRequest(identifier: kind.rawValue, content: content, trigger: trigger))
        }
        return true
    }
}
