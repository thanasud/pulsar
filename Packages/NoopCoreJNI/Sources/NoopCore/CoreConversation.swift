import Foundation
import StrandCore
import WhoopStore

/// The conversation ledger for Android (plan "lebendig", 2026-12-17): the same rules (`ConversationLedger`) over the
/// same rows the iPhone reads, so a voice on either phone asks one book. Analysis migration required: no.
enum CoreConversation {
    struct Verdict: Encodable { let speak: Bool; let silence: String? }
    struct Prefs: Encodable {
        let level: String
        let pausedUntil: Int?
        let voicesOff: [String]
        let voicesRarer: [String]
    }

    static func run(_ op: String, args: [String: Any], store: WhoopStore) async -> String? {
        let book = ConversationLedger.Book(store: store)
        let now = (args["now"] as? Int) ?? Int(Date().timeIntervalSince1970)
        let today = (args["today"] as? String) ?? StoreReader.localDayKey(Date(timeIntervalSince1970: TimeInterval(now)))
        switch op {
        case "conversation.ask", "conversation.peek":
            guard let c = candidate(args) else { return #"{"speak":false,"silence":"invalid"}"# }
            let v = op == "conversation.ask" ? await book.ask(c, today: today, now: now)
                : await book.peek(c, today: today, now: now)
            return CoreRead.json(verdict(v))
        case "conversation.voice":
            // One notification of a voice (`NotificationVoice`): `mode` `ask` records it when it may speak, `peek`
            // only answers, `plan` answers for a notification planned for `fireDay`/`fireAt` and `arrived` records
            // one that was planned and has arrived. The answer carries the delivery (channel, sound) of its stage.
            // `message`: a kind from the app's one list instead of a voice, which speaks for its topic with its own
            // priority, as the iPhone's `AppMessageNotifier.voiceOf`.
            let message = (args["message"] as? String).flatMap(AppMessageKind.init(rawValue:))
            guard let voice = message.map({ NotificationVoice.forMessage(kind: $0.rawValue, topic: $0.topic) })
                    ?? (args["voice"] as? String).flatMap(NotificationVoice.init(rawValue:)),
                  let id = args["id"] as? String else { return #"{"speak":false,"silence":"invalid"}"# }
            let priority = message.map { NotificationVoice.priority(message: $0.priority.rawValue) }
                ?? (args["priority"] as? Int).flatMap(ConversationLedger.Priority.init(rawValue:))
            let c = voice.candidate(id: id, momentKey: args["momentKey"] as? String,
                                    moment: (args["moment"] as? String).flatMap(ConversationLedger.Moment.init(rawValue:)),
                                    priority: priority, factKey: args["factKey"] as? String)
            let delivery = NotificationVoice.delivery(c.priority)
            // A notification that goes out later (a message held for the morning) is asked for the day and time it
            // goes out, as the iPhone asks (`AppMessageNotifier`): tonight's budget is not the morning's.
            let fireDay = args["fireDay"] as? String ?? today
            let fireAt = (args["fireAt"] as? Int) ?? now
            let speak: Bool
            var silence: String?
            switch args["mode"] as? String ?? "ask" {
            case "profile":
                // Only the stage's delivery (a channel's importance when a sender creates it); the ledger is not read.
                speak = true
            case "peek":
                let v = await book.peek(c, today: fireDay, now: fireAt)
                speak = v.speaks; silence = verdict(v).silence
            case "plan":
                speak = await book.mayPlan(voice, id: id, fireDay: fireDay, fireAt: fireAt,
                                           momentKey: args["momentKey"] as? String)
            case "arrived":
                await book.recordArrived(c, day: today, at: now)
                speak = true
            default:
                let v = await book.ask(c, today: fireDay, now: fireAt)
                speak = v.speaks; silence = verdict(v).silence
            }
            let importance = NotificationVoice.Channel(rawValue: String(delivery.channel.dropFirst("forge_voice_".count)))?
                .importance ?? 3
            return CoreRead.json(VoiceVerdict(speak: speak, silence: silence, channel: delivery.channel,
                                              sound: delivery.sound, interruption: delivery.interruption.rawValue,
                                              importance: importance, switchable: voice.switchable))
        case "conversation.morningOwner":
            // Which switched-on morning voice holds the morning over `voice` (`NotificationVoice.morningOwner`), among
            // those the dial, a pause, a switch or "rarer" lets speak on that day: the host gathers what is switched on
            // in its settings, the core drops what would stay silent, as for the iPhone.
            guard let voice = (args["voice"] as? String).flatMap(NotificationVoice.init(rawValue:)) else { return "{}" }
            let enabled = Set(((args["enabled"] as? [Any]) ?? []).compactMap { ($0 as? String).flatMap(NotificationVoice.init(rawValue:)) })
            let owner = await book.morningOwner(over: voice, enabled: enabled, day: args["fireDay"] as? String ?? today,
                                                at: (args["fireAt"] as? Int) ?? now)
            return CoreRead.json(MorningOwner(owner: owner?.rawValue))
        case "conversation.ratingAnswers":
            // The workout rating notification's answer buttons (`NotificationVoice.ratingAnswers`); labels are the host's.
            return CoreRead.json(NotificationVoice.ratingAnswers)
        case "conversation.channels":
            // Android's channels, one per stage, with their importance; the names are the host's.
            return CoreRead.json(NotificationVoice.Channel.allCases.map {
                ChannelRow(id: $0.id, stage: $0.rawValue, importance: $0.importance, sound: $0 != .quiet)
            })
        case "conversation.mark":
            guard let id = args["id"] as? String, let what = args["what"] as? String else { return #"{"ok":false}"# }
            switch what {
            case "seen": await book.seen(id, now: now)
            case "answered": await book.answered(id, answer: args["answer"] as? String ?? "", now: now)
            case "acted": await book.acted(id, now: now)
            case "putAway": await book.putAway(id, now: now)
            default: return #"{"ok":false}"#
            }
            return #"{"ok":true}"#
        case "conversation.preferences":
            let p = await book.preferences()
            return CoreRead.json(Prefs(level: p.level.rawValue, pausedUntil: p.pausedUntil,
                                       voicesOff: p.voicesOff.sorted(), voicesRarer: p.voicesRarer.sorted()))
        case "conversation.setPreference":
            guard let key = args["key"] as? String else { return #"{"ok":false}"# }
            try? await store.setConversationPreference(key, args["value"] as? String)
            return #"{"ok":true}"#
        case "conversation.recent":
            let days = (args["days"] as? Int) ?? 14
            return CoreRead.json(await book.recent(days: days, today: today))
        case "conversation.voices":
            // The voices page "How much should Forge say?" (`ConversationVoices`), worded by the shared
            // `ConversationVoicesText` in the language `CoreLocalization` holds; `lang` is accepted like other ops
            // but the table the host loaded decides the words.
            return CoreRead.json(voicesPage(await book.voicesPage(today: today, now: now), today: today))
        case "conversation.setVoice":
            guard let kind = args["kind"] as? String,
                  let state = (args["state"] as? String).flatMap(ConversationVoices.State.init(rawValue:)) else {
                return #"{"ok":false}"#
            }
            await book.setVoice(kind, state: state)
            return #"{"ok":true}"#
        case "conversation.pause":
            // `on`: rest everything but urgent things for `ConversationVoices.pauseDays`; otherwise end the pause.
            if (args["on"] as? Bool) == true { await book.pauseForAWeek(now: now) } else { await book.pause(until: nil) }
            return #"{"ok":true}"#
        default:
            return nil
        }
    }

    struct VoiceVerdict: Encodable {
        let speak: Bool
        let silence: String?
        let channel: String
        let sound: Bool
        let interruption: String
        /// The Android channel importance of the stage (2 low, 3 default, 4 high).
        let importance: Int
        let switchable: Bool
    }
    struct MorningOwner: Encodable { let owner: String? }
    struct ChannelRow: Encodable {
        let id: String
        let stage: String
        let importance: Int
        let sound: Bool
    }

    struct VoiceRow: Encodable {
        let kind: String
        let name: String
        let line: String
        /// `on`, `rarer`, `off` or `alwaysOn`.
        let state: String
        /// Whether the switch offers "Rarer"; only on and off otherwise.
        let offersRarer: Bool
        let stateTitle: String
        let lastDay: String?
        let last: String?
    }
    struct VoicesPage: Encodable {
        let level: String
        let pausedUntil: Int?
        let paused: String?
        let voices: [VoiceRow]
    }

    static func voicesPage(_ page: ConversationVoices.Page, today: String) -> VoicesPage {
        VoicesPage(level: page.level.rawValue, pausedUntil: page.pausedUntil,
                   paused: page.pausedUntil.map(ConversationVoicesText.pausedUntil),
                   voices: page.rows.filter { !ConversationVoices.appleOnly.contains($0.kind) }.map { row in
                       VoiceRow(kind: row.kind, name: ConversationVoicesText.name(row.kind),
                                line: ConversationVoicesText.line(row.kind), state: row.state.rawValue,
                                offersRarer: row.offersRarer, stateTitle: ConversationVoicesText.state(row.state),
                                lastDay: row.lastDay,
                                last: ConversationVoicesText.lastSaid(row, today: today))
                   })
    }

    static func verdict(_ v: ConversationLedger.Verdict) -> Verdict {
        switch v {
        case .speak: return Verdict(speak: true, silence: nil)
        case .silent(let s): return Verdict(speak: false, silence: s.rawValue)
        }
    }

    static func candidate(_ a: [String: Any]) -> ConversationLedger.Candidate? {
        guard let id = a["id"] as? String, let kind = a["kind"] as? String,
              let moment = (a["moment"] as? String).flatMap(ConversationLedger.Moment.init(rawValue:)),
              let channel = (a["channel"] as? String).flatMap(ConversationLedger.Channel.init(rawValue:)) else { return nil }
        return ConversationLedger.Candidate(
            id: id, kind: kind, topic: a["topic"] as? String ?? kind, moment: moment,
            momentKey: a["momentKey"] as? String, channel: channel,
            priority: (a["priority"] as? Int).flatMap(ConversationLedger.Priority.init(rawValue:)) ?? .progress,
            sort: (a["sort"] as? String).flatMap(ConversationLedger.Sort.init(rawValue:)) ?? .glance,
            factKey: a["factKey"] as? String)
    }
}
