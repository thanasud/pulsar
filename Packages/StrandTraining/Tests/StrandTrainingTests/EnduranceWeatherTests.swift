import XCTest
@testable import StrandTraining

final class EnduranceWeatherTests: XCTestCase {

    private func c(_ t: Double, _ d: Double) -> RaceConditions { RaceConditions(temperatureC: t, dewPointC: d) }

    // MARK: Effect

    func testHeatLoad() {
        // The published expression evaluated outside this code.
        XCTAssertEqual(c(10, 5).heatLoad, 13.0345, accuracy: 1e-3)
        XCTAssertEqual(c(20, 12).heatLoad, 20.7820, accuracy: 1e-3)
        XCTAssertEqual(c(30, 20).heatLoad, 30.1158, accuracy: 1e-3)
        XCTAssertEqual(HeatClass.of(c(5, 0)), .cool)
        XCTAssertEqual(HeatClass.of(c(10, 5)), .neutral)
        XCTAssertEqual(HeatClass.of(c(20, 12)), .warm)
        XCTAssertEqual(HeatClass.of(c(26, 15)), .hot)
        XCTAssertEqual(HeatClass.of(c(30, 20)), .extreme)
    }

    func testHeatCostsMoreTheHotterAndLongerItIs() {
        func loss(_ t: Double, _ d: Double, s: Double = 14_400, used: Bool = false) -> WeatherEffect.Loss {
            WeatherEffect.temperature(c(t, d), seconds: s, usedToHeat: used)
        }
        XCTAssertEqual(loss(10, 5), .none)
        XCTAssertGreaterThan(loss(25, 18).value, loss(20, 12).value)
        XCTAssertGreaterThan(loss(25, 20).value, loss(25, 8).value)
        XCTAssertLessThan(loss(28, 18, s: 900).value, loss(28, 18).value)
        XCTAssertLessThan(loss(28, 18, used: true).value, loss(28, 18).value)
        XCTAssertGreaterThan(loss(-5, -10).value, 0)
        for x in [loss(30, 20), loss(-15, -20), loss(28, 18, used: true)] {
            XCTAssertLessThanOrEqual(x.low, x.value); XCTAssertLessThanOrEqual(x.value, x.high)
        }
        // Cyclists lost 6.5 percent of power at 32 against 23 degrees (Tatterson 2000); 60 percent
        // humidity, 30 minutes).
        XCTAssertEqual(loss(32, 23.2, s: 1_800).value - loss(23, 14.8, s: 1_800).value, 0.065, accuracy: 0.015)
        XCTAssertLessThan(loss(60, 55).high, 0.35)
    }

    func testWindCostIsBetweenTheStudies() {
        // Davies 1980: 2 percent at 5 m/s, 4 percent at 6 m/s is the cost of still air; Pugh 1971: three to five litres
        // of oxygen at 4.45 m/s from no air flow to 18.5 m/s.
        XCTAssertEqual(WeatherEffect.windCost(runningMps: 0, headwindMps: 5), 0.025, accuracy: 0.006)
        let pugh = 0.001 * 18.5 * 18.5
        XCTAssertEqual(pugh, 0.34, accuracy: 0.01); XCTAssertLessThan(pugh, 5.0 / 3 - 1)
        XCTAssertEqual(WeatherEffect.windCost(runningMps: 4, headwindMps: 0), 0)
        XCTAssertGreaterThan(WeatherEffect.windCost(runningMps: 4, headwindMps: 3), 0)
        let tail = WeatherEffect.windCost(runningMps: 4, headwindMps: -3)
        XCTAssertLessThan(tail, 0)
        XCTAssertLessThan(abs(tail), WeatherEffect.windCost(runningMps: 4, headwindMps: 3))
        XCTAssertEqual(WeatherEffect.windCost(runningMps: 4, headwindMps: 60), 0.6)
    }

    func testAltitude() {
        XCTAssertEqual(WeatherEffect.altitude(elevationM: 200), .none)
        XCTAssertEqual(WeatherEffect.altitude(elevationM: 1_300).value, 0.063, accuracy: 1e-12)
        XCTAssertEqual(WeatherEffect.altitude(elevationM: 2_300, livesAtM: 1_300).value, 0.063, accuracy: 1e-12)
        XCTAssertEqual(WeatherEffect.altitude(elevationM: 500, livesAtM: 1_500), .none)
        XCTAssertEqual(WeatherEffect.altitude(elevationM: 8_000), WeatherEffect.altitude(elevationM: 4_500))
    }

    func testHeadwind() {
        XCTAssertEqual(RideModel.headwind(speedMps: 10, fromDeg: 90, bearingDeg: 90), 5.9, accuracy: 1e-9)
        XCTAssertEqual(RideModel.headwind(speedMps: 10, fromDeg: 270, bearingDeg: 90), -5.9, accuracy: 1e-9)
        XCTAssertEqual(RideModel.headwind(speedMps: 10, fromDeg: 0, bearingDeg: 90), 0, accuracy: 1e-9)
    }

    // MARK: Requests

    private func items(_ r: OpenMeteo.Request) -> [String: String] {
        Dictionary(uniqueKeysWithValues: URLComponents(url: r.url, resolvingAgainstBaseURL: false)!.queryItems!
            .map { ($0.name, $0.value ?? "") })
    }

    func testForecastWithinReach() {
        for ahead in [0, 7, 15] {
            let race = StudioDay.add("2026-12-22", ahead)
            let r = OpenMeteo.requests(lat: 47.26543, lon: 11.39277, raceDay: race, today: "2026-12-22")
            XCTAssertEqual(r.count, 1)
            XCTAssertEqual(r[0].kind, .forecast)
            XCTAssertEqual(r[0].url.host, "api.open-meteo.com")
            XCTAssertEqual(r[0].fromDay, race)
            XCTAssertLessThanOrEqual(StudioDay.days(from: "2026-12-22", to: r[0].toDay)!, 15)
        }
    }

    func testThePositionLeavesRounded() {
        let r = OpenMeteo.requests(lat: 47.26543, lon: -11.39277, raceDay: "2027-06-20", today: "2026-12-22")
            + OpenMeteo.requests(lat: 47.26543, lon: -11.39277, raceDay: "2026-12-24", today: "2026-12-22")
        XCTAssertEqual(r.count, 6)
        for q in r {
            XCTAssertEqual(items(q)["latitude"], "47.3"); XCTAssertEqual(items(q)["longitude"], "-11.4")
            XCTAssertFalse(q.url.absoluteString.contains("2654"))
            XCTAssertEqual(Set(items(q).keys), ["latitude", "longitude", "hourly", "wind_speed_unit", "timezone",
                                                "start_date", "end_date"])
        }
        XCTAssertEqual(OpenMeteo.rounded(-0.04), 0)
        XCTAssertEqual(String(OpenMeteo.rounded(-0.04)), "0.0")
    }

    func testEarlierYearsBeyondTheForecast() {
        let r = OpenMeteo.requests(lat: 50, lon: 8, raceDay: "2027-01-07", today: "2026-12-22")   // 16 days
        XCTAssertEqual(r.map(\.kind), Array(repeating: .usual, count: 5))
        XCTAssertEqual(r[0].url.host, "archive-api.open-meteo.com")
        XCTAssertEqual(r.map(\.fromDay), ["2026-01-04", "2025-01-04", "2024-01-04", "2023-01-04", "2022-01-04"])
        XCTAssertEqual(r[0].toDay, "2026-01-10")
        // A year ahead almost to the day: last week's days are not in the archive yet.
        let year = OpenMeteo.requests(lat: 50, lon: 8, raceDay: "2027-12-20", today: "2026-12-22")
        XCTAssertEqual(year.count, 5)
        XCTAssertEqual(year[0].fromDay, "2025-12-17")
        let leap = OpenMeteo.requests(lat: 50, lon: 8, raceDay: "2028-02-29", today: "2026-12-22")
        XCTAssertEqual(leap[0].fromDay, "2026-02-25")
        XCTAssertEqual(leap.count, 5)
    }

    func testNothingToFetch() {
        XCTAssertTrue(OpenMeteo.requests(lat: 50, lon: 8, raceDay: "2026-12-21", today: "2026-12-22").isEmpty)
        XCTAssertTrue(OpenMeteo.requests(lat: 50, lon: 8, raceDay: "soon", today: "2026-12-22").isEmpty)
        XCTAssertTrue(OpenMeteo.requests(lat: .nan, lon: 8, raceDay: "2026-12-24", today: "2026-12-22").isEmpty)
        XCTAssertTrue(OpenMeteo.requests(lat: 95, lon: 8, raceDay: "2026-12-24", today: "2026-12-22").isEmpty)
    }

    // MARK: Answers

    /// The shape of the documented answer, shortened to three hours, with the nulls the service sends for gaps.
    private func json(_ day: String, _ t: String = "[4.1,4.6,null]") -> Data {
        Data("""
        {"latitude":47.3,"longitude":11.4,"generationtime_ms":0.05,"utc_offset_seconds":3600,"timezone":"Europe/Vienna",
         "timezone_abbreviation":"CET","elevation":578.0,"hourly_units":{"time":"iso8601","temperature_2m":"°C"},
         "hourly":{"time":["\(day)T09:00","\(day)T10:00","\(day)T11:00"],"temperature_2m":\(t),
         "dew_point_2m":[1.0,null,2.0],"precipitation":[0.0,0.4,0.0],"wind_speed_10m":[3.2,4.0,null],
         "wind_direction_10m":[270,280,290]}}
        """.utf8)
    }

    func testParsing() throws {
        let a = try OpenMeteo.parse(json("2026-12-24"))
        XCTAssertEqual(a.utcOffsetSeconds, 3_600)
        XCTAssertEqual(a.hours.map(\.hour), [9, 10])                       // the hour without a temperature is left out
        XCTAssertEqual(a.hours[0].conditions, RaceConditions(temperatureC: 4.1, dewPointC: 1, windMps: 3.2, windFromDeg: 270))
        XCTAssertEqual(a.hours[1].conditions.dewPointC, 4.6 - 11, accuracy: 1e-9)
        XCTAssertEqual(a.hours[1].conditions.rainMm, 0.4)
        XCTAssertThrowsError(try OpenMeteo.parse(Data("<html>".utf8))) { XCTAssertEqual($0 as? OpenMeteo.Failure, .unreadable) }
        XCTAssertThrowsError(try OpenMeteo.parse(Data(#"{"latitude":1}"#.utf8))) {
            XCTAssertEqual($0 as? OpenMeteo.Failure, .unreadable) }
        XCTAssertThrowsError(try OpenMeteo.parse(Data(#"{"error":true,"reason":"Out of range"}"#.utf8))) {
            XCTAssertEqual($0 as? OpenMeteo.Failure, .refused("Out of range")) }
    }

    func testForecastAndUsualWeather() throws {
        let a = try OpenMeteo.parse(json("2026-12-24"))
        let f = RaceWeather.forecast(a, raceDay: "2026-12-24", startMinute: 9 * 60 + 30)!
        XCTAssertEqual(f.hours.count, 2)
        XCTAssertEqual(f.at(seconds: 99_999)?.temperatureC, 4.6)
        XCTAssertNil(RaceWeather.forecast(a, raceDay: "2026-12-24", startMinute: 60))
        XCTAssertNil(RaceWeather.forecast(a, raceDay: "2026-12-25", startMinute: 540))
        let years = try ["[0,1,2]", "[10,11,12]", "[4,5,6]"].enumerated().map { i, t in
            try OpenMeteo.parse(json("202\(i)-12-24", t)) }
        let u = RaceWeather.usual(years, startMinute: 540)!
        XCTAssertEqual(u.kind, .usual); XCTAssertEqual(u.years, 3)
        XCTAssertEqual(u.hours[0].temperatureC, 4)
        XCTAssertNil(u.hours[0].windFromDeg)
        XCTAssertEqual(u.usualRangeC!.lowerBound, 0.8, accuracy: 1e-9)
        XCTAssertEqual(u.usualRangeC!.upperBound, 8.8, accuracy: 1e-9)
        XCTAssertNil(RaceWeather.usual([], startMinute: 540))
    }

    func testUsualWeatherWidensTheRangeByTheYears() {
        let day = [RaceConditions(temperatureC: 16, dewPointC: 10)]
        func loss(_ r: ClosedRange<Double>?) -> WeatherEffect.Loss {
            RaceWeather(kind: .usual, hours: day, usualRangeC: r, years: 5).temperatureLoss(at: 0, total: 14_400, usedToHeat: false)
        }
        XCTAssertEqual(loss(nil).value, loss(8...27).value)
        XCTAssertEqual(loss(8...27).low, 0)
        XCTAssertGreaterThan(loss(8...27).high, loss(nil).high)
        XCTAssertGreaterThan(loss(8...27).high, loss(14...20).high)
        XCTAssertEqual(RaceWeather(kind: .usual, hours: []).temperatureLoss(at: 0, total: 1, usedToHeat: false), .none)
    }

    /// Asked in winter, the service writes July with winter's offset. The start is on the clocks of the place.
    func testSummerHoursAskedForInWinterAreOnTheSummerClock() throws {
        let a = try OpenMeteo.parse(json("2026-07-01"))        // Europe/Vienna, offset 3600
        XCTAssertEqual(a.timeZoneId, "Europe/Vienna")
        XCTAssertEqual(a.hours.map(\.hour), [10, 11])
        XCTAssertEqual(a.hours.map(\.day), ["2026-07-01", "2026-07-01"])
        let late = try OpenMeteo.parse(Data(#"{"utc_offset_seconds":3600,"timezone":"Europe/Vienna","hourly":{"time":["2026-07-01T23:00"],"temperature_2m":[9]}}"#.utf8))
        XCTAssertEqual(late.hours.map(\.day), ["2026-07-02"]); XCTAssertEqual(late.hours.map(\.hour), [0])
        // An unknown zone keeps the hours as they came; an answer stored before zones were kept still reads.
        let odd = try OpenMeteo.parse(Data(#"{"utc_offset_seconds":3600,"timezone":"Mars/Base","hourly":{"time":["2026-07-01T09:00"],"temperature_2m":[9]}}"#.utf8))
        XCTAssertNil(odd.timeZoneId); XCTAssertEqual(odd.hours[0].hour, 9)
        XCTAssertNil(try JSONDecoder().decode(OpenMeteo.Answer.self, from: Data(#"{"hours":[],"utcOffsetSeconds":3600}"#.utf8)).timeZoneId)
    }

    // MARK: Daylight

    func testTheOffsetIsTheOneOnTheRaceDay() {
        let berlin = TimeZone(identifier: "Europe/Berlin")!, sydney = TimeZone(identifier: "Australia/Sydney")!
        func offset(_ day: String, _ lon: Double, _ zone: TimeZone?, _ phone: TimeZone) -> Int {
            Daylight.utcOffset(day: day, lon: lon, zone: zone, phone: phone) / 3_600
        }
        XCTAssertEqual(offset("2027-06-20", 13.4, berlin, sydney), 2)
        XCTAssertEqual(offset("2027-12-20", 13.4, berlin, sydney), 1)
        XCTAssertEqual(offset("2027-03-28", 13.4, berlin, sydney), 2, "the day the clocks change")
        XCTAssertEqual(offset("2027-12-20", 151.2, sydney, berlin), 11)
        // Without the place's zone: the phone's near home, the sun's time far away.
        XCTAssertEqual(offset("2027-06-20", 13.4, nil, berlin), 2)
        XCTAssertEqual(offset("2027-12-20", 13.4, nil, berlin), 1)
        XCTAssertEqual(offset("2027-06-20", -3.7, nil, berlin), 2, "Madrid")
        XCTAssertEqual(offset("2027-06-20", -74, nil, berlin), -5)
        XCTAssertEqual(offset("soon", -74, nil, berlin), -5)
    }

    func testSunriseAndSunset() {
        // NOAA's formula evaluated outside this code: Berlin on 21 June 04:42.6 and 21:32.9, Sydney on 21 December
        // 05:40.8 and 20:05.2.
        for (lat, lon, day, offset, up, down) in [(52.52, 13.405, "2026-06-21", 7_200, 282.6, 1_292.9),
                                                   (-33.87, 151.21, "2026-12-21", 39_600, 340.8, 1_205.2)] {
            guard case let .rises(a, b)? = Daylight.sun(lat: lat, lon: lon, day: day, utcOffsetSeconds: offset)
            else { return XCTFail(day) }
            XCTAssertEqual(a, up, accuracy: 0.2); XCTAssertEqual(b, down, accuracy: 0.2)
        }
        XCTAssertEqual(Daylight.sun(lat: 70, lon: 20, day: "2026-06-21", utcOffsetSeconds: 0), .alwaysUp)
        XCTAssertEqual(Daylight.sun(lat: 70, lon: 20, day: "2026-12-21", utcOffsetSeconds: 0), .alwaysDown)
        XCTAssertNil(Daylight.sun(lat: 50, lon: 8, day: "x", utcOffsetSeconds: 0))
        let s = Daylight.Sun.rises(sunrise: 400, sunset: 1_100)
        XCTAssertTrue(Daylight.isDark(minute: 399, sun: s)); XCTAssertFalse(Daylight.isDark(minute: 400, sun: s))
        XCTAssertTrue(Daylight.isDark(minute: 1_440 + 100, sun: s)); XCTAssertFalse(Daylight.isDark(minute: 1_440 + 700, sun: s))
    }
}
