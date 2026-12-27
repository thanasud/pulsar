import Foundation

// MARK: - What weather and height do to a race (S1.6, science.md topic 18)
//
// Analysis migration required: no

/// The weather of one hour, or of a whole race when nothing better is known.
public struct RaceConditions: Codable, Equatable, Hashable, Sendable {
    public var temperatureC: Double
    public var dewPointC: Double
    /// Wind 10 m above ground, m/s, as weather services give it.
    public var windMps: Double
    /// Where the wind comes from, degrees from north. nil when only its strength is usual (earlier years).
    public var windFromDeg: Double?
    public var rainMm: Double

    public init(temperatureC: Double, dewPointC: Double, windMps: Double = 0, windFromDeg: Double? = nil,
                rainMm: Double = 0) {
        self.temperatureC = temperatureC; self.dewPointC = min(dewPointC, temperatureC)
        self.windMps = max(0, windMps); self.windFromDeg = windFromDeg; self.rainMm = max(0, rainMm)
    }

    /// Heat load as one number, the simplified wet-bulb globe temperature: 0.567 T + 0.393 e + 3.94 with the vapour
    /// pressure e in hPa from the dew point. The approximation known as ACSM 1987 and used by the Australian weather
    /// service. It assumes full sun and light wind, so on a cloudy or windy day and at night it reads too high.
    public var heatLoad: Double {
        let e = 6.105 * exp(17.27 * dewPointC / (237.7 + dewPointC))
        return 0.567 * temperatureC + 0.393 * e + 3.94
    }
}

/// How much hot conditions matter, for the note beside a race. Bounds in heat load: World Athletics' medical
/// guideline classes as Mantzios 2022 lists them (10, 18, 23, 28).
public enum HeatClass: String, Codable, CaseIterable, Sendable {
    case cool, neutral, warm, hot, extreme

    public static func of(_ c: RaceConditions) -> HeatClass {
        switch c.heatLoad {
        case ...10: return .cool
        case ...18: return .neutral
        case ...23: return .warm
        case ...28: return .hot
        default: return .extreme
        }
    }
}

public enum WeatherEffect {

    /// A relative loss and its range, 0.05 = 5 percent slower or less power.
    public struct Loss: Codable, Equatable, Hashable, Sendable {
        public var low: Double
        public var value: Double
        public var high: Double
        public static let none = Loss(low: 0, value: 0, high: 0)
    }

    /// Best heat load for endurance: 7.5 to 15 (Mantzios et al. 2022, Med Sci Sports Exerc 54:153-161,
    /// doi:10.1249/mss.0000000000002769, 1258 races).
    static let best = 7.5...15.0
    /// Loss per degree of heat load above it. Mantzios found 0.2 to 0.4 percent among medal winners and quotes 0.6 for
    /// well-trained runners; slower runners lose more (Ely et al. 2007, Med Sci Sports Exerc 39:487-493,
    /// doi:10.1249/mss.0b013e31802d3aba). The upper end is an assumption.
    static let hot = (low: 0.003, value: 0.006, high: 0.012)
    /// Loss per degree below it: 0.3 +/- 0.2 percent (Mantzios 2022).
    static let cold = (low: 0.001, value: 0.003, high: 0.005)

    /// Loss from heat or cold for an effort of a given length. Somebody used to heat after one to two weeks of training
    /// in it (Racinais et al. 2015, Sports Med 45:925-938, doi:10.1007/s40279-015-0343-6) is read at the lower half of
    /// the range. Half an hour is enough for the whole loss: elite cyclists had 6.5 percent less power at 32 than at 23
    /// degrees over 30 minutes (Tatterson et al. 2000, J Sci Med Sport 3:186-193, doi:10.1016/s1440-2440(00)80080-8),
    /// where this rule gives 5.8. Shorter efforts are taken in proportion (assumption).
    public static func temperature(_ c: RaceConditions, seconds: Double, usedToHeat: Bool = false) -> Loss {
        let load = c.heatLoad, share = min(1, max(0, seconds) / 1_800)
        guard load.isFinite else { return .none }
        if load > best.upperBound {
            let d = min(25, load - best.upperBound) * share
            return usedToHeat ? Loss(low: hot.low / 2 * d, value: (hot.low + hot.value) / 2 * d, high: hot.value * d)
                              : Loss(low: hot.low * d, value: hot.value * d, high: hot.high * d)
        }
        if load < best.lowerBound {
            let d = min(20, best.lowerBound - load) * share
            return Loss(low: cold.low * d, value: cold.value * d, high: cold.high * d)
        }
        return .none
    }

    /// Extra cost of running into wind as a share of the cost of running, for a head wind at body height (negative is
    /// a tail wind). The cost grows with air speed squared (Pugh 1971, J Physiol 213:255-276,
    /// doi:10.1113/jphysiol.1971.sp009381). Davies 1980 (J Appl Physiol 48:702-709, doi:10.1152/jappl.1980.48.4.702)
    /// puts air resistance at 2 percent of the cost at 5 m/s and 4 percent at 6 m/s, that is 0.0008 to 0.0011 per
    /// (m/s) squared; 0.001 is used. A tail wind is credited with half (assumption): runners do not use all of it.
    public static func windCost(runningMps v: Double, headwindMps w: Double) -> Double {
        let air = v + w
        let extra = 0.001 * (air * abs(air) - v * v)
        return max(-0.05, min(0.6, extra < 0 ? extra / 2 : extra))
    }

    /// Loss from thin air: maximal oxygen uptake falls by 6.3 percent per 1000 m, range 4.6 to 7.5, straight from 300 m
    /// up (Wehrlin & Hallen 2006, Eur J Appl Physiol 96:404-412, doi:10.1007/s00421-005-0081-9, 300 to 2800 m, eight
    /// athletes). Only the height above where the person lives counts, and pace and power are taken to fall by the same
    /// share; both are assumptions. Above 2800 m it is an extrapolation, stopped at 4500 m.
    public static func altitude(elevationM: Double, livesAtM: Double = 0) -> Loss {
        let above = max(0, (min(4_500, elevationM) - max(300, livesAtM)) / 1_000)
        return Loss(low: 0.046 * above, value: 0.063 * above, high: 0.075 * above)
    }
}
