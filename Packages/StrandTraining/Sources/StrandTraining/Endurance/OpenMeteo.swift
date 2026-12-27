import Foundation

// MARK: - Weather for a race day from Open-Meteo (S1.6, science.md topic 18)
//
// Requests and answers only; the app fetches. Up to 15 days ahead the forecast answers (it covers 16 days, today
// included); before that the same week of earlier years says what is usual there. Only a position rounded to about
// 10 km and dates are ever part of a request, no account and no key. The data is CC BY 4.0: every screen that shows it
// says "Weather: Open-Meteo" (owner decision G25).
//
// Analysis migration required: no

public enum OpenMeteo {

    public static let forecastHost = "api.open-meteo.com"
    public static let archiveHost = "archive-api.open-meteo.com"
    /// Furthest day of the forecast, counted from today.
    public static let forecastDays = 15
    /// The archive lags about 5 days behind.
    static let archiveDelayDays = 6
    /// Usual weather is read from this many earlier years, this many days either side (assumption).
    static let usualYears = 5, usualReachDays = 3

    public enum Kind: String, Codable, CaseIterable, Sendable { case forecast, usual }

    /// One address to fetch.
    public struct Request: Codable, Equatable, Hashable, Sendable {
        public var kind: Kind
        public var url: URL
        public var fromDay: String
        public var toDay: String
    }

    static let hourly = ["temperature_2m", "dew_point_2m", "precipitation", "wind_speed_10m", "wind_direction_10m"]

    /// The position as it leaves the phone: one decimal, about 11 km north to south and less east to west.
    public static func rounded(_ degrees: Double) -> Double {
        let r = (degrees * 10).rounded() / 10
        return r == 0 ? 0 : r
    }

    /// What to fetch for a race day. Empty for a day in the past, an unreadable day or a position out of range.
    public static func requests(lat: Double, lon: Double, raceDay: String, today: String) -> [Request] {
        guard lat.isFinite, lon.isFinite, abs(lat) <= 90, abs(lon) <= 180,
              let ahead = StudioDay.days(from: today, to: raceDay), ahead >= 0 else { return [] }
        if ahead <= forecastDays {
            // A long race runs into the next days as far as the forecast reaches.
            let end = StudioDay.add(raceDay, min(2, forecastDays - ahead))
            return request(.forecast, lat: lat, lon: lon, from: raceDay, to: end).map { [$0] } ?? []
        }
        guard let year = Int(raceDay.prefix(4)), let thisYear = Int(today.prefix(4)) else { return [] }
        var out: [Request] = [], y = min(year - 1, thisYear)
        while out.count < usualYears, y > thisYear - usualYears - 2 {
            let monthDay = raceDay.hasSuffix("-02-29") ? "-02-28" : String(raceDay.dropFirst(4))
            let day = "\(y)" + monthDay
            let from = StudioDay.add(day, -usualReachDays), to = StudioDay.add(day, usualReachDays)
            if let past = StudioDay.days(from: to, to: today), past >= archiveDelayDays,
               let r = request(.usual, lat: lat, lon: lon, from: from, to: to) { out.append(r) }
            y -= 1
        }
        return out
    }

    private static func request(_ kind: Kind, lat: Double, lon: Double, from: String, to: String) -> Request? {
        var c = URLComponents()
        c.scheme = "https"
        c.host = kind == .forecast ? forecastHost : archiveHost
        c.path = kind == .forecast ? "/v1/forecast" : "/v1/archive"
        c.queryItems = [
            URLQueryItem(name: "latitude", value: String(rounded(lat))),
            URLQueryItem(name: "longitude", value: String(rounded(lon))),
            URLQueryItem(name: "hourly", value: hourly.joined(separator: ",")),
            URLQueryItem(name: "wind_speed_unit", value: "ms"),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "start_date", value: from),
            URLQueryItem(name: "end_date", value: to),
        ]
        return c.url.map { Request(kind: kind, url: $0, fromDay: from, toDay: to) }
    }

    // MARK: Answers

    public enum Failure: Error, Equatable, Sendable {
        /// Not the JSON the service documents.
        case unreadable
        /// The service refused, with its own reason.
        case refused(String)
    }

    /// One hour of an answer in the local time of the place.
    public struct Hour: Codable, Equatable, Hashable, Sendable {
        /// "yyyy-MM-dd"
        public var day: String
        public var hour: Int
        public var conditions: RaceConditions

        public init(day: String, hour: Int, conditions: RaceConditions) {
            self.day = day; self.hour = hour; self.conditions = conditions
        }
    }

    /// The answer as the service sends it. Any value can be null.
    struct Response: Codable {
        struct Hourly: Codable {
            var time: [String]
            var temperature_2m: [Double?]?
            var dew_point_2m: [Double?]?
            var precipitation: [Double?]?
            var wind_speed_10m: [Double?]?
            var wind_direction_10m: [Double?]?
        }
        var error: Bool?
        var reason: String?
        var utc_offset_seconds: Int?
        var timezone: String?
        var hourly: Hourly?
    }

    public struct Answer: Codable, Equatable, Sendable {
        /// Hours with at least a temperature, in order.
        public var hours: [Hour]
        /// The place's offset from UTC on the day of the request. It is not the race day's: `timeZoneId` knows that.
        public var utcOffsetSeconds: Int
        /// The place's time zone ("Europe/Berlin"), nil in an answer stored before it was kept.
        public var timeZoneId: String?
    }

    public static func parse(_ data: Data) throws -> Answer {
        guard let r = try? JSONDecoder().decode(Response.self, from: data) else { throw Failure.unreadable }
        if r.error == true { throw Failure.refused(r.reason ?? "") }
        guard let h = r.hourly else { throw Failure.unreadable }
        func at(_ list: [Double?]?, _ i: Int) -> Double? {
            guard let list, i < list.count, let v = list[i], v.isFinite else { return nil }
            return v
        }
        let offset = r.utc_offset_seconds ?? 0, zone = r.timezone.flatMap { TimeZone(identifier: $0) }
        var hours: [Hour] = []
        for (i, stamp) in h.time.enumerated() {
            // "2026-12-22T06:00"
            guard let t = at(h.temperature_2m, i), stamp.count >= 13, stamp.dropFirst(10).first == "T",
                  let hour = Int(stamp.dropFirst(11).prefix(2)), (0...23).contains(hour) else { continue }
            let local = localHour(String(stamp.prefix(10)), hour, offset: offset, zone: zone)
            // Without a dew point the air is taken as moderately dry, about 50 percent at 20 degrees (assumption).
            hours.append(Hour(day: local.day, hour: local.hour, conditions: RaceConditions(
                temperatureC: t, dewPointC: at(h.dew_point_2m, i) ?? t - 11, windMps: at(h.wind_speed_10m, i) ?? 0,
                windFromDeg: at(h.wind_direction_10m, i), rainMm: at(h.precipitation, i) ?? 0)))
        }
        return Answer(hours: hours, utcOffsetSeconds: offset, timeZoneId: zone?.identifier)
    }

    /// The hour on the clocks of the place. The service writes every hour with the offset of the day it is asked
    /// (checked 2026-12-23: hours of July in Berlin came as +1), so summer hours asked for in winter read an hour early.
    private static func localHour(_ day: String, _ hour: Int, offset: Int, zone: TimeZone?) -> (day: String, hour: Int) {
        guard let zone, let days = StudioDay.days(from: "1970-01-01", to: day) else { return (day, hour) }
        let ts = days * 86_400 + hour * 3_600 - offset
        let h = hour + (zone.secondsFromGMT(for: Date(timeIntervalSince1970: Double(ts))) - offset) / 3_600
        return h < 0 ? (StudioDay.add(day, -1), h + 24) : (h > 23 ? (StudioDay.add(day, 1), h - 24) : (day, h))
    }
}

/// The weather of a race: hour by hour from the start, with what the numbers rest on.
public struct RaceWeather: Codable, Equatable, Sendable {
    public var kind: OpenMeteo.Kind
    /// One entry per hour from the starting hour. The last one holds for whatever is longer.
    public var hours: [RaceConditions]
    /// Coolest and warmest temperature usual at the starting hours (10th and 90th percentile), only for usual weather.
    public var usualRangeC: ClosedRange<Double>?
    /// Years the usual weather rests on.
    public var years: Int

    public init(kind: OpenMeteo.Kind, hours: [RaceConditions], usualRangeC: ClosedRange<Double>? = nil,
                years: Int = 0) {
        self.kind = kind; self.hours = hours; self.usualRangeC = usualRangeC; self.years = years
    }

    public func at(seconds: Double) -> RaceConditions? {
        guard !hours.isEmpty else { return nil }
        return hours[min(hours.count - 1, max(0, Int(seconds / 3_600)))]
    }

    /// The loss from heat or cold at a time of the race. Usual weather is a middle of several years, so its range also
    /// holds a race day as cool or as warm as `usualRangeC` says is common there.
    func temperatureLoss(at seconds: Double, total: Double, usedToHeat: Bool) -> WeatherEffect.Loss {
        guard let c = at(seconds: seconds) else { return .none }
        var loss = WeatherEffect.temperature(c, seconds: total, usedToHeat: usedToHeat)
        guard let r = usualRangeC, let first = hours.first?.temperatureC else { return loss }
        for shift in [r.lowerBound - first, r.upperBound - first] {
            let other = WeatherEffect.temperature(RaceConditions(temperatureC: c.temperatureC + shift,
                                                                 dewPointC: c.dewPointC + shift),
                                                  seconds: total, usedToHeat: usedToHeat).value
            loss.low = min(loss.low, other); loss.high = max(loss.high, other)
        }
        return loss
    }

    /// The hours of a forecast from the start on, nil when the starting hour is not in it.
    public static func forecast(_ answer: OpenMeteo.Answer, raceDay: String, startMinute: Int) -> RaceWeather? {
        let hour = min(23, max(0, startMinute / 60))
        guard let i = answer.hours.firstIndex(where: { $0.day == raceDay && $0.hour == hour }) else { return nil }
        return RaceWeather(kind: .forecast, hours: answer.hours[i...].prefix(48).map(\.conditions))
    }

    /// Usual weather from the earlier years: the median of every value at each hour of the day. Its wind has a strength
    /// but no direction. nil without a single usable hour at the start.
    public static func usual(_ answers: [OpenMeteo.Answer], startMinute: Int) -> RaceWeather? {
        var byHour: [Int: [RaceConditions]] = [:]
        for h in answers.flatMap(\.hours) { byHour[h.hour, default: []].append(h.conditions) }
        let start = min(23, max(0, startMinute / 60))
        guard let first = byHour[start], !first.isEmpty else { return nil }
        func quantile(_ v: [Double], _ q: Double) -> Double {
            let s = v.sorted(), x = q * Double(s.count - 1), i = Int(x)
            return i + 1 < s.count ? s[i] + (s[i + 1] - s[i]) * (x - Double(i)) : s[i]
        }
        var hours: [RaceConditions] = []
        for k in 0..<24 {
            guard let list = byHour[(start + k) % 24], !list.isEmpty else { break }
            hours.append(RaceConditions(temperatureC: quantile(list.map(\.temperatureC), 0.5),
                                        dewPointC: quantile(list.map(\.dewPointC), 0.5),
                                        windMps: quantile(list.map(\.windMps), 0.5),
                                        rainMm: quantile(list.map(\.rainMm), 0.5)))
        }
        let t = first.map(\.temperatureC)
        return RaceWeather(kind: .usual, hours: hours + (hours.count == 24 ? hours : []),
                           usualRangeC: quantile(t, 0.1)...quantile(t, 0.9),
                           years: answers.filter { !$0.hours.isEmpty }.count)
    }
}

// MARK: - Daylight

/// Sunrise and sunset, for the hours of a race that need a lamp.
public enum Daylight {

    public enum Sun: Codable, Equatable, Sendable {
        /// Minutes after local midnight. Sunset can lie past 1440 or sunrise below 0 far from the time zone's middle.
        case rises(sunrise: Double, sunset: Double)
        case alwaysUp, alwaysDown
    }

    /// The offset from UTC in force on a day at a place: from its time zone when the weather answer named one. Without
    /// it the phone's zone on that day, as most races are near home, unless the sun's own time at the place says the
    /// phone lives elsewhere (more than two hours apart, an assumption: clocks run up to two hours ahead of the sun in
    /// western Europe in summer). Then the sun's time, good to about an hour or two.
    public static func utcOffset(day: String, lon: Double, zone: TimeZone?, phone: TimeZone = .current) -> Int {
        let solar = Int((lon / 15).rounded()) * 3_600
        guard let days = StudioDay.days(from: "1970-01-01", to: day) else { return solar }
        let noon = Date(timeIntervalSince1970: Double(days * 86_400 + 43_200 - solar))
        if let zone { return zone.secondsFromGMT(for: noon) }
        let own = phone.secondsFromGMT(for: noon)
        return abs(own - solar) <= 7_200 ? own : solar
    }

    /// NOAA's "General Solar Position Calculations" (Global Monitoring Division), good to a minute or two away from the
    /// poles. nil for an unreadable day.
    public static func sun(lat: Double, lon: Double, day: String, utcOffsetSeconds: Int) -> Sun? {
        guard abs(lat) <= 90, abs(lon) <= 180, let n = StudioDay.days(from: String(day.prefix(4)) + "-01-01", to: day)
        else { return nil }
        let y = Int(day.prefix(4)) ?? 0, leap = (y % 4 == 0 && y % 100 != 0) || y % 400 == 0
        let g = 2 * Double.pi / (leap ? 366 : 365) * Double(n)      // noon, so the hour term is 0
        let eqTime = 229.18 * (0.000075 + 0.001868 * cos(g) - 0.032077 * sin(g) - 0.014615 * cos(2 * g)
            - 0.040849 * sin(2 * g))
        let first: Double = 0.006918 - 0.399912 * cos(g) + 0.070257 * sin(g) - 0.006758 * cos(2 * g)
        let decl: Double = first + 0.000907 * sin(2 * g) - 0.002697 * cos(3 * g) + 0.00148 * sin(3 * g)
        let phi = lat * .pi / 180
        let c = cos(90.833 * .pi / 180) / (cos(phi) * cos(decl)) - tan(phi) * tan(decl)
        if c < -1 { return .alwaysUp }
        if c > 1 { return .alwaysDown }
        let ha = acos(c) * 180 / .pi, shift = Double(utcOffsetSeconds) / 60
        return .rises(sunrise: 720 - 4 * (lon + ha) - eqTime + shift, sunset: 720 - 4 * (lon - ha) - eqTime + shift)
    }

    /// Whether it is dark at a minute after local midnight of the race day; later days repeat the first (assumption, a
    /// few minutes off over a two-day race).
    public static func isDark(minute: Double, sun: Sun) -> Bool {
        switch sun {
        case .alwaysUp: return false
        case .alwaysDown: return true
        case let .rises(sunrise, sunset):
            let m = minute.truncatingRemainder(dividingBy: 1_440)
            return ![m - 1_440, m, m + 1_440].contains { $0 >= sunrise && $0 < sunset }
        }
    }
}
