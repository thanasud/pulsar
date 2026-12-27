// i18n: data
import Foundation
import StrandAnalytics
import WhoopStore

/// The life events of plan "lebendig" (2026-12-17, step 4): the few moments where the wearer's life changed course and
/// the app should notice it once, in one place, through the conversation ledger.
///
/// - **Back on your feet?** While the wearer's "sick" status holds, one question each morning after the day it was
///   set. Yes ends the status and starts the light comeback week (`TrainingComeback`); Not yet keeps the status and
///   asks again the next morning.
/// - **Caught up.** The strap handed over two or more nights at once, at least one of which was already over when
///   the wearer last looked: "Caught up: N nights saved." once per catch-up, on the timeline beside the other strap
///   facts. A wearer back after days away hears it from Today's state line instead (`TodayStateLine.welcomeBack`), so
///   one arrival is never told twice.
/// - **The first Charge.** The first scored Charge after the baseline formed (or after a recalibration), once, with
///   how many of the wearer's own nights it was measured against.
///
/// This file decides whether there is a moment and which facts it carries; the words are in the app layer
/// (`LifeEventsText`).
public enum LifeEvents {
    // MARK: - Back on your feet?

    public static let backOnFeetKind = "backOnFeet"
    public enum BackOnFeetAnswer: Int, Sendable { case yes = 1, notYet = 2 }

    public static func backOnFeetID(day: String) -> String { "backOnFeet.\(day)" }

    /// Whether to ask today: the status is "sick" and was set before today (a status set this afternoon is not asked
    /// about this afternoon).
    public static func asksBackOnFeet(status: String, setDay: String, today: String) -> Bool {
        status == "sick" && setDay < today
    }

    /// The morning's one question while ill. Important, so the morning talk asked before it does not silence it; a
    /// task, so the dial set to "important" still lets it through.
    public static func backOnFeetCandidate(day: String) -> ConversationLedger.Candidate {
        ConversationLedger.Candidate(id: backOnFeetID(day: day), kind: backOnFeetKind, topic: "status",
                                     moment: .morning, channel: .card, priority: .important, sort: .task)
    }

    // MARK: - Caught up

    public static let caughtUpKind = "caughtUp"
    /// Fewer nights at once is an ordinary morning sync.
    public static let caughtUpMinimum = 2

    /// The newest main night the app had seen, and when it last looked.
    public struct Watermark: Codable, Equatable, Sendable {
        public let newestNightEnd: Int
        public let at: Int
        public init(newestNightEnd: Int, at: Int) { self.newestNightEnd = newestNightEnd; self.at = at }
    }

    /// One catch-up: the day it was noticed and how many nights it brought.
    public struct CatchUp: Codable, Equatable, Sendable {
        public let day: String
        public let nights: Int
        public init(day: String, nights: Int) { self.day = day; self.nights = nights }
    }

    /// The catch-up the nights ending at `nightEnds` make against the last look, if any, and the watermark to keep.
    /// A first look only records the watermark. `away` is true while Today's state line welcomes the wearer back, which
    /// then carries the arrival.
    public static func catchUp(nightEnds: [Int], watermark: Watermark?, away: Bool, nowTs: Int,
                               today: String) -> (catchUp: CatchUp?, watermark: Watermark?) {
        let ended = nightEnds.filter { $0 <= nowTs }
        guard let newest = ended.max() else { return (nil, watermark) }
        let next = Watermark(newestNightEnd: max(newest, watermark?.newestNightEnd ?? newest), at: nowTs)
        guard let watermark else { return (nil, next) }
        let new = ended.filter { $0 > watermark.newestNightEnd }
        // Overdue: already over when the wearer last looked, so it was missing then and is saved now.
        let overdue = new.contains { $0 < watermark.at }
        guard !away, new.count >= caughtUpMinimum, overdue else { return (nil, next) }
        return (CatchUp(day: today, nights: new.count), next)
    }

    public static func caughtUpCandidate(_ c: CatchUp) -> ConversationLedger.Candidate {
        ConversationLedger.Candidate(id: "caughtUp.\(c.day)", kind: caughtUpKind, topic: "sync", moment: .event,
                                     channel: .timeline, priority: .progress, sort: .news,
                                     factKey: "nightsArrived.\(c.day)")
    }

    // MARK: - The first Charge

    public static let firstChargeKind = "firstCharge"

    public struct FirstCharge: Equatable, Sendable {
        public let day: String
        public let pct: Double
        /// The wearer's own nights the Charge was measured against (the baseline's valid nights before it).
        public let baselineNights: Int
        /// The first night a recalibration counts from, when the wearer recalibrated.
        public let floor: String?
        public init(day: String, pct: Double, baselineNights: Int, floor: String?) {
            self.day = day; self.pct = pct; self.baselineNights = baselineNights; self.floor = floor
        }
    }

    /// The first Charge, when today's row is the first scored one (since `floor`, a recalibration's first night);
    /// nil otherwise. `days` is the stored history, oldest first; `todayRow` the row Today's rings read.
    public static func firstCharge(days: [DailyMetric], todayRow: DailyMetric?, floor: String?,
                                   hrvEpoch: Double?) -> FirstCharge? {
        guard let row = todayRow, let pct = row.recovery else { return nil }
        let before = days.filter { $0.day < row.day }
        let counted = before.filter { d in floor.map { d.day >= $0 } ?? true }
        guard !counted.contains(where: { $0.recovery != nil }) else { return nil }
        let nights = Baselines.foldHistory(before.map(\.avgHrv), dayKeys: before.map(\.day), cfg: Baselines.hrvCfg,
                                           baselineEpoch: hrvEpoch).nValid
        guard nights > 0 else { return nil }
        return FirstCharge(day: row.day, pct: pct, baselineNights: nights, floor: floor)
    }

    /// Said once: one id per baseline (a recalibration earns a new first Charge). Important, so a morning talk asked
    /// first does not take the only day it can be said.
    public static func firstChargeCandidate(_ f: FirstCharge) -> ConversationLedger.Candidate {
        ConversationLedger.Candidate(id: f.floor.map { "firstCharge.\($0)" } ?? "firstCharge", kind: firstChargeKind,
                                     topic: "charge", moment: .morning, channel: .card, priority: .important,
                                     sort: .news)
    }
}
