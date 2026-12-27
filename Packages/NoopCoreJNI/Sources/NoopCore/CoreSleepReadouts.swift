import Foundation
import StrandAnalytics
import StrandCore
import WhoopStore

// Analysis migration required: no. Presentation of stored nights through `SleepDebtHistory` and
// `BedtimeRegularity`; nothing is stored or rescored.

/// The sleep page's debt history and steady-bedtime card on Android, after the iPhone's `ForgeSleepDebtView` and
/// `ForgeBedtimeRegularityCard`. Every line arrives worded from the shared catalogue. A clock time or a date the
/// host formats in the reader's own clock stands in the words as `CoreSleepReadouts.slot`, for the host to fill.
enum CoreSleepReadouts {
    /// Where the host puts a clock time or a date it formats itself.
    static let slot = "\u{1}"

    static func run(_ op: String, args: [String: Any], reader: StoreReader) async -> String? {
        switch op {
        case "sleep.debtHistory":
            let span = (args["span"] as? NSNumber)?.intValue ?? 14
            return CoreRead.json(await debtHistory(reader: reader, spanNights: span, now: Date()))
        case "sleep.bedtimeRegularity":
            return CoreRead.json(await bedtime(reader: reader, now: Date()))
        default:
            return nil
        }
    }

    // MARK: Sleep debt history

    struct DebtPoint: Encodable { let day: String; let debtMin: Double; let segment: Int }
    struct Figure: Encodable { let title: String; let value: String?; let words: String; let day: String? }
    struct DebtHistory: Encodable {
        let title: String
        let spans: [String]
        /// "debt", "none" or "empty".
        let state: String
        let headline: String
        let headlineUnit: String?
        let lead: String
        let points: [DebtPoint]
        let emptyChart: String
        let gapsNote: String?
        let chartLabel: String
        let chartValue: String
        let figures: [Figure]
        let footnote: String
    }

    static let spanNights = [14, 30, 90]

    static func debtHistory(reader: StoreReader, spanNights span: Int, now: Date) async -> DebtHistory {
        let i = await SleepDebtRead.inputs(reader: reader, now: now)
        let s = SleepDebtHistory.summary(series: i.series, needHours: i.needHours,
                                         endDay: StoreReader.localDayKey(now), spanNights: span)
        return debtHistory(s)
    }

    static func debtHistory(_ s: SleepDebtHistory.Summary) -> DebtHistory {
        let duration = CoreSleepDebt.duration
        let state: String, headline: String, unit: String?, lead: String
        if let debt = s.currentDebtMin {
            if debt > 0 {
                let m = max(0, Int(debt.rounded()))
                state = "debt"; headline = "\(m / 60):\(String(format: "%02d", m % 60))"; unit = String(localized: "h")
                lead = String(localized: "of sleep debt right now")
            } else {
                state = "none"; headline = String(localized: "No sleep debt"); unit = nil
                lead = String(localized: "Your recent nights have covered your need.")
            }
        } else {
            state = "empty"; headline = String(localized: "No nights yet"); unit = nil
            lead = String(localized: "Your sleep debt appears after the first night with the strap.")
        }
        var figures = [
            Figure(title: String(localized: "Your need"), value: duration(s.needMin),
                   words: String(localized: "Each night is measured against this."), day: nil),
            Figure(title: String(localized: "Nights without debt"),
                   value: String(localized: "\(s.nightsWithoutDebt) of \(s.nightsCounted)"),
                   words: s.nightsCounted == 0 ? String(localized: "No nights with sleep in this span yet.")
                                               : String(localized: "Nights that left nothing to make up."), day: nil),
            Figure(title: String(localized: "Time won back"), value: duration(s.wonBackMin),
                   words: String(localized: "Debt cleared by longer nights in this span."), day: nil),
        ]
        if let shortest = s.shortestNight {
            figures.append(Figure(title: String(localized: "Shortest night"), value: duration(shortest.sleptMin),
                                  words: slot, day: shortest.day))
        } else {
            figures.append(Figure(title: String(localized: "Shortest night"), value: nil,
                                  words: String(localized: "Shows once a night is recorded in this span."), day: nil))
        }
        return DebtHistory(
            title: String(localized: "Sleep debt"),
            spans: [String(localized: "14 nights"), String(localized: "30 nights"), String(localized: "3 months")],
            state: state, headline: headline, headlineUnit: unit, lead: lead,
            points: s.points.map { DebtPoint(day: $0.day, debtMin: $0.debtMin, segment: $0.segment) },
            emptyChart: String(localized: "No nights with sleep in this span yet. The line fills in night by night as you wear the strap to bed."),
            gapsNote: (s.points.last?.segment ?? 0) > 0 ? String(localized: "Gaps are nights without a record.") : nil,
            chartLabel: String(localized: "Sleep debt night by night"),
            chartValue: ChartSpeech.summary(s.points.map(\.debtMin), as: .duration),
            figures: figures,
            footnote: String(localized: "A short night adds to the debt and a longer one pays it back. Only your last 14 nights with sleep count, the recent ones most."))
    }

    // MARK: Steady bedtime

    /// The steady stretch is counted over the last 30 nights, as on the iPhone.
    static let bedtimeSpan = 30

    struct BedtimeNight: Encodable { let day: String; let offsetMin: Int?; let steady: Bool }
    struct Bedtime: Encodable {
        let title: String
        /// Nil while fewer than `BedtimeRegularity.minimumNights` nights are recorded.
        let usual: String?
        let usualMinute: Int?
        let waiting: String?
        let toGo: String?
        let week: [BedtimeNight]
        let steadyBand: Int
        let weekLabel: String
        let weekValue: String
        let stretchTitle: String
        let stretchWords: String
        let stretchValue: String
        let earlier: String
        let later: String
    }

    static func bedtime(reader: StoreReader, now: Date) async -> Bedtime {
        let nowTs = Int(now.timeIntervalSince1970)
        let offset = TimeZone.current.secondsFromGMT(for: now)
        let sessions = await reader.allSleepSessions(from: nowTs - 120 * 86_400, to: nowTs + 86_400)
        let onsets = BedtimeRegularity.onsets(
            sessions: sessions.map { SleepTimingConsistency.Interval(start: $0.effectiveStartTs, end: $0.endTs) },
            offsetSec: offset) { StoreReader.localDayKey(Date(timeIntervalSince1970: TimeInterval($0))) }
        return bedtime(onsets: onsets, today: StoreReader.localDayKey(now), offsetSec: offset)
    }

    static func bedtime(onsets: [BedtimeRegularity.Onset], today: String, offsetSec: Int) -> Bedtime {
        let summary = BedtimeRegularity.summary(onsets: onsets, endDay: today, spanNights: bedtimeSpan, offsetSec: offsetSec)
        let byDay = Dictionary((summary?.nights ?? []).map { ($0.day, $0) }, uniquingKeysWith: { _, last in last })
        let week = (0..<7).reversed().map { back -> BedtimeNight in
            let day = HealthspanWindow.dayKey(today, plus: -back)
            let night = byDay[day]
            return BedtimeNight(day: day, offsetMin: night?.offsetMin, steady: night?.isSteady ?? false)
        }
        let recorded = week.filter { $0.offsetMin != nil }
        let nightsRecorded = onsets.filter { $0.day <= today }.count
        return Bedtime(
            title: String(localized: "Steady bedtime"),
            usual: summary.map { _ in String(localized: "You usually fall asleep around \(slot).") },
            usualMinute: summary?.usualOnsetMinute,
            waiting: summary == nil ? String(localized: "Your usual bedtime shows once enough nights are recorded.") : nil,
            toGo: summary == nil ? String(localized: "\(max(1, BedtimeRegularity.minimumNights - nightsRecorded)) nights to go") : nil,
            week: week, steadyBand: BedtimeRegularity.steadyBandMin,
            weekLabel: String(localized: "Bedtime over the last seven nights"),
            weekValue: String(localized: "\(recorded.filter(\.steady).count) of \(recorded.count) nights within half an hour of your usual"),
            stretchTitle: String(localized: "Longest steady stretch"),
            stretchWords: String(localized: "In the last 30 nights. Steady means within half an hour of your usual."),
            stretchValue: String(localized: "\(summary?.longestSteadyStretch ?? 0) nights"),
            earlier: String(localized: "Earlier"), later: String(localized: "Later"))
    }
}
