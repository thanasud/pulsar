import Foundation
import StrandAnalytics
import StrandCore
import StrandTraining
import WhoopStore

/// The Training Studio's `studio.goals.*` pages on Android (see `CoreStudio` and
/// `docs/fork/android/STUDIO-PARITY.md`): iOS `StudioGoalStackView`, `StudioConflictSheet` and
/// `StudioGoalDetailSheet`, on the goals of an open builder (`CoreStudioBuilder.builders`). The rules are the shared
/// ones (`StudioGoalStackLogic`, `StudioGoalDetailLogic`, StudioBuilderLogic.swift).
///
/// Ops, each with the builder's `id`: `tap` {tile} answers the builder page and `openDetails` (a goal id) when the
/// added goal's details open; `move` {from, to}; `remove` {goalId}; `detail` {goalId} answers the details sheet;
/// `edit` {sheet, change} answers the sheet with one change made; `save` {sheet} saves it into the builder and answers
/// the builder page. A sheet travels as `{goal, played, matches, playedMinutes, raceDay, hasTime, hours, minutes}`,
/// the goal as the shared Codable.
///
/// Analysis migration required: no.
@MainActor
enum CoreStudioGoals {
    static func run(_ op: String, _ args: [String: Any], studio: StudioController,
                    host: CoreStudio.Host) async -> String? {
        guard op.hasPrefix("studio.goals.") else { return nil }
        guard let id = args["id"] as? String, var b = CoreStudioBuilder.builders[id] else {
            return CoreStudio.error("builder")
        }
        switch op {
        case "studio.goals.tap":
            guard let index = (args["tile"] as? NSNumber)?.intValue, StudioGoal.tiles.indices.contains(index) else {
                return CoreStudio.error("tile")
            }
            let opened = StudioGoalStackLogic.tap(StudioGoal.tiles[index], stack: &b.goals, quick: b.isQuick)
            b.dropPlayedDaysOfRemovedGoals()
            CoreStudioBuilder.builders[id] = b
            return withOpen(CoreStudioBuilder.page(id, studio: studio, host: host), opened?.id)
        case "studio.goals.move":
            guard let from = (args["from"] as? NSNumber)?.intValue, let to = (args["to"] as? NSNumber)?.intValue else {
                return CoreStudio.error("move")
            }
            StudioGoalStackLogic.move(&b.goals, from: from, to: to)
            CoreStudioBuilder.builders[id] = b
        case "studio.goals.remove":
            b.goals.remove(id: args["goalId"] as? String ?? "")
            b.dropPlayedDaysOfRemovedGoals()
            CoreStudioBuilder.builders[id] = b
        case "studio.goals.detail":
            guard let goal = b.goals.goals.first(where: { $0.id == args["goalId"] as? String }) else {
                return CoreStudio.error("goal")
            }
            let opened = StudioGoalDetailLogic.opened(goal)
            let time = StudioGoalDetailLogic.targetTime(goal)
            let sheet = Sheet(goal: opened, played: b.playedDays(goal.id), matches: b.availability.matchDays(goal.id),
                              playedMinutes: b.playedMinutes(goal.id), raceDay: StudioGoalDetailLogic.raceDay(goal),
                              hasTime: time.on, hours: time.hours, minutes: time.minutes)
            return await detail(sheet, args: args, studio: studio, host: host)
        case "studio.goals.edit":
            guard var sheet = Sheet(args["sheet"]) else { return CoreStudio.error("sheet") }
            edit(&sheet, args["change"] as? [String: Any] ?? [:])
            return await detail(sheet, args: args, studio: studio, host: host)
        case "studio.goals.save":
            guard let sheet = Sheet(args["sheet"]) else { return CoreStudio.error("sheet") }
            let saved = StudioGoalDetailLogic.finished(sheet.goal, raceDay: sheet.raceDay, hasTime: sheet.hasTime,
                                                       hours: sheet.hours, minutes: sheet.minutes)
            b.saveGoal(saved, days: sheet.played, minutes: sheet.playedMinutes, matches: sheet.matches.intersection(sheet.played))
            CoreStudioBuilder.builders[id] = b
        default:
            return CoreStudio.error("unknownOp")
        }
        return CoreStudioBuilder.page(id, studio: studio, host: host)
    }

    private static func withOpen(_ page: String, _ goalId: String?) -> String {
        guard let goalId, var object = CoreStudioBuilder.jsonObject(page) as? [String: Any] else { return page }
        object["openDetails"] = goalId
        return CoreStudio.object(object)
    }

    // MARK: The stack

    /// `StudioGoalStackView`: the tiles, the picked goals in rank order, and the first conflict with its reason.
    static func stack(_ stack: StudioGoalStack) -> [String: Any] {
        let full = StudioGoalStackLogic.full(stack)
        var out: [String: Any] = [
            "tiles": StudioGoal.tiles.enumerated().map { index, t -> [String: Any] in
                let sample = StudioGoal(kind: t.kind, family: t.family)
                let count = StudioGoalStackLogic.count(t, in: stack)
                return ["index": index, "title": StudioGoalText.tileTitle(t), "photo": StudioGoalText.photo(t),
                        "symbol": StudioGoalText.symbol(sample), "tint": StudioGoalText.tint(sample).token,
                        "rank": StudioGoalStackLogic.rank(t, in: stack) as Any, "count": count,
                        "toggles": t.toggles, "disabled": full && count == 0]
            },
            "picked": stack.goals.enumerated().map { index, g -> [String: Any] in
                ["id": g.id, "rank": index + 1, "title": StudioGoalText.title(g), "symbol": StudioGoalText.symbol(g),
                 "tint": StudioGoalText.tint(g).token, "detail": StudioGoalNeeds.detailLine(g) as Any,
                 "hasDetails": StudioGoalNeeds.details(g.kind)]
            },
        ]
        if let conflict = stack.intrinsicConflicts().first {
            out["conflict"] = ["sentence": StudioConflictText.sentence(conflict, goals: stack.goals),
                               "why": StudioConflictText.why(conflict.code)]
        }
        return out
    }

    // MARK: The details sheet

    /// What the details sheet holds while it is open.
    @MainActor
    struct Sheet {
        var goal: StudioGoal
        var played: Set<TrainingWeekday>
        var matches: Set<TrainingWeekday>
        var playedMinutes: Int
        var raceDay: String
        var hasTime: Bool
        var hours: Int
        var minutes: Int

        init(goal: StudioGoal, played: Set<TrainingWeekday>, matches: Set<TrainingWeekday>, playedMinutes: Int,
             raceDay: String, hasTime: Bool, hours: Int, minutes: Int) {
            self.goal = goal; self.played = played; self.matches = matches; self.playedMinutes = playedMinutes
            self.raceDay = raceDay; self.hasTime = hasTime; self.hours = hours; self.minutes = minutes
        }

        init?(_ raw: Any?) {
            guard let d = raw as? [String: Any], let goal = CoreStudio.decode(StudioGoal.self, d["goal"]) else { return nil }
            func days(_ key: String) -> Set<TrainingWeekday> {
                Set((d[key] as? [Any] ?? []).compactMap { ($0 as? NSNumber).flatMap { TrainingWeekday(rawValue: $0.intValue) } })
            }
            self.init(goal: goal, played: days("played"), matches: days("matches"),
                      playedMinutes: (d["playedMinutes"] as? NSNumber)?.intValue ?? StudioAvailability.defaultSportMinutes,
                      raceDay: d["raceDay"] as? String ?? StudioGoalDetailLogic.raceDay(goal),
                      hasTime: (d["hasTime"] as? Bool) ?? false, hours: (d["hours"] as? NSNumber)?.intValue ?? 0,
                      minutes: (d["minutes"] as? NSNumber)?.intValue ?? 50)
        }

        var json: [String: Any] {
            ["goal": CoreStudio.encode(goal) as Any, "played": played.map(\.rawValue).sorted(),
             "matches": matches.map(\.rawValue).sorted(), "playedMinutes": playedMinutes, "raceDay": raceDay,
             "hasTime": hasTime, "hours": hours, "minutes": minutes]
        }
    }

    /// One change on the sheet, through the shared rules (three lifts at most, matches only on played days, ...).
    static func edit(_ s: inout Sheet, _ change: [String: Any]) {
        func int(_ k: String) -> Int? { (change[k] as? NSNumber)?.intValue }
        for (key, value) in change {
            switch key {
            case "distance": if let m = (value as? NSNumber)?.doubleValue { s.goal.distanceM = m }
            case "family": if let f = PlannedDay.Family(rawValue: value as? String ?? "") { StudioGoalDetailLogic.setFamily(&s.goal, f) }
            case "format":
                if let f = StudioMultisport.Format(rawValue: value as? String ?? "") { StudioGoalDetailLogic.setFormat(&s.goal, f) }
            case "weakSide": StudioGoalDetailLogic.setWeakSide(&s.goal, PlannedDay.Family(rawValue: value as? String ?? ""))
            case "openWater": s.goal.openWater = (value as? Bool) == true ? true : nil
            case "tier": if let t = StudioGoal.EventTier(rawValue: value as? String ?? "") { s.goal.tier = t }
            case "raceDay": if let d = value as? String, StudioDay.weekday(d) != nil { s.raceDay = d }
            case "hasTime": s.hasTime = (value as? Bool) ?? false
            case "hours": if let h = int(key) { s.hours = min(max(0, h), 9) }
            case "minutes": if let m = int(key) { s.minutes = min(max(0, m), 59) }
            case "lift":
                guard let d = value as? [String: Any], let id = d["id"] as? String else { continue }
                StudioGoalDetailLogic.setLift(&s.goal, id, (d["on"] as? Bool) ?? false)
            case "region":
                guard let d = value as? [String: Any], let r = TrainingBodyRegion(rawValue: d["region"] as? String ?? "") else { continue }
                StudioGoalDetailLogic.setRegion(&s.goal, r, (d["on"] as? Bool) ?? false)
            case "sport": if let sp = StudioGoal.Sport(rawValue: value as? String ?? "") { s.goal.sport = sp }
            case "played":
                if let w = int(key).flatMap(TrainingWeekday.init(rawValue:)) {
                    StudioGoalDetailLogic.togglePlayed(w, played: &s.played, matches: &s.matches)
                }
            case "match":
                if let w = int(key).flatMap(TrainingWeekday.init(rawValue:)) {
                    StudioGoalDetailLogic.toggleMatch(w, matches: &s.matches)
                }
            case "playedMinutes":
                if let m = int(key) {
                    let r = StudioGoalDetailLogic.playedMinutesRange
                    s.playedMinutes = min(max(r.lowerBound, m), r.upperBound)
                }
            case "season": StudioGoalDetailLogic.setSeason(&s.goal, (value as? Bool) ?? false)
            case "seasonStart": if let d = value as? String, StudioDay.weekday(d) != nil { s.goal.seasonStart = d }
            case "seasonEnd": if let d = value as? String, StudioDay.weekday(d) != nil { s.goal.seasonEnd = d }
            default: continue
            }
        }
    }

    /// `StudioGoalDetailSheet`: the sheet and everything its kind shows.
    private static func detail(_ s: Sheet, args: [String: Any], studio: StudioController,
                               host: CoreStudio.Host) async -> String {
        let g = s.goal
        var out: [String: Any] = ["sheet": s.json, "title": StudioGoalText.title(g), "kind": g.kind.rawValue]
        switch g.kind {
        case .race:
            if let m = g.multisport {
                out["multisport"] = [
                    "header": StudioMultisportText.tile, "format": m.format.rawValue, "legs": StudioMultisportText.legs(m.format),
                    "weakSide": m.weakLeg?.rawValue ?? "", "shares": StudioMultisportText.shares(m),
                    "formats": StudioMultisport.Format.allCases.map { ["key": $0.rawValue, "name": StudioMultisportText.name($0)] },
                    "sides": m.format.families.map { ["key": $0.rawValue, "name": StudioKind.name($0)] },
                ] as [String: Any]
            }
            out["distances"] = StudioGoalDetailLogic.distances(with: s.goal).map { ["label": $0.0, "meters": $0.1] as [String: Any] }
            out["families"] = StudioGoalDetailLogic.raceFamilies.map { ["key": $0.rawValue, "name": StudioKind.name($0)] }
            out["tier"] = (g.tier ?? .a).rawValue
            out["raceDayText"] = StudioDateText.dayOfMonth(s.raceDay)
        case .endurance:
            out["families"] = StudioGoalDetailLogic.enduranceFamilies.map { ["key": $0.rawValue, "name": StudioKind.name($0)] }
        case .strength:
            out["lifts"] = StudioGoalDetailLogic.mainLifts(studio.exercises).map { e -> [String: Any] in
                ["id": e.id, "title": ExerciseNameText.title(e), "on": g.lifts.contains { $0.exerciseId == e.id }]
            }
        case .muscle:
            out["regions"] = StudioGoalDetailLogic.regions.map { r -> [String: Any] in
                ["region": r.rawValue, "name": StudioRegionText.name(r), "on": g.regions.contains(r)]
            }
        case .weightLoss:
            let target = await CoreGoalHost.with(host.reader.store) {
                StudioGoalDetailLogic.weightTarget(g, goals: CoachGoalStore.shared,
                                                   dietPlan: CoreStudioBuilder.dietPlan(args))
            }
            if let target {
                out["weightTarget"] = StudioGoalDetailLogic.weightText(target, imperial: (args["imperial"] as? Bool) ?? false)
            }
        case .sport:
            out["sports"] = StudioGoal.Sport.allCases.map { ["key": $0.rawValue, "name": StudioSportText.name($0)] }
            out["sport"] = (g.sport ?? .football).rawValue
            out["days"] = TrainingWeekday.allCases.map { w -> [String: Any] in
                ["weekday": w.rawValue, "short": StudioWeekdayText.short(w), "name": StudioWeekdayText.name(w),
                 "played": s.played.contains(w), "match": s.matches.contains(w)]
            }
            out["season"] = g.seasonStart != nil
            if let start = g.seasonStart { out["seasonStartText"] = StudioDateText.dayOfMonth(start) }
            if let end = g.seasonEnd { out["seasonEndText"] = StudioDateText.dayOfMonth(end) }
            out["minutesRange"] = [StudioGoalDetailLogic.playedMinutesRange.lowerBound,
                                   StudioGoalDetailLogic.playedMinutesRange.upperBound, StudioGoalDetailLogic.playedMinutesStep]
        case .health, .mobility, .maintain:
            break
        }
        if StudioGoalDetailLogic.offersOpenWater(g) {
            out["openWater"] = ["on": g.openWater == true, "note": StudioMultisportText.openWaterNote] as [String: Any]
        }
        return CoreStudio.object(out)
    }
}
