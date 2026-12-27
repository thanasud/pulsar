#if DEBUG && os(iOS)
import Foundation
import HealthKit

// Fork (DX23876), DEBUG builds only: fills the iOS Simulator's Apple Health store with 45 days of
// deterministic, realistic Apple Watch data (heart rate, workouts, sleep stages, HRV, resting HR,
// respiratory rate, oxygen saturation, steps, energy, VO2max), so the app can be tested as a wearer
// with an Apple Watch and no WHOOP strap. Release builds do not contain this file.
//
// Launch (the simulator asks once for write access to the listed types):
//   xcrun simctl launch <device> <bundle id> --health-seed
//   xcrun simctl launch <device> <bundle id> --health-seed-reset   // deletes earlier seeded samples first
//
// Every sample carries `markerKey` = true and an Apple Watch `HKDevice`. NOOP's own origin metadata is NOT
// set, so the app's reader treats the samples as someone else's. The reader must, however, let samples
// with `markerKey` through even though this app wrote them (its "not written by NOOP" filter drops
// everything from its own source bundle); the reader change lives outside this file.
//
// Wrist temperature (`.appleSleepingWristTemperature`) is not written: apps cannot request SHARE
// authorization for it (the request raises an uncatchable NSException, see `writeDenied` in
// HealthKitBridge.swift), so the simulator test has no wrist temperature.
enum DebugHealthKitSeed {
    static let launchArgument = "--health-seed"
    static let resetArgument = "--health-seed-reset"
    static let markerKey = "NOOPDebugHealthSeed"
    private static let doneFlag = "noop.debug.healthSeed.v1"
    private static let days = 45
    private static let batchSize = 2000

    static func seedIfRequested(store: HKHealthStore) async {
        let args = CommandLine.arguments
        guard args.contains(launchArgument) || args.contains(resetArgument) else { return }
        guard HKHealthStore.isHealthDataAvailable() else {
            print("[health-seed] Health data is not available")
            return
        }
        let reset = args.contains(resetArgument)
        if !reset, UserDefaults.standard.bool(forKey: doneFlag) {
            print("[health-seed] already seeded (use \(resetArgument) to redo)")
            return
        }
        let types = writeTypes()
        do {
            try await store.requestAuthorization(toShare: types, read: [])
            if reset {
                try await deleteSeeded(store: store, types: types)
                UserDefaults.standard.set(false, forKey: doneFlag)
            }
            try await seed(store: store)
            UserDefaults.standard.set(true, forKey: doneFlag)
            print("[health-seed] done")
        } catch {
            print("[health-seed] failed: \(error)")
        }
    }

    // MARK: Types

    private static func writeTypes() -> Set<HKSampleType> {
        let ids: [HKQuantityTypeIdentifier] = [
            .heartRate, .heartRateVariabilitySDNN, .restingHeartRate, .respiratoryRate, .oxygenSaturation,
            .stepCount, .activeEnergyBurned, .basalEnergyBurned, .vo2Max
        ]
        var set = Set<HKSampleType>()
        for id in ids { if let t = HKQuantityType.quantityType(forIdentifier: id) { set.insert(t) } }
        if let sleep = HKCategoryType.categoryType(forIdentifier: .sleepAnalysis) { set.insert(sleep) }
        set.insert(HKObjectType.workoutType())
        set.insert(HKSeriesType.heartbeat())
        return set
    }

    private static func deleteSeeded(store: HKHealthStore, types: Set<HKSampleType>) async throws {
        let predicate = HKQuery.predicateForObjects(withMetadataKey: markerKey)
        for type in types {
            let n = try await store.deleteObjects(of: type, predicate: predicate)
            print("[health-seed] deleted \(n) of \(type.identifier)")
        }
    }

    // MARK: Deterministic random

    private struct SplitMix64 {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
        mutating func range(_ lo: Double, _ hi: Double) -> Double { lo + (hi - lo) * unit() }
        mutating func int(_ lo: Int, _ hi: Int) -> Int { lo + Int(next() % UInt64(hi - lo + 1)) }
    }

    // MARK: Plan

    private struct WorkoutPlan {
        let dayAgo: Int
        let startMin: Double      // minutes after local midnight
        let durMin: Double
        let running: Bool
        let peak: Double
        var load: Double { durMin * peak }
        var kcalPerMin: Double { running ? 11 : 7 }
    }

    private struct Night {
        let bedMin: Double        // minutes relative to local midnight of the wake day (negative = evening before)
        let wakeMin: Double
        let charging: Bool        // watch was not worn: no sleep or night vitals
        var bad = false
    }

    // MARK: Seed

    /// One minute of beats whose successive differences alternate by `rmssdMs`, so its RMSSD is that value.
    private static func writeBeatSeries(store: HKHealthStore, device: HKDevice, meta: [String: Any],
                                        start: Date, rmssdMs: Double) async throws {
        let builder = HKHeartbeatSeriesBuilder(healthStore: store, device: device, start: start)
        var t = 0.0
        for i in 0..<70 {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                builder.addHeartbeatWithTimeInterval(sinceSeriesStartDate: t, precededByGap: false) { _, error in
                    if let error { cont.resume(throwing: error) } else { cont.resume() }
                }
            }
            t += (1_050 + (i % 2 == 0 ? rmssdMs / 2 : -rmssdMs / 2)) / 1_000
        }
        try await builder.addMetadata(meta)
        _ = try await builder.finishSeries()
    }

    private static func seed(store: HKHealthStore) async throws {
        var rng = SplitMix64(state: 0x4E4F_4F50_4845_414C)
        let cal = Calendar.current
        let now = Date()
        let today = cal.startOfDay(for: now)
        let device = HKDevice(name: "Apple Watch", manufacturer: "Apple Inc.", model: "Watch",
                              hardwareVersion: "Watch7,1", firmwareVersion: nil,
                              softwareVersion: "11.0", localIdentifier: nil, udiDeviceIdentifier: nil)
        let meta: [String: Any] = [markerKey: true]

        func dayStart(_ ago: Int) -> Date { cal.date(byAdding: .day, value: -ago, to: today) ?? today }
        func at(_ ago: Int, _ minutes: Double) -> Date { dayStart(ago).addingTimeInterval(minutes * 60) }

        // Workout days: every fourth day plus the oldest one, twelve in all.
        var workoutDays = Set(stride(from: 1, through: 41, by: 4))
        workoutDays.insert(44)
        var plans: [Int: WorkoutPlan] = [:]
        for (i, d) in workoutDays.sorted(by: >).enumerated() {
            let running = i % 2 == 0
            plans[d] = WorkoutPlan(dayAgo: d, startMin: rng.range(7 * 60, 18 * 60),
                                   durMin: (rng.range(30, 70)).rounded(),
                                   running: running,
                                   peak: running ? rng.range(140, 165) : rng.range(120, 145))
        }
        // Three bad nights follow the three hardest workouts.
        let hardest = plans.values.sorted { $0.load > $1.load }.prefix(3).map { $0.dayAgo }
        let badNights = Set(hardest.map { $0 - 1 })
        let chargingNights: Set<Int> = [9, 23, 37]

        var nights: [Int: Night] = [:]
        for d in 0..<days {
            nights[d] = Night(bedMin: rng.range(-90, 15), wakeMin: rng.range(375, 465),
                              charging: chargingNights.contains(d), bad: badNights.contains(d))
        }

        var pending: [HKObject] = []
        var total = 0
        func flush(force: Bool = false) async throws {
            guard force ? !pending.isEmpty : pending.count >= batchSize else { return }
            try await store.save(pending)
            total += pending.count
            print("[health-seed] saved \(total) objects")
            pending.removeAll(keepingCapacity: true)
        }
        func keep(_ start: Date, _ end: Date) -> Bool { start <= now && end <= now }

        func quantity(_ id: HKQuantityTypeIdentifier, _ unit: HKUnit, _ value: Double,
                      _ start: Date, _ end: Date) -> HKQuantitySample? {
            guard keep(start, end), let type = HKQuantityType.quantityType(forIdentifier: id) else { return nil }
            return HKQuantitySample(type: type, quantity: HKQuantity(unit: unit, doubleValue: value),
                                    start: start, end: end, device: device, metadata: meta)
        }
        func category(_ value: HKCategoryValueSleepAnalysis, _ start: Date, _ end: Date) -> HKCategorySample? {
            guard keep(start, end), let type = HKCategoryType.categoryType(forIdentifier: .sleepAnalysis) else { return nil }
            return HKCategorySample(type: type, value: value.rawValue, start: start, end: end,
                                    device: device, metadata: meta)
        }

        let bpm = HKUnit.count().unitDivided(by: .minute())
        let ms = HKUnit.secondUnit(with: .milli)
        let kcal = HKUnit.kilocalorie()

        // Beat-to-beat series the watch writes beside its HRV readings: (start, RMSSD to aim at).
        var beatJobs: [(Date, Double)] = []
        for ago in stride(from: days - 1, through: 0, by: -1) {
            guard let night = nights[ago] else { continue }
            let wake = at(ago, night.wakeMin)
            let bed = at(ago, night.bedMin)
            let nextBedMin: Double = ago > 0 ? 24 * 60 + (nights[ago - 1]?.bedMin ?? 0) : 24 * 60
            let dayEnd = at(ago, nextBedMin)
            let plan = plans[ago]
            let planStart = plan.map { at(ago, $0.startMin) }
            let planEnd = plan.map { at(ago, $0.startMin + $0.durMin) }

            // Daytime heart rate every 4 to 7 minutes, skipping the workout. A brisk walk around midday
            // lifts it above half the heart-rate reserve for a while, as an ordinary day does: without it
            // every day without a workout scores an Effort of exactly 0, which no real day does.
            let walkStart = at(ago, 12 * 60 + rng.range(0, 90))
            let walkEnd = walkStart.addingTimeInterval(rng.range(25, 45) * 60)
            var t = wake.addingTimeInterval(rng.range(0, 240))
            while t < dayEnd {
                let hour = t.timeIntervalSince(dayStart(ago)) / 3600
                let rhythm = 7 * sin((hour - 9) / 24 * 2 * .pi)
                let walking = t >= walkStart && t <= walkEnd
                let v = walking ? rng.range(112, 134) : min(95, max(60, 72 + rhythm + rng.range(-7, 9)))
                let inWorkout = planStart.map { s in planEnd.map { e in t >= s.addingTimeInterval(-300) && t <= e.addingTimeInterval(300) } ?? false } ?? false
                if !inWorkout, let s = quantity(.heartRate, bpm, v.rounded(), t, t) { pending.append(s) }
                t = t.addingTimeInterval(rng.range(4, 7) * 60)
            }
            // HRV by day, 1 to 3 readings.
            for _ in 0..<rng.int(1, 3) {
                let when = wake.addingTimeInterval(rng.range(0.5, 12) * 3600)
                if let s = quantity(.heartRateVariabilitySDNN, ms, rng.range(38, 70), when, when) { pending.append(s) }
            }
            // Resting heart rate, higher after a bad night.
            let rhrWhen = wake.addingTimeInterval(rng.range(2, 5) * 3600)
            let rhr = rng.range(52, 56) + (night.bad ? rng.range(2, 3.5) : 0)
            if let s = quantity(.restingHeartRate, bpm, rhr.rounded(), rhrWhen, rhrWhen) { pending.append(s) }

            // Night.
            if !night.charging, wake > bed {
                let minutes = Int(wake.timeIntervalSince(bed) / 60)
                var stage = [Int](repeating: 0, count: minutes)   // 0 core, 1 deep, 2 REM, 3 awake
                var m = 0
                var cycle = 0
                while m < minutes {
                    let seq: [(Int, Int)] = [
                        (0, rng.int(25, 40)),
                        (cycle < 2 ? 1 : 0, cycle < 2 ? rng.int(20, 35) : rng.int(5, 12)),
                        (0, rng.int(12, 22)),
                        (2, min(10 + cycle * 7, 35) + rng.int(0, 6))
                    ]
                    for (kind, len) in seq {
                        for _ in 0..<len where m < minutes { stage[m] = kind; m += 1 }
                    }
                    cycle += 1
                }
                for _ in 0..<rng.int(2, 4) {
                    let start = rng.int(25, max(26, minutes - 40))
                    for k in start..<min(minutes, start + rng.int(2, 8)) { stage[k] = 3 }
                }
                if let inBed = category(.inBed, bed, wake) { pending.append(inBed) }
                var runStart = 0
                for k in 1...minutes where k == minutes || stage[k] != stage[runStart] {
                    let value: HKCategoryValueSleepAnalysis
                    switch stage[runStart] {
                    case 1: value = .asleepDeep
                    case 2: value = .asleepREM
                    case 3: value = .awake
                    default: value = .asleepCore
                    }
                    if let s = category(value, bed.addingTimeInterval(Double(runStart) * 60),
                                        bed.addingTimeInterval(Double(k) * 60)) { pending.append(s) }
                    runStart = k
                }

                func nightTime(_ lo: Double = 0.03, _ hi: Double = 0.97) -> Date {
                    bed.addingTimeInterval(wake.timeIntervalSince(bed) * rng.range(lo, hi))
                }
                // Heart rate about every 5 minutes.
                var nt = bed.addingTimeInterval(rng.range(0, 300))
                while nt < wake {
                    let phase = nt.timeIntervalSince(bed) / wake.timeIntervalSince(bed)
                    let base = 52 + 3 * phase + (night.bad ? 7 : 0)
                    let v = min(60, max(48, base + rng.range(-3, 3))) + (night.bad ? 4 : 0)
                    if let s = quantity(.heartRate, bpm, v.rounded(), nt, nt) { pending.append(s) }
                    nt = nt.addingTimeInterval(rng.range(270, 330))
                }
                for _ in 0..<rng.int(3, 6) {
                    let v = night.bad ? rng.range(32, 44) : rng.range(45, 75)
                    let when = nightTime()
                    if let s = quantity(.heartRateVariabilitySDNN, ms, v, when, when) { pending.append(s) }
                    beatJobs.append((when, v * 0.9))
                }
                for _ in 0..<rng.int(4, 8) {
                    let when = nightTime()
                    if let s = quantity(.respiratoryRate, bpm, rng.range(13.5, 16), when, when) { pending.append(s) }
                }
                for _ in 0..<rng.int(2, 5) {
                    let when = nightTime()
                    if let s = quantity(.oxygenSaturation, .percent(), rng.range(0.94, 0.99), when, when) { pending.append(s) }
                }
            }

            // Hourly steps and energy.
            for h in 0..<24 {
                let hs = dayStart(ago).addingTimeInterval(Double(h) * 3600)
                var he = hs.addingTimeInterval(3600)
                if hs >= now { break }
                if he > now { he = now }
                let awake = hs >= wake.addingTimeInterval(-1800) && hs < dayEnd
                var steps = awake ? rng.range(200, 1400) : 0
                var active = steps * 0.04
                if let p = plan, let ps = planStart, let pe = planEnd {
                    let overlap = max(0, min(he, pe).timeIntervalSince(max(hs, ps))) / 60
                    if overlap > 0 {
                        steps += p.running ? overlap * 160 : overlap * 25
                        active += overlap * p.kcalPerMin
                    }
                }
                let frac = he.timeIntervalSince(hs) / 3600
                steps *= frac; active *= frac
                if steps >= 1, let s = quantity(.stepCount, .count(), steps.rounded(), hs, he) { pending.append(s) }
                if active > 0.5, let s = quantity(.activeEnergyBurned, kcal, active, hs, he) { pending.append(s) }
                if let s = quantity(.basalEnergyBurned, kcal, rng.range(68, 72) * frac, hs, he) { pending.append(s) }
            }
            // VO2max every fifth day.
            if ago % 5 == 0 {
                let when = at(ago, 12 * 60)
                if let s = quantity(.vo2Max, HKUnit(from: "ml/kg*min"), rng.range(41, 43), when, when) { pending.append(s) }
            }
            try await flush()
            for (start, target) in beatJobs {
                try await writeBeatSeries(store: store, device: device, meta: meta, start: start, rmssdMs: target)
            }
            beatJobs.removeAll()

            // Workout: built with a builder so its heart rate and energy belong to it.
            if let p = plan, let ps = planStart, let pe = planEnd, pe <= now {
                let config = HKWorkoutConfiguration()
                config.activityType = p.running ? .running : .functionalStrengthTraining
                config.locationType = p.running ? .outdoor : .indoor
                let builder = HKWorkoutBuilder(healthStore: store, configuration: config, device: device)
                try await builder.beginCollection(at: ps)
                var samples: [HKSample] = []
                let secs = Int(pe.timeIntervalSince(ps))
                for sec in stride(from: 0, to: secs, by: 5) {
                    let f = Double(sec) / Double(secs)
                    let shape: Double
                    if f < 0.1 { shape = 0.62 + 0.38 * (f / 0.1) }
                    else if f > 0.9 { shape = 0.68 + 0.32 * ((1 - f) / 0.1) }
                    else { shape = 0.95 + 0.05 * sin(f * 9) }
                    let v = min(170, max(100, p.peak * shape + rng.range(-3, 3)))
                    let when = ps.addingTimeInterval(Double(sec))
                    if let s = quantity(.heartRate, bpm, v.rounded(), when, when) { samples.append(s) }
                }
                if let e = quantity(.activeEnergyBurned, kcal, p.kcalPerMin * p.durMin * rng.range(0.95, 1.05), ps, pe) {
                    samples.append(e)
                }
                try await builder.addSamples(samples)
                try await builder.addMetadata(meta)
                try await builder.endCollection(at: pe)
                _ = try await builder.finishWorkout()
                total += samples.count + 1
                print("[health-seed] workout \(p.running ? "run" : "strength") \(Int(p.durMin)) min, \(ago) days ago")
            }
        }
        try await flush(force: true)
        print("[health-seed] wrote \(total) objects in all")
    }
}
#endif
