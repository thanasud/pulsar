import Foundation
import HealthKit
import StrandCore
import StrandTraining
import WhoopStore

/// Reads what a watch or a sensor app left in Apple Health about a workout: running power and form, cycling power and
/// cadence, speed, and the lengths of a pool swim.
///
/// Off until the wearer turns it on under Training sensors; only then does Apple Health ask. It has its own permission,
/// so the regular Health connection asks for nothing new. Every workout is read once. What NOOP wrote itself is
/// skipped, so nothing counts twice.
///
/// Analysis migration required: no. New measurements beside a workout.
@MainActor
enum TrainingHealthReader {
    static let enabledKey = "health.training.enabled"
    /// Workouts that were read, or had nothing long enough, "start|sport", newest last.
    private static let askedKey = "health.training.asked"
    private static let store = HKHealthStore()
    private static var running = false
    /// Switched on again while a pass was running: that pass starts over and does not write its old list back.
    private static var startOver = false

    /// Twelve weeks and a bit: as far as the learned thresholds and the radar look.
    static let reachDays = 120
    /// So a first pass does not hold the phone for minutes; the rest follows with the next sync.
    static let perPass = 40
    /// Watches hand their last samples over late, so a workout with nothing is asked again for this long.
    static let settleSeconds = 2 * 86_400

    static var isOn: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    private static var quantities: [(kind: MeasuredKind, type: HKQuantityType, unit: HKUnit)] {
        MeasuredKind.allCases.compactMap { kind in
            guard let id = kind.healthKitIdentifier,
                  let type = HKQuantityType.quantityType(forIdentifier: .init(rawValue: id)) else { return nil }
            return (kind, type, unit(kind))
        } + (HKQuantityType.quantityType(forIdentifier: .cyclingSpeed).map { [(.speed, $0, unit(.speed))] } ?? [])
    }

    private static func unit(_ kind: MeasuredKind) -> HKUnit {
        switch kind {
        case .power, .runningPower: return .watt()
        case .cadence: return .count().unitDivided(by: .minute())
        case .speed: return .meter().unitDivided(by: .second())
        case .groundContact: return .secondUnit(with: .milli)
        case .verticalOscillation: return .meterUnit(with: .centi)
        case .stepLength, .altitude: return .meter()
        }
    }

    /// The wearer turned it on: asks Apple Health and reads. False when the request itself failed. Whether they allowed
    /// a value is something Apple Health does not tell.
    static func turnOn(repo: Repository) async -> Bool {
        guard HKHealthStore.isHealthDataAvailable() else { return false }
        var types = Set<HKObjectType>(quantities.map(\.type))
        types.insert(HKObjectType.workoutType())
        if let strokes = HKQuantityType.quantityType(forIdentifier: .swimmingStrokeCount) { types.insert(strokes) }
        do { try await store.requestAuthorization(toShare: [], read: types) } catch { return false }
        UserDefaults.standard.set(true, forKey: enabledKey)
        UserDefaults.standard.removeObject(forKey: askedKey)
        startOver = running
        await run(repo: repo)
        return true
    }

    static func turnOff() { UserDefaults.standard.set(false, forKey: enabledKey) }

    /// After a Health sync: the workouts nobody asked about yet, newest first.
    static func run(repo: Repository) async {
        guard isOn, !running, let db = await repo.storeHandle() else { return }
        running = true
        defer { running = false }
        repeat {
            startOver = false
            await pass(db)
        } while startOver && isOn
    }

    private static func pass(_ db: WhoopStore) async {
        let now = Int(Date().timeIntervalSince1970)
        var asked = UserDefaults.standard.stringArray(forKey: askedKey) ?? []
        let known = Set(asked)
        let waiting = await SessionMeasures.forHealthStore(store: db, from: now - reachDays * 86_400, to: now)
            .filter { !known.contains(name($0.key)) }
        for session in waiting.prefix(perPass) {
            do {
                let stored = try await read(session.key, endTs: session.row.endTs, into: db)
                if startOver { return }
                if stored || now - session.row.endTs > settleSeconds { asked.append(name(session.key)) }
            } catch {
                // Locked phone or no answer: asked again next time, not remembered as empty.
                break
            }
        }
        if startOver { return }
        UserDefaults.standard.set(Array(asked.suffix(1_000)), forKey: askedKey)
    }

    private static func name(_ key: WorkoutKey) -> String { "\(key.startTs)|\(key.sport)" }

    private static func read(_ key: WorkoutKey, endTs: Int, into db: WhoopStore) async throws -> Bool {
        let from = Date(timeIntervalSince1970: Double(key.startTs)), to = Date(timeIntervalSince1970: Double(endTs))
        guard to > from else { return false }
        let family = SessionMeasures.family(sport: key.sport)
        var readings: [MeasuredKind: [MeasuredSample]] = [:]
        for q in quantities where wanted(q.type, family) {
            let samples = try await samples(q.type, q.unit, from: from, to: to)
            if samples.count > (readings[q.kind]?.count ?? 0) { readings[q.kind] = samples }
        }
        let lengths = family == .swimming ? try await lengths(from: from, to: to) : []
        if !lengths.isEmpty { try await db.savePoolLengths(lengths, source: .appleHealth, for: key) }
        guard !readings.isEmpty else { return !lengths.isEmpty }
        return try await !SessionMeasures.save(readings, source: .appleHealth, for: key, endTs: endTs, store: db).isEmpty
            || !lengths.isEmpty
    }

    private static func wanted(_ type: HKQuantityType, _ family: PlannedDay.Family) -> Bool {
        let id = type.identifier
        switch family {
        case .cycling: return id.contains("Cycling")
        case .running, .walking, .hiking: return id.contains("Running")
        default: return false
        }
    }

    /// Every single value, from the one app or device that measured most of the workout: a watch and a foot pod may both
    /// have written the same run, and mixing them would make neither right.
    private static func samples(_ type: HKQuantityType, _ unit: HKUnit, from: Date, to: Date) async throws -> [MeasuredSample] {
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForSamples(withStart: from, end: to, options: []), HealthKitBridge.notNoopAuthored])
        let found: [HKQuantitySample] = try await HealthQueryWait.run(store) { answer in
            HKSampleQuery(sampleType: type, predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, error in
                if let error { answer.resume(throwing: error) } else { answer.resume(returning: samples as? [HKQuantitySample] ?? []) }
            }
        }
        let bySource = Dictionary(grouping: found) { "\($0.sourceRevision.source.bundleIdentifier)|\($0.device?.localIdentifier ?? $0.device?.model ?? "")" }
        guard let best = bySource.sorted(by: { $0.key < $1.key }).max(by: { covered($0.value) < covered($1.value) })?.value else { return [] }
        var out: [MeasuredSample] = []
        for sample in best {
            if sample.count > 1 {
                out += try await series(sample, unit)
            } else {
                out.append(MeasuredSample(ts: middle(sample.startDate, sample.endDate), value: sample.quantity.doubleValue(for: unit)))
            }
        }
        return out.sorted { $0.ts < $1.ts }
    }

    private static func covered(_ s: [HKQuantitySample]) -> Double {
        s.reduce(0) { $0 + max(1, $1.endDate.timeIntervalSince($1.startDate)) }
    }

    /// A watch packs many values into one sample; its own number is only their average.
    private static func series(_ sample: HKQuantitySample, _ unit: HKUnit) async throws -> [MeasuredSample] {
        let box = SeriesBox()
        return try await HealthQueryWait.run(store) { answer in
            HKQuantitySeriesSampleQuery(quantityType: sample.quantityType, predicate: HKQuery.predicateForObject(with: sample.uuid)) { _, quantity, interval, _, done, error in
                if let error { answer.resume(throwing: error); return }
                if let quantity, let interval {
                    box.values.append(MeasuredSample(ts: middle(interval.start, interval.end), value: quantity.doubleValue(for: unit)))
                }
                if done { answer.resume(returning: box.values) }
            }
        }
    }

    nonisolated private static func middle(_ a: Date, _ b: Date) -> Double { (a.timeIntervalSince1970 + b.timeIntervalSince1970) / 2 }

    /// Filled on the query's own queue, one call after another, and read once at the end.
    private final class SeriesBox: @unchecked Sendable { var values: [MeasuredSample] = [] }

    // MARK: - Pool lengths

    /// The laps of the pool swim that covers this session. Without a pool length on it (open water) there are none.
    private static func lengths(from: Date, to: Date) async throws -> [PoolLength] {
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForWorkouts(with: .swimming),
            HKQuery.predicateForSamples(withStart: from, end: to, options: []), HealthKitBridge.notNoopAuthored])
        let workouts: [HKWorkout] = try await HealthQueryWait.run(store) { answer in
            HKSampleQuery(sampleType: .workoutType(), predicate: predicate, limit: 10, sortDescriptors: nil) { _, samples, error in
                if let error { answer.resume(throwing: error) } else { answer.resume(returning: samples as? [HKWorkout] ?? []) }
            }
        }
        func shared(_ w: HKWorkout) -> Double { min(w.endDate, to).timeIntervalSince(max(w.startDate, from)) }
        guard let swim = workouts.max(by: { shared($0) < shared($1) }), shared(swim) >= to.timeIntervalSince(from) / 2,
              let pool = (swim.metadata?[HKMetadataKeyLapLength] as? HKQuantity)?.doubleValue(for: .meter()) else { return [] }
        let strokes = try await strokeCounts(of: swim)
        return (swim.workoutEvents ?? []).filter { $0.type == .lap && $0.dateInterval.duration > 0 }.map { lap in
            // A stroke count belongs to the length its middle lies in.
            let counts = strokes.filter { lap.dateInterval.contains(Date(timeIntervalSince1970: $0.ts)) }
            return PoolLength(startTs: lap.dateInterval.start.timeIntervalSince1970, seconds: lap.dateInterval.duration, meters: pool,
                              strokes: counts.isEmpty ? nil : Int(counts.reduce(0) { $0 + $1.value }.rounded()),
                              style: (lap.metadata?[HKMetadataKeySwimmingStrokeStyle] as? NSNumber).flatMap { style($0.intValue) })
        }.filter(\.isValid)
    }

    private static func strokeCounts(of swim: HKWorkout) async throws -> [MeasuredSample] {
        guard let type = HKQuantityType.quantityType(forIdentifier: .swimmingStrokeCount) else { return [] }
        let samples: [HKQuantitySample] = try await HealthQueryWait.run(store) { answer in
            HKSampleQuery(sampleType: type, predicate: HKQuery.predicateForObjects(from: swim), limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, error in
                if let error { answer.resume(throwing: error) } else { answer.resume(returning: samples as? [HKQuantitySample] ?? []) }
            }
        }
        return samples.map { MeasuredSample(ts: middle($0.startDate, $0.endDate), value: $0.quantity.doubleValue(for: .count())) }
    }

    private static func style(_ raw: Int) -> SwimStyle? {
        switch HKSwimmingStrokeStyle(rawValue: raw) {
        case .freestyle?: return .freestyle
        case .backstroke?: return .backstroke
        case .breaststroke?: return .breaststroke
        case .butterfly?: return .butterfly
        case .mixed?: return .mixed
        case .kickboard?: return .kickboard
        default: return nil
        }
    }
}
