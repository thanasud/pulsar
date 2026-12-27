// i18n: data (demo rows only; no text a screen shows comes from here)
import Foundation
import StrandImport
import StrandTraining
import WhoopProtocol
import WhoopStore

/// What sensors measured in the demo account, so the workout page's analysis, the pool lengths, the learned
/// thresholds and the radar are filled in a photo round. Called by `DemoExtrasSeed`, once per demo store.
///
/// - four rides from a bicycle computer's file with watts, cadence, speed and pulse: three with one long hard effort
///   each (3, 8 and 15 minutes, on a rider of 250 W and 15 kJ), the newest steady for 70 minutes;
/// - two pool swims from a watch's file with every length and its strokes, a 400 and a 200 m unbroken in each;
/// - running form and running power on the last runs of the shared account.
///
/// All synthetic and the same on every run of the seed. The rows are stored as `ActivityFileImport` stores a file, under
/// the file source, so the strap's own scoring never reads them. Analysis migration required: no.
enum DemoMeasuresSeed {
    /// A stretch of a ride: how long, how many watts, and the pulse it settles at.
    struct Leg { var seconds: Int; var watts: Double; var pulse: Double }

    static let device = ActivityFileImporter.sourceId

    static func write(store: WhoopStore, now: Date, calendar: Calendar) async {
        try? await store.upsertDevice(id: device, mac: nil, name: "Workout files")
        for (back, legs) in rides { await ride(legs, start: morning(back, now: now, calendar: calendar), store: store) }
        for back in [19, 5] { await swim(start: morning(back, now: now, calendar: calendar), store: store) }
        await runningForm(store: store, now: Int(now.timeIntervalSince1970))
    }

    /// Early, before any other session of the demo's day.
    static func morning(_ back: Int, now: Date, calendar: Calendar) -> Int? {
        calendar.date(byAdding: .day, value: -back, to: now)
            .flatMap { calendar.date(bySettingHour: 6, minute: 20, second: 0, of: $0) }
            .map { Int($0.timeIntervalSince1970) }
    }

    // MARK: Rides

    static let rides: [(back: Int, legs: [Leg])] = {
        let easy = Leg(seconds: 1_200, watts: 150, pulse: 128), home = Leg(seconds: 1_200, watts: 140, pulse: 130)
        func hard(_ seconds: Int) -> [Leg] {
            [easy, Leg(seconds: seconds, watts: 250 + 15_000 / Double(seconds), pulse: 175), home]
        }
        return [(33, hard(180)), (24, hard(480)), (12, hard(900)),
                (3, [Leg(seconds: 2_100, watts: 186, pulse: 139), Leg(seconds: 2_100, watts: 184, pulse: 144)])]
    }()

    static func ride(_ legs: [Leg], start: Int?, store: WhoopStore) async {
        guard let start else { return }
        var watts: [MeasuredSample] = [], cadence: [MeasuredSample] = [], speed: [MeasuredSample] = []
        var hr: [HRSample] = []
        var ts = start, pulse = 105.0, meters = 0.0
        for leg in legs {
            for _ in 0..<leg.seconds {
                // Two slow waves instead of chance, so every run of the seed writes the same ride.
                let wave = sin(Double(ts - start) / 7) + sin(Double(ts - start) / 41)
                pulse += (leg.pulse - pulse) / 35
                let v = 8.2 * cbrt(leg.watts / 186)
                meters += v
                watts.append(MeasuredSample(ts: Double(ts), value: (leg.watts + 2 * wave).rounded()))
                cadence.append(MeasuredSample(ts: Double(ts), value: (87 + wave).rounded()))
                speed.append(MeasuredSample(ts: Double(ts), value: v + 0.1 * wave))
                hr.append(HRSample(ts: ts, bpm: Int(pulse.rounded())))
                ts += 1
            }
        }
        let beats = hr.map(\.bpm)
        let row = WorkoutRow(startTs: start, endTs: ts, sport: "Cycling", source: device, durationS: Double(ts - start),
                             energyKcal: (watts.reduce(0) { $0 + $1.value } / 1_000).rounded(),
                             avgHr: beats.reduce(0, +) / max(1, beats.count), maxHr: beats.max(), strain: nil,
                             distanceM: meters.rounded(), zonesJSON: nil, notes: nil, steps: nil)
        _ = try? await store.upsertWorkouts([row], deviceId: device)
        _ = try? await store.insert(Streams(hr: hr), deviceId: device)
        _ = try? await SessionMeasures.save([.power: watts, .cadence: cadence, .speed: speed], source: .file,
                                            for: WorkoutKey(deviceId: device, startTs: start, sport: row.sport),
                                            endTs: ts, store: store)
    }

    // MARK: Swims

    /// Unbroken stretches in a 25 m pool: lengths, seconds and strokes per length, and the rest after them.
    static let sets: [(lengths: Int, seconds: Double, strokes: Int, rest: Double)] = [
        (8, 31, 19, 40), (16, 25, 21, 90), (8, 23.5, 22, 60), (8, 30, 19, 30), (8, 30.5, 19, 0),
    ]

    static func swim(start: Int?, store: WhoopStore) async {
        guard let start else { return }
        var lengths: [PoolLength] = []
        var at = Double(start)
        for set in sets {
            for n in 0..<set.lengths {
                lengths.append(PoolLength(startTs: at, seconds: set.seconds, meters: 25,
                                          strokes: set.strokes + (n % 5 == 4 ? 1 : 0), style: .freestyle))
                at += set.seconds
            }
            at += set.rest
        }
        let row = WorkoutRow(startTs: start, endTs: Int(at), sport: "Swimming", source: device,
                             durationS: at - Double(start), energyKcal: 260, avgHr: nil, maxHr: nil, strain: nil,
                             distanceM: Double(lengths.count) * 25, zonesJSON: nil, notes: nil, steps: nil)
        _ = try? await store.upsertWorkouts([row], deviceId: device)
        try? await store.savePoolLengths(lengths, source: .file,
                                         for: WorkoutKey(deviceId: device, startTs: start, sport: row.sport))
    }

    // MARK: Runs

    /// Form and power as a watch measures them, on the runs of the last three weeks: the feet stay on the ground a
    /// little longer toward the end.
    static func runningForm(store: WhoopStore, now: Int) async {
        for s in await SessionMeasures.sessions(store: store, from: now - 21 * 86_400, to: now, families: [.running]) {
            guard let key = s.keys.first, let meters = s.row.distanceM, s.endTs - s.startTs >= 600 else { continue }
            let v = meters / Double(s.endTs - s.startTs), steps = 168.0
            var out: [MeasuredKind: [MeasuredSample]] = [:]
            for ts in s.startTs..<s.endTs {
                let along = Double(ts - s.startTs) / Double(s.endTs - s.startTs)
                let wave = sin(Double(ts - s.startTs) / 9)
                func add(_ kind: MeasuredKind, _ value: Double) { out[kind, default: []].append(MeasuredSample(ts: Double(ts), value: value)) }
                add(.runningPower, 82 * v + 3 * wave)
                add(.cadence, steps + wave)
                add(.groundContact, 246 + 12 * along + 2 * wave)
                add(.verticalOscillation, 8.6 + 0.4 * along + 0.1 * wave)
                add(.stepLength, v * 60 / steps)
            }
            _ = try? await SessionMeasures.save(out, source: .appleHealth, for: key, endTs: s.endTs, store: store)
        }
    }
}
