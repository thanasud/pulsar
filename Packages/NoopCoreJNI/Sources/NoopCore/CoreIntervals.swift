import Foundation
import StrandAnalytics
import StrandCore
import WhoopStore

/// The `intervals.*` ops: the interval templates of the start sheet and the training settings, and the laps of a
/// guided workout, on Android, from the same `IntervalLibrary` the iPhone uses. Template names of the built-ins and
/// every summary line come from here (`IntervalText`), so both phones word them alike.
///
/// Analysis migration required: no.
@MainActor
enum CoreIntervals {
    static func run(_ op: String, _ args: [String: Any], store: WhoopStore) async -> String? {
        switch op {
        case "intervals.list":
            // `{templates: [...], studio: {...}|null}`; `sport` limits nothing but answers whether intervals are offered.
            // Today's intervals.icu plan comes first (after Studio's session), read against `maxHR`/`zoneBpmEdges`.
            var list = await IntervalLibrary.all(store: store, planCache: CoreIntervalsICU.planCache,
                                                 zones: CoreIntervalsICU.zones(args)).map(json)
            let studio = await IntervalLibrary.studioToday(store: store)
            if let studio { list.insert(json(studio), at: 0) }
            var out: [String: Any] = ["templates": list]
            if let sport = args["sport"] as? String { out["offered"] = IntervalTemplate.offered(forSport: sport) }
            return CoreStudio.object(out)
        case "intervals.words":
            // Every label the Android picker, list and editor show, in the app language, as the iPhone words them.
            return CoreStudio.object([
                "title": IntervalText.title, "none": IntervalText.none, "templates": IntervalText.templatesTitle,
                "newTemplate": IntervalText.newTemplate, "edit": IntervalText.edit,
                "builtIn": IntervalText.builtInSection, "own": IntervalText.ownSection, "needsGPS": IntervalText.needsGPS,
                "longer": IntervalText.longer, "skip": IntervalText.skip, "warmup": IntervalText.warmup,
                "cooldown": IntervalText.cooldown, "work": IntervalText.work, "recovery": IntervalText.recovery,
                "addBlock": IntervalText.addBlock, "removeBlock": IntervalText.removeBlock, "endsBy": IntervalText.endsBy,
                "byTime": IntervalText.byTime, "byDistance": IntervalText.byDistance, "byPulse": IntervalText.byPulse,
                "zone": IntervalText.zone, "noZone": IntervalText.noZone, "maxTime": IntervalText.maxTime,
                "name": IntervalText.name, "save": IntervalText.save, "delete": IntervalText.delete,
                "copyToEdit": IntervalText.copyToEdit, "lapsTitle": IntervalText.lapsTitle,
                "zones": (1...5).map(IntervalText.zoneNumber),
            ])
        case "intervals.describe":
            // A template being edited: its summary and whether it can be saved, after every change.
            guard let t = decode(args["template"]) else { return CoreStudio.object(["valid": false, "summary": ""]) }
            var out = json(t)
            out["repeatsLabels"] = t.blocks.map { IntervalText.repeats($0.repeats) }
            if let w = t.warmup { out["warmupLine"] = phaseLine(w, imperial: args["imperial"] as? Bool ?? false) }
            if let c = t.cooldown { out["cooldownLine"] = phaseLine(c, imperial: args["imperial"] as? Bool ?? false) }
            out["workLines"] = t.blocks.map { phaseLine($0.work, imperial: args["imperial"] as? Bool ?? false) }
            out["recoveryLines"] = t.blocks.map { b in
                b.recovery.map { phaseLine($0, imperial: args["imperial"] as? Bool ?? false) } ?? ""
            }
            return CoreStudio.object(out)
        case "intervals.offered":
            return CoreStudio.object(["offered": IntervalTemplate.offered(forSport: args["sport"] as? String ?? "")])
        case "intervals.blank":
            return CoreStudio.object(["template": json(IntervalTemplate.blank(name: IntervalText.newTemplateName))])
        case "intervals.save":
            guard let t = decode(args["template"]) else { return #"{"saved":false}"# }
            let saved = await IntervalLibrary.save(t, store: store)
            return CoreStudio.object(["saved": saved, "id": t.id])
        case "intervals.delete":
            await IntervalLibrary.delete(id: args["id"] as? String ?? "", store: store)
            return #"{"ok":true}"#
        case "intervals.phases":
            // The phases a workout starts with, as the plan editor's JSON array (`workout.guide`'s `phases`).
            let id = args["id"] as? String ?? ""
            let template: IntervalTemplate?
            if id == IntervalLibrary.studioTodayID { template = await IntervalLibrary.studioToday(store: store) }
            else {
                template = await IntervalLibrary.template(id: id, store: store, planCache: CoreIntervalsICU.planCache,
                                                          zones: CoreIntervalsICU.zones(args))
            }
            guard let template, template.isValid,
                  let data = try? JSONEncoder().encode(template.phases) else { return #"{"phases":null}"# }
            return CoreStudio.object(["phases": String(decoding: data, as: UTF8.self),
                                          "requiresGPS": template.requiresGPS])
        case "intervals.saveLaps":
            guard let raw = args["guidance"] as? String,
                  let g = try? JSONDecoder().decode(WorkoutGuidance.self, from: Data(raw.utf8)) else {
                return #"{"ok":false}"#
            }
            let key = WorkoutKey(deviceId: args["deviceId"] as? String ?? "",
                                 startTs: (args["startTs"] as? NSNumber)?.intValue ?? 0,
                                 sport: args["sport"] as? String ?? "")
            await IntervalLibrary.recordLaps(g, seconds: (args["seconds"] as? NSNumber)?.doubleValue ?? 0,
                                             meters: (args["meters"] as? NSNumber)?.doubleValue ?? 0, key: key,
                                             store: store)
            return #"{"ok":true}"#
        case "intervals.moveLaps", "intervals.deleteLaps":
            // Android edits and deletes workout rows itself; the laps follow through here.
            func key(_ name: String) -> WorkoutKey {
                let o = args[name] as? [String: Any] ?? [:]
                return WorkoutKey(deviceId: o["deviceId"] as? String ?? "",
                                  startTs: (o["startTs"] as? NSNumber)?.intValue ?? 0,
                                  sport: o["sport"] as? String ?? "")
            }
            do {
                if op == "intervals.moveLaps" {
                    try await store.moveWorkoutLaps(from: key("from"), to: key("to"))
                    // Android calls this once the edited row is written and before the old one goes, so what sensors
                    // measured (v130) follows on the same call.
                    try await store.carrySessionMeasures(from: [key("from")], to: key("to"))
                }
                else { try await store.deleteWorkoutLaps(key: key("from")) }
                return #"{"ok":true}"#
            } catch { return #"{"ok":false}"# }
        case "intervals.laps":
            let key = WorkoutKey(deviceId: args["deviceId"] as? String ?? "",
                                 startTs: (args["startTs"] as? NSNumber)?.intValue ?? 0,
                                 sport: args["sport"] as? String ?? "")
            let laps = (try? await store.workoutLaps(key: key)) ?? []
            let imperial = args["imperial"] as? Bool ?? false
            return CoreStudio.object(["title": IntervalText.lapsTitle,
                                          "laps": laps.map { lapJSON($0, imperial: imperial) }])
        default:
            return nil
        }
    }

    // MARK: JSON

    /// A template for the screens: its stored shape plus the words and figures the rows show.
    static func json(_ t: IntervalTemplate) -> [String: Any] {
        var out: [String: Any] = ["id": t.id, "name": IntervalText.name(t), "summary": IntervalText.summary(t),
                                  "builtIn": t.builtIn != nil, "studio": t.id == IntervalLibrary.studioTodayID,
                                  "intervalsICU": IntervalsICUPlannedWorkout.isPlanTemplateID(t.id),
                                  "requiresGPS": t.requiresGPS, "valid": t.isValid]
        if let data = try? JSONEncoder().encode(t),
           let obj = try? JSONSerialization.jsonObject(with: data) { out["template"] = obj }
        return out
    }

    static func decode(_ raw: Any?) -> IntervalTemplate? {
        guard let raw, JSONSerialization.isValidJSONObject(raw),
              let data = try? JSONSerialization.data(withJSONObject: raw) else {
            if let s = raw as? String { return try? JSONDecoder().decode(IntervalTemplate.self, from: Data(s.utf8)) }
            return nil
        }
        return try? JSONDecoder().decode(IntervalTemplate.self, from: data)
    }

    /// How a phase ends, as its editor row says it: "3:00", "400 m" or "Until pulse 120 · 3:00".
    static func phaseLine(_ p: WorkoutGuidance.Phase, imperial: Bool) -> String {
        if let bpm = p.untilBpm { return IntervalText.untilPulse(bpm) + " · " + RunTimesText.time(p.seconds ?? 0) }
        if let m = p.meters {
            return imperial ? (m / 1609.344).formatted(.number.precision(.fractionLength(2))) + " mi"
                            : Int(m.rounded()).formatted() + " m"
        }
        return RunTimesText.time(p.seconds ?? 0)
    }

    static func lapJSON(_ l: StoredWorkoutLap, imperial: Bool) -> [String: Any] {
        var out: [String: Any] = ["index": l.index, "kind": l.kind, "seconds": l.seconds, "meters": l.meters,
                                  "skipped": l.skipped,
                                  "title": IntervalText.lapTitle(l.kind), "line": IntervalText.lapLine(l, imperial: imperial)]
        out["targetZone"] = l.targetZone
        return out
    }
}
