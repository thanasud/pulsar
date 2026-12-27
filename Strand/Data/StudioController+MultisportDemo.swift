import Foundation
import StrandCore
import StrandTraining
import WhoopStore

// The demo person's triathlons, for photo rounds only (Android `demo_studio`, iOS `--demo-studio`), written when one of
// their pages is asked for. `triathlon`: the week of an Olympic distance in eleven weeks with a weak swim, seven hours a
// week and long swims in open water. `triathlonRace`: the race page of one in nine days with every answer given.
//
// Analysis migration required: no.

extension StudioController {
    func seedDemoTriathlon(repo: any StudioRepository) async {
        if !loaded { await load(repo: repo) }
        guard active?.goals.goals.contains(where: { $0.multisport != nil }) != true else { return }
        await followDemoTriathlon(StudioGoal(id: "demo-triathlon", kind: .race, dueDay: StudioDay.add(today, 77),
                                             multisport: StudioMultisport(format: .triOlympic, weakLeg: .swimming), openWater: true),
                                  setup: StudioSetup(), repo: repo)
    }

    func seedDemoTriathlonRace(repo: any StudioRepository) async {
        if !loaded { await load(repo: repo) }
        let id = "demo-triathlon-race"
        guard active?.goals.goals.contains(where: { $0.id == id }) != true, let store = await repo.studioStore() else { return }
        let now = Int(Date().timeIntervalSince1970), day = StudioDay.add(today, 9)
        let shoes = RaceShoe(id: "demo-race", name: "Race pair", kind: .race, startM: 62_000, addedAt: now)
        await RaceLibrary.save(shoes, store: store, now: now)

        var race = RaceSetup()
        race.startMinute = 540
        race.known = RunReference(distanceM: 10_000, seconds: 2_880)
        race.swimPace100S = 115
        race.position = .aeroBars
        race.wetsuit = true
        race.firstChangeS = 150; race.secondChangeS = 90
        race.trainedCarbs = 60
        race.usedToCaffeine = true
        race.shoeId = shoes.id
        race.setPlace(lat: 47.35, lon: 8.55)
        let goal = StudioGoal(id: id, kind: .race, dueDay: day, targetTimeS: 9_300,
                              multisport: StudioMultisport(format: .triOlympic, weakLeg: .swimming), openWater: true, race: race)
        await RaceWeatherKeeper.setConsent(true, store: store)
        if let wish = RaceWork.wish(goal) {
            await RaceWeatherKeeper.store([Self.demoWeather(day)], for: wish, kind: .forecast, store: store, now: now)
        }
        var setup = StudioSetup()
        setup.statedCriticalPowerW = 230
        await followDemoTriathlon(goal, setup: setup, repo: repo)
    }

    private func followDemoTriathlon(_ goal: StudioGoal, setup: StudioSetup, repo: any StudioRepository) async {
        let availability = StudioAvailability(days: [
            .init(weekday: .monday, minutes: 45), .init(weekday: .tuesday, minutes: 60),
            .init(weekday: .wednesday, minutes: 60), .init(weekday: .thursday, minutes: 60),
            .init(weekday: .saturday, minutes: 150), .init(weekday: .sunday, minutes: 75),
        ])
        await solve(StudioRequest(goals: StudioGoalStack([goal]), availability: availability, setup: setup,
                                  profile: profile, startDay: today, today: today))
        guard let plan = candidates.first?.plan else { return }
        await activate(plan, repo: repo)
    }
}
