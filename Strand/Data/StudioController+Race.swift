import Foundation
import StrandAnalytics
import StrandCore
import StrandTraining
import WhoopStore

// The race side of the one Studio model: what the race page, its setup, the shoes and the weather read and write, for
// the iPhone and Android (`CoreRace`). Every number is `RaceWork`'s, every word `RacePage`'s and `RaceSetupDraft`'s.
//
// Analysis migration required: no. The wearer's input and a cache of public weather.

/// Weather to fetch: the phone reads the addresses in order and hands the answers back.
struct WeatherJob: Codable, Equatable {
    var wish: WeatherWish
    var kind: OpenMeteo.Kind
    var urls: [String]
}

extension StudioController {

    private var nowTs: Int { Int(Date().timeIntervalSince1970) }

    // MARK: Reading

    static func races(_ plan: StudioPlan) -> [StudioGoal] { plan.goals.goals.filter { $0.kind == .race } }

    /// The race a page opens on without being told which: the next one, else the last.
    func leadingRace(_ plan: StudioPlan) -> StudioGoal? {
        let races = Self.races(plan).sorted { ($0.dueDay ?? "9") < ($1.dueDay ?? "9") }
        return races.first { ($0.dueDay ?? "9") >= today } ?? races.last
    }

    /// The race the app's own race page shows: the leading one, until a month after its day.
    func shownRace(_ plan: StudioPlan) -> StudioGoal? {
        guard let goal = leadingRace(plan) else { return nil }
        guard let day = goal.dueDay, let left = StudioDay.days(from: today, to: day) else { return goal }
        return left >= -30 ? goal : nil
    }

    /// Everything stored about one race. `plan` gives the forecast of form on the day.
    func raceSources(_ goal: StudioGoal, setup: StudioSetup, plan: StudioPlan?, repo: any StudioRepository) async -> RaceSources? {
        guard let store = await repo.studioStore() else { return nil }
        var s = RaceSources(goal: goal, profile: setup.effectiveProfile(profile), weightKg: await repo.studioLatestWeightKg(),
                            heightCm: repo.studioHeightCm, safety: EnduranceSafety(repo.studioSafety, age: age), today: today)
        if goal.multisport == nil, (goal.family ?? .running) == .running {
            if raceGradient?.day != today { raceGradient = (today, await RaceWork.ownGradient(store, now: nowTs)) }
            s.gradient = raceGradient?.value ?? .everyday
        }
        if let plan, let day = goal.dueDay, day >= today {
            let (profile, history, today, exercises) = (profile, history, today, exercises)
            s.forecast = await Task.detached(priority: .userInitiated) {
                PlanSimulation.run(plan: plan, profile: profile, history: history, from: today, catalog: exercises)
            }.value
        }
        return await RaceWork.load(s, store: store, runs: await shoeRuns(repo: repo), now: nowTs)
    }

    /// Runs with a distance since the oldest pair was added; every pair counts from its own day on.
    func shoeRuns(repo: any StudioRepository) async -> [ShoeRun] {
        guard let store = await repo.studioStore() else { return [] }
        let days = RaceLibrary.runDays(await RaceLibrary.shoes(store), uses: await RaceLibrary.shoeUses(store), now: nowTs)
        return ShoeRun.from(await repo.studioWorkoutRows(days: days))
    }

    func loadRaceTimes(_ plan: StudioPlan, repo: any StudioRepository) async {
        await loadRaceTimes(goals: Self.races(plan), setup: plan.setup, repo: repo)
    }

    /// The finishing times of these races for the forecast and the comparison of the ways.
    func loadRaceTimes(goals: [StudioGoal], setup: StudioSetup, repo: any StudioRepository) async {
        var all: [RaceSources] = []
        for goal in goals where goal.kind == .race {
            if let s = await raceSources(goal, setup: setup, plan: nil, repo: repo) { all.append(s) }
        }
        guard !all.isEmpty else { return }
        let times = await Task.detached(priority: .userInitiated) { [all] in RaceWork.times(all) }.value
        raceTimes.merge(times) { _, new in new }
        showRaceTimes()
    }

    /// The compared ways carry the race page's time, course and weather included: one race, one time.
    func showRaceTimes() {
        guard !raceTimes.isEmpty else { return }
        for i in candidates.indices {
            for j in candidates[i].outlooks.indices where candidates[i].outlooks[j].measure == .raceTimeS {
                let id = candidates[i].outlooks[j].goalId
                guard let time = raceTimes[id], let goal = candidates[i].plan.goals.goals.first(where: { $0.id == id }) else { continue }
                let band = EnduranceRace.estimate(time, goal: goal, profile: profile)
                candidates[i].outlooks[j].now = band.value
                candidates[i].outlooks[j].expected = band
            }
        }
    }

    // MARK: The page

    /// The race page of a plan's goal; nil when the goal is gone.
    func racePage(goalId: String, plan: StudioPlan, repo: any StudioRepository, weatherBusy: Bool = false) async -> RacePageModel? {
        guard let goal = plan.goals.goals.first(where: { $0.id == goalId && $0.kind == .race }),
              let sources = await raceSources(goal, setup: plan.setup, plan: plan, repo: repo) else { return nil }
        let (snapshot, others) = await Task.detached(priority: .userInitiated) {
            let s = RaceWork.snapshot(sources)
            var others: [PaceStrategy: Double] = [:]
            for k in s.plan?.strategies ?? [] where k != s.plan?.course.strategy {
                var other = sources
                var setup = other.goal.race ?? RaceSetup()
                setup.strategy = k
                other.goal.race = setup
                others[k] = RaceWork.snapshot(other).plan?.course.finish.valueS
            }
            return (s, others)
        }.value
        if let f = snapshot.basics?.finish { raceTimes[goalId] = f }
        return RacePage.model(snapshot, others: others, weatherBusy: weatherBusy)
    }

    /// The one line on the plan's page and the Training tab: how long until the race and the time to expect.
    func raceLine(_ plan: StudioPlan) -> RaceLine? {
        guard let goal = shownRace(plan), let day = goal.dueDay, let left = StudioDay.days(from: today, to: day) else { return nil }
        let title = left < 0 ? String(localized: "After the race") : String(localized: "Your race \(RaceText.countdown(left))")
        return RaceLine(id: goal.id, title: title, detail: left < 0 ? StudioGoalText.title(goal) : raceTimes[goal.id].map(RaceUnits.range) ?? StudioGoalText.title(goal),
                        symbol: "flag.checkered")
    }

    // MARK: Setup

    func openRace(_ goal: StudioGoal, setup: StudioSetup, followed: Bool, step: RaceSetupStep = .course,
                  repo: any StudioRepository) async -> RaceSetupDraft? {
        guard let sources = await raceSources(goal, setup: setup, plan: nil, repo: repo) else { return nil }
        return RaceSetupDraft(sources: sources, measured: profile, powerW: setup.statedCriticalPowerW, followed: followed, step: step)
    }

    /// One answer of the setup, with the rows that need the store.
    func answer(_ draft: inout RaceSetupDraft, _ id: String, _ value: String, repo: any StudioRepository) async {
        guard let store = await repo.studioStore() else { return }
        switch id {
        case "courseOff": draft.attach(nil)
        case "placeTraining":
            if let p = await repo.studioTrainingPlace() { draft.setup.setPlace(lat: p.lat, lon: p.lon) }
            else { draft.error = String(localized: "No recorded route yet. Record one with GPS, or add the race's GPX file.") }
        case "weather":
            await RaceWeatherKeeper.setConsent(value == "true", store: store)
            draft.sources.weatherConsent = value == "true"
            if value != "true" { draft.sources.weather = nil }
        default: draft.apply(id, value)
        }
    }

    func addCourse(_ data: Data, name: String, to draft: inout RaceSetupDraft, repo: any StudioRepository) async {
        guard let store = await repo.studioStore() else { return }
        do {
            let now = nowTs
            let course = try await Task.detached(priority: .userInitiated) {
                try await RaceLibrary.addCourse(data, name: name, store: store, now: now)
            }.value
            draft.attach(course)
        } catch {
            draft.error = (error as? CourseFileError).map(RaceText.file) ?? String(localized: "The file could not be saved.")
        }
    }

    /// Keeps the answers in a plan that is already stored, as a draft or the one being followed. Its sessions stay as
    /// they are. Returns the plan as stored.
    @discardableResult
    func saveRace(_ goal: StudioGoal, powerW: Int?, plan: StudioPlan, repo: any StudioRepository) async -> StudioPlan {
        var next = plan
        next.goals.replace(goal)
        next.setup.statedCriticalPowerW = powerW
        next.updatedAt = max(nowTs, plan.updatedAt + 1)
        guard let store = await repo.studioStore(), (try? await store.saveStudioPlan(next)) == true else { return plan }
        await RaceLibrary.dropUnusedCourses(store: store, now: nowTs)
        await load(repo: repo)
        return next
    }

    func chooseStrategy(_ raw: String, goalId: String, plan: StudioPlan, repo: any StudioRepository) async -> StudioPlan {
        guard let k = PaceStrategy(rawValue: raw), var goal = plan.goals.goals.first(where: { $0.id == goalId }) else { return plan }
        var setup = goal.race ?? RaceSetup()
        setup.strategy = k
        goal.race = setup
        return await saveRace(goal, powerW: plan.setup.statedCriticalPowerW, plan: plan, repo: repo)
    }

    /// "Near where I train": the place of the newest recorded route. False without one.
    func placeRaceNearTraining(goalId: String, plan: StudioPlan, repo: any StudioRepository) async -> StudioPlan? {
        guard let p = await repo.studioTrainingPlace(), var goal = plan.goals.goals.first(where: { $0.id == goalId }) else { return nil }
        var setup = goal.race ?? RaceSetup()
        setup.setPlace(lat: p.lat, lon: p.lon)
        goal.race = setup
        return await saveRace(goal, powerW: plan.setup.statedCriticalPowerW, plan: plan, repo: repo)
    }

    // MARK: Weather

    func setWeather(_ on: Bool, repo: any StudioRepository) async {
        guard let store = await repo.studioStore() else { return }
        await RaceWeatherKeeper.setConsent(on, store: store)
    }

    func weatherConsent(repo: any StudioRepository) async -> Bool? {
        guard let store = await repo.studioStore() else { return nil }
        return await RaceWeatherKeeper.consent(store)
    }

    /// What the followed plan wants to know now: its coming races and, with an outdoor session today, today where the
    /// wearer trains. Empty without consent and while the answers are still good.
    func weatherDue(repo: any StudioRepository) async -> [WeatherJob] {
        guard let store = await repo.studioStore(), await RaceWeatherKeeper.consent(store) == true else { return [] }
        var wishes = (active.map(Self.races) ?? []).compactMap(RaceWork.wish)
        if let wish = await trainingWish(repo: repo) { wishes.append(wish) }
        await RaceWeatherKeeper.keepOnly(Set(wishes.map(\.id)), store: store)
        var jobs: [WeatherJob] = []
        for wish in wishes {
            let due = RaceWeatherKeeper.due(wish, saved: await RaceWeatherKeeper.saved(wish.id, store: store), consent: true,
                                            today: today, now: nowTs)
            if let kind = due.first?.kind { jobs.append(WeatherJob(wish: wish, kind: kind, urls: due.map(\.url.absoluteString))) }
        }
        return jobs
    }

    func keepWeather(_ bodies: [Data?], for job: WeatherJob, repo: any StudioRepository) async {
        guard let store = await repo.studioStore() else { return }
        await RaceWeatherKeeper.store(bodies, for: job.wish, kind: job.kind, store: store, now: nowTs)
    }

    private static let outdoor: Set<PlannedDay.Family> = [.running, .cycling, .walking, .hiking]

    private func trainingWish(repo: any StudioRepository) async -> WeatherWish? {
        guard let active, active.sessions(on: today).contains(where: { Self.outdoor.contains($0.family) }),
              let p = await repo.studioTrainingPlace() else { return nil }
        return WeatherWish(id: WeatherWish.trainingId, lat: p.lat, lon: p.lon, day: today)
    }

    /// Today's weather for an outdoor session, in one line (G27); nil without one.
    func trainingWeather(repo: any StudioRepository) async -> RaceLine? {
        guard let wish = await trainingWish(repo: repo), let store = await repo.studioStore(),
              let saved = await RaceWeatherKeeper.saved(wish.id, store: store), saved.wish == wish, saved.kind == .forecast else { return nil }
        // Daytime only; what is left of it when the day has begun.
        let from = min(20, max(7, Calendar.current.component(.hour, from: Date())))
        let hours = (saved.answers.first?.hours ?? []).filter { $0.day == today && $0.hour >= from && $0.hour <= 21 }.map(\.conditions)
        guard let low = hours.map(\.temperatureC).min(), let high = hours.map(\.temperatureC).max() else { return nil }
        let rain = hours.map(\.rainMm).reduce(0, +) >= 1
        let hot = hours.map(HeatClass.of).contains { $0 == .hot || $0 == .extreme }
        let title = String(localized: "Outside today: \(RaceUnits.temperature(low)) to \(RaceUnits.temperature(high))")
        let detail = hot ? String(localized: "Hot. Go early or late, and by effort instead of pace.")
            : (rain ? String(localized: "Rain is likely.") : nil)
        return RaceLine(id: "training", title: title, detail: [detail, RaceText.source].compactMap { $0 }.joined(separator: " "),
                        symbol: rain ? "cloud.rain.fill" : (hot ? "sun.max.fill" : "cloud.sun.fill"))
    }

    // MARK: Shoes and sweat

    func shoesPage(open: String?, repo: any StudioRepository) async -> RaceFormPage? {
        guard let store = await repo.studioStore() else { return nil }
        let runs = await shoeRuns(repo: repo), shoes = await RaceLibrary.shoes(store), uses = await RaceLibrary.shoeUses(store)
        return RaceShoesForm(shoes: shoes, metres: RaceLibrary.mileage(shoes, uses: uses, runs: runs), uses: uses, runs: runs, open: open).page()
    }

    /// Stores one change on the shoe page and returns the pair whose rows stay open.
    func answerShoes(_ id: String, _ value: String, open: String?, repo: any StudioRepository) async -> String? {
        guard let store = await repo.studioStore() else { return open }
        return await RaceShoesForm.apply(id, value, open: open, store: store, runs: await shoeRuns(repo: repo), now: nowTs)
    }

    func lastSweatTest(repo: any StudioRepository) async -> SavedSweatTest? {
        guard let store = await repo.studioStore() else { return nil }
        return await RaceLibrary.sweatTests(store).first
    }

    /// False when the numbers cannot be right.
    func saveSweat(_ form: SweatForm, repo: any StudioRepository) async -> Bool {
        guard let store = await repo.studioStore() else { return false }
        return (try? await RaceLibrary.save(SavedSweatTest(day: today, test: form.test), store: store, now: nowTs)) != nil
    }

    func deleteSweat(_ id: String, repo: any StudioRepository) async {
        guard let store = await repo.studioStore() else { return }
        await RaceLibrary.deleteSweatTest(id, store: store)
    }
}
