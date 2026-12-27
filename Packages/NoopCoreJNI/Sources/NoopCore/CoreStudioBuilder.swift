import Foundation
import StrandAnalytics
import StrandCore
import StrandTraining
import WhoopStore

/// The Training Studio's `studio.builder.*` pages on Android (see `CoreStudio` and
/// `docs/fork/android/STUDIO-PARITY.md`): iOS `StudioBuilderView` and the cards it shows (`StudioMotiveCard`,
/// `StudioWeekCard`, `StudioFixedSessionsSheet`, `StudioEatingCard`, `StudioStrategyHero`, `StudioStrategyGrid`,
/// `StudioForecastChart`). The core keeps one `StudioBuilderState` per open builder, the one the iPhone's view holds,
/// so every rule (which card follows, when Next may be pressed, the request, the chosen way, the check, what is
/// stored) is the shared one. Each op answers the whole page.
///
/// Ops: `open` {system?, quick, fromAgeLess, fromRace, afterFirst?, weekStartsOn|firstWeekday, dietPlan?} answers the page with its `id`;
/// `page` {id}; `set` {id, set: {field: value}}; `next` and `back` {id, busy?, busyRefused?}; `solve` {id, busy?,
/// busyRefused?}; `pick` {id, strategy}; `adjust` {id}; `finish` {id, activate}; `close` {id}. The device calendar's
/// busy times come from Android as `busy`: {day: [[startMin, endMin]]}, or `busyRefused` when access was refused.
/// `equipmentProfiles` and `painReports` (Android's stored settings) may come with any op that solves.
///
/// Analysis migration required: no.
@MainActor
enum CoreStudioBuilder {
    /// One builder per open builder sheet, by id.
    static var builders: [String: StudioBuilderState] = [:]

    static func run(_ op: String, _ args: [String: Any], studio: StudioController,
                    host: CoreStudio.Host) async -> String? {
        if op == "studio.builder.open" { return await open(args, studio: studio, host: host) }
        guard op.hasPrefix("studio.builder.") else { return nil }
        guard let id = args["id"] as? String, var b = builders[id] else { return CoreStudio.error("builder") }
        switch op {
        case "studio.builder.page":
            break
        case "studio.builder.set":
            apply(args["set"] as? [String: Any] ?? [:], to: &b, studio: studio)
            builders[id] = b
        case "studio.builder.next", "studio.builder.back":
            let work = b.go(op.hasSuffix("next") ? 1 : -1, profile: studio.profile)
            builders[id] = b
            await perform(work, id: id, args: args, studio: studio, host: host)
        case "studio.builder.solve":
            await solve(id, args: args, studio: studio, host: host)
        case "studio.builder.pick":
            guard let kind = StudioStrategy.Kind(rawValue: args["strategy"] as? String ?? "") else {
                return CoreStudio.error("strategy")
            }
            b.pick(kind)
            builders[id] = b
            // The iPhone runs the forecast again whenever the chosen way changes.
            if let plan = b.candidate(studio.candidates)?.plan { studio.simulate(plan) }
        case "studio.builder.adjust":
            b.adjust()
            builders[id] = b
        case "studio.builder.sessionSave":
            // A session of the review's first week saved from its sheet (the iPhone's `onSave` of the review card).
            guard let sessionId = args["sessionId"] as? String,
                  let session = CoreStudio.decode(StudioSession.self, args["session"]) else {
                return CoreStudio.error("args")
            }
            let swaps = (args["swaps"] as? [[String: Any]] ?? []).compactMap { s -> (String, StudioSwapChoice)? in
                guard let entry = s["entryId"] as? String, let exercise = s["exerciseId"] as? String else { return nil }
                return (entry, StudioSwapChoice(exerciseId: exercise, scope: .wholePlan,
                                                neverAgain: (s["neverAgain"] as? Bool) ?? false))
            }
            let likes = args["likes"] as? [String] ?? []
            let limits = host.limits
            b.saveReviewedSession(session, sessionId: sessionId, swaps: swaps, likes: likes,
                                  catalogue: studio.exercises, now: Int(Date().timeIntervalSince1970)) {
                studio.validated($0, limits: limits)
            }
            builders[id] = b
        case "studio.builder.sessionRemove":
            guard let sessionId = args["sessionId"] as? String else { return CoreStudio.error("args") }
            let limits = host.limits
            b.removeReviewedSession(sessionId: sessionId, now: Int(Date().timeIntervalSince1970)) {
                studio.validated($0, limits: limits)
            }
            builders[id] = b
        case "studio.builder.finish":
            guard let plan = b.finishedPlan else { return CoreStudio.error("plan") }
            if (args["activate"] as? Bool) == true { await studio.activate(plan, repo: host) }
            else { await studio.saveDraft(plan, repo: host) }
            builders[id] = nil
            return CoreStudio.object(["finished": true, "state": jsonObject(CoreStudio.state(studio, host: host)) as Any])
        case "studio.builder.close":
            builders[id] = nil
            return CoreStudio.object(["closed": true])
        default:
            return CoreStudio.error("unknownOp")
        }
        return page(id, studio: studio, host: host)
    }

    // MARK: Opening

    private static func open(_ args: [String: Any], studio: StudioController, host: CoreStudio.Host) async -> String {
        // The Training tab loads the controller before the builder opens; a builder opened first loads it the same way.
        await host.loadGuidance()
        if !studio.loaded {
            await studio.load(repo: host)
            await studio.loadAgeLess(repo: host,
                                     age: ExactAge.years(dateOfBirthMillis: (args["dobMillis"] as? NSNumber)?.doubleValue,
                                                         fallback: Double((args["age"] as? NSNumber)?.intValue ?? 0)),
                                     sexValue: args["sex"] as? String ?? "")
        }
        await studio.loadFeedback(repo: host)
        let system = (args["system"] as? String).flatMap { id in StudioSystems.all.first { $0.id == id } }
        var b = StudioBuilderState(system: system, quick: (args["quick"] as? Bool) ?? false,
                                   fromAgeLess: (args["fromAgeLess"] as? Bool) ?? false, fromRace: (args["fromRace"] as? Bool) ?? false,
                                   weekStart: CoreTrainingWeek.weekStart(args))
        let tags = await CoreGoalHost.with(host.reader.store) {
            Set(CoachGoalStore.shared.goals.flatMap(\.motivationTags))
        }
        b.open(experience: studio.profile.experience, motivationTags: tags, today: studio.today,
               priorities: OnboardingPriorities.load(),
               after: args["afterFirst"] as? Bool == true ? studio.active : nil)
        b.hasEatingPlan = DietPlan.decode(dietPlan(args)) != nil
        b.hasWeight = await host.studioLatestWeightKg() != nil
        let id = UUID().uuidString
        builders[id] = b
        return page(id, studio: studio, host: host)
    }

    /// Android keeps its eating plan in its own preferences and passes it; without it, the core's mirror.
    static func dietPlan(_ args: [String: Any]) -> String? {
        (args["dietPlan"] as? String) ?? UserDefaults.standard.string(forKey: DietPlan.storageKey)
    }

    // MARK: Engine

    private static func perform(_ work: StudioBuilderWork, id: String, args: [String: Any], studio: StudioController,
                                host: CoreStudio.Host) async {
        switch work {
        case .solve: await solve(id, args: args, studio: studio, host: host)
        case .review: review(id, studio: studio, host: host)
        case .solveAndReview:
            await solve(id, args: args, studio: studio, host: host)
            review(id, studio: studio, host: host)
        case .none: break
        }
    }

    private static func solve(_ id: String, args: [String: Any], studio: StudioController,
                              host: CoreStudio.Host) async {
        guard var b = builders[id] else { return }
        if b.availability.usesCalendar {
            if (args["busyRefused"] as? Bool) == true { b.calendarRead(nil) }
            else if let raw = args["busy"] as? [String: Any] { b.calendarRead(busy(raw)) }
        }
        builders[id] = b
        let request = b.request(profile: studio.profile, limits: host.limits, today: studio.today, age: studio.age,
                                preferred: studio.feedback.preferred,
                                equipmentProfiles: (args["equipmentProfiles"] as? String)
                                    ?? UserDefaults.standard.string(forKey: EquipmentProfiles.settingsKey),
                                painReports: (args["painReports"] as? String)
                                    ?? UserDefaults.standard.string(forKey: ExerciseSwap.settingsKey))
        await studio.solve(request)
        guard var now = builders[id] else { return }
        await studio.loadRaceTimes(goals: now.goals.goals, setup: now.setup, repo: host)
        if let plan = now.solved(studio.candidates) { studio.simulate(plan) }
        builders[id] = now
    }

    private static func review(_ id: String, studio: StudioController, host: CoreStudio.Host) {
        guard var b = builders[id] else { return }
        let limits = host.limits
        b.review(studio.candidates, today: studio.today, catalogue: studio.exercises) { studio.validated($0, limits: limits) }
        builders[id] = b
    }

    /// `{day: [[start, end]]}` as the request's busy ranges; a backwards range is dropped.
    static func busy(_ raw: [String: Any]) -> [String: [ClosedRange<Int>]] {
        var out: [String: [ClosedRange<Int>]] = [:]
        for (day, value) in raw {
            let ranges = (value as? [Any] ?? []).compactMap { item -> ClosedRange<Int>? in
                guard let pair = item as? [Any], pair.count == 2,
                      let a = (pair[0] as? NSNumber)?.intValue, let z = (pair[1] as? NSNumber)?.intValue, a <= z else { return nil }
                return a...z
            }
            if !ranges.isEmpty { out[day] = ranges }
        }
        return out
    }

    // MARK: Changes

    private static func int(_ v: Any?) -> Int? { (v as? NSNumber)?.intValue }
    private static func bool(_ v: Any?) -> Bool? { (v as? NSNumber)?.boolValue }
    private static func weekday(_ v: Any?) -> TrainingWeekday? { int(v).flatMap(TrainingWeekday.init(rawValue:)) }

    /// The wearer's changes on a card, each a field of `set`; NSNull clears an optional.
    static func apply(_ set: [String: Any], to b: inout StudioBuilderState, studio: StudioController) {
        for (key, value) in set {
            switch key {
            // Goals card
            case "addsStrength": b.setup.addsStrength = bool(value)
            case "addsBalance": b.setup.addsBalance = bool(value)
            case "quickDays": if let n = int(value) { b.quickDays = n }
            case "quickMinutes": if let n = int(value) { b.quickMinutes = n }
            case "quickPlace": if let p = PlanIntent.Place(rawValue: value as? String ?? "") { b.quickPlace = p }
            // Why card
            case "motive":
                if let m = StudioMotive(rawValue: value as? String ?? "") { StudioMotiveLogic.toggle(m, in: &b.motives) }
            case "ownWhy": b.ownWhy = StudioMotiveLogic.clipped(value as? String ?? "")
            // Week card
            case "dayMinutes", "dayStart", "dayDouble":
                guard let d = value as? [String: Any], let w = weekday(d["weekday"]) else { continue }
                StudioWeekCardLogic.update(w, in: &b.availability) { day in
                    switch key {
                    case "dayMinutes": day.minutes = int(d["minutes"]) ?? day.minutes
                    case "dayStart": day.preferredStart = int(d["minutes"])
                    default: day.allowsDouble = bool(d["on"]) ?? day.allowsDouble
                    }
                }
            case "usesCalendar": b.availability.usesCalendar = bool(value) ?? false
            case "fixedAdd":
                guard let d = value as? [String: Any], let w = weekday(d["weekday"]),
                      StudioFixedSessionsLogic.canAdd(d["title"] as? String ?? "") else { continue }
                StudioFixedSessionsLogic.add(title: d["title"] as? String ?? "",
                                             family: PlannedDay.Family(rawValue: d["family"] as? String ?? "") ?? .other,
                                             weekday: w, minutes: int(d["minutes"]) ?? 60, hard: bool(d["hard"]) ?? false,
                                             to: &b.availability)
            case "fixedDelete":
                StudioFixedSessionsLogic.delete((value as? [Any] ?? []).compactMap { $0 as? String }, from: &b.availability)
            // Body card
            case "place": if let p = PlanIntent.Place(rawValue: value as? String ?? "") { b.setup.place = p }
            case "experience":
                if let e = TrainingExperience(rawValue: value as? String ?? "") { b.setup.experience = e }
            case "longestRun": b.setup.statedLongestRunMinutes = int(value)
            case "weeklyMinutes":
                // A usual week of one sport: `{family, minutes}`, minutes null for none.
                guard let d = value as? [String: Any], let f = PlannedDay.Family(rawValue: d["family"] as? String ?? "") else { continue }
                b.stateWeekly(f, int(d["minutes"]), profile: studio.profile, today: studio.today)
            case "criticalPower": b.setup.statedCriticalPowerW = int(value)
            case "poolLength": b.setup.poolLengthM = int(value)
            case "swim400": b.setup.statedSwim400S = int(value)
            case "swim200": b.setup.statedSwim200S = int(value)
            case "want":
                // An exercise the wearer asks for by hand: `{exercise: id, on: Bool}`.
                if let d = value as? [String: Any], let id = d["exercise"] as? String {
                    b.want(id, bool(d["on"]) ?? false)
                }
            case "spare":
                guard let d = value as? [String: Any], let part = BodyCare.Part(rawValue: d["part"] as? String ?? "") else { continue }
                b.spare(part, bool(d["on"]) ?? false)
            case "strength":
                if let prefs = CoreStudio.decode(StudioStrengthPrefs.self, value) { b.setup.strength = prefs }
            case "eating": b.setup.eating = PlanIntake.EatingGoal(rawValue: value as? String ?? "")
            case "detailed": b.setup.detailed = bool(value) ?? false
            // Strategy card
            case "begins": if let begin = StudioBegin(rawValue: value as? String ?? "") { b.begins = begin }
            case "comparing": b.comparing = bool(value) ?? false
            default: continue
            }
        }
    }

    // MARK: The page

    static func jsonObject(_ text: String) -> Any? {
        text.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) }
    }

    static func page(_ id: String, studio: StudioController, host: CoreStudio.Host) -> String {
        guard let b = builders[id] else { return CoreStudio.error("builder") }
        let candidates = studio.candidates
        var out: [String: Any] = [
            "id": id, "card": b.card.key, "step": b.progress.step, "steps": b.progress.of,
            "title": b.title, "showsTitle": b.showsTitle, "canAdvance": b.canAdvance(candidates: candidates),
            "nextHint": b.nextHint ?? NSNull(),
            "isQuick": b.isQuick, "solving": studio.solving,
        ]
        // Android reads the device calendar before Next while the week uses it, as the iPhone does inside its solve;
        // the core only reads the busy times when that step solves.
        if b.availability.usesCalendar {
            out["calendar"] = ["from": b.startDay(today: studio.today), "days": StudioBuilderState.calendarDays]
        }
        out["preview"] = StudioBuilderPreview.make(b, today: studio.today, raceTimes: studio.raceTimes).flatMap { CoreStudio.encode($0) }
        switch b.card {
        case .goals: out["goals"] = goalsCard(b, studio: studio)
        case .why: out["why"] = whyCard(b)
        case .week: out["week"] = weekCard(b)
        case .body: out["body"] = bodyCard(b, studio: studio, host: host)
        case .strategy: out["strategy"] = strategyCard(b, studio: studio, host: host)
        case .review: out["review"] = reviewCard(b, studio: studio, host: host)
        }
        return CoreStudio.object(out)
    }

    private static func goalsCard(_ b: StudioBuilderState, studio: StudioController) -> [String: Any] {
        var out: [String: Any] = [
            "stack": CoreStudioGoals.stack(b.goals),
            "strengthOffer": ["shown": b.offersStrength, "tint": StudioKind.tint(.strength).token,
                              "answer": b.setup.addsStrength as Any],
            "balanceOffer": ["shown": b.offersBalance(age: studio.age), "tint": StudioKind.tint(.mobility).token,
                             "answer": b.setup.addsBalance as Any],
        ]
        if b.isQuick {
            out["quick"] = ["days": b.quickDays, "minutes": b.quickMinutes, "place": b.quickPlace.rawValue,
                            "dayOptions": StudioBuilderState.quickDayOptions,
                            "minuteOptions": StudioBuilderState.quickMinuteOptions]
        }
        return out
    }

    private static func whyCard(_ b: StudioBuilderState) -> [String: Any] {
        let full = StudioMotiveLogic.full(b.motives)
        return [
            "groups": StudioMotive.Group.allCases.map { group -> [String: Any] in
                ["title": StudioMotiveText.group(group),
                 "motives": StudioMotive.allCases.filter { $0.group == group }.map { m -> [String: Any] in
                     let picked = b.motives.contains(m)
                     return ["key": m.rawValue, "title": StudioMotiveText.title(m), "picked": picked,
                             "disabled": !picked && full]
                 }]
            },
            "ownWhy": b.ownWhy, "maxOwnWhy": StudioMotive.maxOwnWhy,
        ]
    }

    private static func weekCard(_ b: StudioBuilderState) -> [String: Any] {
        let a = b.availability
        return [
            "total": StudioWeekCardLogic.total(a), "presets": StudioWeekCardLogic.presets,
            "days": StudioWeekCardLogic.order(b.weekStart).map { w -> [String: Any] in
                let day = StudioWeekCardLogic.day(w, in: a)
                return ["weekday": w.rawValue, "name": StudioWeekdayText.name(w), "minutes": day.minutes,
                        "offPreset": !StudioWeekCardLogic.presets.contains(day.minutes),
                        "start": day.preferredStart ?? StudioWeekCardLogic.defaultStart, "double": day.allowsDouble]
            },
            "usesCalendar": a.usesCalendar,
            "fixedTint": StudioKind.tint(.other).token,
            "fixedLine": a.fixed.isEmpty ? NSNull() : a.fixed.map(\.title).joined(separator: ", ") as Any,
            "fixed": a.fixed.map { s -> [String: Any] in
                ["id": s.id, "title": s.title, "symbol": StudioKind.symbol(s.family), "tint": StudioKind.tint(s.family).token,
                 "weekday": StudioWeekdayText.name(s.weekday), "minutes": s.minutes,
                 "deletable": StudioFixedSessionsLogic.deletable(s)]
            },
            "families": StudioFixedSessionsLogic.families.map { ["key": $0.rawValue, "name": StudioKind.name($0)] },
            "weekdays": TrainingWeekday.allCases.map { ["weekday": $0.rawValue, "name": StudioWeekdayText.name($0)] },
            "minutesRange": [StudioFixedSessionsLogic.minutesRange.lowerBound, StudioFixedSessionsLogic.minutesRange.upperBound,
                             StudioFixedSessionsLogic.minutesStep],
        ]
    }

    private static func minuteSecond(_ s: Int) -> String {
        Duration.seconds(s).formatted(.time(pattern: .minuteSecond))
    }

    private static func bodyCard(_ b: StudioBuilderState, studio: StudioController, host: CoreStudio.Host) -> [String: Any] {
        let s = b.setup
        var out: [String: Any] = [
            "place": s.place.rawValue, "experience": s.experience.rawValue,
            "belowSystem": b.belowSystemExperience,
            "spare": BodyCare.Part.allCases.map { ["part": $0.rawValue, "name": TrainingFlagshipText.part($0),
                                                   "on": s.spare.contains($0)] },
            "health": StudioBuilderState.healthText(host.limits),
            "food": b.foodLine as Any,
            "detailed": s.detailed,
        ]
        if !b.weeklySports.isEmpty {
            out["usualWeek"] = [
                "caption": b.weeklyCaption(profile: studio.profile),
                "sports": b.weeklySports.map { f -> [String: Any] in
                    ["family": f.rawValue, "name": StudioKind.name(f),
                     "minutes": b.weeklyAmount(f, profile: studio.profile) as Any,
                     "recorded": StudioBuilderState.recordedWeek(f, profile: studio.profile) != nil,
                     "options": b.weeklyOptions(f, profile: studio.profile).map {
                         ["minutes": $0, "label": StudioWeekCardLogic.hoursAndMinutes($0)] as [String: Any]
                     }]
                },
            ]
        }
        if b.needsRunningStart(profile: studio.profile) {
            out["running"] = ["longest": s.statedLongestRunMinutes as Any,
                              "longestOptions": StudioBuilderState.longestRunOptions]
        }
        if b.ridesInPlan {
            out["cycling"] = ["power": s.statedCriticalPowerW as Any, "options": StudioBuilderState.powerOptions]
        }
        if b.swimsInPlan {
            out["swimming"] = [
                "learned": StudioBuilderState.learnedSwimPace(studio.profile) as Any,
                "pool": s.poolLengthM as Any, "t400": s.statedSwim400S as Any, "t200": s.statedSwim200S as Any,
                "options400": StudioBuilderState.swim400Options.map { ["seconds": $0, "label": minuteSecond($0)] as [String: Any] },
                "options200": StudioBuilderState.swim200Options.map { ["seconds": $0, "label": minuteSecond($0)] as [String: Any] },
            ]
        }
        if b.trainsStrength {
            out["strength"] = ["prefs": CoreStudio.encode(b.strengthPrefs) as Any,
                               "recommended": CoreStudio.encode(b.recommendedStrength) as Any, "detailed": s.detailed,
                               "wanted": s.wanted.map { ["id": $0, "name": studio.exerciseName($0)] }]
        }
        if !b.hasEatingPlan {
            let suggested = StudioSetup.suggestedEating(b.goals)
            out["eating"] = [
                "eating": s.eating?.rawValue as Any, "hasWeight": b.hasWeight,
                "goals": PlanIntake.EatingGoal.allCases.map { ["key": $0.rawValue, "title": PlanBoardText.eating($0),
                                                               "symbol": PlanBoardText.symbol($0)] },
                "notNow": PlanBoardText.notNow, "suggested": suggested.rawValue,
                "suggestion": PlanBoardText.eatingSuggestion(PlanBoardText.eating(suggested)),
                "suggestionSymbol": PlanBoardText.symbol(suggested),
            ]
        }
        return out
    }

    private static func strategyCard(_ b: StudioBuilderState, studio: StudioController,
                                     host: CoreStudio.Host) -> [String: Any] {
        let candidates = studio.candidates
        if studio.solving { return ["solving": true] }
        if candidates.isEmpty { return ["empty": true, "stop": host.limits.stop] }
        let goals = b.goals.goals
        var out: [String: Any] = ["compareShown": candidates.count > 1, "comparing": b.comparing]
        if let candidate = b.candidate(candidates) {
            out["hero"] = hero(candidate, goals: goals, recommended: b.isRecommended(candidates))
            out["conflicts"] = candidate.conflicts.map { StudioConflictText.sentence($0, goals: goals) }
            if let forecast = studio.forecast {
                out["forecast"] = chart(forecast, eventDay: b.goals.anchorEvent(today: studio.today)?.dueDay)
            }
        }
        if b.comparing {
            var gains: [StudioStrategy.Kind: StudioAgeLess.Gain] = [:]
            for c in candidates { if gains[c.strategy] == nil, let g = studio.ageLess(c.plan) { gains[c.strategy] = g } }
            out["grid"] = grid(candidates, goals: goals, chosen: b.chosen, ageLess: gains)
            if studio.ageLessStart != nil { out["footnote"] = StudioAgeLessText.footnote }
        }
        return out
    }

    /// `StudioStrategyHero`.
    static func hero(_ candidate: StudioCandidate, goals: [StudioGoal], recommended: Bool) -> [String: Any] {
        [
            "photo": goals.first.map(StudioGoalText.photo) ?? "goalPhoto_fitness",
            "title": StudioStrategyLogic.heroTitle(candidate, goals: goals, recommended: recommended),
            "figures": [["value": StudioStrategyText.duration(candidate.weeklyMinutes),
                         "label": String(localized: "studio.hero.perWeek", defaultValue: "per week")],
                        ["value": "\(StudioStrategyLogic.sessionCount(candidate))",
                         "label": String(localized: "studio.hero.sessions", defaultValue: "sessions")]],
            "reason": StudioStrategyText.heroReason(candidate, leading: goals.first.map(StudioGoalText.title)) as Any,
            "goals": goals.map { g -> [String: Any] in
                let coverage = StudioStrategyLogic.coverage(candidate, g.id)
                return ["symbol": StudioGoalText.symbol(g), "tint": StudioGoalText.tint(g).token,
                        "title": StudioGoalText.title(g), "coverage": coverage,
                        "word": StudioGoalText.coverageWord(coverage)]
            },
        ]
    }

    /// `StudioStrategyGrid`: a column per way, a row per goal, the AgeLess row when there is one.
    static func grid(_ candidates: [StudioCandidate], goals: [StudioGoal], chosen: StudioStrategy.Kind,
                     ageLess: [StudioStrategy.Kind: StudioAgeLess.Gain]) -> [String: Any] {
        [
            "columns": candidates.map { c -> [String: Any] in
                ["strategy": c.strategy.rawValue, "name": StudioStrategyText.name(c.strategy), "chosen": c.strategy == chosen,
                 "hours": StudioStrategyText.hours(c.weeklyMinutes), "sessions": StudioStrategyLogic.sessionCount(c),
                 "givesUp": StudioStrategyLogic.givesUp(c, candidates: candidates, goals: goals) as Any,
                 "ageLess": ageLess[c.strategy].map(StudioAgeLessText.cell) as Any]
            },
            "rows": goals.map { g -> [String: Any] in
                ["title": StudioGoalText.title(g), "symbol": StudioGoalText.symbol(g), "tint": StudioGoalText.tint(g).token,
                 "cells": candidates.map { c -> [String: Any] in
                     let coverage = StudioStrategyLogic.coverage(c, g.id)
                     return ["coverage": coverage, "word": StudioGoalText.coverageWord(coverage)]
                 }]
            },
            "ageLess": !ageLess.isEmpty,
        ]
    }

    /// `StudioForecastChart`: the drawn days as `{day, form}`, the zone marks with their names, the event and the
    /// spoken summary, all from the shared `StudioForecastChartModel`.
    static func chart(_ forecast: StudioForecast, eventDay: String?) -> [String: Any] {
        let model = StudioForecastChartModel(forecast: forecast, eventDay: eventDay)
        func points(_ p: [StudioForecastChartModel.Point]) -> [[String: Any]] {
            p.map { ["day": $0.day, "form": $0.form, "planned": $0.planned] }
        }
        let all = model.points
        var out: [String: Any] = [
            "first": all.map(\.day).min() as Any, "last": all.map(\.day).max() as Any,
            "trend": points(model.trend), "drawn": points(model.drawn),
            "valleys": forecast.valleys.filter { StudioDay.weekday($0) != nil },
            "zones": model.zoneMarks.map { ["y": $0, "name": StudioForecastChartModel.zoneName($0)] },
            "summary": model.summary,
        ]
        if let eventDay, StudioDay.weekday(eventDay) != nil {
            out["event"] = ["day": eventDay, "word": model.eventWord as Any]
        }
        return out
    }

    /// `StudioBeginPicker`: the two starts and which one is chosen.
    static func begin(_ begins: StudioBegin, later: StudioPlan, plan: StudioPlan) -> [String: Any] {
        ["title": StudioBeginLogic.title, "chosen": begins.rawValue, "line": StudioBeginLogic.line(plan) as Any,
         "options": [["key": StudioBegin.today.rawValue, "label": String(localized: "Today")],
                     ["key": StudioBegin.week.rawValue, "label": StudioBeginLogic.laterLabel(later)]]]
    }

    private static func reviewCard(_ b: StudioBuilderState, studio: StudioController, host: CoreStudio.Host) -> [String: Any] {
        guard let checked = b.checked else { return [:] }
        let plan = checked.plan
        var out: [String: Any] = [
            "hero": CoreStudioKit.planHero(plan, currentWeek: nil, showsWeekTime: true),
            "days": StudioBeginLogic.days(plan, today: studio.today).map { entry -> [String: Any] in
                let day = entry.day
                // The board's day shape (`CoreStudioPlan.boardDays`); nothing moves on the review.
                return ["day": day, "weekday": StudioDateText.weekday(day), "numericDay": StudioDateText.numericDay(day),
                        "movable": false,
                        "sessions": entry.sessions.map { session -> [String: Any] in
                            ["id": session.id, "title": StudioSessionText.title(session),
                             "card": CoreStudioKit.sessionCard(session, studio: studio),
                             "session": CoreStudio.encode(session) as Any]
                        }]
            },
            "adjusted": b.adjusted.map { StudioFindingText.sentence($0, goals: b.goals.goals) },
            "plan": CoreStudio.encode(plan) as Any,
            // What a session's sheet needs to change the exercises before the plan starts (`StudioSessionSheet`).
            "setup": CoreStudio.encode(plan.setup) as Any, "detailed": plan.setup.detailed,
            "hasStrength": plan.week(0).contains { if case .strength = $0.content { return true } else { return false } },
            "audit": CoreStudio.encode(studio.audit(plan, limits: host.limits)) as Any,
            "today": studio.today,
            "experience": studio.profile.experience.rawValue,
        ]
        if b.offersToday, let later = b.reviews[.week]?.plan { out["begin"] = begin(b.begins, later: later, plan: plan) }
        if b.isQuick {
            out["reveal"] = b.revealLine
            out["season"] = CoreStudioKit.seasonWeeks(StudioSeasonWeek.weeks(of: plan))
        }
        return out
    }
}
