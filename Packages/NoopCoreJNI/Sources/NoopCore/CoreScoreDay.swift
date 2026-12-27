import Foundation
import StrandAnalytics
import StrandCore

/// A score page opened on one day, for Android (iPhone: `ForgeScoreDayPage`): the arrows and the calendar's reach for
/// every day, and for a past day everything the page shows (`ScoreDayRead`) in the same words (`ScoreDayText`). Today
/// keeps its own page, so `page` is null for it. Analysis migration required: no (read on demand, nothing stored).
enum CoreScoreDay {
    struct Words: Encodable {
        let chartTitle = ScoreDayText.chartTitle
        let comparedThen = ScoreDayText.comparedThen
        let noDrivers = ScoreDayText.noDrivers
        let whatAddedToIt = ScoreDayText.whatAddedToIt
        let noWorkout = ScoreDayText.noWorkout
    }
    struct Range: Encodable { let low: Double; let high: Double; let position: Double; let bandLow: Double; let bandHigh: Double }
    struct Driver: Encodable { let label: String; let deltaPoints: Int; let value: Double; let range: Range? }
    struct Factor: Encodable { let label: String; let value: Double; let usual: Double?; let direction: Int }
    struct Night: Encodable { let asleepMin: Double; let onsetTs: Int; let wakeTs: Int }
    struct Point: Encodable { let day: String; let value: Double; let low: Double?; let high: Double? }
    struct Page: Encodable {
        let score: Double?
        let missing: String?
        let confidence: String?
        let drivers: [Driver]
        let targetLow: Double?
        let targetHigh: Double?
        /// Effort against its target, with a slot for each of the three figures, which the host formats on the
        /// reader's scale.
        let sentence: String?
        let night: Night?
        let factors: [Factor]
        let chart: [Point]
    }
    struct Out: Encodable {
        let day: String
        let today: String
        let firstDay: String?
        let previousDay: String?
        let nextDay: String?
        let words = Words()
        let page: Page?
    }

    static let valueSlot = "\u{1}", lowSlot = "\u{2}", highSlot = "\u{3}"

    /// `scoreDay.read`: `kind` (charge, effort, rest), `day` (absent for today), the recalibrations and the days whose
    /// night was deleted.
    static func run(args: [String: Any], reader: StoreReader, now: Date = Date()) async -> String {
        guard let kind = ScoreDay.Kind(rawValue: args["kind"] as? String ?? "") else { return "null" }
        let day = args["day"] as? String
        let nav = await ScoreDayRead.navigation(reader: reader, kind: kind, day: day, now: now)
        var page: Page?
        if let day, day < nav.today {
            page = self.page(await ScoreDayRead.read(
                reader: reader, kind: kind, day: day,
                hrvEpoch: (args["hrvEpoch"] as? NSNumber)?.doubleValue ?? 0,
                recoveryEpoch: (args["recoveryEpoch"] as? NSNumber)?.doubleValue ?? 0,
                suppressedWakeDays: Set(args["suppressedWakeDays"] as? [String] ?? [])))
        }
        return CoreRead.json(Out(day: page == nil ? nav.today : day ?? nav.today, today: nav.today, firstDay: nav.firstDay,
                                 previousDay: nav.previousDay, nextDay: nav.nextDay, page: page))
    }

    static func page(_ d: ScoreDay) -> Page {
        func driver(_ c: ChargeDriver) -> Driver? {
            guard let row = d.row, let value = ScoreDay.figure(c.label, row) ?? d.rest else { return nil }
            var range: Range?
            if ScoreDay.figure(c.label, row) != nil,
               let q = DriverUsualRange.middleHalf(d.before.compactMap { ScoreDay.figure(c.label, $0) }) {
                let placed = DriverUsualRange.place(value, low: q.low, high: q.high)
                range = Range(low: q.low, high: q.high, position: placed.position,
                              bandLow: placed.band.lowerBound, bandHigh: placed.band.upperBound)
            }
            return Driver(label: c.label, deltaPoints: c.deltaPoints, value: value, range: range)
        }
        var sentence: String?
        if d.kind == .effort, let score = d.score, let target = d.target {
            sentence = ScoreDayText.effort(stored: score, target: target, value: valueSlot, low: lowSlot, high: highSlot)
        }
        return Page(score: d.score, missing: d.missing.map { ScoreDayText.missing($0, kind: d.kind) },
                    confidence: d.confidence?.rawValue, drivers: d.drivers.compactMap(driver),
                    targetLow: d.target?.lowerBound, targetHigh: d.target?.upperBound, sentence: sentence,
                    night: d.night.map { Night(asleepMin: $0.asleepMin, onsetTs: $0.onsetTs, wakeTs: $0.wakeTs) },
                    factors: d.factors.map { Factor(label: ScoreDayText.factor($0.kind), value: $0.value, usual: $0.usual,
                                                    direction: $0.direction) },
                    chart: d.chart.map { Point(day: $0.day, value: $0.value, low: $0.target?.lowerBound,
                                               high: $0.target?.upperBound) })
    }
}
