import Foundation
import StrandAnalytics
import StrandCore
import StrandTraining
import WhoopProtocol
import WhoopStore

extension CoreCall {
    /// The health, sleep and energy operations that need the open store, split out of `CoreCall.perform` (code-health 2026-12-14,
    /// item 1). Nil when `op` is not one of them, so `perform` asks the next group.
    static func performHealth(_ op: String, _ args: [String: Any], store: WhoopStore,
                              reader: StoreReader) async -> String? {
        func string(_ k: String) -> String { args[k] as? String ?? "" }
        func int(_ k: String, _ fallback: Int) -> Int { (args[k] as? NSNumber)?.intValue ?? fallback }
        func double(_ k: String, _ fallback: Double) -> Double { (args[k] as? NSNumber)?.doubleValue ?? fallback }
        func ok(_ done: Bool) -> String { done ? #"{"ok":true}"# : #"{"ok":false}"# }
        switch op {
        case "stress.day":
            return CoreRead.json(await CoreStress.day(reader: reader, personalBaseline: args["personal"] as? Bool ?? false))
        case "stress.fingerprint":
            return CoreRead.json(["fingerprint": await CoreStress.fingerprint(reader: reader)])
        case "body.snapshot":
            return CoreRead.json(await CoreBody.snapshot(reader: reader, days: int("days", 120),
                comparisonDays: int("comparisonDays", 42), equation: NavyEquation(rawValue: string("equation"))))
        case "body.rows":
            let values = ((args["values"] as? [String: Any]) ?? [:]).compactMapValues { ($0 as? NSNumber)?.doubleValue }
            let epoch = (args["takenAt"] as? NSNumber)?.doubleValue ?? Date().timeIntervalSince1970
            return CoreRead.json(CoreBody.rows(values: values, deviceId: string("deviceId"),
                                               takenAt: Date(timeIntervalSince1970: epoch), note: args["note"] as? String))
        case "body.logWeight":
            guard let kg = (args["kg"] as? NSNumber)?.doubleValue else { return #"{"error":"invalid"}"# }
            let epoch = (args["takenAt"] as? NSNumber)?.doubleValue ?? Date().timeIntervalSince1970
            guard let row = await CoreBody.weighIn(store: store, kg: kg, at: Date(timeIntervalSince1970: epoch),
                    note: args["note"] as? String, source: "manual",
                    waterMark: (args["waterMark"] as? String).flatMap(BodyWeightRow.WaterMark.init(rawValue:)))
            else { return ok(false) }
            return CoreBody.written(repriceFrom: row.takenAt)
        case "health.planExports": return await CoreHealthExport.plan(store: store, args: args)
        case "health.commitExports": return await CoreHealthExport.commit(store: store, args: args)
        case "health.invalidateExports": return await CoreHealthExport.invalidate(store: store, args: args)
        case "health.writeKinds": return CoreHealthExport.kinds()
        case "health.stepDays": return await CoreHealthExport.steps(store: store, args: args)
        case "body.deleteWeight":
            let takenAt = (try? await store.bodyWeights(deviceId: WhoopStore.noopWeightSourceId))?
                .first { $0.id == string("id") }?.takenAt
            guard await CoreBody.deleteWeight(store: store, id: string("id")) else { return ok(false) }
            return takenAt.map { CoreBody.written(repriceFrom: $0) } ?? ok(true)
        case "energy.repriceFrom":
            // The stored energy days from a changed weigh-in on, priced again with the weight series as it now is.
            guard let from = (args["from"] as? NSNumber)?.intValue else { return #"{"error":"invalid"}"# }
            return ok(await CoreGoalEnergy.reprice(reader: reader, settings: CoreGoalEnergy.settings(args),
                                                   coveringStart: from))
        case "energy.scale":
            // The scale's look at the strap (`ScaleCorrectionUpdate`): the evaluated state to store, and what to show.
            let settings = CoreGoalEnergy.settings(args)
            guard let result = await CoreEnergyPlan.scale(reader: reader, settings: settings,
                                                          plan: DietPlan.decode(string("plan"))) else { return "null" }
            let snapshot = (try? JSONEncoder().encode(result.snapshot)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
            return #"{"state":"# + CoreRead.json(result.state.encodedJSON()) + #","snapshot":"# + snapshot + "}"
        case "energy.scaleAction":
            // The wearer's answer to the scale: accept, decline, off or on (`BurnCorrection`).
            let state = BurnCorrection.decode(string("state"))
            let today = StoreReader.localDayKey(Date())
            let next: BurnCorrection
            switch string("action") {
            case "accept": next = state.accepted(today: today)
            case "decline": next = state.declined(today: today)
            case "off": next = state.turnedOff()
            case "on": next = state.turnedOn()
            default: return #"{"error":"invalid"}"#
            }
            return CoreRead.json(["state": next.encodedJSON()])
        case "energy.plan":
            let settings = CoreGoalEnergy.settings(args)
            return CoreRead.json(await CoreEnergyPlan.plan(reader: reader, settings: settings,
                activity: ActivityLevel(rawValue: string("activity")) ?? .light,
                targetKgPerWeek: (args["targetKgPerWeek"] as? NSNumber)?.doubleValue ?? 0))
        case "sleep.debt":
            return CoreRead.json(await CoreSleepDebt.read(reader: reader))
        case "sleep.nightFacts":
            // What the Sleep page states about one night in figures rather than shares: time in bed,
            // efficiency, hours asleep and restorative sleep, each against the wearer's usual
            // (`NightSummaryFacts`). The night's own minutes come from the screen, so the card states the
            // night it is showing; the usual comes from here, so neither phone keeps its own version of it.
            func minutes(_ key: String) -> Double { (args[key] as? NSNumber)?.doubleValue ?? 0 }
            // The stored nights come from the screen, which already holds its day rows, as the Apple
            // screens pass theirs: the averages are worked out HERE, once, and only their input travels.
            // Reading them again from the store would have cost a 120-day merge for every night the
            // wearer pages to, for two averages over thirty sleep totals.
            func number(_ row: [String: Any], _ key: String) -> Double? { (row[key] as? NSNumber)?.doubleValue }
            let nights = (args["nights"] as? [[String: Any]] ?? []).map {
                NightSummaryFacts.NightRow(asleepMin: number($0, "asleepMin"), deepMin: number($0, "deepMin"),
                                           remMin: number($0, "remMin"))
            }
            let facts = NightSummaryFacts.read(
                night: NightSummaryFacts.Night(inBedMin: minutes("inBedMin"), asleepMin: minutes("asleepMin"),
                                               deepMin: minutes("deepMin"), remMin: minutes("remMin"),
                                               storedEfficiency: (args["storedEfficiency"] as? NSNumber)?.doubleValue),
                nights: nights)
            struct Wire: Encodable {
                let inBedMin: Double, asleepMin: Double, restorativeMin: Double
                let efficiencyPct: Double?, typicalAsleepMin: Double?, typicalRestorativeMin: Double?
                // The nights each usual stands on ("usually 7:40 h, from 12 nights").
                let typicalAsleepNights: Int, typicalRestorativeNights: Int
                // How loudly a night staged on patchy movement is captioned (`NightRecord.sparseNote`): it needs the
                // usual night, which is worked out here, so the caption is decided here too.
                let sparseNote: String
            }
            let sparseNote = NightRecord.sparseNote(sparse: args["stagingSparse"] as? Bool ?? false,
                                                    asleepMin: facts.asleepMin, typicalAsleepMin: facts.typicalAsleepMin,
                                                    partial: args["partialPercent"] is NSNumber)
            return CoreRead.json(Wire(inBedMin: facts.inBedMin, asleepMin: facts.asleepMin,
                                      restorativeMin: facts.restorativeMin, efficiencyPct: facts.efficiencyPct,
                                      typicalAsleepMin: facts.typicalAsleepMin,
                                      typicalRestorativeMin: facts.typicalRestorativeMin,
                                      typicalAsleepNights: facts.typicalAsleepNights,
                                      typicalRestorativeNights: facts.typicalRestorativeNights,
                                      sparseNote: sparseNote.rawValue))
        case "sleep.glance":
            // Last night against the usual and the week behind it (`SleepGlance`), for Today's Last night and Sleep
            // duration cards. The night's minutes and the day rows come from the screen, as for `sleep.nightFacts`.
            let rows = (args["days"] as? [[String: Any]] ?? []).compactMap { row in
                (row["day"] as? String).map { (day: $0, asleepMin: (row["asleepMin"] as? NSNumber)?.doubleValue) }
            }
            let g = SleepGlance.make(asleepMinutes: (args["asleepMin"] as? NSNumber)?.intValue,
                                     wakeDay: args["wakeDay"] as? String, days: rows,
                                     today: args["today"] as? String ?? LogicalDay.key(Date()))
            // Each night also in words, for the chart read aloud.
            struct Night: Encodable { let day: String, minutes: Int?, text: String? }
            struct Wire: Encodable {
                let line: String?, usualText: String?, usualMinutes: Int?, averageMinutes: Int?
                let axisHours: Int, week: [Night]
            }
            return CoreRead.json(Wire(line: SleepGlanceText.againstUsual(g), usualText: SleepGlanceText.usual(g),
                                      usualMinutes: g.usualMinutes, averageMinutes: g.averageMinutes,
                                      axisHours: SleepGlanceText.axisHours(g), week: g.week.map {
                                          Night(day: $0.day, minutes: $0.minutes,
                                                text: $0.minutes.map(MomentumBuilder.durationText))
                                      }))
        case "sleep.tomorrowCharge":
            // Tomorrow morning's Charge in the evening (`TomorrowChargeEstimate`): an estimate with its range, only in
            // the evening, only on recent scored nights. The day rows come from the screen, as for `sleep.nightFacts`;
            // the rules and the range are worked out here, once, so both phones show it at the same hours.
            func number(_ row: [String: Any], _ key: String) -> Double? { (row[key] as? NSNumber)?.doubleValue }
            let rows = (args["days"] as? [[String: Any]] ?? []).compactMap { row -> TomorrowChargeEstimate.Day? in
                guard let day = row["day"] as? String else { return nil }
                return TomorrowChargeEstimate.Day(day: day, charge: number(row, "charge"), effort: number(row, "effort"),
                                                  asleepMin: number(row, "asleepMin"))
            }
            let now = Date()
            guard let e = TomorrowChargeEstimate.estimate(days: rows, todayKey: LogicalDay.key(now),
                                                          needMin: (args["needMin"] as? NSNumber)?.doubleValue, now: now)
            else { return "null" }
            struct Wire: Encodable {
                let charge: Int, low: Int, high: Int, assumedSleepHours: Double, sleepNights: Int, nights: Int
                let building: Bool
            }
            return CoreRead.json(Wire(charge: e.charge, low: e.low, high: e.high, assumedSleepHours: e.assumedSleepHours,
                                      sleepNights: e.sleepNights, nights: e.nights, building: e.building))
        case "sleep.nightHeartRate":
            // The heart rate around the night on screen (`NightHeartRate`): the half hour before sleep against the
            // usual, and asleep against the waking hours before. Each side is null when its data fall short.
            guard let onset = (args["onset"] as? NSNumber)?.intValue, let wake = (args["wake"] as? NSNumber)?.intValue
            else { return "null" }
            let r = await NightHeartRate.read(reader: reader, onset: onset, wake: wake)
            struct PreSleepWire: Encodable { let meanBpm: Int, usualBpm: Int, deltaBpm: Int, nights: Int, provisional: Bool }
            struct DipWire: Encodable { let asleepBpm: Int, awakeBpm: Int, percentLower: Int, awakeHours: Double }
            struct Wire: Encodable { let preSleep: PreSleepWire?, dip: DipWire? }
            return CoreRead.json(Wire(
                preSleep: r.preSleep.map { PreSleepWire(meanBpm: $0.meanBpm, usualBpm: $0.usualBpm, deltaBpm: $0.deltaBpm,
                                                        nights: $0.nights, provisional: $0.provisional) },
                dip: r.dip.map { DipWire(asleepBpm: $0.asleepBpm, awakeBpm: $0.awakeBpm, percentLower: $0.percentLower,
                                         awakeHours: $0.awakeHours) }))
        case "sleep.stageTypical":
            // The stages graph's answer to a tapped stage: the wearer's usual range for each stage over the
            // thirty stored nights before it and where this night's minutes fall against it (`StageTypicalRange`, the
            // resolver the Mac and iPhone graphs read). The day rows come from the screen, as for
            // `sleep.nightFacts`; the night's own minutes too, so the verdict is about the night on screen.
            func number(_ row: [String: Any], _ key: String) -> Double? { (row[key] as? NSNumber)?.doubleValue }
            let nights = (args["nights"] as? [[String: Any]] ?? []).map {
                StageTypicalRange.NightRow(asleepMin: number($0, "asleepMin"), lightMin: number($0, "lightMin"),
                                           deepMin: number($0, "deepMin"), remMin: number($0, "remMin"),
                                           efficiency: number($0, "efficiency"), day: $0["day"] as? String)
            }
            // The night on screen, by its end: the range is the nights filed before its wake day, as on the Apple
            // screens (the core names the day, so both platforms file the night alike).
            let before = (args["nightEndTs"] as? NSNumber).map { StoreReader.sleepEndDayKey($0.intValue) }
            let minutes = args["minutes"] as? [String: Any] ?? [:]
            struct Entry: Encodable { let lo: Double, hi: Double, mean: Double, verdict: String }
            var out: [String: Entry] = [:]
            for stage in StageTypicalRange.Stage.allCases {
                guard let range = StageTypicalRange.range(stage, nights: nights, before: before) else { continue }
                let tonight = (minutes[stage.rawValue] as? NSNumber)?.doubleValue ?? 0
                out[stage.rawValue] = Entry(lo: range.lo, hi: range.hi, mean: range.mean,
                                            verdict: StageTypicalRange.verdict(minutes: tonight, range: range).rawValue)
            }
            return CoreRead.json(out)
        case "energy.today":
            guard let s = await CoreEnergyDetail.today(reader: reader, settings: CoreGoalEnergy.settings(args)) else { return "null" }
            return CoreRead.json(s)
        case "energy.detail":
            return CoreRead.json(await CoreEnergyDetail.read(reader: reader, settings: CoreGoalEnergy.settings(args),
                                                             day: string("day"), comparison: string("comparison")))
        case "energy.measuredBasal":
            // iOS `EnergyPlanModel.measuredRate`: a measured resting rate for the body on its day, kept as its ratio
            // to Mifflin–St Jeor (`MeasuredRestingRate`), with whether it is within 40 % of the equation.
            guard let kcal = (args["kcalPerDay"] as? NSNumber)?.doubleValue,
                  let weight = (args["weightKg"] as? NSNumber)?.doubleValue,
                  let height = (args["heightCm"] as? NSNumber)?.doubleValue,
                  let age = (args["age"] as? NSNumber)?.doubleValue,
                  let rate = MeasuredRestingRate.make(kcalPerDay: kcal, day: string("day"), weightKg: weight,
                                                      heightCm: height, age: age, sex: string("sex"))
            else { return #"{"error":"invalid"}"# }
            return CoreRead.json(["rate": rate.encodedJSON(), "plausible": rate.isPlausible ? "true" : "false"])
        case "energy.switchFormula":
            // Append-only, as `EnergyPlanStore.switchFormula` does on Apple: the switch applies from today.
            guard let formula = BasalFormula(rawValue: string("formula")) else { return #"{"error":"invalid"}"# }
            let next = BmrFormulaLog.decode(string("log")).appending(formula, effectiveFrom: StoreReader.localDayKey(Date()))
            return CoreRead.json(["log": next.encodedJSON()])
        case "energy.recordIntake":
            guard let kcal = (args["kcal"] as? NSNumber)?.doubleValue else { return #"{"error":"invalid"}"# }
            return ok(await CoreEnergyPlan.recordIntake(store: store, kcal: kcal))
        case "healthConnect.store": return await CoreSql.storeHealthConnect(args)
        case "healthConnect.workoutHeartRate":
            // Health Connect sessions' heart rate, filed by the minute beside each session, then their Effort from
            // the shared fill (`WorkoutHeartRateFills.fillHealthConnect`), as iOS fills Apple Health's workouts.
            let maxHR = (args["maxHR"] as? NSNumber)?.doubleValue ?? Double(StrainScorer.defaultMaxHR())
            var starts: [Int] = []
            for w in args["workouts"] as? [[String: Any]] ?? [] {
                guard let start = (w["startTs"] as? NSNumber)?.intValue, let sport = w["sport"] as? String else { continue }
                starts.append(start)
                let samples = (w["samples"] as? [[NSNumber]] ?? []).compactMap { p in
                    p.count == 2 ? (ts: p[0].intValue, bpm: p[1].doubleValue) : nil
                }
                try? await WorkoutHeartRateFills.fileHealthConnectMinutes(store: store, startTs: start, sport: sport, samples: samples,
                                                                          writer: w["writer"] as? String)
            }
            guard let lo = starts.min(), let hi = starts.max() else { return #"{"filled":0}"# }
            let outcome = (try? await WorkoutHeartRateFills.fillHealthConnect(reader: reader, from: lo, to: hi, maxHR: maxHR)) ?? .untouched
            return #"{"filled":\#(outcome.filled)}"#
        case "cycle.read":
            // The cycle page from the reading the iPhone runs (`CycleReading.swift`): phase, snapshot, pattern, log.
            return CoreRead.json(await CoreCycle.read(reader: reader, showFertile: (args["showFertile"] as? Bool) ?? true,
                learning: (args["learning"] as? Bool) ?? false,
                dismissedWorkouts: args["dismissedWorkouts"] as? [String] ?? [],
                context: CycleContext.stored(args["context"] as? String)))
        case "health.illness":
            // The illness heads-up from the reading the iPhone runs (`IllnessSignalReading`), cycle context included.
            return await CoreIllness.run(args: args, reader: reader)
        case "cycle.phase":
            // The one gate (`CycleAudience`, `CycleContext`) and the one resolved phase (`CycleCurrentPhase`).
            guard let phase = await CoreCycle.phase(reader: reader, sex: args["sex"] as? String ?? "female",
                                                    bodyFormulaSex: args["bodyFormulaSex"] as? String ?? "",
                                                    trackingOn: args["trackingOn"] as? Bool ?? true,
                                                    context: CycleContext.stored(args["context"] as? String))
            else { return "null" }
            return CoreRead.json(phase)
        case "cycle.coachGate":
            // The inputs of the one cycle gate the shared coach reads from its own defaults
            // (`CycleAwarenessPrefs.coachMayReadPhase`, phase 3 Q55): sex, body formulas, tracking, the profile
            // state and the separate consent to share the phase with the coach. Android keeps them in its own
            // preferences and hands them in before the coach runs, so the phase reaches the coach (its context,
            // and Momentum rewording through `MomentumWords`) under exactly the gate the iPhone applies.
            CoreCycle.storeCoachGate(sex: args["sex"] as? String ?? "", bodyFormulaSex: args["bodyFormulaSex"] as? String ?? "",
                                     trackingOn: args["trackingOn"] as? Bool ?? false,
                                     context: args["context"] as? String ?? "",
                                     consent: args["consent"] as? Bool ?? false)
            return CoreRead.json(["coachMayReadPhase": CycleAwarenessPrefs.coachMayReadPhase()])
        case "cycle.saveLog":
            // Today's notes, and a new period start when flow begins with none in the last ten days.
            let decoder = JSONDecoder()
            func day(_ k: String) -> CoreCycle.LogDay? {
                (args[k] as? [String: Any]).flatMap { try? JSONSerialization.data(withJSONObject: $0) }
                    .flatMap { try? decoder.decode(CoreCycle.LogDay.self, from: $0) }
            }
            guard let log = day("log"), let previous = day("previous") else { return #"{"error":"invalid"}"# }
            let started = await CoreCycle.save(store: store, day: string("day"), log: log, previous: previous,
                                               starts: args["starts"] as? [String] ?? [])
            return CoreRead.json(["ok": true, "startLogged": started])
        case "rhythm.snapshot":
            return CoreRead.json(await CoreRhythmAge.snapshot(reader: reader))
        case "steps.setSource":
            // Where daily steps come from (`StepsSource`): the choice, and the AgeLess weeks, the only stored values
            // that read steps, rebuilt by the next pass as on the iPhone.
            guard let source = StepsSource(rawValue: string("source")) else { return #"{"error":"invalid"}"# }
            UserDefaults.standard.set(source.rawValue, forKey: StepsSource.defaultsKey)
            try? await DailyAnalysis.deleteHealthspanWeeks(store: store, deviceId: reader.activeDeviceId)
            return ok(true)
        case "ageless.snapshot", "ageless.latest":
            // The age to the fraction of a year from the date of birth when the host sends one (`ExactAge`, as the
            // iPhone computes it), else the age it sent.
            let age = ExactAge.years(dateOfBirthMillis: (args["dobMillis"] as? NSNumber)?.doubleValue,
                                     fallback: double("age", 0))
            return CoreRead.json(op == "ageless.snapshot"
                ? await CoreAgeLess.snapshot(reader: reader, age: age, sex: string("sex"))
                : await CoreAgeLess.latest(reader: reader, age: age, sex: string("sex")))
        case "activity.list":
            return CoreRead.json(await CoreActivity.list(reader: reader, args: args))
        case "activity.answer":
            return ok(await CoreActivity.answer(reader: reader, args: args))
        case "activity.undo":
            return ok(await CoreActivity.undo(reader: reader, args: args))
        case "yesterday.answer":
            // "How was yesterday?" (Q72): `effort` with the session (`startTs`, `sport`, `sessionId`) and/or `soreness`.
            var done = true
            if let e = (args["effort"] as? String).flatMap(YesterdayCheck.Effort.init(rawValue:)) {
                done = await YesterdayAnswer.effort(store: store, e, startTs: (args["startTs"] as? NSNumber)?.intValue ?? 0,
                                                    sport: string("sport"), sessionId: args["sessionId"] as? String)
            }
            if let s = (args["soreness"] as? String).flatMap(YesterdayCheck.Soreness.init(rawValue:)) {
                YesterdayAnswer.soreness(s, today: StoreReader.localDayKey(Date()))
            }
            return ok(done)
        case "fitness.progress":
            return CoreRead.json(CoreFitness.progress(args))
        case "fitness.record":
            return CoreFitness.record(args, today: StoreReader.localDayKey(Date()))
        case "fitness.selfTests":
            return CoreRead.json(CoreFitness.selfTests(age: (args["age"] as? NSNumber)?.intValue,
                                                       today: StoreReader.localDayKey(Date())))
        case "fitness.selfRecord":
            return CoreFitness.selfRecord(args, today: StoreReader.localDayKey(Date()))
        case "fitness.sport":
            return (args["kind"] as? String).flatMap(FitnessFieldTests.Kind.init(rawValue:))?.sport ?? "Running"
        case "fitness.texts":
            return CoreRead.json(CoreFitness.texts())
        case "fitness.whatWorks":
            return CoreRead.json(await CoreFitness.whatWorks(reader: reader, today: StoreReader.localDayKey(Date()),
                                                             now: Int(Date().timeIntervalSince1970)))
        case "fitness.profile":
            return CoreRead.json(await CoreFitness.profile(reader: reader, manualVO2: manualVO2(args),
                                                           today: StoreReader.localDayKey(Date()),
                                                           now: Int(Date().timeIntervalSince1970)))
        default:
            return nil
        }
    }
}
