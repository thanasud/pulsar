import Foundation
import StrandCore
import StrandTraining
import WhoopStore

// The demo person's race, for photo rounds of the race pages only (`--demo-studio race`, Android `demo_studio`): a
// hilly half marathon in nine days with a course, a start time, aid stations, shoes, a sweat test and stored weather.
// Written when one of those pages is asked for and the followed plan has no race; no request goes out for it.
//
// Analysis migration required: no.

extension StudioController {
    func seedDemoRace(repo: any StudioRepository) async {
        // A triathlon of the other demo pages is no race these pages can show.
        guard active.map(Self.races)?.contains(where: { $0.multisport == nil }) != true, let store = await repo.studioStore() else { return }
        let now = Int(Date().timeIntervalSince1970), day = StudioDay.add(today, 9)
        guard let course = try? await RaceLibrary.addCourse(Self.demoCourse, name: "Lakeside Half.gpx", store: store, now: now) else { return }
        let race = RaceShoe(id: "demo-race", name: "Race pair", kind: .race, startM: 62_000, addedAt: now)
        let daily = RaceShoe(id: "demo-daily", name: "Blue everyday pair", startM: 318_000, addedAt: now - 120 * 86_400,
                             everydaySince: now - 120 * 86_400)
        for s in [race, daily] { await RaceLibrary.save(s, store: store, now: now) }

        var setup = RaceSetup()
        setup.startMinute = 570
        setup.known = RunReference(distanceM: 10_000, seconds: 2_880)
        setup.trainedCarbs = 45
        setup.usedToCaffeine = true
        setup.shoeId = race.id
        setup.stations = [AidStation(distanceM: 6_000), AidStation(distanceM: 12_500), AidStation(distanceM: 17_000)]
        for i in setup.stations.indices { setup.stations[i].offers = i == 1 ? [.water, .sportsDrink, .food] : [.water] }
        var goal = StudioGoal(id: "demo-race", kind: .race, dueDay: day, family: .running, distanceM: 21_097.5, race: setup)
        RaceLibrary.attach(course, to: &goal)

        await RaceWeatherKeeper.setConsent(true, store: store)
        if let wish = RaceWork.wish(goal) {
            await RaceWeatherKeeper.store([Self.demoWeather(day)], for: wish, kind: .forecast, store: store, now: now)
        }
        let availability = StudioAvailability(days: [.init(weekday: .tuesday, minutes: 60), .init(weekday: .thursday, minutes: 60),
                                                     .init(weekday: .sunday, minutes: 100)])
        await solve(StudioRequest(goals: StudioGoalStack([goal]), availability: availability, setup: StudioSetup(), profile: profile,
                                  startDay: today, today: today))
        guard let plan = candidates.first?.plan else { return }
        await activate(plan, repo: repo)
    }

    /// 21.1 km around a lake: a flat start, two hills and a gentle way back.
    private static var demoCourse: Data {
        let n = 420, length = 21_097.5, radius = length / (2 * .pi)
        let points = (0...n).map { i -> String in
            let x = Double(i) / Double(n), a = x * 2 * .pi
            let lat = 47.35 + radius * sin(a) / 111_195, lon = 8.55 + radius * (1 - cos(a)) / (111_195 * cos(47.35 * .pi / 180))
            let hill = { (at: Double, width: Double, height: Double) in height * exp(-pow((x - at) / width, 2)) }
            return "<rtept lat=\"\(lat)\" lon=\"\(lon)\"><ele>\(410 + hill(0.32, 0.05, 74) + hill(0.63, 0.07, 48) + 4 * sin(a * 9))</ele></rtept>"
        }.joined()
        return Data("<?xml version=\"1.0\"?><gpx version=\"1.1\"><rte>\(points)</rte></gpx>".utf8)
    }

    static func demoWeather(_ day: String) -> Data {
        func list(_ f: (Double) -> Double) -> String { (0..<24).map { String((f(Double($0)) * 10).rounded() / 10) }.joined(separator: ",") }
        let times = (0..<24).map { "\"\(day)T\(String(format: "%02d", $0)):00\"" }.joined(separator: ",")
        let warmth = { (h: Double) in 13 + 8 * sin((h - 8) / 24 * 2 * .pi) }
        return Data("""
            {"utc_offset_seconds":3600,"hourly":{"time":[\(times)],"temperature_2m":[\(list(warmth))],
            "dew_point_2m":[\(list { warmth($0) - 6 })],"precipitation":[\(list { $0 > 10 && $0 < 12 ? 0.4 : 0 })],
            "wind_speed_10m":[\(list { 2 + $0 / 8 })],"wind_direction_10m":[\(list { _ in 230 })]}}
            """.utf8)
    }
}
