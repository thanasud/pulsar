import Foundation
import StrandAnalytics
import WhoopStore

/// Logging with one tap, away from the journal page: the Log home-screen widget, the Shortcuts actions and the plus
/// sheet's mood and medication rows. What can be logged, the amount a tap stands for, whether today already has one
/// and the write itself are decided here for both phones.
///
/// A tap counts once. A tile carries a token that names what was on screen; every write is filed under that token, so
/// a double tap, a tap delivered again after the app was killed and two widgets showing the same tile store one entry.
/// The phone swaps the token once an entry is stored, so the next deliberate tap is a new one.
///
/// Analysis migration required: no. It writes the wearer's own journal and water entries.
public enum QuickLog {
    /// Water and coffee keep their own stores beside the journal, so the phone's side has to know them by name.
    public static let water = "water"
    public static let coffee = "caffeine"
    public static let mood = "mood"

    /// A tile redraws a moment after a tap. A second tap in that moment is the same nervous double tap, not a second
    /// coffee. Assumption: two seconds is longer than a double tap and shorter than anyone needs for a second entry.
    public static let settleSeconds = 2

    /// One drink as a tap enters it, handed in while water is tracked; the phone names it in its language.
    public struct Water: Sendable {
        public let ml: Int
        public let name: String
        public init(ml: Int, name: String) { self.ml = ml; self.name = name }
    }

    public struct Item: Codable, Equatable, Sendable, Identifiable {
        public let id: String
        public let name: String
        /// The amount one tap enters, written out ("80 mg"), nil when it enters none.
        public let detail: String?
        public let symbol: String
        public let amount: Double?
        public let unit: String?
        /// The five faces of the mood, empty for everything else.
        public let steps: [JournalBook.Step]
        public let medication: Bool
        /// Whether the wearer uses this entry; a medication nobody chose yet is offered after the chosen ones.
        public let active: Bool
        /// When it was last logged today (unix seconds), nil when it was not or the time is unknown.
        public let loggedAt: Int?
        /// Logged today at all.
        public let logged: Bool
        /// Beside the time: "2×", the day's water, the mood's word.
        public let tally: String?
        public let scale: Int?
    }

    public struct Board: Codable, Equatable, Sendable {
        public let day: String
        /// The journal day turns here (unix seconds): what is marked as logged stops being so.
        public let validUntil: Int
        public let items: [Item]
    }

    public struct Receipt: Codable, Equatable, Sendable {
        /// False when this tap had been stored before, or the day already said so; nothing was written.
        public let logged: Bool
        public let day: String
        public let at: Int
        /// What to take back for an undo; empty for water, which the water page edits.
        public let change: JournalBook.WriteChange

        public init(logged: Bool, day: String, at: Int, change: JournalBook.WriteChange) {
            self.logged = logged; self.day = day; self.at = at; self.change = change
        }
    }

    /// Whether a tap is a new entry: it carries the tile's current token, and the tile had time to redraw.
    public static func counts(token: String, current: String, loggedAt: Int?, now: Date = Date()) -> Bool {
        guard token == current else { return false }
        guard let loggedAt else { return true }
        let since = Int(now.timeIntervalSince1970) - loggedAt
        return since < 0 || since >= settleSeconds
    }

    // MARK: - What can be logged

    /// Everything a tap can log, in the order the pickers list it: coffee, water (when it is tracked), mood, the
    /// medications, then the wearer's other journal entries.
    public static func board(reader: StoreReader, languageTag: String, water: Water?, now: Date = Date()) async -> Board {
        let day = LogicalDay.key(now)
        let entries = await JournalBook.entries(reader: reader, today: day, languageTag: languageTag)
        let recent = ((try? await reader.store.journalEvents(from: WeeklyDigestEngine.addDays(day, -89), to: day)) ?? [])
            .filter { $0.source == JournalEvent.Source.manual }
        var total: Double?
        if water != nil { total = await HydrationRead.history(store: reader.store, days: 1, now: now).last?.value }
        return Board(day: day, validUntil: turn(after: now),
                     items: items(entries: entries, recent: recent, day: day, languageTag: languageTag,
                                  water: water, waterTotalML: total))
    }

    /// The items from what was read. Pure, so the rules are tested without a store.
    static func items(entries: [JournalBook.Entry], recent: [JournalEvent], day: String, languageTag: String,
                      water drink: Water?, waterTotalML: Double?) -> [Item] {
        let byId = Dictionary(grouping: recent, by: \.behaviourId)
        func item(_ e: JournalBook.Entry, name: String? = nil, amount: Double?, unit: String?) -> Item {
            let today = (byId[e.id] ?? []).filter { $0.day == day && $0.answer }
            let scale = today.compactMap(\.scale).last
            return Item(id: e.id, name: name ?? e.name, detail: amount.map { text($0, unit: unit, languageTag: languageTag) },
                        symbol: e.symbol, amount: amount, unit: amount == nil ? nil : unit,
                        steps: e.id == mood ? e.steps : [], medication: e.category == JournalBehaviourCategory.medication.rawValue,
                        active: e.active,
                        loggedAt: today.map { $0.ts ?? $0.createdTs }.max(), logged: !today.isEmpty,
                        tally: scale.flatMap { s in e.steps.first { $0.value == s }?.word } ?? (today.count > 1 ? "\(today.count)×" : nil),
                        scale: scale)
        }
        var out: [Item] = []
        if let coffeeEntry = entries.first(where: { $0.id == coffee }), let cup = coffeeEntry.presets.first {
            out.append(item(coffeeEntry, name: cup.name, amount: cup.amount, unit: coffeeEntry.unit))
        }
        if let drink {
            let total = waterTotalML ?? 0
            out.append(Item(id: water, name: drink.name,
                            detail: "\(drink.ml) ml", symbol: "drop.fill", amount: Double(drink.ml), unit: nil, steps: [],
                            medication: false, active: true, loggedAt: nil, logged: total > 0,
                            tally: total > 0 ? JournalInsights.stepNumber((total / 100).rounded() / 10, languageTag: languageTag) + " l" : nil,
                            scale: nil))
        }
        if let feeling = entries.first(where: { $0.id == mood }) { out.append(item(feeling, amount: nil, unit: nil)) }
        let usable = entries.filter { !$0.archived && !$0.derived && !$0.isFeeling && $0.id != coffee }
        let order = Dictionary(uniqueKeysWithValues: JournalBehaviourCategory.displayOrder.enumerated().map { ($1.rawValue, $0) })
        func rank(_ e: JournalBook.Entry) -> (Int, Int, Int, String) {
            let medication = e.category == JournalBehaviourCategory.medication.rawValue
            return (medication ? 0 : 1, medication && !e.active ? 1 : 0, medication ? e.sortIndex : (order[e.category] ?? 99) * 100_000 + e.sortIndex, e.name)
        }
        for e in usable.filter({ $0.active || $0.category == JournalBehaviourCategory.medication.rawValue })
            .sorted(by: { rank($0) < rank($1) }) {
            // The amount entered last, the one the wearer takes; without one, the entry's first preset.
            let last = (byId[e.id] ?? []).filter { $0.answer && $0.amount != nil }.max { ($0.day, $0.createdTs) < ($1.day, $1.createdTs) }
            let preset = e.category == JournalBehaviourCategory.medication.rawValue ? nil : e.presets.first?.amount
            let amount = e.captures.contains("amount") ? last?.amount ?? preset : nil
            out.append(item(e, amount: amount, unit: last?.unit ?? e.unit))
        }
        return out
    }

    static func text(_ amount: Double, unit: String?, languageTag: String) -> String {
        let number = JournalInsights.stepNumber(amount, languageTag: languageTag)
        guard let unit else { return number }
        guard let known = JournalUnit(rawValue: unit) else { return number + " " + unit }
        return number + " " + JournalBehaviourNames.unitName(known, count: amount, languageTag: languageTag)
    }

    /// The next turn of the journal day after `now`.
    static func turn(after now: Date, calendar: Calendar = .current) -> Int {
        let next = calendar.nextDate(after: now, matching: DateComponents(hour: LogicalDay.rolloverHour, minute: 0, second: 0),
                                     matchingPolicy: .nextTime) ?? now.addingTimeInterval(86_400)
        return Int(next.timeIntervalSince1970)
    }

    // MARK: - The write

    /// Stores one tap for the journal day `at` falls in. A second call with the same token writes nothing.
    ///
    /// Water goes to the day's water and coffee to the journal under the coffee log's own key; the phone keeps its
    /// list of drinks beside them under the same token.
    public static func log(store: WhoopStore, id: String, token: String, amount: Double? = nil, unit: String? = nil,
                           scale: Int? = nil, at: Date = Date()) async throws -> Receipt {
        let day = LogicalDay.key(at)
        let ts = Int(at.timeIntervalSince1970)
        func receipt(_ logged: Bool, _ change: JournalBook.WriteChange = .init(added: [], replaced: [])) -> Receipt {
            Receipt(logged: logged, day: day, at: ts, change: change)
        }
        if id == water {
            guard let amount, amount > 0 else { return receipt(false) }
            return receipt(try await store.addToMetricSeries(amount, day: day, key: HydrationRead.manualKey,
                                                             deviceId: HydrationRead.sourceId, onceFor: token))
        }
        let key = (id == coffee ? "caffeine-log:" : "quick:") + token
        let eventId = JournalBook.intakeEventId(key)
        guard try await store.journalEvents(ids: [eventId]).isEmpty else { return receipt(false) }
        let settings = try await store.journalBehaviourSettings().first { $0.id == id }
        let captures = JournalBehaviourCatalog.behaviour(id)?.captures
            ?? settings?.capturesJSON.flatMap { Int($0) }.map(JournalCaptures.init(rawValue:)) ?? []
        // Something with a time or an amount can happen again the same day; a plain yes cannot be more than yes.
        let repeats = captures.contains(.time) || captures.contains(.amount)
        let before = try await store.journalEvents(from: day, to: day, behaviourId: id)
            .filter { $0.source == JournalEvent.Source.manual }
        if let scale, before.count == 1, before[0].scale == scale { return receipt(false) }
        if scale == nil, !repeats, before.contains(where: \.answer) { return receipt(false) }
        let event = JournalEvent(id: eventId, behaviourId: id, day: day,
                                 ts: scale == nil && captures.contains(.time) ? ts : nil, amount: scale == nil ? amount : nil,
                                 unit: scale == nil && amount != nil ? unit : nil, scale: scale, answer: true,
                                 source: JournalEvent.Source.manual, externalId: key, prefillOrigin: .new,
                                 createdTs: ts, updatedTs: ts)
        try await store.upsertJournalEvents([event])
        // A mood replaces the day's earlier one; a yes replaces an earlier no and stands beside an earlier yes.
        let gone = before.filter { $0.id != eventId && (scale != nil || !$0.answer) }
        try await store.deleteJournalEvents(ids: gone.map(\.id))
        try await JournalBook.mirrorMood(store: store, day: day, id: id, scale: scale)
        return receipt(true, JournalBook.WriteChange(added: [eventId], replaced: gone, addedEvents: [event]))
    }
}
