// i18n: data (scores and days; the words live in the app layer, `AnswerEchoText.correctionLine`)
import Foundation
import WhoopStore

/// What a corrected night's scores were before the correction, so that night's page can say once, quietly, what the
/// correction changed: "After your correction: Rest 78 instead of 71" (forge rounds wave 3, W3-B).
///
/// The scores before are read when the wearer saves a correction (`capture`, before the write) through the read the
/// pages draw (`StoreReader.exploreSeries`), and held in the conversation preferences under
/// `sleepCorrection.before.<wake day>` until the night's page has said it (`settle`) or `keepSeconds` have passed.
/// A second correction of the same night keeps the first one's figures, so the line compares with the night as it was
/// before the wearer touched it. The line waits while the recomputed scores are not in yet: a held figure equal to
/// today's says nothing and stays until it expires. Presentation only, nothing derived changes.
/// Analysis migration required: no.
public enum SleepCorrectionEcho {
    /// The scores a night's correction can move, named as the wearer knows them (Rest, Charge).
    public enum Score: String, Codable, Sendable, CaseIterable {
        case rest, charge
    }

    /// A wake day's scores as the pages show them, nil where the day has none.
    public struct Scores: Codable, Equatable, Sendable {
        public var rest: Double?
        public var charge: Double?
        public init(rest: Double? = nil, charge: Double? = nil) { self.rest = rest; self.charge = charge }
        var isEmpty: Bool { rest == nil && charge == nil }
    }

    /// One score the correction moved, rounded as the rings show it.
    public struct Change: Equatable, Sendable, Encodable {
        public let score: Score
        public let before: Int
        public let after: Int
        public init(score: Score, before: Int, after: Int) { self.score = score; self.before = before; self.after = after }
    }

    struct Held: Codable, Equatable {
        var rest: Double?
        var charge: Double?
        var at: Int
    }

    static let prefix = "sleepCorrection.before."
    /// How long a held "before" waits for the recomputed night; after that it goes unsaid.
    public static let keepSeconds = 2 * 86_400

    /// The wake days a correction can touch: the night's own (from its blocks' ends) and the one its new end falls on.
    public static func days(blockEnds: [Int], newEndTs: Int) -> Set<String> {
        Set(blockEnds.map(StoreReader.sleepEndDayKey) + [StoreReader.sleepEndDayKey(newEndTs)])
    }

    /// `day`'s Rest and Charge through the read the pages draw (imported wins, then computed).
    public static func scores(reader: StoreReader, day: String) async -> Scores {
        let daily = StoreReader.mergeDaily(imported: await reader.unionDailyMetrics(from: day, to: day),
                                           computed: await reader.unionComputedDailyMetrics(from: day, to: day))
        let series = await reader.exploreSeries(keys: ["sleep_performance", "recovery"],
                                                source: MetricResolver.whoopSource, from: day, to: day,
                                                dailyRows: daily, suppressedSleepWakeDays: [])
        return Scores(rest: series["sleep_performance"]?.first { $0.day == day }?.value,
                      charge: series["recovery"]?.first { $0.day == day }?.value)
    }

    /// The scores before, read for each day. Call it before the correction is written.
    public static func capture(reader: StoreReader, days: Set<String>) async -> [String: Scores] {
        var out: [String: Scores] = [:]
        for day in days {
            let s = await scores(reader: reader, day: day)
            if !s.isEmpty { out[day] = s }
        }
        return out
    }

    /// After a saved correction: holds what `capture` read, keeping an earlier capture of the same night that was not
    /// said yet, and drops held figures that expired.
    public static func hold(_ captured: [String: Scores], store: WhoopStore, now: Int) async {
        let prefs = (try? await store.conversationPreferences()) ?? [:]
        for (key, raw) in prefs where key.hasPrefix(prefix) {
            if let held = decode(raw), now - held.at <= keepSeconds { continue }
            try? await store.setConversationPreference(key, nil)
        }
        for (day, s) in captured {
            let key = prefix + day
            if let raw = prefs[key], let held = decode(raw), now - held.at <= keepSeconds { continue }
            guard let data = try? JSONEncoder().encode(Held(rest: s.rest, charge: s.charge, at: now)),
                  let text = String(data: data, encoding: .utf8) else { continue }
            try? await store.setConversationPreference(key, text)
        }
    }

    /// What moved, Rest first: only a score the night had before and has now, and whose rounded figure differs.
    public static func changes(before: Scores, now: Scores) -> [Change] {
        func change(_ score: Score, _ a: Double?, _ b: Double?) -> Change? {
            guard let a, let b, a.isFinite, b.isFinite else { return nil }
            let before = Int(a.rounded()), after = Int(b.rounded())
            return before == after ? nil : Change(score: score, before: before, after: after)
        }
        return [change(.rest, before.rest, now.rest), change(.charge, before.charge, now.charge)].compactMap { $0 }
    }

    /// The changes `day`'s page says, empty while nothing is held, the hold expired (it then goes) or the recomputed
    /// scores are not in yet.
    public static func pending(reader: StoreReader, day: String, now: Int) async -> [Change] {
        let key = prefix + day
        guard let raw = (try? await reader.store.conversationPreferences())?[key] else { return [] }
        guard let held = decode(raw), now - held.at <= keepSeconds else {
            try? await reader.store.setConversationPreference(key, nil)
            return []
        }
        return changes(before: Scores(rest: held.rest, charge: held.charge), now: await scores(reader: reader, day: day))
    }

    /// Said once: the held figures for `day` go.
    public static func settle(store: WhoopStore, day: String) async {
        try? await store.setConversationPreference(prefix + day, nil)
    }

    static func decode(_ raw: String) -> Held? {
        raw.data(using: .utf8).flatMap { try? JSONDecoder().decode(Held.self, from: $0) }
    }
}
