import Foundation

// HRVWeek.swift: where the average of this week's HRV nights sits against the wearer's usual (issue 143).
//
// One reading for the HRV page and the Test Centre on both phones. The band is `HRVReadiness`' (±0.5 SD of ln RMSSD
// around the long mean); what this adds is the calendar, because the engine counts nights and drops the missing ones,
// so after a break its "seven nights" can be older than a week:
//
//   - the week is the seven days up to today and needs `minNightsInWeek` nights in them, else there is no verdict;
//   - the usual is read from the last `usualDays` days, so a winter two years back is not "usual";
//   - the verdict holds at the edge (`edgeHoldSD`), so it does not switch back and forth over a tenth of an SD.
//
// Synthetic histories (`HRVWeekStabilityTests`: five shapes, three night-to-night spreads, three autocorrelations,
// wear gaps, 540 histories) give without the hold about 4 changes in 30 days, a third of them undone within two days;
// with it about 2, and a change undone within two days about once in 180 days. On a history with no real change at all
// the week is still outside the band on about a third of days: the band is narrow by design, so the page says where the
// week is and draws no conclusion from it.
//
// It states a position. It is not a score, gives no advice and feeds nothing.
//
// Analysis migration required: no. Presentation of nights already stored.

public enum HRVWeek {
    /// Nights a week needs before its average is read: the fewest per week that still stood for the whole week in
    /// trained athletes (Plews et al. 2014, "Monitoring training with heart-rate variability: how much compliance is
    /// needed for valid assessment?", Int J Sports Physiol Perform 9(5)).
    public static let minNightsInWeek = 3
    /// How far back "usual" looks. An assumption: long enough to hold `HRVReadiness.longWindow` nights at two nights
    /// in three, short enough to stay the present season.
    public static let usualDays = 90
    /// How far past an edge the week has to be before the verdict changes, in SD. Chosen on the synthetic histories
    /// above; display only.
    public static let edgeHoldSD = 0.2
    /// The days the small chart shows.
    public static let trailDays = 28

    public enum Place: String, Equatable, Sendable { case below, inside, above }

    public struct Point: Equatable, Sendable {
        /// `yyyy-MM-dd`.
        public let day: String
        public let ms: Double
    }

    public struct Reading: Equatable, Sendable {
        public let place: Place
        /// The average of this week's nights (geometric, as the band is).
        public let weekMs: Double
        public let lowMs: Double
        public let highMs: Double
        /// The week's average on each of the last `trailDays` days that had enough nights, oldest first.
        public let trail: [Point]
    }

    public enum Outcome: Equatable, Sendable {
        case reading(Reading)
        /// Nights still missing, counting this week's and the usual's together.
        case moreNights(Int)
    }

    /// `nights`: each night's RMSSD in ms with its day, in any order; a day twice counts once (the last one given).
    /// `today` is the wearer's day, resolved by the caller. Later nights are ignored.
    public static func read(_ nights: [(day: String, ms: Double)], today: String) -> Outcome {
        guard let now = TrendLongView.epochDay(today) else { return .moreNights(HRVReadiness.minNights) }
        let cfg = Baselines.hrvCfg
        var byDay: [Int: Double] = [:]
        for night in nights where cfg.minVal <= night.ms && night.ms <= cfg.maxVal {
            if let day = TrendLongView.epochDay(night.day), day <= now { byDay[day] = log(night.ms) }
        }
        let known = byDay.sorted { $0.key < $1.key }.map { (day: $0.key, ln: $0.value) }

        // Replayed from the first night, because the hold at the edge depends on where the week was the day before.
        var usualFrom = 0, weekFrom = 0, through = 0
        var place: Place?
        var trail: [Point] = []
        var last: Reading?
        var day = known.first?.day ?? now
        while day <= now {
            while through < known.count, known[through].day <= day { through += 1 }
            while usualFrom < through, known[usualFrom].day <= day - usualDays { usualFrom += 1 }
            while weekFrom < through, known[weekFrom].day <= day - 7 { weekFrom += 1 }
            defer { day += 1 }
            last = nil
            guard through - weekFrom >= minNightsInWeek,
                  let band = HRVReadiness.usualBand(logNights: known[usualFrom..<through].map(\.ln)) else {
                place = nil
                continue
            }
            let week = RecoveryForecaster.mean(known[weekFrom..<through].map(\.ln))
            let here = held(place, z: (week - band.mean) / band.sd)
            place = here
            if day > now - trailDays {
                trail.append(Point(day: TrendLongView.dayKey(epoch: day), ms: exp(week)))
            }
            last = Reading(place: here, weekMs: exp(week), lowMs: exp(band.low), highMs: exp(band.high), trail: trail)
        }
        if let last { return .reading(last) }
        return .moreNights(max(HRVReadiness.minNights - (through - usualFrom), minNightsInWeek - (through - weekFrom), 1))
    }

    /// Where `z` (the week in SDs from the usual mean) puts the week, given where it was the day before.
    static func held(_ before: Place?, z: Double, hold: Double = edgeHoldSD) -> Place {
        let edge = HRVReadiness.swcK
        switch before {
        case .above? where z > edge - hold: return .above
        case .below? where z < -(edge - hold): return .below
        case .inside? where abs(z) <= edge + hold: return .inside
        default: return z > edge ? .above : z < -edge ? .below : .inside
        }
    }
}
