import Foundation
import StrandAnalytics
import StrandCore
import StrandTraining
import WhoopStore

/// The Training Studio's `studio.plan.*` pages on Android (see `CoreStudio` and
/// `docs/fork/android/STUDIO-PARITY.md`): the plan being followed (`StudioPlanView`, its season band and week board),
/// a session's sheet (`StudioSessionSheet`), the forecast (`StudioForecastPage`, `StudioOutlookRow`), the plan check
/// (`StudioAuditView`) and what the training shows (`StudioAthleteProfileView`). The rules are the iPhone's own, in
/// `StudioPlanLogic.swift` (shared); every word comes from the shared `Studio*Text` enums.
///
/// Analysis migration required: no. Plans and answers are the wearer's input; nothing derived changes.
@MainActor
enum CoreStudioPlan {
    static func run(_ op: String, _ args: [String: Any], studio: StudioController,
                    host: CoreStudio.Host) async -> String? {
        switch op {
        case "studio.plan.page":
            guard let plan = CoreStudio.plan(args) else { return CoreStudio.error("plan") }
            return CoreStudio.object(page(plan, week: int(args["week"]), studio: studio))
        case "studio.plan.extras":
            guard let plan = CoreStudio.plan(args) else { return CoreStudio.error("plan") }
            return CoreStudio.object(await extras(plan, diet: DietPlan.decode(args["dietPlan"] as? String),
                                                  studio: studio, host: host))
        case "studio.plan.save":
            guard let plan = CoreStudio.plan(args) else { return CoreStudio.error("plan") }
            let goals = CoreStudio.plan(args, key: "original")?.goals.goals ?? plan.goals.goals
            return await store(plan, goals: goals, studio: studio, host: host)
        case "studio.plan.move":
            guard let plan = CoreStudio.plan(args), let week = int(args["week"]),
                  let sessionId = args["sessionId"] as? String, let day = args["day"] as? String else {
                return CoreStudio.error("args")
            }
            guard let moved = StudioPlanLogic.moved(plan, sessionId: sessionId, week: week, to: day, now: now) else {
                return CoreStudio.error("day")
            }
            return await store(moved, goals: plan.goals.goals, studio: studio, host: host)
        case "studio.plan.sessionSave":
            guard let plan = CoreStudio.plan(args), let week = int(args["week"]),
                  let sessionId = args["sessionId"] as? String,
                  let session = CoreStudio.decode(StudioSession.self, args["session"]) else {
                return CoreStudio.error("args")
            }
            let swaps = (args["swaps"] as? [[String: Any]] ?? []).compactMap { s -> (String, StudioSwapChoice)? in
                guard let entry = s["entryId"] as? String, let exercise = s["exerciseId"] as? String else { return nil }
                return (entry, StudioSwapChoice(exerciseId: exercise, scope: .wholePlan,
                                                neverAgain: (s["neverAgain"] as? Bool) ?? false))
            }
            let likes = args["likes"] as? [String] ?? []
            let edited = StudioPlanLogic.edited(plan, session: session, sessionId: sessionId, week: week, swaps: swaps,
                                                likes: likes, catalogue: studio.exercises, now: now)
            return await store(edited, goals: plan.goals.goals, studio: studio, host: host)
        case "studio.plan.sessionRemove":
            guard let plan = CoreStudio.plan(args), let week = int(args["week"]),
                  let sessionId = args["sessionId"] as? String else { return CoreStudio.error("args") }
            return await store(plan.removing(sessionId: sessionId, inWeek: week, now: now), goals: plan.goals.goals,
                               studio: studio, host: host)
        case "studio.plan.stepUp":
            guard let plan = CoreStudio.plan(args) else { return CoreStudio.error("plan") }
            return await store(StudioBalanceLevel.steppedUp(plan, today: studio.today), goals: plan.goals.goals,
                               studio: studio, host: host)
        case "studio.plan.notYet":
            guard let plan = CoreStudio.plan(args) else { return CoreStudio.error("plan") }
            return await store(StudioBalanceLevel.postponed(plan, today: studio.today), goals: plan.goals.goals,
                               studio: studio, host: host)
        case "studio.plan.rate":
            guard let plan = CoreStudio.plan(args), let id = args["exerciseId"] as? String else {
                return CoreStudio.error("args")
            }
            await studio.rate(exercise: id, likes: (args["likes"] as? Bool) ?? false, plan: plan, repo: host)
            return CoreStudio.object(["ok": true])
        case "studio.plan.sheet":
            guard var session = CoreStudio.decode(StudioSession.self, args["session"]) else {
                return CoreStudio.error("session")
            }
            let profile = CoreStudio.decode(StudioSetup.self, args["setup"])?.effectiveProfile(studio.profile)
            if let edit = args["edit"] as? [String: Any] { session = edited(session, edit, profile: profile) }
            let original = CoreStudio.decode(StudioSession.self, args["original"]) ?? session
            return CoreStudio.object(await sheet(session, original: original, profile: profile, plan: CoreStudio.plan(args),
                                                 week: int(args["week"]),
                                                 wantsRoutine: (args["wantsRoutine"] as? Bool) ?? false,
                                                 studio: studio, host: host))
        case "studio.plan.forecast":
            guard let plan = CoreStudio.plan(args) else { return CoreStudio.error("plan") }
            return CoreStudio.object(forecast(plan, studio: studio))
        case "studio.plan.makeAudit":
            guard let plan = CoreStudio.plan(args) else { return CoreStudio.error("plan") }
            await host.loadGuidance()
            var out: [String: Any] = [:]
            out["audit"] = CoreStudio.encode(studio.audit(plan, limits: host.limits))
            out["experience"] = studio.profile.experience.rawValue
            return CoreStudio.object(out)
        case "studio.plan.audit":
            guard let plan = CoreStudio.plan(args),
                  let audit = CoreStudio.decode(StudioAudit.self, args["audit"]) else { return CoreStudio.error("args") }
            let experience = (args["experience"] as? String).flatMap(TrainingExperience.init(rawValue:))
            return CoreStudio.object(auditPage(plan, audit: audit, experience: experience,
                                               week: int(args["week"]) ?? 0))
        case "studio.plan.bandWords":
            // `StudioSeasonBand`'s words for any caller: the scale's durations and the phase strip's names.
            let minutes = (args["minutes"] as? [NSNumber] ?? []).map(\.intValue)
            var names: [String: String] = [:]
            for raw in args["phases"] as? [String] ?? [] {
                if let kind = StudioPhase.Kind(rawValue: raw) { names[raw] = StudioPhaseText.name(kind) }
            }
            return CoreStudio.object(["durations": minutes.map(StudioStrategyText.duration), "phases": names])
        case "studio.plan.profile":
            guard let profile = CoreStudio.decode(AthleteProfile.self, args["profile"]) else {
                return CoreStudio.error("profile")
            }
            return CoreStudio.object(athlete(profile, detailed: (args["detailed"] as? Bool) ?? false, studio: studio))
        default:
            return nil
        }
    }

    private static var now: Int { Int(Date().timeIntervalSince1970) }

    private static func int(_ raw: Any?) -> Int? { (raw as? NSNumber)?.intValue }

    /// An edit through the one validator, then stored (`StudioPlanView.save`): the stored plan and the line saying what
    /// the validator changed on top of the wearer's edit.
    private static func store(_ edited: StudioPlan, goals: [StudioGoal], studio: StudioController,
                              host: CoreStudio.Host) async -> String {
        await host.loadGuidance()
        let (checked, notice) = StudioPlanLogic.checked(edited, studio: studio, limits: host.limits, goals: goals)
        await studio.update(checked, repo: host)
        var out: [String: Any] = [:]
        out["plan"] = CoreStudio.encode(checked)
        out["notice"] = notice
        return CoreStudio.object(out)
    }

    // MARK: StudioPlanView

    static func page(_ plan: StudioPlan, week: Int?, studio: StudioController) -> [String: Any] {
        let current = studio.currentWeekIndex(of: plan)
        let selected = min(max(week ?? current ?? 0, 0), max(plan.totalWeeks - 1, 0))
        var out: [String: Any] = [
            "title": StudioPlanText.title(plan),
            "hero": CoreStudioKit.planHero(plan, currentWeek: current),
            "selected": selected, "totalWeeks": plan.totalWeeks, "detailed": plan.setup.detailed,
            "today": studio.today,
            "season": season(StudioSeasonWeek.weeks(of: plan)),
            "week": weekModel(plan, week: selected, studio: studio),
            "experience": studio.profile.experience.rawValue, "planId": plan.id,
            "auditTitle": StudioWarmText.auditTitle, "forecastTitle": StudioWarmText.forecastTitle,
        ]
        out["current"] = current
        out["eventWeek"] = StudioPlanLogic.eventWeek(plan, today: studio.today)
        out["profile"] = CoreStudio.encode(plan.setup.effectiveProfile(studio.profile))
        out["setup"] = CoreStudio.encode(plan.setup)
        if StudioBalanceLevel.offersStepUp(plan, today: studio.today) {
            let next = min(StudioBalanceLevel.levels.upperBound,
                           StudioBalanceLevel.clamped(plan.setup.balanceLevel) + 1)
            out["stepUp"] = ["level": StudioBalanceText.level(next)]
        }
        if let gain = studio.ageLess(plan) {
            var line: [String: Any] = ["headline": StudioAgeLessText.headline(gain),
                                       "basis": StudioAgeLessText.basis(gain),
                                       "minutes": StudioAgeLessText.minutes(gain), "level": gain.level.rawValue]
            line["countdown"] = studio.ageLessStart?.countdown.map(StudioAgeLessText.countdown)
            out["ageLess"] = line
        }
        return out
    }

    /// The season band's weeks (`CoreStudioKit.seasonWeeks`), each with its phase's name for the phase strip.
    static func season(_ weeks: [StudioSeasonWeek]) -> [[String: Any]] {
        zip(CoreStudioKit.seasonWeeks(weeks), weeks).map { entry, week in
            var out = entry
            if let phase = week.phase { out["phaseName"] = StudioPhaseText.name(phase) }
            return out
        }
    }

    /// The selected week's title, mix and board.
    static func weekModel(_ plan: StudioPlan, week index: Int, studio: StudioController) -> [String: Any] {
        let start = plan.weekStart(index)
        var out: [String: Any] = ["index": index, "range": StudioDateText.range(start, StudioDay.add(start, 6)),
                                  "mix": CoreStudioKit.weekMix(plan.week(index)),
                                  "days": boardDays(plan, week: index, studio: studio)]
        out["phase"] = plan.phase(ofWeek: index).map { StudioPhaseText.name($0.phase) }
        return out
    }

    /// `StudioWeekBoard(days:)`: the week's seven days with their sessions as cards. `movable` is the plan page's
    /// rule that a session moves only to today or a later day.
    static func boardDays(_ plan: StudioPlan, week: Int, studio: StudioController) -> [[String: Any]] {
        StudioPlanLogic.days(plan, week: week).map { entry in
            ["day": entry.day, "weekday": StudioDateText.weekday(entry.day),
             "numericDay": StudioDateText.numericDay(entry.day), "movable": entry.day >= studio.today,
             "sessions": entry.sessions.map { session -> [String: Any] in
                 var s: [String: Any] = ["id": session.id, "title": StudioSessionText.title(session),
                                         "card": CoreStudioKit.sessionCard(session, studio: studio)]
                 s["session"] = CoreStudio.encode(session)
                 return s
             }]
        }
    }

    /// The food week line's numbers and the weight card's data, read from the store once per plan.
    static func extras(_ plan: StudioPlan, diet: DietPlan?, studio: StudioController,
                       host: CoreStudio.Host) async -> [String: Any] {
        var out: [String: Any] = [:]
        let store = host.reader.store
        if let week = await StudioPlanLogic.foodWeek(plan, store: store, today: studio.today, diet: diet) {
            var food: [String: Any] = ["vegetables": Int(week.vegetablesPerDay.rounded()),
                                       "goal": StudioNutrition.vegetablePortionsGoal]
            food["wholeGrainDays"] = week.wholeGrainDays
            out["foodWeek"] = food
        }
        guard StudioPlanLogic.hasWeightLoss(plan) else { return out }
        let entries = await WeightTrackerPreparation.entries(store: store, reader: host.reader)
        let snapshot = try? await CoreGoalState.read(store: store) { ctx in
            WeightTrackerPreparation.snapshot(entries: entries, goals: ctx.goals, prefs: ctx.preferences, plan: diet)
        }
        if let snapshot = snapshot ?? nil {
            out["weight"] = CoreStudio.encode(snapshot)
            out["motives"] = CoreStudio.encode(plan.motives ?? [])
            let current = studio.currentWeekIndex(of: plan)
            out["picture"] = snapshot.goal.flatMap { goal in
                StudioWeightPicture.make(startKg: snapshot.trendKg, targetKg: goal.target,
                                         rateKgPerWeek: snapshot.forecast.rateKgPerWeek,
                                         week: plan.week(current ?? 0), hasDietPlan: diet != nil)
            }.map(CoreStudioSession.weightPicture)
        }
        return out
    }

    // MARK: StudioSessionSheet

    /// The sheet's edits, as its picker, stepper, ride menu and treadmill switch make them.
    private static func edited(_ session: StudioSession, _ edit: [String: Any], profile: AthleteProfile?) -> StudioSession {
        var s = session
        if let index = int(edit["ride"]), let profile {
            let rides = StudioSessionSheetLogic.rides(for: s, profile: profile)
            if rides.indices.contains(index) { s = rides[index].session }
        }
        if let on = edit["treadmill"] as? Bool { s = StudioSessionSheetLogic.setTreadmill(s, on) }
        if let raw = int(edit["weekday"]), let day = TrainingWeekday(rawValue: raw) { s.weekday = day }
        if let step = int(edit["minutesStep"]) { s.minutes = min(max(s.minutes + 5 * step, 10), 240) }
        if let index = int(edit["removeDrill"]), case .mobility(var drills) = s.content, drills.indices.contains(index) {
            drills.remove(at: index)
            s.content = .mobility(drills)
        }
        return s
    }

    static func sheet(_ session: StudioSession, original: StudioSession, profile: AthleteProfile?, plan: StudioPlan?, week: Int?,
                      wantsRoutine: Bool, studio: StudioController, host: CoreStudio.Host) async -> [String: Any] {
        let kind: String
        var drills: [[String: Any]] = []
        switch session.content {
        case .strength: kind = "strength"
        case .endurance: kind = "endurance"
        case .mobility(let list):
            kind = "mobility"
            drills = list.map { drill in
                var d: [String: Any] = ["name": StudioDrillText.name(drill) {
                    StudioSessionSheetLogic.exerciseName($0, exercises: studio.exercises)
                }, "dose": StudioDrillText.dose(drill)]
                d["cue"] = drill.cue.flatMap(StudioBalanceText.cue)
                return d
            }
        default: kind = "other"
        }
        var out: [String: Any] = [
            "title": StudioSessionText.title(session), "eyebrow": StudioWeekdayText.name(session.weekday),
            "photo": StudioKind.photo(session.family), "kind": kind, "drills": drills,
            "balance": session.reasons.contains(.balance), "weekday": session.weekday.rawValue,
            "minutes": session.minutes,
            "figures": StudioSessionSheetLogic.figures(session).map { ["value": $0.value, "label": $0.label] },
            "weekdays": TrainingWeekday.allCases.map { ["value": $0.rawValue, "name": StudioWeekdayText.name($0)] },
        ]
        out["session"] = CoreStudio.encode(session)
        out["tip"] = StudioSessionText.tip(session)
        out["rides"] = profile.map { StudioSessionSheetLogic.rides(for: session, profile: $0).map(\.label) } ?? []
        out["treadmill"] = StudioSessionSheetLogic.treadmill(session)
        if let plan, let week {
            await host.loadGuidance()
            let lowEnergy = host.studioLowEnergy && week == studio.currentWeekIndex(of: plan)
            out["nutrition"] = StudioPlanLogic.nutritionLine(plan, session: original, week: week, lowEnergy: lowEnergy)
                .map(StudioNutritionText.line)
            if wantsRoutine, case .strength = original.content,
               let routine = await todayRoutine(original, plan: plan, week: week, host: host) {
                out["routine"] = ["id": routine.uuidString]
            }
        }
        return out
    }

    /// The strength session's own routine among today's open ones of the plan (`StudioPlanSync.todayRoutines`, as the
    /// iPhone), nil for any other day or a routine the logger does not hold: only today's routines start from a sheet.
    private static func todayRoutine(_ session: StudioSession, plan: StudioPlan, week: Int,
                                     host: CoreStudio.Host) async -> UUID? {
        let open = await StudioPlanSync.todayRoutines(store: host.reader.store, today: StoreReader.localDayKey(Date()))
        return StudioMaterialize.routine(of: session, planId: plan.id, week: week, among: open)?.id
    }

    // MARK: StudioForecastPage, StudioOutlookRow

    static func forecast(_ plan: StudioPlan, studio: StudioController) -> [String: Any] {
        studio.simulate(plan)
        var out: [String: Any] = [
            "photo": plan.goals.goals.first.map(StudioGoalText.photo) ?? "goalPhoto_fitness",
            "eyebrow": StudioPlanText.title(plan), "title": StudioWarmText.forecastTitle,
        ]
        let eventDay = plan.goals.anchorEvent(today: studio.today)?.dueDay
        out["eventDay"] = eventDay
        if let forecast = studio.forecast {
            out["forecast"] = CoreStudio.encode(forecast)
            out["chart"] = CoreStudioBuilder.chart(forecast, eventDay: eventDay)
            out["outlooks"] = forecast.outlooks.map { outlook(row: $0, goals: plan.goals.goals) }
        }
        return out
    }

    /// `StudioOutlookRow`: the goal's symbol, tint and title, the outlook line and the coverage word.
    static func outlook(row o: StudioGoalOutlook, goals: [StudioGoal]) -> [String: Any] {
        var out: [String: Any] = ["goalId": o.goalId, "line": StudioOutlookText.line(o),
                                  "coverage": StudioGoalText.coverageWord(o.coverage)]
        if let goal = goals.first(where: { $0.id == o.goalId }) {
            out["symbol"] = StudioGoalText.symbol(goal)
            out["tint"] = StudioGoalText.tint(goal).token
            out["title"] = StudioGoalText.title(goal)
        }
        return out
    }

    // MARK: StudioAuditView

    static func auditPage(_ plan: StudioPlan, audit: StudioAudit, experience: TrainingExperience?,
                          week: Int) -> [String: Any] {
        let week = min(max(week, 0), max(plan.totalWeeks - 1, 0))
        func findings(_ codes: Set<StudioFinding.Code>) -> [[String: Any]] {
            StudioAuditLogic.findings(audit, codes: codes, week: week).map { finding($0, plan: plan) }
        }
        let mix = StudioAuditLogic.effortMix(audit, week: week)
        let hard = StudioAuditLogic.hardSets(audit, week: week, level: experience ?? plan.setup.experience)
        var out: [String: Any] = [
            "photo": plan.goals.goals.first.map(StudioGoalText.photo) ?? "goalPhoto_fitness",
            "eyebrow": StudioPlanText.title(plan), "title": StudioWarmText.auditTitle,
            "week": week, "totalWeeks": plan.totalWeeks,
            "effort": [
                "parts": mix.parts.map { part -> [String: Any] in
                    ["effort": part.effort.rawValue, "minutes": part.minutes, "easy": part.effort.isEasy,
                     "recovery": part.effort == .recovery, "height": StudioProfileBar.height(part.effort)]
                },
                "total": mix.total, "floor": mix.floor, "easyPercent": mix.easyPercent, "floorPercent": mix.floorPercent,
                "findings": findings(StudioAuditLogic.effortCodes),
            ] as [String: Any],
            "hardSets": [
                "rows": hard.rows.map { row -> [String: Any] in
                    ["name": StudioRegionText.name(row.region), "count": row.count,
                     "countText": row.count.formatted(.number.precision(.fractionLength(0...1)).locale(AppLanguage.activeLocale)),
                     "low": row.range.lowerBound, "high": row.range.upperBound]
                },
                "top": hard.top, "tint": StudioKind.tint(.strength).token,
                "findings": findings(StudioAuditLogic.hardSetCodes),
            ] as [String: Any],
            "ramp": [
                "loads": audit.weeklyLoad,
                "lighter": audit.weeklyLoad.indices.map { plan.isLighterWeek($0) },
                "findings": findings(StudioAuditLogic.rampCodes),
            ] as [String: Any],
            "spacing": [
                "gaps": StudioAuditLogic.gaps(audit, week: week).map { ["hours": $0, "short": StudioAuditLogic.isShort($0)] },
                "findings": findings(StudioAuditLogic.spacingCodes),
            ] as [String: Any],
            "coverage": [
                "rows": plan.goals.goals.map { goal -> [String: Any] in
                    let share = audit.goalCoverage[goal.id] ?? 0
                    return ["symbol": StudioGoalText.symbol(goal), "tint": StudioGoalText.tint(goal).token,
                            "title": StudioGoalText.title(goal), "word": StudioGoalText.coverageWord(share),
                            "share": share]
                },
                "findings": findings(StudioAuditLogic.coverageCodes),
            ] as [String: Any],
            "others": StudioAuditLogic.otherFindings(audit).map { finding($0, plan: plan) },
        ]
        out["phase"] = plan.phase(ofWeek: week).map { StudioPhaseText.name($0.phase) }
        return out
    }

    private static func finding(_ f: StudioFinding, plan: StudioPlan) -> [String: Any] {
        ["sentence": StudioFindingText.sentence(f, goals: plan.goals.goals), "repaired": f.severity == .repaired]
    }

    // MARK: StudioAthleteProfileView

    static func athlete(_ profile: AthleteProfile, detailed: Bool, studio: StudioController) -> [String: Any] {
        func value(_ text: String, _ e: StudioEstimate) -> [String: Any] {
            var out: [String: Any] = ["value": text, "typical": e.basis == .population]
            if StudioAthleteProfileLogic.showsBasis(e, detailed: detailed) { out["basis"] = StudioProfileText.basis(e) }
            return out
        }
        let lifts = StudioAthleteProfileLogic.lifts(profile, exerciseName: studio.exerciseName)
        var out: [String: Any] = [
            "story": StudioProfileStory.sentences(profile).map { s -> [String: Any] in
                ["symbol": StudioProfileText.storySymbol(s), "tint": StudioProfileText.storyTint(s).token,
                 "text": StudioProfileText.story(s)]
            },
            "showsStrength": StudioAthleteProfileLogic.showsStrength(profile, lifts: lifts.count),
            "showsEndurance": StudioAthleteProfileLogic.hasEndurance(profile),
            "showsRecovery": !profile.recoveryHours.isEmpty,
            "showsHabits": StudioAthleteProfileLogic.showsHabits(profile),
            "empty": StudioAthleteProfileLogic.isEmpty(profile, lifts: lifts.count),
            "strengthTint": StudioKind.tint(.strength).token, "runningTint": StudioKind.tint(.running).token,
            "lifts": lifts.map { lift -> [String: Any] in
                var row = value(StudioProfileText.kg(lift.value), lift.value)
                row["title"] = studio.exerciseName(lift.key)
                return row
            },
            "recovery": StudioAthleteProfileLogic.recovery(profile).map { entry -> [String: Any] in
                var row = value(StudioProfileText.hours(entry.value), entry.value)
                row["title"] = StudioProfileText.recoveryKind(entry.key)
                return row
            },
        ]
        out["gain"] = profile.strengthGainPerWeek.map { value(StudioProfileText.percent($0), $0) }
        if let cs = profile.criticalSpeed {
            out["easyPace"] = value(StudioProfileText.pace(cs, share: StudioConstants.easyCeilingFractionOfCS), cs)
            out["thresholdPace"] = value(StudioProfileText.pace(cs, share: 1.0), cs)
        }
        out["cyclingPower"] = profile.criticalPower.map { value(StudioProfileText.watts($0), $0) }
        out["swimPace"] = profile.criticalSwimSpeed.map { value(StudioProfileText.swimPace($0), $0) }
        out["maxHeartRate"] = profile.maxHeartRate.map { value(StudioProfileText.bpm($0), $0) }
        out["restingHeartRate"] = profile.restingHeartRate.map { value(StudioProfileText.bpm($0), $0) }
        let days = StudioAthleteProfileLogic.reliableDays(profile)
        if !days.isEmpty { out["reliableDays"] = days.map { StudioWeekdayText.name($0) }.joined(separator: ", ") }
        out["durationKept"] = profile.durationKept.map { value(StudioProfileText.percent($0), $0) }
        return out
    }
}
