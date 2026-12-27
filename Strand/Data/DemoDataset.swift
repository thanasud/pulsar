import Foundation
import StrandAnalytics
import StrandCore
import StrandTraining
import WhoopStore

/// A complete, self-contained demo account, written once into the store so every screen and every tile has
/// something to show without a strap and without an import.
///
/// Why it lives here (owner, 2026-11-18): Android has had a seeder like this since its Demo flavour began,
/// the iPhone never did, so checking a tile on both phones meant comparing a filled card against an empty
/// one. That is not a comparison of design, it is a comparison of data, and it hid a real fault for an
/// evening: a weight tile on Android was not ugly, it was EMPTY. One dataset, described once, seeded by
/// both, removes that whole class of confusion.
///
/// Deterministic by construction: a fixed seed and a generator written out here rather than the platform's,
/// so the same day's figures come out identical on an iPhone and on an emulator, and identical again
/// tomorrow. Synthetic throughout; nothing here is anybody's biometric data. The values are physiologically
/// plausible and correlated the way the real ones are (recovery follows HRV, sleep and resting heart rate;
/// effort follows the workouts; fitness drifts slowly upward), so trends, ranges and insights read like an
/// account rather than like noise.
///
/// The caller gates it to a debug build. It refuses to run when the device already holds days, so it can
/// never overwrite a real account.
///
/// Analysis migration required: no. Seeded rows are ordinary stored inputs; the usual analysis reads them.
public enum DemoDataset {

    public static let deviceId = "my-whoop"
    /// Where the engine writes its derived weekly scores, and so where the demo must write them too, or the
    /// fitness age, VO₂max, vitality and body age tiles read empty while everything around them is full.
    public static let computedDeviceId = "my-whoop-noop"
    static let appleId = "apple-health"
    /// 200 days: long enough for a thirty-day curve to have a shape and a ninety-day change to exist, and
    /// longer than AgeLess's 182-day window, so the demo's AgeLess stands on a full half year instead of
    /// "still settling" (owner, 2026-12-11).
    public static let days = 200

    /// Effort is stored on the 0 to 100 axis; the generator thinks in the old 0 to 21 and rescales.
    static let strainScale = 100.0 / 21.0

    /// Seed the store unless it already holds days for the demo device.
    ///
    /// - Returns: true when it wrote, false when it found an account already there and left it alone.
    @discardableResult
    public static func seedIfEmpty(store: WhoopStore, today: Date = Date()) async throws -> Bool {
        let last = try await store.dailyMetrics(deviceId: deviceId, from: "0000-01-01", to: "9999-12-31")
        guard last.isEmpty else { return false }
        try await seed(store: store, today: today)
        return true
    }

    static func seed(store: WhoopStore, today: Date) async throws {
        let plan = build(today: today)
        // The days as they were lived: five without the strap, four ill, and a strap changed on the way.
        let lastDay = dayKey(today)
        let daily = DemoTrendsSeed.lived(plan.daily, today: lastDay)
        let nights = DemoTrendsSeed.lived(plan.sleeps, today: lastDay)
        _ = try await store.upsertDailyMetrics(daily, deviceId: deviceId)
        // The same days and nights under the computed owner too, as a strap NOOP scores itself keeps them. AgeLess
        // reads only NOOP's own scored days (`DailyAnalysis.healthspanDays`), so without these the demo's AgeLess
        // had no night at all and named every core measure as missing (seen in the simulator 2026-12-11).
        _ = try await store.upsertDailyMetrics(daily, deviceId: computedDeviceId)
        _ = try await store.upsertSleepSessions(nights, deviceId: computedDeviceId)
        _ = try await store.upsertBodyWeights(plan.weights)
        _ = try await store.upsertSleepSessions(nights, deviceId: deviceId)
        _ = try await store.upsertMetricSeries(DemoTrendsSeed.lived(plan.series, today: lastDay), deviceId: deviceId)
        _ = try await store.upsertMetricSeries(DemoTrendsSeed.lived(plan.computedSeries, today: lastDay), deviceId: computedDeviceId)
        _ = try await store.upsertMetricSeries(plan.hydration, deviceId: "hydration")
        _ = try await store.upsertAppleDaily(plan.apple, deviceId: appleId)
        await DemoTrendsSeed.seed(store: store, now: today)
        if !plan.whoopWorkouts.isEmpty { _ = try await store.upsertWorkouts(plan.whoopWorkouts, deviceId: deviceId) }
        if !plan.appleWorkouts.isEmpty { _ = try await store.upsertWorkouts(plan.appleWorkouts, deviceId: appleId) }
        if !plan.cycle.isEmpty { _ = try await store.upsertMetricSeries(plan.cycle, deviceId: CycleTrackingStore.sourceId) }
        // The logged lifts, as NOOP's own workouts, and the phone-recorded runs with their splits and heart
        // rate, the two things the Training Studio's athlete model learns from. The lifts' exercise definitions
        // go first: the app stores the whole catalogue only when Training first opens, and the first daily pass
        // runs before that, so without them its athlete model met eight unknown ids and learned no 1RM by name
        // and no volume per muscle (seen in the simulator 2026-12-11). The later full seed finds them stored.
        let named = Set(plan.lifts.flatMap { $0.exercises.map(\.exerciseId) })
        let definitions = (TrainingStarterCatalog.exercises + BundledExerciseCatalog.exercises)
            .filter { named.contains($0.id) }
        try await store.upsertTrainingExercises(definitions, nowTs: Int(today.timeIntervalSince1970))
        try await store.upsertNativeWorkouts(plan.lifts)
        for run in plan.recordedRuns {
            let envelope = RecordingEnvelope(id: run.id, deviceId: deviceId, row: run.row, timeline: run.timeline)
            let payload = String(decoding: try JSONEncoder().encode([envelope]), as: UTF8.self)
            try await store.saveWorkoutRecording(run.row, deviceId: deviceId, payloadJSON: payload,
                                                 computedEnergy: false)
        }
        // The plan last: its week references its routines, and `upsertTrainingPlan` is the call that
        // writes them in that order.
        //
        // The test is NOT whether a plan exists. Every fresh store already carries one, written by the
        // migration that gave routines a plan to belong to: no title, no week, active. So "is there a
        // plan" is false on a brand-new store and the demo plan was silently skipped (2026-11-19). The
        // honest test is whether anybody has set one up, which is a title or a week; the untouched plan
        // from the migration has neither, and it is taken away with the same breath, or Training would
        // show the demo's plan beside a nameless empty one.
        let existing = (try? await store.trainingPrograms()) ?? []
        if existing.allSatisfy({ $0.title.isEmpty && $0.schedule.isEmpty }) {
            let p = program(today: today)
            try await store.upsertTrainingPlan(p.program, routines: p.routines)
            for blank in existing where blank.id != p.program.id {
                try? await store.deleteTrainingProgram(id: blank.id)
            }
            try await seedTrainingChanges(store: store, today: today)
        }
    }

    /// Two entries for "Changes to your plan": a set a workout added, which can be taken back, and one from the coach
    /// that was. Both are drawn from the routines as stored, because an undo needs them unchanged. Fixed ids, so that a
    /// second seed replaces them.
    static func seedTrainingChanges(store: WhoopStore, today: Date) async throws {
        let routines = try await store.trainingRoutines().filter { ($0.exercises.first?.sets.count ?? 0) > 1 }
        let now = Int(today.timeIntervalSince1970)
        func fewer(_ routine: TrainingRoutine) -> TrainingRoutine {
            var value = routine
            value.exercises[0].sets.removeLast()
            return value
        }
        if let routine = routines.first {
            try await store.recordTrainingChange(.init(
                id: UUID(uuidString: "D0000000-0000-4000-A000-0000000000C1")!, at: now - 2 * 86_400, source: .workout,
                routinesBefore: [fewer(routine)], routinesAfter: [routine]))
        }
        if let routine = routines.dropFirst().first {
            try await store.recordTrainingChange(.init(
                id: UUID(uuidString: "D0000000-0000-4000-A000-0000000000C2")!, at: now - 5 * 86_400, source: .coach,
                routinesBefore: [routine], routinesAfter: [fewer(routine)], undoneAt: now - 4 * 86_400))
        }
    }

    /// Everything the seed writes, built without touching a store, so a test can read the figures.
    public struct Plan {
        public let daily: [DailyMetric]
        /// The weigh-ins themselves, in the store the weight tile and the body page actually read. Without
        /// them the tile said "No data yet" on a phone whose every other tile was full, which is precisely
        /// the kind of hole this dataset exists to close.
        public let weights: [BodyWeightRow]
        public let sleeps: [CachedSleepSession]
        public let series: [MetricPoint]
        public let computedSeries: [MetricPoint]
        /// The day's water, where the hydration tile and its page read it (`HydrationRead`).
        public let hydration: [MetricPoint]
        public let apple: [AppleDaily]
        public let whoopWorkouts: [WorkoutRow]
        public let appleWorkouts: [WorkoutRow]
        /// What the wearer noted about their cycle, under its own isolated source
        /// (`CycleTrackingStore`): period starts, the flow of the first days, and a few symptoms and
        /// moods. Awareness only, as the cycle page is; none of it reaches a score.
        ///
        /// Seeded whatever the demo person's cycle looks like, because the card appears to anybody who has
        /// logged a start (`!starts.isEmpty`), and a page nobody can reach in the demo is a page nobody
        /// checks. The physiology is NOT shaped to a cycle here: that is what `--demo-cycle` does on the
        /// Apple side, where the whole dataset is rebuilt around one.
        public let cycle: [MetricPoint]
        /// The strength sessions with every set, logged in NOOP against the plan's two routines: loads that
        /// climb over the half year, reps inside the routine's range, an effort rating on every working set.
        public let lifts: [NativeWorkout]
        /// The runs of the last eight weeks, recorded with the phone: 1 km splits and heart rate every five
        /// seconds, so pace, drift and the near-maximal efforts behind a critical speed are all in the data.
        public let recordedRuns: [RecordedRun]
    }

    /// One phone-recorded run: its workout row and the timeline the recorder would have stored with it.
    public struct RecordedRun {
        public let id: UUID
        public let row: WorkoutRow
        public let timeline: WorkoutRecordingTimeline
    }

    /// The stored form of a recording (`CompletedWorkoutRecording` in the app): id, owner, row and timeline.
    /// A demo run has no route, which the app's decoder allows.
    struct RecordingEnvelope: Encodable {
        let id: UUID
        let deviceId: String
        let row: WorkoutRow
        let timeline: WorkoutRecordingTimeline
    }

    /// The demo's training plan with its two routines, so Training has a week and Today has a session to
    /// name. Written through `upsertTrainingPlan`, which writes the routines before the week that
    /// references them.
    ///
    /// The exercises are the shipped catalogue's own ids. `DemoDatasetTests` holds every one of them
    /// against that catalogue, so a catalogue change cannot leave the demo plan pointing at nothing — the
    /// plan would still write, and its days would simply be blank.
    /// The demo's long-term goals, so the goals page, the Today goal card and the coach's goal reads have
    /// something true to stand on.
    ///
    /// Three, all measurable from what this dataset already wrote, and all template-free kinds: a weight
    /// goal whose baseline IS the dataset's last weigh-in, four sessions a week, and seven and a half
    /// hours of sleep. A goal whose baseline disagreed with the history behind it would make every
    /// progress reading in the app wrong at once, which is the opposite of what a demo account is for.
    static func goals(today: Date = Date()) -> [CoachGoal] {
        let weight = build(today: today).weights.last?.weightKg ?? 79.5
        let created = today.addingTimeInterval(-42 * 86_400)
        return [
            CoachGoal(id: UUID(uuidString: "D0000000-0000-4000-B000-000000000001")!, kind: .weight,
                      title: "Down to \(Int((weight - 4).rounded())) kg", baseline: weight,
                      target: (weight - 4).rounded(), targetDate: today.addingTimeInterval(84 * 86_400),
                      motivation: "Lighter on the hills.", createdAt: created),
            CoachGoal(id: UUID(uuidString: "D0000000-0000-4000-B000-000000000002")!, kind: .consistency,
                      title: "Train four times a week", baseline: 3, target: 4,
                      targetDate: today.addingTimeInterval(56 * 86_400),
                      motivation: "Keep the habit through the winter.", createdAt: created),
            CoachGoal(id: UUID(uuidString: "D0000000-0000-4000-B000-000000000003")!, kind: .sleep,
                      title: "Seven and a half hours a night", baseline: 7.1, target: 7.5,
                      targetDate: today.addingTimeInterval(70 * 86_400), createdAt: created),
        ]
    }

    /// Writes those goals through the one goal store both platforms read, unless the wearer has goals of
    /// their own. Apple calls it on the demo launch; the Android core calls it inside the host that holds
    /// the persisted goal image, which is the only place on that phone where this store is the real one.
    @MainActor
    @discardableResult
    public static func seedGoalsIfEmpty(today: Date = Date()) -> Bool {
        guard CoachGoalStore.shared.goals.isEmpty else { return false }
        CoachGoalStore.shared.goals = goals(today: today)
        return true
    }

    public static func program(today: Date = Date()) -> (program: TrainingProgram, routines: [TrainingRoutine]) {
        func sets(_ count: Int, _ low: Int, _ high: Int, kg: Double) -> [RoutineSetPlan] {
            (0..<count).map { _ in RoutineSetPlan(targetWeightKg: kg, repsMin: low, repsMax: high) }
        }
        let push = TrainingRoutine(
            id: UUID(uuidString: "D0000000-0000-4000-A000-000000000001")!, title: "Push",
            exercises: [
                RoutineExercise(exerciseId: "noop:barbell-bench-press", sets: sets(4, 5, 8, kg: 72.5), restSeconds: 180),
                RoutineExercise(exerciseId: "noop:overhead-press", sets: sets(3, 8, 10, kg: 42.5), restSeconds: 150),
                // One set fewer than the log holds, so a finished session has something its routine could keep.
                RoutineExercise(exerciseId: "noop:lateral-raise", sets: sets(2, 12, 15, kg: 12), restSeconds: 90),
                RoutineExercise(exerciseId: "noop:triceps-pushdown", sets: sets(3, 10, 12, kg: 30), restSeconds: 90),
            ])
        let pull = TrainingRoutine(
            id: UUID(uuidString: "D0000000-0000-4000-A000-000000000002")!, title: "Pull and legs",
            exercises: [
                RoutineExercise(exerciseId: "noop:back-squat", sets: sets(4, 5, 8, kg: 95), restSeconds: 210),
                RoutineExercise(exerciseId: "noop:romanian-deadlift", sets: sets(3, 6, 8, kg: 85), restSeconds: 180),
                RoutineExercise(exerciseId: "noop:barbell-row", sets: sets(2, 8, 10, kg: 60), restSeconds: 150),
                RoutineExercise(exerciseId: "exdb:0017", sets: sets(3, 6, 10, kg: 0), restSeconds: 120),
            ])
        let program = TrainingProgram(
            id: UUID(uuidString: "D0000000-0000-4000-A000-00000000000F")!, title: "Upper and lower, twice a week",
            kind: .strength, notes: "The demo account's plan.",
            // The third week of a block whose sets rise with the answers after a session (`VolumeRamp`), so Strength
            // has a week to show.
            block: TrainingProgramBlock(weeks: 6, startedOn: dayKey(today.addingTimeInterval(-16 * 86_400)),
                                        volumeRamp: VolumeRampPlan(experience: .intermediate)),
            schedule: [.monday: [push.id], .tuesday: [pull.id], .thursday: [push.id], .friday: [pull.id]],
            isActive: true, createdAt: Int(today.timeIntervalSince1970) - 60 * 86_400,
            updatedAt: Int(today.timeIntervalSince1970) - 7 * 86_400)
        return (program, [push, pull])
    }

    /// The demo wearer's own facts, which live in the profile rather than in the store.
    ///
    /// Without them the demo account has a history and no body, and every screen that needs one reads
    /// empty while everything around it is full: the calorie goal (its formula burn needs a weight, a
    /// height, years and a cohort), the heart-rate zones, the body composition, AgeLess. That is how the
    /// Nutrition tile came to say "– left today" over seven logged days, on both phones at once
    /// (2026-11-19). Synthetic throughout; nobody's figures.
    ///
    /// The weight is NOT a figure of its own: it is the last weigh-in this dataset wrote. A profile weight
    /// that disagreed with the scale would be precisely the fault this dataset exists to expose.
    public struct Person: Equatable, Sendable, Codable {
        public let ageYears: Int
        /// "male" or "female", as the profile stores it.
        public let sex: String
        public let heightCm: Double
        public let waistCm: Double
        public let weightKg: Double
    }

    public static func person(today: Date = Date()) -> Person {
        Person(ageYears: 34, sex: "male", heightCm: 182, waistCm: 86,
               weightKg: build(today: today).weights.last?.weightKg ?? 79.5)
    }

    public static func build(today: Date = Date()) -> Plan {
        var rng = Generator(seed: 0xC0FFEE)
        var daily: [DailyMetric] = [], sleeps: [CachedSleepSession] = [], weights: [BodyWeightRow] = []
        var cycle: [MetricPoint] = []
        var series: [MetricPoint] = [], computed: [MetricPoint] = [], hydration: [MetricPoint] = []
        var apple: [AppleDaily] = [], whoopWorkouts: [WorkoutRow] = [], appleWorkouts: [WorkoutRow] = []
        var lifts: [NativeWorkout] = [], recordedRuns: [RecordedRun] = []

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let start = calendar.startOfDay(for: today).addingTimeInterval(-Double(days - 1) * 86_400)

        var weight = 79.5
        var fitness = 0.0
        // The training is decided first and drawn from a generator of its own, so the day's recovery and
        // effort follow the sessions, and the sessions' sets and splits never shift the physiology's figures.
        var week = schedule(start: start, calendar: calendar)
        // Today keeps only what is already over: a session at six this evening must not stand as done at four in
        // the afternoon (seen 2026-12-11: today's Pull and legs was logged, so the plan pointed at Monday).
        if let last = week.indices.last {
            let lastDate = start.addingTimeInterval(Double(last) * 86_400)
            let weekday = calendar.component(.weekday, from: lastDate)
            let weekend = weekday == 1 || weekday == 7
            let hourNow = calendar.component(.hour, from: today)
            week[last] = Array(week[last].enumerated()
                .prefix { sessionHour(slot: $0.offset, weekend: weekend) + 2 <= hourNow }.map(\.element))
        }
        var training = Generator(seed: 0x5EED_2026)

        for i in 0..<days {
            let date = start.addingTimeInterval(Double(i) * 86_400)
            let day = dayKey(date)
            let weekday = calendar.component(.weekday, from: date)   // 1 = Sunday
            let weekend = weekday == 1 || weekday == 7
            fitness += 0.012

            let workoutCount = week[i].count

            let totalSleep = clamp(rng.gauss(430, 35), 300, 540)
            let efficiency = clamp(rng.gauss(89, 4), 72, 98)
            let deep = clamp(totalSleep * rng.gauss(0.20, 0.03), 35, 130)
            let rem = clamp(totalSleep * rng.gauss(0.23, 0.03), 45, 150)
            let light = max(totalSleep - deep - rem, 60)
            let disturbances = Int(clamp(rng.gauss(6, 3), 0, 18))

            let hrv = clamp(rng.gauss(78 + fitness * 1.5, 12) + (weekend ? 6 : 0) - Double(workoutCount) * 4, 28, 150)
            let rhr = Int(clamp(rng.gauss(56 - fitness * 0.4, 3) + Double(workoutCount) * 1.2, 42, 70))
            let spo2 = clamp(rng.gauss(96.5, 0.8), 93, 100)
            // Both skin-temperature numbers, from one draw: the deviation the live pipeline computes and
            // the wrist temperature it is a deviation FROM. A demo with the deviation alone made every
            // tile say "+0.1 Δ°C", which is the thing the real app only falls back to (#1844).
            let skinTemp = clamp(rng.gauss(0, 0.25), -1.2, 1.4)
            let skinAbs = round2(33.6 + skinTemp)
            let resp = clamp(rng.gauss(14.6, 0.9), 11, 19)

            let recovery = clamp(40 + (hrv - 70) * 0.55 + (efficiency - 85) * 0.6 + (totalSleep - 420) * 0.03
                                 - Double(rhr - 55) * 1.4 - Double(disturbances) * 0.8 + rng.gauss(0, 5), 8, 99)
            let strain = clamp((workoutCount == 0 ? rng.gauss(7.5, 1.8)
                                : rng.gauss(13.5, 2.4) + Double(workoutCount - 1) * 2.5) * strainScale,
                               3 * strainScale, 100)

            daily.append(DailyMetric(day: day, totalSleepMin: round1(totalSleep), efficiency: round1(efficiency),
                                     deepMin: round1(deep), remMin: round1(rem), lightMin: round1(light),
                                     disturbances: disturbances, restingHr: rhr, avgHrv: round1(hrv),
                                     recovery: round1(recovery), strain: round1(strain),
                                     exerciseCount: workoutCount, spo2Pct: round1(spo2),
                                     skinTempDevC: round2(skinTemp), respRateBpm: round1(resp),
                                     skinTempC: skinAbs))

            // The night before this day, about 23:10, drifting half an hour either way.
            let bedtime = calendar.date(bySettingHour: 23, minute: 10, second: 0,
                                        of: date.addingTimeInterval(-86_400)) ?? date
            let onset = Int(bedtime.timeIntervalSince1970) + Int(rng.next() * 3600 - 1800)
            let inBed = Int((totalSleep + totalSleep * (100 - efficiency) / 100) * 60)
            // The mean heart rate of the main sleep, a few beats over the night's resting low, where the engine
            // writes it: AgeLess reads its resting-heart-rate measure from this series.
            computed.append(MetricPoint(day: day, key: "rhr_primary_session", value: Double(rhr) + 3))
            sleeps.append(CachedSleepSession(startTs: onset, endTs: onset + inBed, efficiency: round1(efficiency),
                                             restingHr: rhr, avgHrv: round1(hrv),
                                             stagesJSON: stagesJSON(deep: deep, rem: rem, light: light,
                                                                    awake: disturbances)))

            weight += rng.gauss(-0.02, 0.18)
            series.append(MetricPoint(day: day, key: "weightKg", value: round2(weight)))
            // Not every day: a wearer steps on the scales now and then, and "last weighed two days ago" is
            // one of the facts the wider tile is supposed to be able to say.
            if i % 3 != 1 {
                let at = Int(date.timeIntervalSince1970) + 7 * 3600
                weights.append(BodyWeightRow(id: "demo-\(day)", deviceId: "noop-weight", day: day, takenAt: at,
                                             weightKg: round2(weight), source: "noop-weight"))
            }
            series.append(MetricPoint(day: day, key: "bodyFatPct",
                                      value: round1(clamp(18 - fitness * 0.2 + rng.gauss(0, 0.4), 10, 24))))
            let need = clamp(totalSleep + rng.gauss(25, 20), 420, 560)
            series.append(MetricPoint(day: day, key: "sleep_performance",
                                      value: round1(min(totalSleep / need * 100, 100))))
            series.append(MetricPoint(day: day, key: "sleep_consistency",
                                      value: round1(clamp(rng.gauss(80, 8), 40, 100))))
            series.append(MetricPoint(day: day, key: "sleep_need_min", value: round1(need)))
            series.append(MetricPoint(day: day, key: "sleep_debt_min", value: round1(max(need - totalSleep, 0))))

            // Water, in millilitres: most days near the goal, some well short, because a tile that always
            // reads "done" says nothing about the day it is on.
            hydration.append(MetricPoint(day: day, key: "hydration",
                                         value: (clamp(rng.gauss(2300, 700), 400, 4200) / 50).rounded() * 50))

            let steps = Int(clamp(rng.gauss(8500, 2600), 1200, 19000))
            apple.append(AppleDaily(day: day, steps: steps,
                                    activeKcal: round1(clamp(Double(steps) * 0.045 + Double(workoutCount) * 220,
                                                             120, 1400)),
                                    basalKcal: round1(rng.gauss(1650, 40)),
                                    vo2max: round1(clamp(46 + fitness * 0.3 + rng.gauss(0, 0.5), 38, 56)),
                                    avgHr: Int(rng.gauss(72, 5)), maxHr: Int(rng.gauss(150, 12)),
                                    walkingHr: Int(rng.gauss(108, 6)), weightKg: round2(weight)))

            var slot = 0
            for session in week[i] {
                let progress = Double(i) / Double(days - 1)
                let made = workout(session, date: date, slot: slot, weekend: weekend, dayIndex: i,
                                   progress: progress, dayStrain: strain, weightKg: weight,
                                   calendar: calendar, rng: &training)
                slot += 1
                if let lift = made.lift { lifts.append(lift) }
                if let run = made.recorded { recordedRuns.append(run); continue }
                if made.fromStrap { whoopWorkouts.append(made.row) } else { appleWorkouts.append(made.row) }
            }
        }

        // The weekly derived scores, stamped on Saturdays where the engine stamps them. Fitness age and body
        // age fall, VO₂max and vitality climb, so a year's tile has a direction rather than a flat line.
        var fitnessAge = 42.0, vo2 = 44.0, vitality = 55.0, bodyAge = 40.0
        for i in 0..<days {
            let date = start.addingTimeInterval(Double(i) * 86_400)
            guard calendar.component(.weekday, from: date) == 7 else { continue }
            let day = dayKey(date)
            computed.append(MetricPoint(day: day, key: "fitness_age",
                                        value: round1(clamp(fitnessAge + rng.gauss(0, 0.3), 34, 44))))
            computed.append(MetricPoint(day: day, key: "vo2max_est",
                                        value: round1(clamp(vo2 + rng.gauss(0, 0.4), 42, 52))))
            computed.append(MetricPoint(day: day, key: "vitality",
                                        value: round1(clamp(vitality + rng.gauss(0, 1), 40, 80))))
            computed.append(MetricPoint(day: day, key: "body_age",
                                        value: round1(clamp(bodyAge + rng.gauss(0, 0.3), 30, 45))))
            // The same change across the window as over the first 120 days, so a longer history does not
            // run the scores into their bounds and leave the recent months flat.
            let pace = 120.0 / Double(days)
            fitnessAge -= 0.75 * pace; vo2 += 0.75 * pace; vitality += 2 * pace; bodyAge -= 0.6 * pace
        }
        computed += rhythmRows(today: today, calendar: calendar)

        // Day stress exactly as a real import derives it, so the stress tile and its day read like an
        // imported account rather than like a second method.
        let rhrAll = daily.compactMap { $0.restingHr.map(Double.init) }
        let hrvAll = daily.compactMap(\.avgHrv)
        let (rMean, rSd) = meanStd(rhrAll), (hMean, hSd) = meanStd(hrvAll)
        if rSd > 0, hSd > 0 {
            for d in daily {
                guard let rhr = d.restingHr.map(Double.init), let hrv = d.avgHrv else { continue }
                let z = 0.6 * ((rhr - rMean) / rSd) - 0.6 * ((hrv - hMean) / hSd)
                series.append(MetricPoint(day: d.day, key: "stress", value: round2(clamp(1.5 + z, 0, 3))))
            }
        }

        // The cycle log: a 28-day cycle with today on day 12, so the page has a start behind it and a next
        // one ahead of it. Flow on the first four days of every cycle, and symptoms and moods on the most
        // recent one only, which is how a log actually reads: the near past is noted, the far past is not.
        for i in 0..<days {
            let date = start.addingTimeInterval(Double(i) * 86_400)
            let cycleDay = ((11 + i - (days - 1)) % 28 + 28) % 28 + 1
            let day = dayKey(date)
            if cycleDay == 1 {
                cycle.append(MetricPoint(day: day, key: CycleTrackingStore.periodStartKey,
                                         value: CycleTrackingStore.loggedValue))
            }
            if cycleDay <= 4 {
                cycle.append(MetricPoint(day: day, key: CycleLog.flowKey, value: Double([3, 4, 3, 2][cycleDay - 1])))
            }
            guard i > days - 29 else { continue }
            if cycleDay <= 3 {
                for id in ["cramps", "tired"] {
                    cycle.append(MetricPoint(day: day, key: CycleLog.symptomPrefix + id, value: 1))
                }
                cycle.append(MetricPoint(day: day, key: CycleLog.moodPrefix + "low", value: 1))
            } else if cycleDay == 13 {
                cycle.append(MetricPoint(day: day, key: CycleLog.ovulationTestKey, value: 1))
                cycle.append(MetricPoint(day: day, key: CycleLog.moodPrefix + "happy", value: 1))
            } else if cycleDay >= 25 {
                cycle.append(MetricPoint(day: day, key: CycleLog.symptomPrefix + "bloating", value: 1))
                cycle.append(MetricPoint(day: day, key: CycleLog.moodPrefix + "irritable", value: 1))
            }
        }

        return Plan(daily: daily, weights: weights, sleeps: sleeps, series: series, computedSeries: computed,
                    hydration: hydration, apple: apple, whoopWorkouts: whoopWorkouts, appleWorkouts: appleWorkouts,
                    cycle: cycle, lifts: lifts, recordedRuns: recordedRuns)
    }

    // MARK: - Training

    /// The demo person's training (owner, 2026-12-11: one person who fills both the Training Studio and
    /// AgeLess). The plan's Push on Monday and Thursday and its Pull and legs on Tuesday and Friday, after
    /// work; an easy run on Wednesday; a long run on Saturday; something light now and then on Sunday; and a
    /// week away about fifteen weeks ago, when only walks happened. In the last eight weeks every Saturday
    /// runs, and three of the four are 1, 2 and 3 km time trials, so the athlete model finds near-maximal
    /// efforts of different lengths to fit a critical speed through.
    enum Session: Equatable {
        case push, pull, easyRun, longRun, timeTrial(km: Int), walk, other(String)
    }

    /// The sessions of every day of the window, oldest first.
    /// The days the daily rhythm (`RhythmAge`) has a readout for, counted back from today.
    static let rhythmDays = 60

    /// The daily rhythm's stored readout for the last `rhythmDays` days, as the daily pass writes it: the rhythm
    /// age, the fitted curve and its hour profile. The demo has no per-second motion for the pass to read, so
    /// without these the page only said it was waiting for three days of wear. The rhythm age eases from about a
    /// year and a half older to half a year younger, so the history chart has a direction; the day peaks in the
    /// early afternoon with a quiet evening. A generator of its own, so the figures seeded before it keep theirs.
    /// The iPhone's `--demo-seed` account (`AppleDemoSeeder`) writes the same rows.
    public static func rhythmRows(today: Date, calendar: Calendar = .current) -> [MetricPoint] {
        var rng = Generator(seed: 0x52_48_59_54)
        var rows: [MetricPoint] = []
        let last = calendar.startOfDay(for: today)
        for i in 0..<rhythmDays {
            let day = dayKey(last.addingTimeInterval(-Double(rhythmDays - 1 - i) * 86_400))
            let progress = Double(i) / Double(max(rhythmDays - 1, 1))
            let mesor = round2(clamp(27 + 1.5 * progress + rng.gauss(0, 0.6), 22, 34))
            let amplitude = round2(clamp(22 + 2 * progress + rng.gauss(0, 0.6), 17, 30))
            let peak = round2(clamp(14.4 + rng.gauss(0, 0.3), 12.5, 16))
            rows.append(MetricPoint(day: day, key: DailyAnalysis.rhythmAdvanceKey,
                                    value: round2(1.6 - 2.2 * progress + rng.gauss(0, 0.2))))
            rows.append(MetricPoint(day: day, key: DailyAnalysis.rhythmMesorKey, value: mesor))
            rows.append(MetricPoint(day: day, key: DailyAnalysis.rhythmAmplitudeKey, value: amplitude))
            rows.append(MetricPoint(day: day, key: DailyAnalysis.rhythmPeakKey, value: peak))
            rows.append(MetricPoint(day: day, key: DailyAnalysis.rhythmSDKey, value: round2(1.1 + rng.gauss(0, 0.1))))
            rows.append(MetricPoint(day: day, key: DailyAnalysis.rhythmHoursKey, value: 168))
            for hour in 0..<24 {
                let fitted = RhythmAge.fittedActivity(hour: Double(hour) + 0.5, mesor: mesor, amplitude: amplitude,
                                                      peakHour: peak)
                rows.append(MetricPoint(day: day, key: DailyAnalysis.rhythmHourKey(hour),
                                        value: round2(max(1, fitted + rng.gauss(0, 2.5)))))
            }
        }
        return rows
    }

    static func schedule(start: Date, calendar: Calendar) -> [[Session]] {
        var rng = Generator(seed: 0x5C4E_D01E)
        let others = ["Cycling", "Walking", "Yoga", "Swimming", "Rowing", "HIIT"]
        return (0..<days).map { i in
            let date = start.addingTimeInterval(Double(i) * 86_400)
            let daysAgo = days - 1 - i
            if (104...110).contains(daysAgo) { return rng.next() < 0.7 ? [.walk] : [] }
            var out: [Session] = []
            switch calendar.component(.weekday, from: date) {
            case 2, 5: if rng.next() < 0.9 { out.append(.push) }
            case 3, 6: if rng.next() < 0.88 { out.append(.pull) }
            case 4: if rng.next() < 0.7 { out.append(.easyRun) }
            case 7:
                if daysAgo < 56 {
                    out.append([.longRun, .timeTrial(km: 1), .timeTrial(km: 2), .timeTrial(km: 3)][(daysAgo / 7) % 4])
                } else if rng.next() < 0.8 {
                    out.append(.longRun)
                }
            default:
                if rng.next() < 0.5 { out.append(.other(others[Int(rng.next() * Double(others.count)) % others.count])) }
            }
            if out.contains(where: { $0 == .push || $0 == .pull }), rng.next() < 0.12 { out.append(.walk) }
            return out
        }
    }

    /// One exercise of a routine as the demo person progressed on it: the load at the start of the window and
    /// at its end (the routine's own target), the plate step, and the routine's sets and rep range.
    struct Lift {
        let exerciseId: String
        let fromKg: Double?
        let toKg: Double?
        let stepKg: Double
        let sets: Int
        let reps: ClosedRange<Int>
        let rest: Int
    }

    /// The plan's two routines (`program`), each lift ending at the routine's target load. The assisted
    /// pull-up is logged by reps alone, from six to ten over the window. The other lifts are NOOP's own entries,
    /// the ones a Studio strength goal names and the profile shows by a translated name: an ExerciseDB squat is
    /// known to the athlete model by its title, so a goal on the squat found no 1RM and the forecast said "too
    /// little of your own data" over half a year of squats (seen in the simulator 2026-12-11).
    static let pushLifts = [
        Lift(exerciseId: "noop:barbell-bench-press", fromKg: 62.5, toKg: 75, stepKg: 2.5, sets: 4, reps: 5...8, rest: 180),
        Lift(exerciseId: "noop:overhead-press", fromKg: 35, toKg: 45, stepKg: 2.5, sets: 3, reps: 8...10, rest: 150),
        Lift(exerciseId: "noop:lateral-raise", fromKg: 9, toKg: 12, stepKg: 1, sets: 3, reps: 12...15, rest: 90),
        Lift(exerciseId: "noop:triceps-pushdown", fromKg: 25, toKg: 32.5, stepKg: 2.5, sets: 3, reps: 10...12, rest: 90),
    ]
    static let pullLifts = [
        Lift(exerciseId: "noop:back-squat", fromKg: 80, toKg: 97.5, stepKg: 2.5, sets: 4, reps: 5...8, rest: 210),
        Lift(exerciseId: "noop:romanian-deadlift", fromKg: 70, toKg: 87.5, stepKg: 2.5, sets: 3, reps: 6...8, rest: 180),
        Lift(exerciseId: "noop:barbell-row", fromKg: 50, toKg: 62.5, stepKg: 2.5, sets: 3, reps: 8...10, rest: 150),
        Lift(exerciseId: "exdb:0017", fromKg: nil, toKg: nil, stepKg: 1, sets: 3, reps: 6...10, rest: 120),
    ]

    /// A stable id for the n-th row of a kind, so a second seed of the same day writes the same rows.
    static func demoId(_ kind: Int, _ n: Int) -> UUID {
        UUID(uuidString: String(format: "D0000000-0000-4000-%04X-%012X", 0xC000 | kind, n))!
    }

    /// What one session leaves in the store: its workout row (from the strap or from Apple Health), the
    /// lift log of a strength session, and the recording of a run of the last eight weeks.
    struct MadeWorkout {
        let row: WorkoutRow
        let fromStrap: Bool
        let lift: NativeWorkout?
        let recorded: RecordedRun?
    }

    /// When a day's sessions start: the first after work (in the morning at the weekend), a second at noon.
    static func sessionHour(slot: Int, weekend: Bool) -> Int { slot > 0 ? 12 : (weekend ? 9 : 18) }

    static func workout(_ session: Session, date: Date, slot: Int, weekend: Bool, dayIndex: Int, progress: Double,
                        dayStrain: Double, weightKg: Double, calendar: Calendar,
                        rng: inout Generator) -> MadeWorkout {
        let daysAgo = days - 1 - dayIndex
        let hour = sessionHour(slot: slot, weekend: weekend)
        let begin = Int((calendar.date(bySettingHour: hour, minute: Int(rng.next() * 40), second: 0, of: date)
                         ?? date).timeIntervalSince1970)
        let strain = round1(clamp(dayStrain * rng.gauss(0.6, 0.1), 4 * strainScale, 100))
        let fromStrap = rng.next() < 0.7
        switch session {
        case .push, .pull:
            let lifts = session == .push ? pushLifts : pullLifts
            let routine = program().routines[session == .push ? 0 : 1]
            var exercises: [NativeWorkoutExercise] = []
            var seconds = 6 * 60
            for (e, lift) in lifts.enumerated() {
                var sets: [NativeWorkoutSet] = []
                // Double progression: inside one load the reps climb through the range, then the load steps up.
                let raw = lift.fromKg.map { $0 + ((lift.toKg ?? $0) - $0) * progress }
                let load = raw.map { ($0 / lift.stepKg).rounded(.down) * lift.stepKg }
                let within = raw.flatMap { r in load.map { (r - $0) / lift.stepKg } } ?? progress
                let span = lift.reps.upperBound - lift.reps.lowerBound
                let reps = lift.reps.lowerBound + min(span, Int(within * Double(span + 1)))
                if e == 0, let load {
                    for (n, share) in [0.5, 0.75].enumerated() {
                        sets.append(NativeWorkoutSet(id: demoId(2, dayIndex * 100 + e * 10 + n), index: n,
                                                     phase: .warmup,
                                                     weightKg: (load * share / lift.stepKg).rounded() * lift.stepKg,
                                                     reps: n == 0 ? 8 : 4, isCompleted: true))
                        seconds += 120
                    }
                }
                for n in 0..<lift.sets {
                    let missed = n >= 2 && rng.next() < 0.35 ? 1 : 0
                    let rpe = min(9.5, ((7.5 + within * 1.2 + Double(n) * 0.3) * 2).rounded() / 2)
                    let index = sets.count
                    sets.append(NativeWorkoutSet(id: demoId(2, dayIndex * 100 + e * 10 + index), index: index,
                                                 weightKg: load, reps: max(lift.reps.lowerBound - 1, reps - missed),
                                                 effort: TrainingEffortRating(scale: .rpe, value: rpe),
                                                 isCompleted: true))
                    seconds += lift.rest + 45
                }
                exercises.append(NativeWorkoutExercise(id: demoId(1, dayIndex * 10 + e), exerciseId: lift.exerciseId,
                                                       routineId: routine.id, sets: sets, restSeconds: lift.rest))
            }
            let end = begin + seconds
            let avg = Int(rng.gauss(114, 6))
            let row = WorkoutRow(startTs: begin, endTs: end, sport: "Strength Training",
                                 source: fromStrap ? deviceId : appleId, durationS: Double(seconds),
                                 energyKcal: round1(Double(seconds) / 60 * rng.gauss(6.2, 0.6)),
                                 avgHr: avg, maxHr: avg + Int(rng.gauss(38, 6)), strain: strain, distanceM: nil,
                                 zonesJSON: fromStrap ? zonesJSON([38, 34, 18, 8, 2]) : nil, notes: nil, steps: nil)
            let lift = NativeWorkout(id: demoId(0, dayIndex), title: routine.title, startedAt: begin, endedAt: end,
                                     plannedDay: dayKey(date), routineIds: [routine.id], exercises: exercises,
                                     tracker: nil, sessionRPE: min(9, (7 + progress + rng.gauss(0, 0.5)).rounded()),
                                     sessionRPEOrigin: .workoutCompletion)
            return MadeWorkout(row: row, fromStrap: fromStrap, lift: lift, recorded: nil)

        case .easyRun, .longRun, .timeTrial:
            // Easy pace from about 6:03 to 5:39 per km over the half year.
            let easy = (2.75 + 0.2 * progress) * rng.gauss(1, 0.015)
            var legs: [RunLeg]
            switch session {
            case .timeTrial(let km):
                // The warm-up well below the trial's pace: a window of warm-up and trial together must not
                // read as one even effort (it did at easy pace, and spoiled the fit with a fourth point).
                legs = [RunLeg(meters: 2_000, speed: easy * 0.9, heartRate: 138, drift: 0),
                        RunLeg(meters: Double(km) * 1_000, speed: trialSpeed(km: km) * rng.gauss(1, 0.004),
                               heartRate: 178 + Double(km) * 2, drift: 0),
                        RunLeg(meters: 1_500, speed: easy * 0.92, heartRate: 138, drift: 0)]
            case .longRun:
                legs = [RunLeg(meters: (rng.gauss(12_500, 1_200) / 100).rounded() * 100, speed: easy * 0.97,
                               heartRate: 141, drift: rng.gauss(7, 1.5))]
            default:
                legs = [RunLeg(meters: (rng.gauss(7_000, 900) / 100).rounded() * 100, speed: easy,
                               heartRate: 143, drift: rng.gauss(4, 1.2))]
            }
            if daysAgo < 56 {
                let run = recordedRun(start: begin, legs: legs, weightKg: weightKg, strain: strain,
                                      id: demoId(3, dayIndex), rng: &rng)
                return MadeWorkout(row: run.row, fromStrap: false, lift: nil, recorded: run)
            }
            let meters = legs.reduce(0) { $0 + $1.meters }
            let seconds = legs.reduce(0) { $0 + $1.meters / $1.speed }
            let avg = Int(rng.gauss(146, 4))
            let row = WorkoutRow(startTs: begin, endTs: begin + Int(seconds), sport: "Running",
                                 source: fromStrap ? deviceId : appleId, durationS: round1(seconds),
                                 energyKcal: round1(meters / 1_000 * weightKg), avgHr: avg,
                                 maxHr: avg + Int(rng.gauss(14, 3)), strain: strain, distanceM: round1(meters),
                                 zonesJSON: fromStrap ? zonesJSON([8, 30, 44, 15, 3]) : nil, notes: nil, steps: nil)
            return MadeWorkout(row: row, fromStrap: fromStrap, lift: nil, recorded: nil)

        case .walk, .other:
            let sport: String
            if case .other(let name) = session { sport = name } else { sport = "Walking" }
            let minutes = sport == "Walking" ? rng.gauss(50, 12) : rng.gauss(45, 10)
            let duration = clamp(minutes, 20, 100) * 60
            let distanceSports: [String: Double] = ["Walking": 1.4, "Cycling": 6.5, "Swimming": 0.6, "Rowing": 3.4]
            let avg = Int(rng.gauss(sport == "Walking" || sport == "Yoga" ? 102 : 132, 7))
            let row = WorkoutRow(startTs: begin, endTs: begin + Int(duration), sport: sport,
                                 source: fromStrap ? deviceId : appleId, durationS: round1(duration),
                                 energyKcal: round1(duration / 60 * (sport == "Walking" || sport == "Yoga" ? 4.2 : 8.5)),
                                 avgHr: avg, maxHr: avg + Int(rng.gauss(20, 5)), strain: strain,
                                 distanceM: distanceSports[sport].map { round1(duration * $0 * rng.gauss(1, 0.08)) },
                                 zonesJSON: fromStrap ? zonesJSON([45, 35, 15, 4, 1]) : nil, notes: nil, steps: nil)
            return MadeWorkout(row: row, fromStrap: fromStrap, lift: nil, recorded: nil)
        }
    }

    /// The demo person's critical speed and the distance above it (3.78 m/s, 150 m: a 10 km in about 45
    /// minutes), which set the time-trial paces: a trial of `km` takes (distance − D′) / CS. Chosen so the
    /// three trials (3:45, 8:09, 12:34) sit inside the model's duration buckets rather than on an edge, where
    /// a second's noise would split one trial's two runs into two buckets.
    static let criticalSpeed = 3.78
    static let dPrime = 150.0

    static func trialSpeed(km: Int) -> Double {
        let meters = Double(km) * 1_000
        return meters / ((meters - dPrime) / criticalSpeed)
    }

    /// A stretch of a run at one pace, with the heart rate it settles at and how far that drifts upward by the
    /// end of the stretch.
    struct RunLeg {
        let meters: Double
        let speed: Double
        let heartRate: Double
        let drift: Double
    }

    /// The run as the phone would have recorded it: a fix every five seconds, 1 km splits, heart rate rising
    /// toward each stretch's level with a forty-second lag, zones from the demo person's maximum.
    static func recordedRun(start: Int, legs: [RunLeg], weightKg: Double, strain: Double, id: UUID,
                            rng: inout Generator) -> RecordedRun {
        let maxHR = 207 - 0.7 * 34.0
        var timeline = WorkoutRecordingTimeline(splitLengthM: 1_000,
                                                zoneUpperBPM: [0.6, 0.7, 0.8, 0.9, 1.0].map { ($0 * maxHR).rounded() },
                                                zoneLowerBPM: [0.5, 0.6, 0.7, 0.8, 0.9].map { ($0 * maxHR).rounded() })
        timeline.startUnixSeconds = Double(start)
        let total = legs.reduce(0) { $0 + $1.meters }
        var t = 0.0, distance = 0.0, hr = 96.0
        var leg = 0, legStart = 0.0, legStartTime = 0.0
        var beats: [Int] = []
        while distance < total {
            while leg < legs.count - 1, distance >= legStart + legs[leg].meters {
                legStart += legs[leg].meters
                legStartTime = t
                leg += 1
            }
            let current = legs[leg]
            t += 5
            distance = min(total, distance + current.speed * 5 * rng.gauss(1, 0.02))
            let along = min(1, (t - legStartTime) / (current.meters / current.speed))
            let target = current.heartRate + current.drift * along
            hr += (target - hr) * (1 - Foundation.exp(-5 / 40))
            let bpm = Int((hr + rng.gauss(0, 1.2)).rounded())
            timeline.recordDistance(distance, at: t, segment: 0)
            timeline.recordHeartRate(bpm, at: t)
            beats.append(bpm)
        }
        timeline.endUnixSeconds = Double(start) + t
        let avg = beats.reduce(0, +) / max(1, beats.count)
        let row = WorkoutRow(startTs: start, endTs: start + Int(t), sport: "Running", source: "manual",
                             durationS: t, energyKcal: round1(total / 1_000 * weightKg), avgHr: avg,
                             maxHr: beats.max(), strain: strain, distanceM: round1(total), zonesJSON: nil,
                             notes: nil, steps: nil)
        return RecordedRun(id: id, row: row, timeline: timeline)
    }

    // MARK: - Shaping

    static func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double { min(max(value, low), high) }
    static func round1(_ x: Double) -> Double { (x * 10).rounded() / 10 }
    static func round2(_ x: Double) -> Double { (x * 100).rounded() / 100 }

    static func dayKey(_ date: Date) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    static func meanStd(_ values: [Double]) -> (Double, Double) {
        guard values.count > 1 else { return (values.first ?? 0, 0) }
        let mean = values.reduce(0, +) / Double(values.count)
        let variance = values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count - 1)
        return (mean, variance.squareRoot())
    }

    static func stagesJSON(deep: Double, rem: Double, light: Double, awake: Int) -> String {
        """
        {"deep":\(round1(deep)),"rem":\(round1(rem)),"light":\(round1(light)),"awake":\(awake)}
        """
    }

    static func zonesJSON(_ z: [Double]) -> String {
        """
        {"zone1":\(round1(z[0])),"zone2":\(round1(z[1])),"zone3":\(round1(z[2])),"zone4":\(round1(z[3])),"zone5":\(round1(z[4]))}
        """
    }

    /// A small xorshift, written out rather than taken from the platform.
    ///
    /// `SystemRandomNumberGenerator` is not reproducible and Kotlin's `Random` is a different algorithm, so
    /// either would give the two phones different demo accounts and make a side-by-side comparison
    /// meaningless again. This one is the same arithmetic everywhere, today and next month.
    struct Generator {
        private var state: UInt64

        init(seed: UInt64) { state = seed == 0 ? 0x9E3779B97F4A7C15 : seed }

        /// The next value in [0, 1).
        mutating func next() -> Double {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return Double(state >> 11) / Double(1 << 53)
        }

        /// Box–Muller, as the Kotlin seeder draws it.
        mutating func gauss(_ mean: Double, _ sd: Double) -> Double {
            let u1 = max(next(), 1e-9), u2 = next()
            return mean + sd * (-2 * Foundation.log(u1)).squareRoot() * Foundation.cos(2 * Double.pi * u2)
        }
    }
}
