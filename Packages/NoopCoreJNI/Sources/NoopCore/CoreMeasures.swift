import Foundation
import StrandCore
import StrandTraining
import WhoopProtocol
import WhoopStore

/// The `measures.*`, `thresholds.*`, `radar.*` and `sensors.*` ops (training overhaul, stage 3): what sensors measured
/// in a session, thresholds learned from it, the radar of a race and the diagnosis of a sensor, from the same core
/// calls the iPhone makes (`SessionMeasures`, `SensorDiagnosis`). Words are the screens'; every reason is a stable key.
///
/// Analysis migration required: no.
enum CoreMeasures {

    static func run(_ op: String, _ args: [String: Any], reader: StoreReader) async -> String? {
        let store = reader.store
        func number(_ k: String) -> Double? { (args[k] as? NSNumber)?.doubleValue }
        func ok(_ done: Bool) -> String { done ? #"{"ok":true}"# : #"{"ok":false}"# }
        let now = number("now").map { Date(timeIntervalSince1970: $0) } ?? Date()
        switch op {
        case "measures.save":
            // {deviceId, startTs, sport, endTs, source, series: {kind: [[ts, value]...]}, lengths: [{startTs, seconds,
            // meters, strokes?, style?}]}. A kind or source this version does not know is an error, not a silent loss.
            guard let key = key(args), let source = (args["source"] as? String).flatMap(MeasureSource.init(rawValue:)) else {
                return error("key")
            }
            var readings: [MeasuredKind: [MeasuredSample]] = [:]
            for (name, raw) in args["series"] as? [String: Any] ?? [:] {
                guard let kind = MeasuredKind(rawValue: name) else { return error("kind") }
                readings[kind] = (raw as? [[NSNumber]] ?? []).compactMap {
                    $0.count == 2 ? MeasuredSample(ts: $0[0].doubleValue, value: $0[1].doubleValue) : nil
                }
            }
            do {
                let stored = try await SessionMeasures.save(readings, source: source, for: key,
                                                            endTs: number("endTs").map { Int($0) } ?? key.startTs, store: store)
                if let raw = args["lengths"] {
                    guard let lengths: [PoolLength] = decode(raw) else { return error("lengths") }
                    try await store.savePoolLengths(lengths, source: source, for: key)
                }
                return CoreTrainerExport.object(["ok": true, "kinds": stored.map(\.rawValue)])
            } catch { return ok(false) }
        case "measures.finishSensors":
            // The workout was saved: what its Bluetooth sensors measured goes with it (`SensorRecording`).
            guard let key = key(args) else { return error("key") }
            guard let kinds = try? await SensorRecording.shared.finish(
                for: key, endTs: number("endTs").map { Int($0) } ?? key.startTs, store: store) else { return ok(false) }
            return CoreTrainerExport.object(["ok": true, "kinds": kinds.map(\.rawValue)])
        case "measures.waitingForHealth":
            // The endurance sessions of `[from, to]` the phone's health store can be asked about: `[{deviceId, startTs,
            // sport, endTs, family}]`, newest first. The caller leaves out those it asked about before.
            let list = await SessionMeasures.forHealthStore(store: store, from: Int(number("from") ?? 0), to: Int(number("to") ?? 0))
            return CoreTrainerExport.object(["sessions": list.map { s -> [String: Any] in
                ["deviceId": s.key.deviceId, "startTs": s.key.startTs, "sport": s.key.sport, "endTs": s.row.endTs,
                 "family": SessionMeasures.family(sport: s.key.sport).rawValue]
            }])
        case "measures.carry":
            guard let to = (args["to"] as? [String: Any]).flatMap(key) else { return ok(false) }
            let from = (args["from"] as? [[String: Any]] ?? []).compactMap(key)
            return ok((try? await store.carrySessionMeasures(from: from, to: to)) != nil)
        case "measures.session":
            guard let key = key(args),
                  let analysis = await SessionMeasures.analysis(for: key, reader: reader, maxHeartRate: number("maxHR"))
            else { return "null" }
            return CoreRead.json(analysis)
        case "measures.sameRoute":
            // Against the last `days` (two years) on the same route; null for a route done once.
            guard let key = key(args) else { return "null" }
            let reach = Int(number("days") ?? 730) * 86_400
            let lines = (try? await store.workoutRoutePolylines(from: key.startTs - reach, to: key.startTs + reach)) ?? [:]
            let routes = lines.compactMapValues(RouteMatch.decode)
            return CoreRead.json(await SessionMeasures.sameRoute(key, routes: routes, store: store))
        case "thresholds.learn":
            var stated: [ThresholdKind: Double] = [:]
            stated[.cyclingPower] = number("statedPowerW")
            stated[.swimSpeed] = number("statedSwimSpeed")
            return CoreRead.json(await SessionMeasures.learn(
                reader: reader, maxHeartRate: number("maxHR"), weightKg: number("weightKg"),
                gearKg: number("gearKg") ?? ThresholdLearning.defaultGearKg, stated: stated, now: now))
        case "thresholds.answer":
            // {offer: the offer as `thresholds.learn` gave it, answer: accepted | declined}
            guard let offer: ThresholdOffer = decode(args["offer"]),
                  let answer = (args["answer"] as? String).flatMap(ThresholdDecision.Answer.init(rawValue:)),
                  answer != .cleared else { return ok(false) }
            return ok(await SessionMeasures.answer(offer, answer, store: store, now: now))
        case "thresholds.clear":
            guard let kind = (args["kind"] as? String).flatMap(ThresholdKind.init(rawValue:)) else { return ok(false) }
            return ok(await SessionMeasures.clear(kind, store: store, now: now))
        case "radar.read":
            guard let race: RadarRace = decode(args["race"]) else { return error("race") }
            let setup: StudioSetup? = decode(args["setup"])
            return CoreRead.json(await SessionMeasures.radar(race, reader: reader, maxHeartRate: number("maxHR"),
                                                             weightKg: number("weightKg"), setup: setup,
                                                             weeksLeft: number("weeksLeft"), now: now))
        default:
            return await CoreSensorCards.run(op, args, reader: reader)
        }
    }

    // MARK: - Sensors (no store needed)

    static func sensors(_ op: String, _ args: [String: Any]) -> String? {
        if op.hasPrefix("sensors.live.") { return live(op, args) }
        if op.hasPrefix("sensors.link.") { return CoreSensorLinks.shared.run(op, args) }
        guard op == "sensors.diagnose" else { return nil }
        // {device, startedAt, events: [{at, type, ...}]}: the platform keeps the list and asks after each change.
        guard let device = (args["device"] as? String).flatMap(SensorDiagnosis.Device.init(rawValue:)) else {
            return error("device")
        }
        var d = SensorDiagnosis(device: device, startedAt: (args["startedAt"] as? NSNumber)?.doubleValue ?? 0)
        for e in args["events"] as? [[String: Any]] ?? [] {
            guard let at = (e["at"] as? NSNumber)?.doubleValue else { return error("event") }
            switch e["type"] as? String {
            case "connected": d.didConnect(at: at)
            case "service":
                d.sawService(e["uuid"] as? String ?? "", characteristics: e["characteristics"] as? [String] ?? [], at: at)
            case "packet":
                guard let uuid = e["uuid"] as? String, let bytes = bytes(e["hex"] as? String ?? "") else { return error("event") }
                d.packet(uuid, bytes, at: at)
            case "error":
                guard let stage = (e["stage"] as? String).flatMap(SensorDiagnosis.Stage.init(rawValue:)),
                      let domain = (e["domain"] as? String).flatMap(SensorDiagnosis.CodeDomain.init(rawValue:)),
                      let code = (e["code"] as? NSNumber)?.intValue else { return error("event") }
                d.error(stage, domain, code, characteristic: e["uuid"] as? String, at: at)
            default: return error("event")
            }
        }
        var heard: [String: Any] = [:]
        for channel in d.channels.values {
            for (field, r) in channel.fields {
                heard[field.rawValue] = ["count": r.count, "low": r.low, "high": r.high, "last": r.last, "uuid": channel.uuid]
            }
        }
        return CoreTrainerExport.object(["verdict": d.verdict.rawValue, "missing": d.missing.map(\.rawValue), "heard": heard,
                                  "report": d.report])
    }

    /// The recording beside a workout: `begin {startTs, path?}`, `restore {startTs, path}`, `packet {sensor, uuid, hex,
    /// at}`, `disconnected {sensor, at}`, `pause {paused, at}`, `now {at}`, `discard`. Every answer is what the sensors
    /// say at `at`: `watts`, `cadence`, `speed` (metres per second), `speedFromWheel`.
    private static func live(_ op: String, _ args: [String: Any]) -> String {
        let recording = SensorRecording.shared
        let at = (args["at"] as? NSNumber)?.doubleValue ?? Date().timeIntervalSince1970
        let file = (args["path"] as? String).flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : nil }
        let start = (args["startTs"] as? NSNumber)?.intValue
        switch op {
        case "sensors.live.begin":
            guard let start else { return error("startTs") }
            recording.begin(startTs: start, file: file)
        case "sensors.live.restore":
            guard let start, let file else { return error("startTs") }
            recording.restore(startTs: start, file: file)
        case "sensors.live.packet":
            guard let sensor = args["sensor"] as? String, let uuid = args["uuid"] as? String,
                  let bytes = bytes(args["hex"] as? String ?? "") else { return error("packet") }
            recording.packet(sensor: sensor, uuid16: uuid, bytes, at: at)
            CoreSensorLinks.shared.packet(sensor, uuid, bytes, at: at)
        case "sensors.live.disconnected": recording.disconnected(sensor: args["sensor"] as? String ?? "", at: at)
        case "sensors.live.pause": recording.setPaused(args["paused"] as? Bool ?? false, at: at)
        case "sensors.live.discard": recording.discard()
        case "sensors.live.now": break
        default: return error("unknownOp")
        }
        return CoreRead.json(recording.live(at: at))
    }

    // MARK: - JSON

    private static func error(_ what: String) -> String { #"{"error":"\#(what)"}"# }

    static func key(_ o: [String: Any]) -> WorkoutKey? {
        guard let device = o["deviceId"] as? String, let start = (o["startTs"] as? NSNumber)?.intValue,
              let sport = o["sport"] as? String else { return nil }
        return WorkoutKey(deviceId: device, startTs: start, sport: sport)
    }

    /// An object or array of the request, or the same as a string.
    static func decode<T: Decodable>(_ raw: Any?) -> T? {
        guard let raw else { return nil }
        if let text = raw as? String { return try? JSONDecoder().decode(T.self, from: Data(text.utf8)) }
        guard JSONSerialization.isValidJSONObject(raw), let data = try? JSONSerialization.data(withJSONObject: raw) else {
            return nil
        }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    static func bytes(_ hex: String) -> [UInt8]? {
        let digits = Array(hex.utf8)
        guard digits.count % 2 == 0 else { return nil }
        var out: [UInt8] = []
        for i in stride(from: 0, to: digits.count, by: 2) {
            guard let b = UInt8(String(decoding: digits[i...(i + 1)], as: UTF8.self), radix: 16) else { return nil }
            out.append(b)
        }
        return out
    }
}
