import Foundation
import StrandAnalytics
import StrandCore
import StrandTraining
import WhoopStore

/// The Training Studio's `studio.session.*` pages on Android (see `CoreStudio` and
/// `docs/fork/android/STUDIO-PARITY.md`): the guided session, the screen after it, an offer, "Your week", the reminder
/// sheet and its notes, and the AgeLess pieces (a lever "Into my plan", the two answers, the weight card). The rules are
/// the shared ones (`StudioSessionLogic.swift`, `StudioController`, the `Studio*Text` enums); Kotlin draws the answers,
/// words the iPhone views write inline through `StudioText.t`, and delivers voice, haptics and notifications.
///
/// Analysis migration required: no.
@MainActor
enum CoreStudioSession {
    static func run(_ op: String, _ args: [String: Any], studio: StudioController,
                    host: CoreStudio.Host) async -> String? {
        switch op {
        // MARK: The guided session
        case "studio.session.guidedStart":
            guard let script = args["script"] as? [String: Any],
                  let session = CoreStudio.decode(StudioSession.self, script["session"]) else {
                return CoreStudio.error("session")
            }
            let profile = CoreStudio.decode(AthleteProfile.self, script["profile"])
            let token = UUID().uuidString
            var run = StudioGuidedRun(session: session, profile: profile)
            run.recordSensors()
            guided[token] = Guided(run: run,
                                   planId: script["planId"] as? String,
                                   week: (script["week"] as? NSNumber)?.intValue,
                                   records: script["records"] as? Bool ?? true)
            return guidedPage(token, heartRate: heartRate(args), spoken: nil)
        case "studio.session.guidedPage":
            return guidedPage(token(args), heartRate: heartRate(args), spoken: nil)
        case "studio.session.guidedTick", "studio.session.guidedSkip":
            let key = token(args)
            guard var g = guided[key] else { return CoreStudio.error("token") }
            let bpm = heartRate(args)
            let seconds = min(max((args["seconds"] as? NSNumber)?.intValue ?? 1, 1), 60)
            let events = op == "studio.session.guidedTick" ? g.run.tick(
                heartRate: bpm, sensors: SensorRecording.shared.live(at: Date().timeIntervalSince1970), seconds: seconds) : g.run.next()
            guided[key] = g
            return guidedPage(key, heartRate: bpm, spoken: g.run.spoken(events))
        case "studio.session.guidedPause":
            let key = token(args)
            guard var g = guided[key] else { return CoreStudio.error("token") }
            g.run.togglePause()
            guided[key] = g
            return guidedPage(key, heartRate: heartRate(args), spoken: nil)
        case "studio.session.guidedRecap":
            // What the screen after the session says, read once it is over; nil without a plan.
            guard let g = guided[token(args)], let planId = g.planId,
                  let plan = await plan(id: planId, studio: studio, host: host) else {
                return CoreStudio.object(["recap": NSNull()])
            }
            let recap = await studio.recap(g.run.session, plan: plan, week: g.week, player: g.run.player, repo: host)
            return CoreStudio.object(["recap": recapJSON(recap)])
        case "studio.session.guidedFinish":
            // Save (with answers) and Not now (without): the workout and the answers are recorded here, as the
            // iPhone's callers record them, so the Android caller only closes.
            let key = token(args)
            guard let g = guided[key] else { return CoreStudio.error("token") }
            guided[key] = nil
            let finish = g.run.finish(answers(args["answers"]))
            if g.records {
                let plan = await g.planId.asyncMap { await self.plan(id: $0, studio: studio, host: host) } ?? nil
                await studio.recordGuided(g.run.session, plan: plan, week: g.week, finish: finish, repo: host)
            } else { g.run.dropSensors() }
            return CoreStudio.object(["finish": finishJSON(finish), "recorded": g.records])
        case "studio.session.guidedEnd":
            guided[token(args)]?.run.dropSensors()
            guided[token(args)] = nil
            return CoreStudio.object(["ended": true])

        // MARK: The screen after a session
        case "studio.session.recap":
            guard let session = CoreStudio.decode(StudioSession.self, args["session"]),
                  let plan = CoreStudio.plan(args) else { return CoreStudio.error("plan") }
            let recap = await studio.recap(session, plan: plan, week: (args["week"] as? NSNumber)?.intValue,
                                           player: nil, repo: host)
            return CoreStudio.object(["recap": recapJSON(recap)])
        case "studio.session.completion":
            guard let session = CoreStudio.decode(StudioSession.self, args["session"]) else {
                return CoreStudio.error("session")
            }
            return completion(session, seconds: (args["seconds"] as? NSNumber)?.intValue ?? 0,
                              recap: args["recap"] as? [String: Any], studio: studio)
        case "studio.session.recordAnswers":
            guard let session = CoreStudio.decode(StudioSession.self, args["session"]),
                  let plan = CoreStudio.plan(args) else { return CoreStudio.error("plan") }
            await studio.recordAnswers(answers(args["answers"]), session: session, plan: plan,
                                       week: (args["week"] as? NSNumber)?.intValue, repo: host)
            return CoreStudio.object(["recorded": true])

        case "studio.session.loggedGate":
            // The strength logger saved a routine: the Studio's completion screen in place of the summary when the
            // routine stood for a session of the followed plan. The planned row is done whatever the wearer answers,
            // so the empty answers are recorded here at once, after the recap that counts this session itself.
            var ids = (args["routineIds"] as? [String] ?? []).compactMap(UUID.init(uuidString:))
            var startedAt = (args["startedAt"] as? NSNumber)?.intValue ?? 0
            var endedAt = (args["endedAt"] as? NSNumber)?.intValue ?? startedAt
            // Android's logger hands over the saved workout's id (iOS hands the workout itself): its routines and
            // times come from the store, among the last three days' workouts.
            if let raw = args["workoutId"] as? String, let wanted = UUID(uuidString: raw) {
                let now = Int(Date().timeIntervalSince1970)
                let recent = (try? await host.reader.store.nativeWorkouts(from: now - 3 * 86_400, to: now + 60)) ?? []
                guard let saved = recent.first(where: { $0.id == wanted }) else {
                    return CoreStudio.object(["match": NSNull()])
                }
                ids = saved.routineIds
                startedAt = saved.startedAt
                endedAt = saved.endedAt
            }
            await studio.load(repo: host)
            guard let plan = studio.active,
                  let found = StudioCompletionLogic.session(ofRoutines: ids, in: plan) else {
                return CoreStudio.object(["match": NSNull()])
            }
            let recap = await studio.recap(found.session, plan: plan, week: found.week, player: nil, repo: host)
            await studio.recordAnswers(StudioCompletionAnswers(), session: found.session, plan: plan,
                                       week: found.week, repo: host)
            var out: [String: Any] = [
                "match": ["plan": CoreStudio.encode(plan) as Any, "week": found.week,
                          "session": CoreStudio.encode(found.session) as Any,
                          "tint": StudioKind.tint(.strength).token],
                "recap": recapJSON(recap), "seconds": max(0, endedAt - startedAt),
            ]
            let workouts = (try? await host.reader.store.nativeWorkouts(from: startedAt, to: startedAt)) ?? []
            if let workout = workouts.first(where: { !Set($0.routineIds).isDisjoint(with: ids) }) ?? workouts.first,
               let best = StudioCompletionLogic.bestSet(workout) {
                out["bestKg"] = best.kg
                out["bestReps"] = best.reps
            }
            return CoreStudio.object(out)

        // MARK: An offer
        case "studio.session.offerCard":
            guard let offer = CoreStudio.decode(StudioOffer.self, args["offer"]) else { return CoreStudio.error("offer") }
            let before = CoreStudio.decode(StudioSession.self, args["before"])
            let after = offer.changes[offer.day]?.first
            var out: [String: Any] = ["id": offer.id, "symbol": StudioOfferText.symbol(offer.kind),
                                      "title": StudioOfferText.title(offer), "because": StudioOfferText.because(offer)]
            if let before, let after, before != after {
                out["before"] = CoreStudioKit.sessionCard(before, studio: studio)
                out["after"] = CoreStudioKit.sessionCard(after, studio: studio)
            }
            return CoreStudio.object(out)

        // MARK: Your week
        case "studio.session.yourWeek":
            return CoreStudio.object(yourWeek(studio))

        // MARK: Reminders
        case "studio.session.reminders":
            guard let plan = CoreStudio.plan(args) else { return CoreStudio.error("plan") }
            let weekdays = StudioRemindersLogic.weekdays(plan, currentWeek: studio.currentWeekIndex(of: plan))
            let times = StudioRemindersLogic.prefill(weekdays, plan: plan, profile: studio.profile)
            return CoreStudio.object([
                "weekdays": weekdays.map { ["weekday": $0.rawValue, "name": StudioWeekdayText.name($0),
                                            "minute": times[$0] ?? 18 * 60] },
                "place": plan.intention?.place?.rawValue as Any,
                "places": PlanIntent.Place.allCases.map { ["raw": $0.rawValue, "name": PlanIntentText.place($0)] },
                "ifThenNote": PlanIntentText.ifThenNote,
            ])
        case "studio.session.saveReminders":
            guard let plan = CoreStudio.plan(args) else { return CoreStudio.error("plan") }
            var times: [TrainingWeekday: Int] = [:]
            for (key, value) in args["times"] as? [String: Any] ?? [:] {
                if let day = Int(key).flatMap(TrainingWeekday.init(rawValue:)), let minute = (value as? NSNumber)?.intValue {
                    times[day] = minute
                }
            }
            let place = (args["place"] as? String).flatMap(PlanIntent.Place.init(rawValue:))
            if let changed = StudioRemindersLogic.saving(plan, times: times, place: place) {
                await studio.update(changed, repo: host)
            }
            return CoreStudio.state(studio, host: host)
        case "studio.session.reminderNotes":
            return await reminderNotes(nowMinute: (args["nowMinute"] as? NSNumber)?.intValue, host: host)

        // MARK: AgeLess
        case "studio.session.planButton":
            let component = (args["lever"] as? String).flatMap(HealthspanEngine.Component.init(rawValue:))
                .flatMap(StudioAddDoseLogic.component)
            let active = ((try? await host.reader.store.studioPlans()) ?? []).first { $0.status == .active }?.plan
            return CoreStudio.object(["component": component?.rawValue as Any, "active": active != nil])
        case "studio.session.addDose":
            guard let component = (args["component"] as? String).flatMap(StudioAddDose.Component.init(rawValue:)) else {
                return CoreStudio.error("component")
            }
            await host.loadGuidance()
            await studio.load(repo: host)
            guard let added = StudioAddDoseLogic.added(component, studio: studio, limits: host.limits) else {
                return CoreStudio.object(["loaded": studio.loaded, "added": NSNull()])
            }
            return CoreStudio.object(["loaded": studio.loaded, "added": [
                "plan": CoreStudio.encode(added.plan) as Any, "week": added.week,
                "cards": added.plan.week(added.week).map { CoreStudioKit.sessionCard($0, studio: studio) },
            ]])
        case "studio.session.addDoseSave":
            guard let plan = CoreStudio.plan(args) else { return CoreStudio.error("plan") }
            await studio.update(plan, repo: host)
            return CoreStudio.state(studio, host: host)
        case "studio.session.ageLessAnswers":
            let a = studio.ageLessStart?.answers
            return CoreStudio.object(["minutes": a?.trainingMinutesPerWeek ?? 90,
                                      "breathless": (a?.breathless ?? .some).rawValue])
        case "studio.session.saveAgeLessAnswers":
            let minutes = (args["minutes"] as? NSNumber)?.intValue ?? 90
            let breathless = (args["breathless"] as? String).flatMap(StudioAgeLess.Answers.Breathless.init(rawValue:)) ?? .some
            studio.saveAgeLessAnswers(.init(trainingMinutesPerWeek: minutes, breathless: breathless))
            return CoreStudio.state(studio, host: host)
        case "studio.session.weightData":
            guard let plan = CoreStudio.plan(args) else { return CoreStudio.error("plan") }
            return await weightData(plan, studio: studio, host: host)
        case "studio.session.weightCard":
            return weightCard(snapshot: args["snapshot"] as? [String: Any],
                              motives: (args["motives"] as? [String] ?? []).compactMap(StudioMotive.init(rawValue:)),
                              picture: args["picture"] as? [String: Any])
        default: return nil
        }
    }

    // MARK: Guided state

    /// A running guided session, kept for the life of the process under its token.
    private struct Guided {
        var run: StudioGuidedRun
        let planId: String?
        let week: Int?
        let records: Bool
    }

    private static var guided: [String: Guided] = [:]

    private static func token(_ args: [String: Any]) -> String { args["token"] as? String ?? "" }

    private static func heartRate(_ args: [String: Any]) -> Int? {
        guard let bpm = (args["heartRate"] as? NSNumber)?.intValue, bpm > 0 else { return nil }
        return bpm
    }

    /// Everything the running screen shows, with the pulse read once for the whole page.
    private static func guidedPage(_ token: String, heartRate bpm: Int?, spoken: String?) -> String {
        guard let g = guided[token] else { return CoreStudio.error("token") }
        let run = g.run, player = run.player, session = run.session
        var out: [String: Any] = [
            "token": token, "finished": player.isFinished,
            "step": min(player.current + 1, player.stepCount), "stepCount": player.stepCount,
            "title": StudioSessionText.title(session), "photo": StudioKind.photo(session.family),
            "tint": StudioKind.tint(session.family).token, "big": StudioGuidedText.big(player),
            "current": player.current, "paused": player.paused, "seconds": player.totalSeconds,
            "stepSeconds": player.stepSeconds, "bars": CoreStudioKit.profileBars(run.bars),
            "session": CoreStudio.encode(session) as Any,
        ]
        out["bpm"] = bpm
        out["currentBar"] = run.currentBar
        out["progress"] = StudioGuidedRun.progress(player)
        out["spoken"] = spoken
        out["pacing"] = StudioPacingLine.make(run.pacing).flatMap { CoreStudio.encode($0) }
        if let step = player.step {
            out["stepTitle"] = StudioGuidedText.title(step)
            out["aim"] = StudioGuidedText.aim(step)
            out["tip"] = StudioStepText.tip(step.cueKey)
            out["haptic"] = step.haptic.rawValue
            if let band = StudioGuidedRun.band(step) {
                out["band"] = [band.lowerBound, band.upperBound]
                out["gauge"] = StudioGuidedRun.gauge(bpm: bpm, band: band)
            }
        }
        if let next = player.next, next.startCue != .done { out["nextTitle"] = StudioGuidedText.title(next) }
        return CoreStudio.object(out)
    }

    /// The plan a guided session belongs to: the followed one, else the stored plan with that id.
    private static func plan(id: String, studio: StudioController, host: CoreStudio.Host) async -> StudioPlan? {
        if let active = studio.active, active.id == id { return active }
        return ((try? await host.reader.store.studioPlans()) ?? []).first { $0.id == id }?.plan
    }

    // MARK: Answers and recaps

    /// The completion screen's answers: `{effort, feeling, length, sore: [part], liked: {exerciseId: Bool}}`.
    static func answers(_ raw: Any?) -> StudioCompletionAnswers {
        guard let a = raw as? [String: Any] else { return StudioCompletionAnswers() }
        var liked: [String: Bool] = [:]
        for (id, value) in a["liked"] as? [String: Any] ?? [:] { if let b = value as? Bool { liked[id] = b } }
        return StudioCompletionAnswers(effort: (a["effort"] as? NSNumber)?.intValue,
                                       feeling: (a["feeling"] as? NSNumber)?.intValue,
                                       length: (a["length"] as? NSNumber)?.intValue,
                                       sore: Set((a["sore"] as? [String] ?? []).compactMap(BodyCare.Part.init(rawValue:))),
                                       liked: liked)
    }

    static func finishJSON(_ f: StudioGuidedFinish) -> [String: Any] {
        var out: [String: Any] = ["seconds": f.seconds, "startTs": f.startTs, "endTs": f.endTs,
                                  "sore": f.sore.map(\.rawValue).sorted(), "liked": f.liked]
        out["effort"] = f.effort
        out["feeling"] = f.feeling
        out["length"] = f.length
        return out
    }

    /// `StudioSessionRecap` as the completion screen reads it, goal and next words resolved.
    static func recapJSON(_ r: StudioSessionRecap) -> [String: Any] {
        var out: [String: Any] = [
            "minutes": r.minutes, "isFirst": r.isFirst,
            "goals": r.goals.map { line -> [String: Any] in
                ["goal": StudioGoalText.title(line.goal), "done": line.done, "planned": line.planned,
                 "fraction": min(1, max(0, Double(line.done) / Double(max(1, line.planned))))]
            },
        ]
        out["stepsDone"] = r.stepsDone
        out["stepsTotal"] = r.stepsTotal
        out["inBandPercent"] = r.inBandPercent
        if let next = r.next {
            out["next"] = ["weekday": StudioDateText.weekday(next.day), "title": StudioSessionText.title(next.session)]
        }
        return out
    }

    private static func completion(_ session: StudioSession, seconds: Int, recap: [String: Any]?,
                                   studio: StudioController) -> String {
        let minutes = StudioCompletionLogic.minutes(recapMinutes: (recap?["minutes"] as? NSNumber)?.intValue,
                                                    seconds: seconds)
        var exercises: [[String: Any]] = []
        if case .strength(let strength) = session.content {
            exercises = strength.exercises.map { ["id": $0.exerciseId, "name": studio.exerciseName($0.exerciseId)] }
        }
        return CoreStudio.object([
            "photo": StudioKind.photo(session.family), "eyebrow": StudioSessionText.title(session),
            "duration": StudioStrategyText.duration(minutes), "minutes": minutes,
            "tint": StudioKind.tint(session.family).token, "exercises": exercises,
            "parts": BodyCare.Part.allCases.map { ["raw": $0.rawValue, "name": TrainingFlagshipText.part($0)] },
            "feelings": StudioCompletionLogic.feelingValues,
        ])
    }

    // MARK: Your week

    /// Everything "Your week" shows: the week behind, the weekly answer and its offer, the pace and the reason, all from
    /// the controller's state (the Training tab loads it with `loadWeekBehind`). `behind` is null while no card shows.
    static func yourWeek(_ studio: StudioController) -> [String: Any] {
        guard let behind = studio.weekBehind else { return ["behind": NSNull()] }
        let recap = behind.recap
        var b: [String: Any] = ["id": behind.id, "good": recap.good, "done": recap.done, "planned": recap.planned,
                                "asks": recap.asks, "offer": behind.offer.flatMap { CoreStudio.encode($0) } as Any]
        b["reviewLine"] = WeekReviewText.lines(recap.review).dropFirst().first
        if let next = recap.next {
            var n: [String: Any] = ["title": StudioSessionText.title(next.session),
                                    "weekday": StudioDateText.weekday(next.day),
                                    "symbol": StudioKind.symbol(next.session.family),
                                    "tint": StudioKind.tint(next.session.family).token]
            n["phase"] = recap.nextPhase.map(StudioPhaseText.name)
            b["next"] = n
        }
        var out: [String: Any] = ["behind": b]
        if let answered = studio.weekAnswered {
            out["answered"] = ["answer": answered.answer.rawValue,
                               "offer": answered.offer.flatMap { CoreStudio.encode($0) } as Any]
        }
        if let pace = studio.weekPace {
            func one(_ x: Double) -> String {
                x.formatted(.number.precision(.fractionLength(1)).locale(AppLanguage.activeLocale))
            }
            out["pace"] = ["now": one(pace.now), "withWeek": one(pace.withWeek),
                           "lower": pace.withWeek < pace.now]
        }
        out["motive"] = studio.weekMotive
        return out
    }

    // MARK: Reminder notes

    /// The coming days' notes (`StudioReminders.plan`), as the iPhone's `StudioReminderScheduler.replan` reads them;
    /// Kotlin words and schedules them.
    private static func reminderNotes(nowMinute: Int?, host: CoreStudio.Host) async -> String {
        let store = host.reader.store
        guard let plan = ((try? await store.studioPlans()) ?? []).first(where: { $0.status == .active })?.plan else {
            return CoreStudio.object(["notes": [Any]()])
        }
        let window = 7
        let today = StoreReader.localDayKey(Date())
        let rows = (try? await store.plannedDays(from: today, to: StudioDay.add(today, window), source: .studio)) ?? []
        let profile = await AthleteModelPass.latest(store: store)
        let notes = StudioReminders.plan(rows: rows, plan: plan, profile: profile, today: today, days: window,
                                         nowMinute: nowMinute)
        return CoreStudio.object(["prefix": StudioReminders.idPrefix, "notes": notes.map { note -> [String: Any] in
            var n: [String: Any] = ["id": note.id, "day": note.day, "minute": note.minute,
                                    "sessionMinute": note.sessionMinute, "sessionTitle": note.sessionTitle]
            n["minutes"] = note.minutes
            n["place"] = note.place.map(PlanIntentText.place)
            return n
        }])
    }

    // MARK: Weight card

    /// The weight page's snapshot and the plan's weight picture, as the iPhone's plan page reads them for a
    /// weight-loss plan; both null for any other plan.
    private static func weightData(_ plan: StudioPlan, studio: StudioController, host: CoreStudio.Host) async -> String {
        guard plan.goals.goals.contains(where: { $0.kind == .weightLoss }) else {
            return CoreStudio.object(["snapshot": NSNull(), "picture": NSNull()])
        }
        let store = host.reader.store
        let diet = DietPlan.decode(UserDefaults.standard.string(forKey: DietPlan.storageKey))
        let entries = await WeightTrackerPreparation.entries(store: store, reader: host.reader)
        let snapshot = try? await CoreGoalState.read(store: store) { ctx in
            WeightTrackerPreparation.snapshot(entries: entries, goals: ctx.goals, prefs: ctx.preferences, plan: diet)
        }
        guard let snapshot = snapshot ?? nil else { return CoreStudio.object(["snapshot": NSNull(), "picture": NSNull()]) }
        let current = studio.currentWeekIndex(of: plan)
        let picture = snapshot.goal.flatMap { goal in
            StudioWeightPicture.make(startKg: snapshot.trendKg, targetKg: goal.target,
                                     rateKgPerWeek: snapshot.forecast.rateKgPerWeek,
                                     week: plan.week(current ?? 0), hasDietPlan: diet != nil)
        }
        return CoreStudio.object(["snapshot": CoreStudio.encode(snapshot) as Any,
                                  "picture": picture.map(weightPicture) as Any])
    }

    /// `StudioWeightPicture` as the weight card reads it, the share already in whole percent.
    static func weightPicture(_ p: StudioWeightPicture) -> [String: Any] {
        var out: [String: Any] = ["hold": p.holdFromWeek != nil]
        if let w = p.goalWeeks { out["weeksLow"] = w.lowerBound; out["weeksHigh"] = w.upperBound }
        if let share = p.trainingShare {
            let (lo, hi) = StudioWeightCardLogic.sharePercents(share)
            out["shareLow"] = lo
            out["shareHigh"] = hi
        }
        out["plateauWeek"] = p.plateauWeek
        return out
    }

    /// The card's figures: start and target in the body unit and the benefits in stages (`StudioNutrition.benefits`).
    private static func weightCard(snapshot: [String: Any]?, motives: [StudioMotive], picture: [String: Any]?) -> String {
        func mass(_ kg: Double) -> String { LongTermFormat.value(kg, .weight) }
        var out: [String: Any] = ["picture": picture as Any]
        if let goal = snapshot?["goal"] as? [String: Any], let baseline = (goal["baseline"] as? NSNumber)?.doubleValue,
           let target = (goal["target"] as? NSNumber)?.doubleValue {
            let trend = (snapshot?["trendKg"] as? NSNumber)?.doubleValue ?? baseline
            out["goal"] = ["baseline": mass(baseline), "target": mass(target)]
            out["benefits"] = StudioNutrition.benefits(startKg: baseline, trendKg: trend, motives: motives)
                .map { b -> [String: Any] in
                    switch b {
                    case .fivePercentAt(let kg): return ["kind": "fivePercentAt", "mass": mass(kg)]
                    case .fivePercentReached: return ["kind": "fivePercentReached"]
                    case .knees(let lost, let perStep): return ["kind": "knees", "lost": mass(lost), "perStep": mass(perStep)]
                    case .breathingPauses: return ["kind": "breathingPauses"]
                    }
                }
        }
        return CoreStudio.object(out)
    }
}

private extension Optional {
    func asyncMap<T>(_ body: (Wrapped) async -> T) async -> T? {
        guard let value = self else { return nil }
        return await body(value)
    }
}
