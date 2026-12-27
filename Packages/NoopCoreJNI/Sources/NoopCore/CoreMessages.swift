import Foundation
import StrandAnalytics
import StrandCore

/// The app's one message list for Android (`AppMessages.swift`, Nachrichtenseite plan step A): the words of a
/// message, adding it to the list and the list's reads and marks. Pure; Kotlin keeps the list's JSON under
/// `AppMessageInbox.key` and posts the notification after `notify.decide` with the budget kind this answers.
enum CoreMessages {

    static func run(_ op: String, _ args: [String: Any]) -> String? {
        let now = (args["now"] as? NSNumber)?.intValue ?? Int(Date().timeIntervalSince1970)
        var inbox = AppMessageInbox.decode(args["inbox"] as? String)
        func id() -> String { args["id"] as? String ?? "" }
        switch op {
        case "messages.words":
            guard let kind = kind(args), let words = words(kind, args) else { return #"{"error":"kind"}"# }
            return CoreRead.json(["title": words.title, "body": words.body])
        case "messages.post":
            guard let kind = kind(args) else { return #"{"error":"kind"}"# }
            let shown = words(kind, args)
            let title = shown?.title ?? args["title"] as? String ?? ""
            let body = shown?.body ?? args["body"] as? String ?? ""
            let messageId = (args["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? AppMessageInbox.dayID(kind, now: now)
            let numbers = (args["numbers"] as? [String: Any] ?? [:]).compactMapValues { ($0 as? NSNumber)?.doubleValue }
            let isNew = inbox.upsert(kind: kind, id: messageId, title: title, body: body, numbers: numbers, now: now)
            struct Wire: Encodable {
                let inbox: String; let id: String; let isNew: Bool; let title: String; let body: String
                /// The budget kind for `notify.decide`, nil for the list only.
                let notifyKind: String?
                /// Its topic, whose switch may keep it off the notifications (`AppMessageTopics`).
                let topic: String
            }
            return CoreRead.json(Wire(inbox: inbox.encoded(), id: messageId, isNew: isNew, title: title, body: body,
                                      notifyKind: kind.priority.notificationKind?.rawValue, topic: kind.topic))
        case "messages.list":
            inbox.prune(now: now)
            struct Row: Encodable {
                let id: String, kind: String, title: String, body: String, topic: String, priority: String
                let destination: String?, read: Bool, updatedAt: Int
                /// "new", "week" or "older" (`AppMessageGroup`), and whether the coach wrote it.
                let group: String, coach: Bool
                /// A letter (`AppMessageKind.isLetter`): it opens as a page.
                let letter: Bool
                /// A tip's place in the app (`HelpTarget`), where tapping it leads.
                let helpTarget: String?
            }
            let rows = inbox.visible(now: now).map {
                Row(id: $0.id, kind: $0.kind.rawValue, title: $0.shownTitle, body: $0.shownBody, topic: $0.kind.topic,
                    priority: $0.kind.priority.rawValue, destination: $0.kind.destination, read: $0.isRead,
                    updatedAt: $0.updatedAt, group: $0.group(now: now).rawValue, coach: $0.kind.fromCoach,
                    letter: $0.kind.isLetter, helpTarget: HelpTips.topic(ofMessage: $0)?.target?.rawValue)
            }
            struct Wire: Encodable { let inbox: String; let messages: [Row]; let unread: Int }
            return CoreRead.json(Wire(inbox: inbox.encoded(), messages: rows, unread: inbox.unreadCount(now: now)))
        case "messages.read":
            inbox.markRead(id(), now: now)
            return CoreRead.json(["inbox": inbox.encoded()])
        case "messages.readAll":
            inbox.markAllRead(now: now)
            return CoreRead.json(["inbox": inbox.encoded()])
        case "messages.dismiss":
            inbox.dismiss(id(), now: now)
            return CoreRead.json(["inbox": inbox.encoded()])
        case "messages.letter":
            // A letter laid out for its page (`CoachLetter`), the same on both phones.
            guard let message = inbox.messages.first(where: { $0.id == id() }), message.kind.isLetter else {
                return #"{"error":"letter"}"#
            }
            let name = args["coachName"] as? String ?? ""
            let letter = CoachLetter(message: message, coachName: name)
            let date = Date(timeIntervalSince1970: TimeInterval(message.createdAt))
                .formatted(.dateTime.weekday(.wide).day().month(.wide))
            struct Figure: Encodable {
                let label: String, valueText: String, share: Double, beforeShare: Double?, changeText: String?
            }
            struct Wire: Encodable {
                let from: String, date: String, openLabel: String, title: String, paragraphs: [String]
                let figures: [Figure], signature: String
                /// The evening letter's journal question (`LetterQuestion.asked`), its answer once given, and the
                /// words of its two buttons.
                let question: String?, answer: Bool?, yes: String, no: String
                /// The letter's kind, for "Doesn't fit" (`coach.letter.misfit`).
                let kind: String
                /// The year letter's page (`YearLetterPage`), drawn in place of the paragraphs.
                let year: YearLetterPage?
            }
            return CoreRead.json(Wire(
                from: String(localized: "From \(name)"), date: date,
                openLabel: String(localized: "Open the letter from \(name)"), title: letter.title,
                paragraphs: letter.paragraphs,
                figures: letter.figures.map { Figure(label: $0.label, valueText: $0.valueText, share: $0.share,
                                                     beforeShare: $0.beforeShare, changeText: $0.changeText) },
                signature: letter.signature, question: letter.question?.asked, answer: letter.question?.answer,
                yes: String(localized: "Yes"), no: String(localized: "No"), kind: message.kind.rawValue, year: letter.year))
        case "messages.answerQuestion":
            // Yes or no on an evening letter's question: kept on the letter; Kotlin saves it with `journal.answer`.
            guard let answer = args["answer"] as? Bool, let q = inbox.answerQuestion(id(), answer: answer) else {
                return #"{"error":"question"}"#
            }
            return CoreRead.json(["inbox": inbox.encoded(), "journalId": q.id, "day": q.day])
        case "messages.popupLetter":
            // The unread letter to open by itself now, marked so it opens once; id null when none.
            let mode = (args["mode"] as? String).flatMap(CoachLetterMode.init(rawValue:)) ?? .popup
            let letterId = inbox.popupLetter(mode: mode, now: now)
            struct Wire: Encodable { let inbox: String; let id: String? }
            return CoreRead.json(Wire(inbox: inbox.encoded(), id: letterId))
        case "messages.morningLetter":
            // Today's morning letter, which the morning talk carries (plan "lebendig"); id null when none.
            let today = args["today"] as? String ?? LogicalDay.key(Date())
            struct Found: Encodable { let id: String? }
            return CoreRead.json(Found(id: LivelyMomentsText.morningLetterID(in: inbox, today: today)))
        case "messages.setLetter":
            inbox.setLetter(id(), text: args["text"] as? String ?? "")
            return CoreRead.json(["inbox": inbox.encoded()])
        case "messages.tip":
            // Today's tip for the inbox (`HelpTips.inboxTip`): kind, id and words to post, or null.
            guard let tip = HelpTips.inboxTip(dayKey: LogicalDay.key(Date())) else { return #"{"tip":null}"# }
            let m = HelpTips.message(for: tip.topic, kind: tip.kind)
            return CoreRead.json(["tip": ["kind": tip.kind.rawValue, "id": m.id, "title": m.title, "body": m.body]])
        case "messages.removeAnswered":
            // The letter one answer settles (`PatternSuggestionsText.answeredLetterPrefix`), and only that one.
            guard let action = PatternSuggestions.Action(rawValue: args["action"] as? String ?? "") else {
                return #"{"error":"action"}"#
            }
            if let prefix = PatternSuggestionsText.answeredLetterPrefix(id: id(), action: action) {
                inbox.remove(idPrefix: prefix)
            }
            return CoreRead.json(["inbox": inbox.encoded()])
        case "messages.route":
            // Where a tapped notification leads (`NotificationRoute`): `kind` a message of the list, else `voice`, else
            // the notification's own `identifier`. `helpTarget` is a tip's place, for the page "helpTopic".
            let page = NotificationRoute.page(identifier: args["kind"] as? String ?? args["identifier"] as? String ?? "",
                                              voice: args["voice"] as? String,
                                              lettersOn: args["letters"] as? String != CoachLetterMode.off.rawValue)
            let message = inbox.messages.first { $0.id == id() }
            struct Wire: Encodable { let page: String; let helpTarget: String?; let inList: Bool; let coach: Bool }
            return CoreRead.json(Wire(page: page.rawValue,
                                      helpTarget: message.flatMap { HelpTips.topic(ofMessage: $0)?.target?.rawValue },
                                      inList: message != nil, coach: message?.kind.fromCoach ?? false))
        case "messages.remove":
            guard let kind = kind(args) else { return #"{"error":"kind"}"# }
            inbox.remove(kind: kind)
            return CoreRead.json(["inbox": inbox.encoded()])
        default:
            return nil
        }
    }

    private static func kind(_ args: [String: Any]) -> AppMessageKind? {
        (args["kind"] as? String).flatMap(AppMessageKind.init(rawValue:))
    }

    /// The shared words for the kinds the core writes (the strap); nil for kinds whose caller supplies its own.
    /// `numbers`: `pct`, `hours`, `left`, `needed`, `ageSeconds`.
    static func words(_ kind: AppMessageKind, _ args: [String: Any]) -> AppMessageText.Words? {
        let n = (args["numbers"] as? [String: Any] ?? [:]).compactMapValues { ($0 as? NSNumber)?.doubleValue }
        return AppMessageText.words(kind, numbers: n)
    }
}
