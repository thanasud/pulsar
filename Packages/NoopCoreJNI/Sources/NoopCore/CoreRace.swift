import Foundation
import StrandCore
import StrandTraining
import WhoopStore

/// The race page, its setup, the shoes, the sweat test and the weather on Android (`studio.race.*`, see `CoreStudio`):
/// iOS `RacePageView`, `RaceSetupView`, `RaceShoesView`, `RaceSweatView`. Everything runs through the shared
/// `StudioController+Race.swift`; Kotlin draws the words and fetches the weather addresses it is given.
///
/// Ops: `page` {plan, goalId?, busy?}; `line` {plan}; `strategy` {plan, goalId, strategy} and `place` {plan, goalId}
/// answer the stored `plan`; `open` {goalId, plan | builder, step?} answers the setup form with its `id`, `set` {id,
/// field, value}, `go` {id, by}, `course` {id, name, data (base64)}, `save` {id} answers `plan` or the builder's page,
/// `close` {id}; `weatherDue`, `weatherKeep` {job, bodies}, `weatherConsent` {on?}, `training`; `shoes` {open?},
/// `shoesSet` {field, value, open?}; `sweat`, `sweatSet` {form, field, value}, `sweatSave` {form}.
///
/// Analysis migration required: no.
@MainActor
enum CoreRace {
    private struct Open {
        var draft: RaceSetupDraft
        var plan: StudioPlan?
        var builder: String?
    }
    private static var opened: [String: Open] = [:]

    static func run(_ op: String, _ args: [String: Any], studio: StudioController, host: CoreStudio.Host) async -> String? {
        guard op.hasPrefix("studio.race.") else { return nil }
        // The phone's distance and temperature units live in Kotlin's preferences; the shared words read them here.
        for (key, stored) in [("distanceUnit", UnitPrefs.distanceSystemKey), ("temperatureUnit", UnitPrefs.temperatureKey)] {
            if let raw = args[key] as? String { UserDefaults.standard.set(raw, forKey: stored) }
        }
        if let answer = await page(op, args, studio: studio, host: host) { return answer }
        if let answer = await setup(op, args, studio: studio, host: host) { return answer }
        if let answer = await weather(op, args, studio: studio, host: host) { return answer }
        return await forms(op, args, studio: studio, host: host) ?? CoreStudio.error("unknownOp")
    }

    private static func answer(_ key: String, _ value: (some Encodable)?) -> String {
        CoreStudio.object([key: value.flatMap { CoreStudio.encode($0) } ?? NSNull()])
    }

    private static func page(_ op: String, _ args: [String: Any], studio: StudioController, host: CoreStudio.Host) async -> String? {
        if op == "studio.race.demo" {
            // The photo round's race (`demo_studio`, debug builds only).
            if args["page"] as? String == "triathlonRace" { await studio.seedDemoTriathlonRace(repo: host) }
            else { await studio.seedDemoRace(repo: host) }
            return CoreStudio.object(["goalId": studio.active.flatMap { studio.leadingRace($0)?.id } ?? NSNull()])
        }
        guard ["studio.race.page", "studio.race.line", "studio.race.strategy", "studio.race.place"].contains(op) else { return nil }
        guard let plan = CoreStudio.plan(args) else { return CoreStudio.error("plan") }
        let goalId = args["goalId"] as? String ?? studio.leadingRace(plan)?.id ?? ""
        switch op {
        case "studio.race.page":
            return answer("page", await studio.racePage(goalId: goalId, plan: plan, repo: host, weatherBusy: args["busy"] as? Bool ?? false))
        case "studio.race.line": return answer("line", studio.raceLine(plan))
        case "studio.race.strategy":
            return answer("plan", await studio.chooseStrategy(args["strategy"] as? String ?? "", goalId: goalId, plan: plan, repo: host))
        case "studio.race.place": return answer("plan", await studio.placeRaceNearTraining(goalId: goalId, plan: plan, repo: host))
        default: return nil
        }
    }

    private static func setup(_ op: String, _ args: [String: Any], studio: StudioController, host: CoreStudio.Host) async -> String? {
        if op == "studio.race.open" {
            let builder = args["builder"] as? String, plan = CoreStudio.plan(args)
            let state = builder.flatMap { CoreStudioBuilder.builders[$0] }
            guard let goals = state?.goals ?? plan?.goals, let studioSetup = state?.setup ?? plan?.setup,
                  let goal = goals.goals.first(where: { $0.id == args["goalId"] as? String }) else { return CoreStudio.error("goal") }
            let step = RaceSetupStep(rawValue: (args["step"] as? NSNumber)?.intValue ?? 0) ?? .course
            guard let draft = await studio.openRace(StudioGoalDetailLogic.opened(goal), setup: studioSetup, followed: state == nil,
                                                    step: step, repo: host) else { return CoreStudio.error("store") }
            let id = UUID().uuidString
            opened[id] = Open(draft: draft, plan: state == nil ? plan : nil, builder: state == nil ? nil : builder)
            return form(id)
        }
        guard ["studio.race.set", "studio.race.go", "studio.race.course", "studio.race.save", "studio.race.close"].contains(op) else { return nil }
        guard let id = args["id"] as? String, var open = opened[id] else { return CoreStudio.error("setup") }
        switch op {
        case "studio.race.set": await studio.answer(&open.draft, args["field"] as? String ?? "", args["value"] as? String ?? "", repo: host)
        case "studio.race.go": open.draft.go((args["by"] as? NSNumber)?.intValue ?? 1)
        case "studio.race.course":
            let data = (args["data"] as? String).flatMap { Data(base64Encoded: $0) } ?? Data()
            await studio.addCourse(data, name: args["name"] as? String ?? "", to: &open.draft, repo: host)
        case "studio.race.save":
            let goal = open.draft.finished
            if let builder = open.builder, var b = CoreStudioBuilder.builders[builder] {
                b.goals.replace(goal)
                b.setup.statedCriticalPowerW = open.draft.powerW
                CoreStudioBuilder.builders[builder] = b
                opened[id] = nil
                await studio.loadRaceTimes(goals: [goal], setup: b.setup, repo: host)
                return CoreStudioBuilder.page(builder, studio: studio, host: host)
            }
            guard let plan = open.plan else { return CoreStudio.error("plan") }
            // The answers stay open until they are stored, so a failed save can be tried again.
            let stored = await studio.saveRace(goal, powerW: open.draft.powerW, plan: plan, repo: host)
            guard stored.updatedAt > plan.updatedAt else { return CoreStudio.error("store") }
            opened[id] = nil
            return answer("plan", stored)
        case "studio.race.close":
            opened[id] = nil
            return CoreStudio.object([:])
        default: return nil
        }
        opened[id] = open
        return form(id)
    }

    private static func form(_ id: String) -> String {
        guard let open = opened[id] else { return CoreStudio.error("setup") }
        return CoreStudio.object(["id": id, "form": CoreStudio.encode(open.draft.page()) ?? NSNull()])
    }

    private static func weather(_ op: String, _ args: [String: Any], studio: StudioController, host: CoreStudio.Host) async -> String? {
        switch op {
        case "studio.race.weatherDue": return answer("jobs", await studio.weatherDue(repo: host))
        case "studio.race.weatherKeep":
            guard let job = CoreStudio.decode(WeatherJob.self, args["job"]) else { return CoreStudio.error("job") }
            let bodies = (args["bodies"] as? [Any] ?? []).map { ($0 as? String)?.data(using: .utf8) }
            await studio.keepWeather(bodies, for: job, repo: host)
            return CoreStudio.object([:])
        case "studio.race.weatherConsent":
            if let on = args["on"] as? Bool { await studio.setWeather(on, repo: host) }
            let on = await studio.weatherConsent(repo: host)
            return CoreStudio.object(["on": on == true, "asked": on != nil, "info": RacePage.consentInfo])
        case "studio.race.training": return answer("line", await studio.trainingWeather(repo: host))
        default: return nil
        }
    }

    private static func forms(_ op: String, _ args: [String: Any], studio: StudioController, host: CoreStudio.Host) async -> String? {
        let field = args["field"] as? String ?? "", value = args["value"] as? String ?? ""
        switch op {
        case "studio.race.shoes", "studio.race.shoesSet":
            var open = args["open"] as? String
            if op == "studio.race.shoesSet" { open = await studio.answerShoes(field, value, open: open, repo: host) }
            let page = await studio.shoesPage(open: open, repo: host)
            return CoreStudio.object(["form": page.flatMap { CoreStudio.encode($0) } ?? NSNull(), "open": open ?? NSNull()])
        case "studio.race.sweat", "studio.race.sweatSet", "studio.race.sweatSave":
            let weight = await host.studioLatestWeightKg()
            var form = CoreStudio.decode(SweatForm.self, args["sweat"]) ?? SweatForm(weightKg: weight)
            if op == "studio.race.sweatSave" { return CoreStudio.object(["saved": await studio.saveSweat(form, repo: host)]) }
            if field == "deleteLast", let last = await studio.lastSweatTest(repo: host) { await studio.deleteSweat(last.id, repo: host) }
            else if op == "studio.race.sweatSet" { form.apply(field, value) }
            let last = await studio.lastSweatTest(repo: host)
            return CoreStudio.object(["form": CoreStudio.encode(form.page(last: last)) ?? NSNull(), "sweat": CoreStudio.encode(form) ?? NSNull()])
        default: return nil
        }
    }
}
