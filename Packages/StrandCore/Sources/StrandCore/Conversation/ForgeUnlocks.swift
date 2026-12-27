// i18n: data (ids, capability keys and stored records; the words live in the app layer, `ForgeUnlocksText`)
import Foundation
import StrandAnalytics
import WhoopStore

/// What Forge has newly learned about the wearer (Forge rounds, wave 2): a record of which capabilities have unlocked,
/// so a new one is said once ("From today Forge knows ...") instead of appearing silently, and so the learned page can
/// list each with the day it was learned. Before, "What works", patterns and the sleep comparison simply showed up once
/// enough nights existed, and nobody said why a card was still missing.
///
/// A capability holds by the same rule that unlocks it where it is shown:
/// - **baseline**: the first Charge Forge scored itself, against the wearer's own nights (`LifeEvents.firstCharge`);
/// - **whatWorks.<behaviour>**: a first result for a logged behaviour (`JournalWhatWorks`, clear or a first tendency);
/// - **pattern**: a hidden pattern that held up on the occasions after it was found (`HiddenPatterns`, confirmed), only
///   while the wearer shows patterns;
/// - **sleepComparison**: the felt nights against the measured ones (`LivelyMoments.feltSleep`).
///
/// The record lives in `conversationPreference` (`unlock.record.<id>`, one JSON object each). The first read only
/// records what already holds, marked `before`: an update must not announce months-old knowledge as new. After that,
/// a capability that newly holds is announced once on Today through the conversation ledger, so the wearer's dial
/// governs it, never more than one a day, and only within `announceWithinDays` of being learned. The first Charge
/// already says the baseline itself (`LifeEvents`), so the baseline is recorded but never announced twice.
///
/// "Not yet": what is still missing for a capability, by the same rule (`missing`): the days a behaviour still needs on
/// one side, the days of history before the first pattern search.
///
/// Analysis migration required: no. A record of what already holds; no derived value changes.
public enum ForgeUnlocks {
    public enum Capability: String, Codable, Sendable, CaseIterable {
        case baseline, whatWorks, pattern, sleepComparison
    }

    /// One capability that holds now, with what it rests on.
    public struct Ability: Codable, Equatable, Sendable {
        /// `baseline`, `whatWorks.<behaviour id>`, `pattern`, `sleepComparison`.
        public let id: String
        public let capability: Capability
        /// The behaviour of a `whatWorks` capability.
        public let subject: String?
        /// The outcome a `whatWorks` result is about (`recovery`, `sleep_performance`, ...).
        public let aspect: String?
        /// The nights or days it rests on.
        public let basis: Int

        public init(id: String, capability: Capability, subject: String? = nil, aspect: String? = nil, basis: Int) {
            self.id = id; self.capability = capability; self.subject = subject; self.aspect = aspect; self.basis = basis
        }
    }

    /// When a capability first held, as recorded.
    public struct Record: Codable, Equatable, Sendable {
        public let id: String
        public let capability: Capability
        public let subject: String?
        public let aspect: String?
        /// The nights or days it rested on the day it was learned.
        public let basis: Int
        /// The day it was learned (a day key); for `before`, the day the record began.
        public let day: String
        /// It already held when the record began, so `day` is not the day it was learned.
        public let before: Bool
        /// The day Today said it, nil while it was not said.
        public var announcedDay: String?

        public init(_ a: Ability, day: String, before: Bool, announcedDay: String? = nil) {
            id = a.id; capability = a.capability; subject = a.subject; aspect = a.aspect; basis = a.basis
            self.day = day; self.before = before; self.announcedDay = announcedDay
        }
    }

    /// Something still locked and what it needs, by the rule that unlocks it.
    public struct Missing: Codable, Equatable, Sendable {
        public enum Need: String, Codable, Sendable {
            /// More days with the behaviour, or without it.
            case daysWith, daysWithout
            /// More days of history before the first pattern search.
            case historyDays
            /// The search runs, but nothing held up yet; no count to give.
            case search
        }

        public let id: String
        public let capability: Capability
        public let subject: String?
        public let need: Need
        public let count: Int?

        public init(id: String, capability: Capability, subject: String? = nil, need: Need, count: Int?) {
            self.id = id; self.capability = capability; self.subject = subject; self.need = need; self.count = count
        }
    }

    /// The ledger kind of the announcement, a Momentum row on Today and a voice on the dial page.
    public static let kind = MomentumKind.learnedNew.rawValue
    /// Learned longer ago than this, a capability is no longer news; it stays on the learned page.
    public static let announceWithinDays = 14
    /// Said by another voice already: the first Charge (`LifeEvents`).
    public static let neverAnnounced: Set<Capability> = [.baseline]
    /// The least time between two full reads on Today.
    public static let checkSeconds = 3 * 3_600

    public static func whatWorksId(_ behaviourId: String) -> String { "whatWorks.\(behaviourId)" }

    // MARK: - What holds (pure)

    /// The capabilities that hold, from what each rule reads. `patterns` nil leaves patterns out (the wearer does not
    /// show them).
    public static func abilities(firstCharge: LifeEvents.FirstCharge?, whatWorks: [JournalWhatWorks.Summary],
                                 patterns: [HiddenPatternRow]?, felt: LivelyMoments.FeltSleep?) -> [Ability] {
        var out: [Ability] = []
        if let first = firstCharge {
            out.append(Ability(id: Capability.baseline.rawValue, capability: .baseline, basis: first.baselineNights))
        }
        for s in whatWorks where s.verdict.isResult {
            guard let row = s.row else { continue }
            out.append(Ability(id: whatWorksId(s.behaviourId), capability: .whatWorks, subject: s.behaviourId,
                               aspect: row.outcome, basis: row.nWith))
        }
        if let first = (patterns ?? []).filter({ $0.state == "confirmed" })
            .min(by: { ($0.foundDay, $0.id) < ($1.foundDay, $1.id) }) {
            out.append(Ability(id: Capability.pattern.rawValue, capability: .pattern, subject: first.id,
                               basis: first.pairs))
        }
        if let felt, felt.poorMinutes != nil, felt.restedMinutes != nil {
            out.append(Ability(id: Capability.sleepComparison.rawValue, capability: .sleepComparison,
                               basis: felt.poorNights + felt.restedNights))
        }
        return out
    }

    /// What is still missing, by the same rules: each behaviour still collecting (`JournalWhatWorks.tooFew`), and the
    /// pattern search while nothing held up (`historyDays` nil leaves patterns out).
    public static func missing(whatWorks: [JournalWhatWorks.Summary], patternHistoryDays: Int?,
                               patternFound: Bool) -> [Missing] {
        var out: [Missing] = whatWorks.compactMap { s in
            guard s.verdict == .tooFew, let days = s.daysNeeded else { return nil }
            return Missing(id: whatWorksId(s.behaviourId), capability: .whatWorks, subject: s.behaviourId,
                           need: s.side == "without" ? .daysWithout : .daysWith, count: days)
        }
        if let days = patternHistoryDays, !patternFound {
            let left = HiddenPatterns.daysUntilFirstSearch(historyDays: days)
            out.append(Missing(id: Capability.pattern.rawValue, capability: .pattern,
                               need: left > 0 ? .historyDays : .search, count: left > 0 ? left : nil))
        }
        return out
    }

    // MARK: - The record (pure)

    /// The record with every ability not in it yet added as learned `today`. On the first read (`first`) they are
    /// marked as already known before the record began. A record stays when its ability stops holding, so it is never
    /// announced twice.
    public static func record(_ abilities: [Ability], into stored: [String: Record], today: String,
                              first: Bool) -> [String: Record] {
        var out = stored
        for a in abilities where out[a.id] == nil { out[a.id] = Record(a, day: today, before: first) }
        return out
    }

    /// The one capability Today may announce: the one already announced today keeps the day while it still holds;
    /// otherwise the oldest one learned within `announceWithinDays`, still holding and never announced. At most one a
    /// day, whatever the ledger answers.
    public static func toAnnounce(_ records: [String: Record], holding: Set<String>, today: String) -> Record? {
        if let said = records.values.first(where: { $0.announcedDay == today }) {
            return holding.contains(said.id) ? said : nil
        }
        return records.values.filter { r in
            !r.before && r.announcedDay == nil && !neverAnnounced.contains(r.capability) && holding.contains(r.id)
                && (ConversationLedger.dayGap(from: r.day, to: today).map { $0 >= 0 && $0 <= announceWithinDays } ?? false)
        }
        .min { ($0.day, $0.id) < ($1.day, $1.id) }
    }

    /// The announcement as the ledger sees it: something nice to know, inside the app, not tied to a moment of the day.
    public static func candidate(_ r: Record) -> ConversationLedger.Candidate {
        ConversationLedger.Candidate(id: "\(kind).\(r.id)", kind: kind, topic: "learned", moment: .day,
                                     channel: .card, priority: .progress, sort: .news)
    }

    /// The capabilities that hold, newest learned first, those known before the record last.
    public static func held(_ records: [String: Record], holding: Set<String>) -> [Record] {
        records.values.filter { holding.contains($0.id) }
            .sorted { ($0.before ? 1 : 0, $1.day, $0.id) < ($1.before ? 1 : 0, $0.day, $1.id) }
    }

    // MARK: - Storage

    static let recordPrefix = "unlock.record."
    static let startedKey = "unlock.started"
    static let checkedKey = "unlock.checkedAt"

    /// The stored records, by id.
    public static func records(_ preferences: [String: String]) -> [String: Record] {
        var out: [String: Record] = [:]
        for (key, value) in preferences where key.hasPrefix(recordPrefix) {
            guard let data = value.data(using: .utf8), let r = try? JSONDecoder().decode(Record.self, from: data) else { continue }
            out[r.id] = r
        }
        return out
    }

    static func save(_ r: Record, store: WhoopStore) async {
        guard let data = try? JSONEncoder().encode(r), let json = String(data: data, encoding: .utf8) else { return }
        try? await store.setConversationPreference(recordPrefix + r.id, json)
    }

    // MARK: - Reading

    /// What holds now, read from the store. `baselineKnown` skips the full daily read once the baseline is recorded:
    /// a first Charge never stops having been.
    static func read(reader: StoreReader, now: Date, patternsShown: Bool, baselineKnown: Bool)
        async -> (abilities: [Ability], whatWorks: [JournalWhatWorks.Summary], patterns: [HiddenPatternRow]?) {
        let store = reader.store
        let whatWorks = await JournalWhatWorks.read(store: store)
        let patterns = patternsShown ? ((try? await HiddenPatternsPass.trusted(store: store)) ?? []) : nil
        let felt = await LivelyMoments.feltSleep(reader: reader, now: now)
        var first: LifeEvents.FirstCharge?
        if baselineKnown {
            // Still holds; its record keeps what it rested on.
            first = LifeEvents.FirstCharge(day: "", pct: 0, baselineNights: 0, floor: nil)
        } else {
            let today = StoreReader.localDayKey(now)
            let days = await reader.unionComputedDailyMetrics(from: "2000-01-01", to: today).sorted { $0.day < $1.day }
            if let scored = days.first(where: { $0.recovery != nil }) {
                first = LifeEvents.firstCharge(days: days, todayRow: scored, floor: nil, hrvEpoch: nil)
            }
        }
        return (abilities(firstCharge: first, whatWorks: whatWorks, patterns: patterns, felt: felt), whatWorks, patterns)
    }

    /// Reads what holds and records what is new. Returns the record and the ids that hold now.
    @discardableResult
    public static func refresh(reader: StoreReader, now: Date = Date(), patternsShown: Bool)
        async -> (records: [String: Record], holding: Set<String>, whatWorks: [JournalWhatWorks.Summary],
                  patterns: [HiddenPatternRow]?) {
        let store = reader.store
        let prefs = (try? await store.conversationPreferences()) ?? [:]
        let stored = records(prefs)
        let today = StoreReader.localDayKey(now)
        let first = prefs[startedKey] == nil
        let now_ = await read(reader: reader, now: now, patternsShown: patternsShown,
                              baselineKnown: stored[Capability.baseline.rawValue] != nil)
        let next = record(now_.abilities, into: stored, today: today, first: first)
        for (id, r) in next where stored[id] == nil { await save(r, store: store) }
        if first { try? await store.setConversationPreference(startedKey, today) }
        try? await store.setConversationPreference(checkedKey, String(Int(now.timeIntervalSince1970)))
        return (next, Set(now_.abilities.map(\.id)), now_.whatWorks, now_.patterns)
    }

    /// The learned page's part: the capabilities that hold with their record, what works per behaviour, and what is
    /// still missing.
    public struct Page: Equatable, Sendable {
        public let held: [Record]
        public let whatWorks: [JournalWhatWorks.Summary]
        public let missing: [Missing]
        /// The day the record began, for the capabilities known before it.
        public let started: String?
    }

    public static func page(reader: StoreReader, now: Date = Date(), patternsShown: Bool) async -> Page {
        let r = await refresh(reader: reader, now: now, patternsShown: patternsShown)
        let found = (r.patterns ?? []).contains { $0.state == "confirmed" }
        let history = patternsShown && !found ? await HiddenPatternsPass.historyDays(reader: reader, now: now) : nil
        let started = (try? await reader.store.conversationPreferences())?[startedKey]
        return Page(held: held(r.records, holding: r.holding), whatWorks: r.whatWorks,
                    missing: missing(whatWorks: r.whatWorks, patternHistoryDays: history, patternFound: found),
                    started: started)
    }

    /// Today's announcement, when there is one the ledger lets through. The record is read again at most every
    /// `checkSeconds`; the announcement of the day is shown again without a read.
    public static func announcement(reader: StoreReader, now: Date = Date(), patternsShown: Bool) async -> Record? {
        let store = reader.store
        let book = ConversationLedger.Book(store: store)
        let today = StoreReader.localDayKey(now)
        let nowTs = Int(now.timeIntervalSince1970)
        let prefs = (try? await store.conversationPreferences()) ?? [:]
        let stored = records(prefs)
        if var said = stored.values.first(where: { $0.announcedDay == today }) {
            // Said today: it keeps the day, unless it was put away.
            guard await book.ask(candidate(said), today: today, now: nowTs).speaks else { return nil }
            said.announcedDay = today
            return said
        }
        if let last = prefs[checkedKey].flatMap(Int.init), nowTs - last < checkSeconds, nowTs >= last { return nil }
        let r = await refresh(reader: reader, now: now, patternsShown: patternsShown)
        guard var next = toAnnounce(r.records, holding: r.holding, today: today),
              await book.ask(candidate(next), today: today, now: nowTs).speaks else { return nil }
        next.announcedDay = today
        await save(next, store: store)
        return next
    }
}
