import Foundation
import StrandAnalytics

// Analysis migration required: no. Presentation of an estimate from stored scores; nothing is stored or rescored.

/// Tomorrow morning's Charge as the Sleep page shows it in the evening: `RecoveryForecaster`'s estimate with its
/// range, and the rules for when it may be shown at all. Both phones ask this, so the card cannot appear at
/// different hours, from different nights or with a different range on the two.
///
/// It is an estimate, never a measurement: tomorrow's Charge comes from a night that has not happened. So:
/// - it shows only in the evening, from `eveningStartHour` until the logical day rolls at 04:00, when tonight's sleep
///   is the decision left;
/// - it stands only on recent scored nights (the last `lookbackDays` days up to today), and is hidden below the
///   forecaster's `minBaselineNights`, so a break of a few weeks does not anchor it on old nights;
/// - the sleep it assumes is the wearer's own recent nights (or the need when there are none), stated beside it.
public enum TomorrowChargeEstimate {
    /// The hour the evening starts for this card.
    public static let eveningStartHour = 18
    /// How far back a scored night may lie and still anchor the estimate.
    public static let lookbackDays = 21
    /// How many recent nights the assumed sleep is the mean of.
    public static let usualSleepNights = 14

    /// One stored day as the screens hold it.
    public struct Day: Equatable, Sendable {
        public let day: String
        public let charge: Double?
        public let effort: Double?
        public let asleepMin: Double?
        public init(day: String, charge: Double?, effort: Double?, asleepMin: Double?) {
            self.day = day
            self.charge = charge
            self.effort = effort
            self.asleepMin = asleepMin
        }
    }

    public struct Estimate: Equatable, Sendable {
        /// The point estimate and the range around it, whole Charge points.
        public let charge: Int
        public let low: Int
        public let high: Int
        /// The sleep the estimate assumes tonight, in hours, and how many recent nights it is the mean of (zero: the
        /// sleep need stood in).
        public let assumedSleepHours: Double
        public let sleepNights: Int
        /// Scored nights the estimate stands on.
        public let nights: Int
        /// Still building: a thin baseline or a sleep need not yet learned.
        public let building: Bool
    }

    /// Whether it is the evening for this card: from `eveningStartHour` until the logical day rolls.
    public static func isEvening(now: Date, calendar: Calendar = .current, rolloverHour: Int = 4) -> Bool {
        let hour = calendar.component(.hour, from: now)
        return hour >= eveningStartHour || hour < rolloverHour
    }

    /// The estimate for tomorrow morning, or nil outside the evening or with too few recent scored nights.
    ///
    /// - Parameters:
    ///   - days: stored days in any order.
    ///   - todayKey: the logical day (`yyyy-MM-dd`) the evening belongs to.
    ///   - needMin: the wearer's current sleep need in minutes, nil for the default. It counts as informed by the
    ///     recent nights with sleep the estimate itself reads, so the estimate is "still building" while those are few.
    public static func estimate(days: [Day], todayKey: String, needMin: Double?,
                                now: Date, calendar: Calendar = .current) -> Estimate? {
        guard isEvening(now: now, calendar: calendar) else { return nil }
        let from = HealthspanWindow.dayKey(todayKey, plus: -(lookbackDays - 1))
        let window = days.filter { $0.day >= from && $0.day <= todayKey }.sorted { $0.day < $1.day }
        let charge = window.compactMap(\.charge)
        // Today's Effort against the days before it, so today does not dampen its own excess.
        let effort = window.filter { $0.day < todayKey }.compactMap(\.effort)
        let todayEffort = window.last(where: { $0.day == todayKey })?.effort
        let sleeps = Array(window.compactMap(\.asleepMin).filter { $0 > 0 }.suffix(usualSleepNights))
        let needHours = needMin.flatMap { $0 > 0 ? $0 / 60 : nil }
        let assumed = sleeps.isEmpty ? (needHours ?? RecoveryForecaster.defaultNeedHours)
                                     : sleeps.reduce(0, +) / Double(sleeps.count) / 60
        guard let forecast = RecoveryForecaster.forecast(recentCharge: charge, recentEffort: effort,
                                                         todayEffort: todayEffort, plannedSleepHours: assumed,
                                                         needHours: needHours,
                                                         needNights: needHours == nil ? 0 : sleeps.count)
        else { return nil }
        return Estimate(charge: Int(forecast.charge.rounded()), low: Int(forecast.low.rounded()),
                        high: Int(forecast.high.rounded()), assumedSleepHours: forecast.plannedSleepHours,
                        sleepNights: sleeps.count, nights: forecast.nights,
                        building: forecast.confidence != .solid)
    }
}
