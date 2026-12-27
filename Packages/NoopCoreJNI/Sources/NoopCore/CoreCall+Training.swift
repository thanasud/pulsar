import Foundation
import StrandAnalytics
import StrandCore
import StrandTraining
import WhoopProtocol
import WhoopStore

extension CoreCall {
    /// The training and plan operations that need the open store, split out of `CoreCall.perform` (code-health 2026-12-14,
    /// item 1). Nil when `op` is not one of them, so `perform` asks the next group.
    static func performTraining(_ op: String, _ args: [String: Any], store: WhoopStore,
                                reader: StoreReader) async -> String? {
        func string(_ k: String) -> String { args[k] as? String ?? "" }
        func int(_ k: String, _ fallback: Int) -> Int { (args[k] as? NSNumber)?.intValue ?? fallback }
        func double(_ k: String, _ fallback: Double) -> Double { (args[k] as? NSNumber)?.doubleValue ?? fallback }
        func ok(_ done: Bool) -> String { done ? #"{"ok":true}"# : #"{"ok":false}"# }
        switch op {
        case "training.sessionReminders":
            return CoreRead.json(await SessionRatingReminders.candidates(reader: reader,
                prompt: SessionRatingPrompt(rawValue: string("prompt")) ?? .whenUseful,
                maxHR: (args["maxHR"] as? NSNumber)?.doubleValue,
                dismissed: args["dismissedWorkouts"] as? [String] ?? [],
                forDelivery: args["forDelivery"] as? Bool ?? false))
        case "training.latestToRate":
            // The session a "Rate workout" shortcut rates (`SessionRatingReminders.latestToRate`, as iOS's
            // `RateWorkoutIntent`): the one that ended last within a day and a half, or null.
            let now = int("now", Int(Date().timeIntervalSince1970))
            let fusion = await TrainingSessionResolver.read(
                reader: reader, from: now - SessionRatingReminders.shortcutWindowSeconds - 86_400, to: now,
                dismissedDetectedSpans: args["dismissedWorkouts"] as? [String] ?? [])
            guard let session = SessionRatingReminders.latestToRate(fusion.sessions, now: now) else { return "null" }
            struct ToRate: Encodable { let sessionId: String; let sport: String; let startTs: Int; let endTs: Int }
            return CoreRead.json(ToRate(sessionId: session.id, sport: session.row.sport,
                                        startTs: session.row.startTs, endTs: session.row.endTs))
        case "training.exerciseMedia":
            let exercise = (try? await store.trainingExercises())?.first { $0.id == string("id") }
            guard let mediaId = exercise?.mediaId,
                  let path = await CoreExerciseMedia.shared.resolve(mediaId: mediaId, still: args["still"] as? Bool ?? false)
            else { return #"{"available":false}"# }
            return CoreRead.json(CoreExerciseMedia.Resolved(path: path))
        case "tour.current":
            // The tour step to show on Today (`HelpTour`), or null.
            return CoreRead.json(["step": CoreHelp.tourCurrent(coachAvailable: args["coach"] as? Bool ?? false)])
        case "tour.mark":
            HelpTopic(rawValue: string("topic")).map { HelpTour.mark($0, coachAvailable: args["coach"] as? Bool ?? false) }
            return ok(true)
        case "tour.start":
            HelpTour.start(); return ok(true)
        case "tour.skip":
            HelpTour.skip(); return ok(true)
        case "training.snapshot":
            let start = TrainingWeekStart(rawValue: args["weekStartsOn"] as? String ?? "") ?? .monday
            let dismissed = args["dismissedWorkouts"] as? [String] ?? []
            return CoreRead.json(await CoreTraining.snapshot(reader: reader, days: int("days", 4_000),
                                                             weekStartsOn: start, dismissedWorkoutSpans: dismissed))
        case "training.saveRoutine": return ok(await CoreTraining.saveRoutine(store: store, json: string("routine")))
        case "training.createRoutine":
            return ok(await CoreTraining.createRoutine(store: store, id: args["id"] as? String, title: string("title"),
                                                       exerciseIds: args["exerciseIds"] as? [String] ?? [],
                                                       weekdays: args["weekdays"] as? [Int]))
        case "training.duplicateRoutine":
            return ok(await CoreTraining.duplicateRoutine(store: store, id: string("id"), title: string("title")))
        // Plans (Apple: the Training page's plan list, the plan page, the builder and the ready-made
        // plans). The deciding and the counting stay in the core; Kotlin asks and draws.
        case "plans.snapshot":
            return CoreRead.json(await CorePlans.snapshot(store: store, today: string("day"), reader: reader))
        case "plans.review":
            let asked = (args["minutes"] as? NSNumber)?.intValue
            guard let review = await CorePlans.review(store: store, planId: string("id"),
                                                      askedMinutes: asked)
            else { return #"{"error":"noPlan"}"# }
            return CoreRead.json(review)
        case "plans.save":
            guard let id = await CorePlans.save(store: store, args: args) else { return ok(false) }
            return CoreRead.json(["id": id])
        case "plans.activate":
            return ok(await CorePlans.activate(store: store, id: string("id"), day: string("day")))
        case "plans.deactivate":
            return ok(await CorePlans.deactivate(store: store, id: string("id"), day: string("day")))
        case "plans.delete":
            return ok(await CorePlans.delete(store: store, id: string("id")))
        case "plans.duplicate":
            guard let id = await CorePlans.duplicate(store: store, id: string("id"),
                                                     title: string("title")) else { return ok(false) }
            return CoreRead.json(["id": id])
        case "plans.experienceSuggestion":
            guard let hint = await CorePlans.experienceSuggestion(store: store, reader: reader, today: string("day"))
            else { return "null" }
            return CoreRead.json(hint)
        case "plans.intentChoices":
            return CoreRead.json(CorePlans.intentChoices())
        case "plans.eatingGoal":
            // The planner's eating card: Android stores the returned plan under `DietPlan.storageKey`. `strength`
            // (default true) is false for a plan without strength sessions.
            guard let goal = PlanIntake.EatingGoal(rawValue: string("goal")),
                  let plan = PlanEatingGoal.apply(goal, to: DietPlan.decode(args["plan"] as? String), today: string("day"),
                                                  weightKg: (args["weightKg"] as? NSNumber)?.doubleValue,
                                                  now: Int(Date().timeIntervalSince1970),
                                                  strength: (args["strength"] as? Bool) ?? true),
                  let raw = plan.encoded()
            else { return "null" }
            return CoreRead.json(["plan": raw])
        case "plans.swapOptions":
            // The board's swap: other exercises for the same movement, by the logger's own rule (`ExerciseSwap`).
            let library = (try? await store.trainingExercises()) ?? []
            guard let current = library.first(where: { $0.id == string("exerciseId") }) else { return "[]" }
            let equipment = Set((args["equipment"] as? [String] ?? []).map { $0.lowercased() })
            return CoreRead.json(ExerciseSwap.suggestions(for: current, library: library, equipment: equipment,
                                                          limit: 8).map { [$0.id, ExerciseTitles.title($0)] })
        case "plans.weekShape":
            // The guided way's week strip: which weekdays train and what each session is called, in the wearer's
            // language, before any plan exists (`PlanBuilder.weekShape`).
            let days = max(1, min(7, (args["days"] as? NSNumber)?.intValue ?? 3))
            let emphasis = TrainingEmphasis(rawValue: string("emphasis")) ?? .balanced
            return CoreRead.json(PlanBuilder.weekShape(daysPerWeek: days, emphasis: emphasis)
                .map { ["\($0.weekday.rawValue)", PlanBoardText.session($0.title)] })
        case "plans.boardTexts":
            return CoreRead.json(CorePlanBoardTexts.all())
        case "plans.intake":
            return CoreRead.json(await CorePlans.intake(store: store, reader: reader, args: args, today: string("day")))
        case "plans.build":
            guard let preview = await CorePlans.build(store: store, args: args, today: string("day"))
            else { return #"{"error":"noPlan"}"# }
            return CoreRead.json(preview)
        case "plans.lighterWeek":
            guard let offer = await CorePlans.lighterWeek(store: store, reader: reader, today: string("day"),
                                                          dietPlanJSON: args["dietPlan"] as? String)
            else { return "{}" }
            return CoreRead.json(offer)
        case "plans.answerLighterWeek":
            return ok(await CorePlans.answerLighterWeek(store: store, id: string("id"), throughDay: string("throughDay"),
                                                        take: args["take"] as? Bool == true, today: string("day")))
        case "plans.testWeek":
            guard let card = await CorePlans.testWeek(
                store: store, today: string("day"),
                weightStepKg: (args["weightStepKg"] as? NSNumber)?.doubleValue ?? 2.5) else { return "{}" }
            return CoreRead.json(card)
        case "plans.answerTestWeek":
            return ok(await CorePlans.answerTestWeek(
                store: store, id: string("id"), take: args["take"] as? [String] ?? [], today: string("day"),
                weightStepKg: (args["weightStepKg"] as? NSNumber)?.doubleValue ?? 2.5))
        case "plans.lastTimes":
            return CoreRead.json(await CorePlans.lastTimes(reader: reader,
                                                           exerciseIds: args["exerciseIds"] as? [String] ?? [],
                                                           dismissedWorkouts: args["dismissed"] as? [String] ?? []))
        case "plans.skipDay":
            return ok(await CorePlans.skipDay(store: store, day: string("plannedDay"), routineId: string("routineId"),
                                              reason: args["reason"] as? String, undo: args["undo"] as? Bool == true,
                                              weekStart: TrainingWeekStart(firstWeekday: (args["firstWeekday"] as? NSNumber)?.intValue ?? 2),
                                              today: string("day")))
        case "plans.coachBrief":
            guard let brief = CorePlans.coachBrief(safetyJSON: args["safety"] as? String, today: string("day"))
            else { return "{}" }
            return CoreRead.json(brief)
        case "plans.clearCoachBrief":
            // Saved or put aside: the brief leaves the planner, as iOS clears it.
            UserDefaults.standard.removeObject(forKey: PlanCoachBrief.storageKey)
            return ok(true)
        case "plans.reopen":
            guard let reopened = await CorePlans.reopen(
                store: store, id: string("id"),
                weightStepKg: (args["weightStepKg"] as? NSNumber)?.doubleValue ?? 2.5)
            else { return #"{"error":"noPlan"}"# }
            return CoreRead.json(reopened)
        case "plans.useTemplate":
            guard let id = await CorePlans.useTemplate(
                store: store, id: string("id"),
                weightStepKg: (args["weightStepKg"] as? NSNumber)?.doubleValue ?? 2.5)
            else { return ok(false) }
            return CoreRead.json(["id": id])
        case "plans.restartBlock":
            guard let id = UUID(uuidString: string("id")) else { return ok(false) }
            return ok((try? await store.restartTrainingBlock(programId: id, day: string("day"),
                                                              now: Int(Date().timeIntervalSince1970))) ?? false)
        case "plans.blockRuns":
            let weight = (args["weightKg"] as? NSNumber)?.doubleValue
            return CoreRead.json(await CorePlans.blockRuns(store: store, planId: string("id"),
                                                           today: string("day"), reader: reader,
                                                           weightKg: weight.flatMap { $0 > 0 ? $0 : nil }))
        case "plans.routine":
            guard let detail = await CorePlans.routine(store: store, id: string("id"))
            else { return #"{"error":"noRoutine"}"# }
            return CoreRead.json(detail)
        case "plans.createRoutine":
            guard let id = await CorePlans.createRoutine(store: store, title: string("title"),
                                                        planId: args["planId"] as? String)
            else { return ok(false) }
            return CoreRead.json(["id": id])
        case "plans.editRoutine":
            return ok(await CorePlans.editRoutine(store: store, args: args))
        case "plans.routineFromWorkout":
            return ok(await CorePlans.routineFromWorkout(store: store, workoutId: string("workoutId"),
                                                         title: string("title"),
                                                         planId: args["planId"] as? String))
        case "bodycare.set":
            // "Go easy on…" (Q73): sets (`part`, `days` or none for until removed) or removes (`remove`) one mark of
            // the stored list (`current`), and returns the new list as Android stores it.
            var marks = BodyCare.decode(args["current"] as? String)
            if let part = (args["part"] as? String).flatMap(BodyCare.Part.init(rawValue:)) {
                if args["remove"] as? Bool ?? false {
                    marks = marks.filter { $0.part != part }
                } else {
                    let today = StoreReader.localDayKey(Date())
                    let until = (args["days"] as? NSNumber).map { PlannedWeek.addDays(today, $0.intValue - 1) }
                    marks = BodyCare.setting(marks, .init(part: part, until: until))
                }
            }
            return BodyCare.encode(marks)
        case "bodycare.marking":
            // The planner's sore spots on saving (`BodyCare.marking`): `parts` spared for the next two weeks, a mark
            // the planner set and the wearer took off removed. Returns the new list as Android stores it.
            let parts = Set((args["parts"] as? [String] ?? []).compactMap(BodyCare.Part.init(rawValue:)))
            return BodyCare.encode(BodyCare.marking(parts, in: BodyCare.decode(args["current"] as? String),
                                                    today: StoreReader.localDayKey(Date())))
        case "bodycare.toAsk":
            // The parts whose planner mark ran out, for the Updates inbox's "Does it still hurt?".
            return CoreRead.json(BodyCare.toAsk(BodyCare.decode(args["current"] as? String),
                                                today: StoreReader.localDayKey(Date())).map(\.rawValue))
        case "bodycare.answer":
            guard let part = (args["part"] as? String).flatMap(BodyCare.Part.init(rawValue:)) else {
                return (args["current"] as? String) ?? "[]"
            }
            return BodyCare.encode(BodyCare.answer(BodyCare.decode(args["current"] as? String), part: part,
                                                   stillHurts: args["stillHurts"] as? Bool ?? false,
                                                   today: StoreReader.localDayKey(Date())))
        case "training.texts":
            return CoreRead.json(CoreTrainingSafety.texts())
        case "ladder.make":
            return CoreTrainingSafety.make(args, today: StoreReader.localDayKey(Date())) ?? "null"
        case "ladder.state":
            guard let state = await CoreTrainingSafety.state(args, store: store, today: StoreReader.localDayKey(Date()),
                                                             holdProgression: args["hold"] as? Bool ?? false)
            else { return "null" }
            return CoreRead.json(state)
        case "ladder.answer":
            return ok(await CoreTrainingSafety.answer(args, store: store))
        case "ladder.end":
            guard let kind = (args["kind"] as? String).flatMap(LadderPlan.Kind.init(rawValue:)) else { return ok(false) }
            await LadderPlanSync.end(store: store, kind: kind, today: StoreReader.localDayKey(Date()))
            return ok(true)
        case "plan.week":
            return CoreRead.json(await CoreTrainingWeek.plannedWeek(args, store: store))
        case "plan.day.list":
            return CoreRead.json(await CoreTrainingWeek.list(args, store: store))
        case "plan.day.save":
            guard let saved = await CoreTrainingWeek.save(args, store: store) else { return ok(false) }
            return CoreRead.json(saved)
        case "plan.day.delete":
            return ok(await CoreTrainingWeek.delete(args, store: store))
        case "training.week":
            return CoreRead.json(await CoreTrainingWeek.trainingWeek(args, store: store, reader: reader))
        case "training.weekStudio":
            // The followed Studio plan's open sessions by day ("from", "to" local days), for "This week's plan".
            return CoreRead.json(await StudioWeekSessions.titles(store: store, from: string("from"), to: string("to")))
        case "training.guidance":
            return CoreRead.json(await CoreTrainingGuidance.read(args, store: store, reader: reader))
        case "training.adviceOfDay":
            return CoreRead.json(await CoreTrainingGuidance.adviceOfDay())
        case "training.goalReadings":
            return CoreRead.json(await CoreTrainingGuidance.goalReadings(args, store: store, reader: reader))
        case "training.instruments":
            return CoreRead.json(await CoreTrainingGuidance.instruments(args, store: store, reader: reader))
        case "training.load":
            let maxHR = (args["maxHR"] as? NSNumber)?.doubleValue ?? Double(StrainScorer.defaultMaxHR())
            return CoreRead.json(await CoreTrainingLoad.read(reader: reader, maxHR: maxHR, sex: string("sex"),
                                                             dismissedWorkoutSpans: args["dismissedWorkouts"] as? [String] ?? [],
                                                             exerciseVO2max: args["exerciseVO2max"] as? Bool ?? false,
                                                             manualVO2: manualVO2(args)))
        case "training.decidePair":
            return ok(await CoreTrainingLoad.decidePair(store: store, ids: args["ids"] as? [String] ?? [],
                                                        merge: args["merge"] as? Bool ?? false))
        case "training.history":
            return CoreRead.json(await CoreTrainingHistory.read(reader: reader, span: string("span"),
                jumpDay: args["jumpDay"] as? String, lifts: args["lifts"] as? [String] ?? [],
                maxHR: (args["maxHR"] as? NSNumber)?.doubleValue ?? Double(StrainScorer.defaultMaxHR()),
                sex: string("sex"), dismissedWorkouts: args["dismissedWorkouts"] as? [String] ?? []))
        case "training.strength":
            return CoreRead.json(await CoreTrainingReports.strength(reader: reader, days: int("days", 120),
                weekOffset: (args["weekOffset"] as? NSNumber)?.intValue, exerciseId: args["exerciseId"] as? String,
                firstWeekday: int("firstWeekday", 2), dismissedWorkouts: args["dismissedWorkouts"] as? [String] ?? []))
        case "training.cardio":
            let maxHR = (args["maxHR"] as? NSNumber)?.doubleValue ?? Double(StrainScorer.defaultMaxHR())
            let edges = (args["zoneBpmEdges"] as? [NSNumber])?.map(\.doubleValue)
            let zones = edges.map { HRZones.zones(bpmEdges: $0, maxHR: maxHR) } ?? HRZones.zones(maxHR: maxHR)
            return CoreRead.json(await CoreTrainingReports.cardio(reader: reader, maxHR: maxHR, sex: string("sex"),
                days: int("days", 120), weekOffset: (args["weekOffset"] as? NSNumber)?.intValue, sport: args["sport"] as? String,
                zoneSet: zones, dismissedWorkouts: args["dismissedWorkouts"] as? [String] ?? [],
                manualVO2: manualVO2(args)))
        case "training.hybridWeek":
            return CoreRead.json(await CoreFitness.hybridWeek(store: store, today: StoreReader.localDayKey(Date()),
                                                              firstWeekday: int("firstWeekday", 2)))
        case "training.equipment":
            // The places are Android's own setting; the core keeps a copy, because the weights the wearer owns are named
            // per place (`TrainingPreferences.ownedLoads`).
            if let profiles = args["profiles"] as? String {
                UserDefaults.standard.set(profiles, forKey: EquipmentProfiles.settingsKey)
            }
            return CoreRead.json(CoreEquipment.read(usual: args["usual"] as? [String] ?? [],
                                                    profiles: args["profiles"] as? String, today: string("day")))
        case "training.jointPain":
            return CoreRead.json(await CoreJointPain.report(store: store, exerciseId: string("exerciseId"),
                                                            reports: args["reports"] as? String,
                                                            equipment: args["equipment"] as? [String] ?? [],
                                                            today: string("day")))
        case "workout.energy": return await CoreSessionEnergy.run(args, reader: reader)
        case "workout.shownEnergy": return await CoreSessionEnergy.shown(args, reader: reader)
        case "workout.splits":
            // Each point is [ms, latitude, longitude, height or null].
            let fixes = (args["points"] as? [[Any]] ?? []).compactMap { p -> WorkoutRecordingTimeline.RouteFix? in
                let n = p.map { ($0 as? NSNumber)?.doubleValue }
                guard n.count >= 3, let ms = n[0], let lat = n[1], let lon = n[2] else { return nil }
                return .init(seconds: ms / 1000, lat: lat, lon: lon, heightM: n.count > 3 ? n[3] : nil)
            }
            let hr = (args["heartRate"] as? [[NSNumber]] ?? []).compactMap { p -> (seconds: Double, bpm: Int)? in
                p.count >= 2 ? (seconds: p[0].doubleValue, bpm: p[1].intValue) : nil
            }
            return CoreRead.json(CoreWorkoutSplits.splits(fixes: fixes, heartRate: hr, sport: string("sport"),
                                                          imperial: args["imperial"] as? Bool ?? false))
        case "workout.personalBest":
            func route(_ raw: Any?) -> [(ms: Double, lat: Double, lon: Double)] {
                (raw as? [[NSNumber]] ?? []).compactMap { p in
                    p.count >= 3 ? (ms: p[0].doubleValue, lat: p[1].doubleValue, lon: p[2].doubleValue) : nil
                }
            }
            return CoreRead.json(CoreWorkoutSplits.personalBest(
                sport: string("sport"), startTs: (args["startTs"] as? NSNumber)?.intValue ?? 0,
                points: route(args["points"]), previous: (args["previous"] as? [Any] ?? []).map(route),
                imperial: args["imperial"] as? Bool ?? false))
        case "workout.repeatBlock":
            return CoreWorkoutGuide.repeatBlock(phases: args["phases"] as? String,
                                                block: (args["block"] as? NSNumber)?.intValue ?? 2,
                                                times: (args["times"] as? NSNumber)?.intValue ?? 1)
        case "workout.guide":
            return CoreRead.json(CoreWorkoutGuide.step(
                guidance: args["guidance"] as? String, phases: args["phases"] as? String, coach: args["coach"] as? String,
                seconds: (args["seconds"] as? NSNumber)?.doubleValue ?? 0, meters: (args["meters"] as? NSNumber)?.doubleValue ?? 0,
                distanceFresh: args["distanceFresh"] as? Bool ?? false, paused: args["paused"] as? Bool ?? false,
                speedMps: (args["speedMps"] as? NSNumber)?.doubleValue, skip: args["skip"] as? Bool ?? false,
                imperial: args["imperial"] as? Bool ?? false,
                pacerMeters: (args["pacerMeters"] as? NSNumber)?.doubleValue,
                pacerSeconds: (args["pacerSeconds"] as? NSNumber)?.doubleValue,
                heartRate: (args["heartRate"] as? NSNumber)?.intValue, extend: args["extend"] as? Bool ?? false))
        case "intervals.list", "intervals.save", "intervals.delete", "intervals.phases", "intervals.laps",
             "intervals.saveLaps", "intervals.blank", "intervals.words", "intervals.describe",
             "intervals.offered", "intervals.moveLaps", "intervals.deleteLaps":
            return await CoreIntervals.run(op, args, store: store) ?? #"{"error":"unknown"}"#
        case "training.sessionDetail":
            let maxHR = (args["maxHR"] as? NSNumber)?.doubleValue ?? Double(StrainScorer.defaultMaxHR())
            let edges = (args["zoneBpmEdges"] as? [NSNumber])?.map(\.doubleValue)
            let zones = edges.map { HRZones.zones(bpmEdges: $0, maxHR: maxHR) } ?? HRZones.zones(maxHR: maxHR)
            return CoreRead.json(await CoreTrainingSession.read(reader: reader, id: string("id"), zoneSet: zones,
                dismissed: args["dismissedWorkouts"] as? [String] ?? []))
        case "training.sessionRating":
            return ok(await CoreTrainingSession.rate(reader: reader, id: string("id"),
                rpe: (args["rpe"] as? NSNumber)?.doubleValue, remove: args["remove"] as? Bool ?? false,
                dismissed: args["dismissedWorkouts"] as? [String] ?? []))
        case "training.strengthSession":
            return CoreRead.json(await CoreTrainingReports.session(reader: reader, id: string("id")))
        case "training.saveStrengthDetails":
            return CoreRead.json(["result": await CoreTrainingReports.saveDetails(reader: reader,
                sessionId: string("sessionId"), drafts: args["drafts"] as? [[String: Any]] ?? [],
                dismissedWorkouts: args["dismissedWorkouts"] as? [String] ?? [])])
        case "training.mapStrengthExercise":
            return ok(await CoreTrainingReports.saveMapping(store: store, title: string("title"),
                primary: string("primary"), secondary: args["secondary"] as? [String] ?? []))
        case "training.muscleFeedback":
            return ok(await CoreTrainingReports.recordFeedback(store: store, muscle: string("muscle"),
                feeling: int("feeling", -1)))
        case "training.library":
            guard let library = try? await CoreTrainingLibrary.catalog(store: store, availableEquipment: Set(args["availableEquipment"] as? [String] ?? [])) else { return #"{"error":"libraryUnavailable"}"# }
            return CoreRead.json(library)
        case "training.exerciseDetail":
            return CoreRead.json(await CoreTrainingLibrary.detail(reader: reader, id: string("id"),
                dismissedWorkouts: args["dismissedWorkouts"] as? [String] ?? []))
        case "training.doneBefore":
            return CoreRead.json(await CoreTrainingLibrary.doneBefore(reader: reader,
                dismissedWorkouts: args["dismissedWorkouts"] as? [String] ?? []))
        case "training.createExercise":
            let id = await CoreTrainingLibrary.create(store: store, title: string("title"), mode: string("mode"),
                primary: string("primary"), equipment: string("equipment"), instruction: string("instruction"),
                unilateral: args["unilateral"] as? Bool ?? false)
            return id.map { CoreRead.json(["id": $0]) } ?? #"{"error":"exerciseNotSaved"}"#
        case "training.importCatalog":
            let count = await CoreTrainingLibrary.importCatalog(store: store, json: string("archive"))
            return count.map { CoreRead.json(["count": $0]) } ?? #"{"error":"catalogNotImported"}"#
        case "training.importLifting":
            guard string("data").utf8.count <= (LiftingHistoryImport.maximumBytes + 2) / 3 * 4,
                  let zone = TimeZone(identifier: string("timeZone")),
                  let data = Data(base64Encoded: string("data")), data.count <= LiftingHistoryImport.maximumBytes else {
                return #"{"error":"invalidImport"}"#
            }
            do {
                let imported = try await LiftingHistoryImport.run(data: data, store: store, zone: zone)
                struct ImportResult: Encodable {
                    let sessions: Int, skipped: Int
                    let workouts: [WorkoutRow]
                }
                return CoreRead.json(ImportResult(sessions: imported.sessionCount, skipped: imported.skipped,
                    workouts: LiftingHistoryImport.workoutRows(imported)))
            } catch LiftingHistoryImport.ImportError.noWorkouts {
                return #"{"error":"noWorkouts"}"#
            } catch { return #"{"error":"importFailed"}"# }
        case "training.starters": return CoreRead.json(await CoreTraining.starters(store: store))
        case "training.addStarter": return ok(await CoreTraining.addStarter(store: store, index: int("index", -1)))
        case "training.setSchedule":
            return ok(await CoreTraining.setSchedule(store: store, days: args["days"] as? [String: [String]] ?? [:]))
        case "training.deleteRoutine": return ok(await CoreTraining.deleteRoutine(store: store, id: string("id")))
        case "training.saveSchedule": return ok(await CoreTraining.saveSchedule(store: store, json: string("schedule")))
        case "training.saveExercise": return ok(await CoreTraining.saveExercise(store: store, json: string("exercise")))
        case "training.saveDraft": return ok(await CoreTraining.saveDraft(store: store, json: string("draft")))
        case "training.discardDraft": return ok(await CoreTraining.discardDraft(store: store, id: string("id")))
        case "training.finishWorkout": return ok(await CoreTraining.finishWorkout(store: store, json: string("workout")))
        case "training.startDraft":
            let ids = args["routineIds"] as? [String] ?? []
            let dismissed = args["dismissedWorkouts"] as? [String] ?? []
            return CoreRead.json(await CoreTraining.startDraft(reader: reader, routineIds: ids,
                                                               dismissedWorkoutSpans: dismissed))
        case "training.previousSets":
            return CoreRead.json(await CoreTraining.previousSets(store: store, reader: reader,
                                                                 dismissedWorkoutSpans: args["dismissedWorkouts"] as? [String] ?? [],
                                                                 effortScale: args["effortScale"] as? String ?? "off"))
        case "training.newExercises":
            return CoreRead.json(await CoreTraining.newExercises(store: store, reader: reader,
                                                                 dismissedWorkoutSpans: args["dismissedWorkouts"] as? [String] ?? []))
        case "training.firstTimeLines":
            return CoreRead.json(await CoreTraining.firstTimeLines(store: store, new: args["new"] as? [String] ?? []))
        case "training.whileTaken":
            return CoreRead.json(await CoreTraining.whileTaken(store: store, reader: reader, entry: string("exercise"),
                                                               equipment: args["equipment"] as? [String] ?? [], today: string("day"),
                                                               dismissedWorkoutSpans: args["dismissedWorkouts"] as? [String] ?? []))
        case "training.detail":
            return CoreRead.json(await CoreWorkoutDetail.page(store: store, stored: args["stored"] as? String,
                                                              offered: args["offered"] as? String,
                                                              guidedSince: (args["guidedSince"] as? NSNumber)?.intValue))
        case "training.guidedStep":
            return CoreRead.json(await CoreWorkoutDetail.step(store: store))
        case "training.guidedAdjust":
            return CoreRead.json(await CoreWorkoutDetail.adjust(store: store, set: string("set"), field: string("field"),
                                                                up: args["up"] as? Bool ?? true, prefs: .from(args)))
        case "training.draftFigures":
            return CoreRead.json(await CoreTraining.draftFigures(store: store))
        case "training.strapStep":
            return CoreRead.json(await CoreTraining.strapStep(store: store))
        case "training.changeDraft":
            return CoreRead.json(await CoreTraining.changeDraft(store: store, args: args, reader: reader,
                                                                dismissedWorkoutSpans: args["dismissedWorkouts"] as? [String] ?? []))
        case "training.finishDraft":
            let rpe = (args["sessionRPE"] as? NSNumber)?.doubleValue
            let finished = await CoreTraining.finishDraft(store: store, sessionRPE: rpe)
            // The saved session's id in the history's spelling, so the logger can open its page right away.
            struct Wire: Encodable { let saved: Bool; let reason: String; let sessionId: String? }
            return CoreRead.json(Wire(saved: finished.workout != nil, reason: finished.outcome.rawValue,
                                      sessionId: finished.workout.map { NativeTrainingProjection.projectedId($0.id) }))
        default:
            return nil
        }
    }
}
