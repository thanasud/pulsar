// i18n: data
import Foundation
import StrandAnalytics
import WhoopStore

/// The voices page "How much should Forge say?" (plan "lebendig", step 3): which voices the wearer sees, what each
/// one's switch stands at and when it last spoke, read from the conversation ledger. Pure over plain values, so the
/// iPhone, the Mac and Android (op `conversation.voices`) show one answer. The words live beside the screens
/// (`ConversationVoicesText`, shared with Android through `NoopCoreJNI`), since this package carries no catalogue.
/// Analysis migration required: no.
public enum ConversationVoices {
    /// Where a voice's switch stands. `alwaysOn` is a voice that speaks for something urgent and has no switch.
    public enum State: String, Codable, Sendable, CaseIterable {
        case on, rarer, off, alwaysOn
    }

    /// One voice on the page.
    public struct Voice: Equatable, Sendable {
        /// The ledger kind its switch writes (`voice.off.<kind>`, `voice.rarer.<kind>`) and the page's id for it.
        public let kind: String
        /// Every ledger kind that counts as this voice speaking.
        public let kinds: [String]
        /// False for a voice that speaks only for something urgent: the ledger always lets it through.
        public let switchable: Bool
        /// Whether its switch offers "Rarer" (`NotificationVoice.offersRarer`); otherwise only on and off.
        public let offersRarer: Bool

        public init(kind: String, kinds: [String]? = nil, switchable: Bool = true, offersRarer: Bool? = nil) {
            self.kind = kind; self.kinds = kinds ?? [kind]; self.switchable = switchable
            self.offersRarer = switchable && (offersRarer ?? true)
        }
    }

    /// The ledger kinds of the coach's letters and the morning advice push. The letters' are the app's
    /// `AppMessageKind` raw values, which this package cannot see.
    public static let morningLetterKind = "morning-letter"
    public static let eveningLetterKind = "evening-letter"
    public static let morningAdviceKind = "morningAdvice"

    /// Everything on the page: the three voices inside the app (the gym coach since wave 2), then every notification the app posts by itself
    /// (`NotificationVoice`, decision 3: the dial governs all of them), the urgent ones last, which the ledger always
    /// lets through (`ConversationLedger.admit` rule 2) and so have no switch. What is no voice at all (an alarm the
    /// wearer set, `NotificationExemption`) is not on the page.
    public static let catalogue: [Voice] = {
        // Inside the app: the morning talk, after a workout, in the gym (`GymCoach`) and what Forge newly learned
        // (`ForgeUnlocks`).
        let inside = [Voice(kind: MomentumKind.morningTalk.rawValue), Voice(kind: MomentumKind.workoutMoment.rawValue),
                      Voice(kind: GymCoach.voiceKind), Voice(kind: ForgeUnlocks.kind)]
        let pushes = NotificationVoice.allCases.filter(\.switchable).map {
            Voice(kind: $0.rawValue, offersRarer: $0.offersRarer)
        }
        let urgent = NotificationVoice.allCases.filter { !$0.switchable }.map { voice in
            // The battery spoke under the message kinds before it had a voice of its own.
            Voice(kind: voice.rawValue,
                  kinds: voice == .battery ? [voice.rawValue, "battery-critical", "battery-bedtime"] : nil,
                  switchable: false)
        }
        return inside + pushes + urgent
    }()

    /// Voices only the Apple apps have a sender for: the coach's notes as notifications and the reminder that the strap
    /// has not synced. Android's page leaves them out, since their switches would change nothing there.
    public static let appleOnly: Set<String> = [NotificationVoice.coachNote.rawValue, NotificationVoice.syncReminder.rawValue]

    /// One voice as the page shows it.
    public struct Row: Equatable, Sendable, Encodable {
        public let kind: String
        public let state: State
        /// The day it last spoke (a day key), nil when the ledger holds none.
        public let lastDay: String?
        /// Whether the switch offers "Rarer"; the page shows only on and off otherwise.
        public let offersRarer: Bool

        public init(kind: String, state: State, lastDay: String?, offersRarer: Bool = true) {
            self.kind = kind; self.state = state; self.lastDay = lastDay; self.offersRarer = offersRarer
        }
    }

    /// The switch of one voice, from the wearer's standing choices. Off wins over rarer, as in the ledger.
    public static func state(of voice: Voice, preferences p: ConversationLedger.Preferences) -> State {
        guard voice.switchable else { return .alwaysOn }
        if p.voicesOff.contains(voice.kind) { return .off }
        // A "rarer" left from before a voice stopped offering it reads as on, as the ledger treats it.
        if p.voicesRarer.contains(voice.kind), voice.offersRarer { return .rarer }
        return .on
    }

    /// Every voice of the catalogue with its switch and the last day it spoke, in catalogue order.
    public static func rows(preferences: ConversationLedger.Preferences,
                            entries: [ConversationEntryRow]) -> [Row] {
        catalogue.map { voice in
            let last = entries.filter { voice.kinds.contains($0.kind) }.map(\.day).max()
            return Row(kind: voice.kind, state: state(of: voice, preferences: preferences), lastDay: last,
                       offersRarer: voice.offersRarer)
        }
    }

    /// The preference writes that set `kind` to `state`, nil value meaning "remove". None for an urgent voice, a kind
    /// not on the page or "Rarer" on a voice that does not offer it, so no switch can be set that the page does not
    /// show.
    public static func writes(kind: String, state: State) -> [(key: String, value: String?)] {
        guard let voice = catalogue.first(where: { $0.kind == kind && $0.switchable }), state != .alwaysOn,
              state != .rarer || voice.offersRarer else { return [] }
        return [(ConversationLedger.Preferences.offKey(kind), state == .off ? "1" : nil),
                (ConversationLedger.Preferences.rarerKey(kind), state == .rarer ? "1" : nil)]
    }

    /// How long "Pause" rests everything but urgent things.
    public static let pauseDays = 7

    /// When a pause started at `now` ends (epoch seconds).
    public static func pauseEnd(now: Int) -> Int { now + pauseDays * 86_400 }

    /// The pause still running at `now`, nil when there is none or it has ended.
    public static func activePause(_ p: ConversationLedger.Preferences, now: Int) -> Int? {
        guard let until = p.pausedUntil, until > now else { return nil }
        return until
    }

    /// The whole page in one read.
    public struct Page: Equatable, Sendable {
        public let level: ConversationLedger.Level
        /// Until when (epoch seconds) a running pause lasts, nil when none runs.
        public let pausedUntil: Int?
        public let rows: [Row]

        public init(level: ConversationLedger.Level, pausedUntil: Int?, rows: [Row]) {
            self.level = level; self.pausedUntil = pausedUntil; self.rows = rows
        }
    }

    public static func page(preferences p: ConversationLedger.Preferences, entries: [ConversationEntryRow],
                            now: Int) -> Page {
        Page(level: p.level, pausedUntil: activePause(p, now: now), rows: rows(preferences: p, entries: entries))
    }
}

extension ConversationLedger.Book {
    /// The voices page from the store: the choices and the ledger's whole window.
    public func voicesPage(today: String, now: Int = Int(Date().timeIntervalSince1970)) async -> ConversationVoices.Page {
        let prefs = await preferences()
        let entries = await recent(days: ConversationLedger.windowDays, today: today)
        return ConversationVoices.page(preferences: prefs, entries: entries, now: now)
    }

    /// Sets one voice's switch (`ConversationVoices.writes`); an urgent voice is left alone.
    public func setVoice(_ kind: String, state: ConversationVoices.State) async {
        for write in ConversationVoices.writes(kind: kind, state: state) {
            try? await store.setConversationPreference(write.key, write.value)
        }
    }

    /// Rests everything but urgent things for `ConversationVoices.pauseDays` from `now`.
    public func pauseForAWeek(now: Int = Int(Date().timeIntervalSince1970)) async {
        await pause(until: ConversationVoices.pauseEnd(now: now))
    }
}
