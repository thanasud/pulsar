import Foundation
import StrandAnalytics
import StrandImport

/// A workout planned on the wearer's intervals.icu calendar, made ready for the interval start sheet (direction 4 of
/// `docs/fork/intervals-icu/PLAN.md`). Either it becomes a guided `IntervalTemplate` (Forge guides by heart-rate zone,
/// time and distance), or it is listed only, with its name, day, duration, description and the reason it is not
/// guided. Its template has the id `icu.<event id>` and is never stored as one of the wearer's own: the plan is
/// fetched fresh, like `IntervalLibrary.studioTodayID`'s session.
///
/// ## The `workout_doc` shape this relies on
///
/// The OpenAPI spec types `workout_doc` as an untyped object, so the shape below is taken from real responses quoted
/// in public sources (checked 2026-12-18): the intervals.icu forum thread "API: Create or update workout without
/// using description text syntax?" (a returned run workout with pace targets and a repeat group), the HR-target notes
/// of the open-source Karoo extension `karoo-betterintervals` (a real HR-only workout read with `resolve=true`), and
/// the parsers in the open-source projects `TomDiekmann/icu` (Go), `crobibero/Simple-Bike-Trainer` (C#) and
/// `usunrise88/overdrive` (TypeScript).
///
/// ```
/// { "steps": [ Step ], "duration": 1880, "distance": 6134.3, "lthr": 172, "ftp": 250, ... }
/// Step (single):  { "duration": 240,              // seconds; intervals.icu also estimates it for a distance step
///                   "distance": 1000,             // metres, only on a step measured by distance
///                   "warmup": true, "cooldown": true, "ramp": true, "freeride": true,   // optional flags
///                   "text": "cue",
///                   "hr":    { "value": 85, "units": "%hr" }            // written target: value, or start/end
///                   "_hr":   { "value": 175, "start": 172, "end": 178 } // resolve=true: bpm
///                   "power": { "start": 55, "end": 75, "units": "%ftp" }, "_power": { ... watts ... }
///                   "pace":  { "start": 330, "end": 376, "units": "secs/km" }, "_pace": { ... m/s ... } }
/// Step (repeat):  { "reps": 5, "text": "5x", "steps": [ Step, Step ], "duration": 1500, "distance": ... }
/// ```
///
/// Heart-rate units seen: `%hr` (of max HR), `%lthr`, `hr_zone` (intervals.icu's own zones, seven by default) and
/// `bpm`. The resolved `_hr` is used whenever it is there. Without it, `bpm` is taken as written, `%hr` is converted
/// with Forge's own max HR (the one its zones are built from), `%lthr` only with the LTHR intervals.icu put in the
/// document; `hr_zone` and anything else stay unread, since intervals.icu's zones are not Forge's.
///
/// ## Mapping
///
/// - A first single step flagged `warmup` becomes the template's warm-up, a last one flagged `cooldown` its cool-down.
/// - A repeat group of one step becomes one block (work, `reps` times); of two steps, one block of work and recovery.
///   A group of three or more steps, a group inside a group, or more repeats than a block allows is listed only.
/// - Every other single step is a block of one. A single step marked as recovery (`intensity`) right after a block
///   of one becomes that block's recovery.
/// - A step with a distance is a distance phase (the workout then needs GPS); its estimated `duration` is ignored.
/// - The heart-rate target becomes the Forge zone (1 to 5) the middle of its bpm range falls in, read with the
///   wearer's current zone set; a ramp, a free-ride step, a step without a target or one below zone 1 runs without a
///   zone. A step with a heart-rate target uses it even when it also names power or pace.
/// - A power or pace target without a heart-rate target is never guessed into a zone: the workout is listed only.
///
/// Note that `IntervalTemplate.phases` leaves out the recovery after the very last work phase, so a planned final
/// recovery is not run (the cool-down follows straight on), as with every Forge template.
///
/// Analysis migration required: no. Nothing here is stored or derived.
public struct IntervalsICUPlannedWorkout: Equatable, Sendable, Identifiable {
    /// Why a planned workout is listed but not guided. The shell words each case.
    public enum NotGuidedReason: String, Codable, Sendable, CaseIterable {
        /// No structured steps: a workout written as free text, or an empty document.
        case noSteps
        /// A power target without a heart-rate target.
        case powerTargets
        /// A pace target without a heart-rate target.
        case paceTargets
        /// A heart-rate target in a unit Forge cannot convert (intervals.icu zones, LTHR without a value) and not
        /// resolved to bpm.
        case heartRateUnresolved
        /// A heart-rate target, but the wearer's heart-rate zones were not supplied.
        case noHeartRateZones
        /// A repeat inside a repeat.
        case nestedRepeats
        /// A repeat of three or more different steps, which a Forge block (work and recovery) cannot hold.
        case repeatShape
        /// A step that ends on a lap press or has neither a time nor a distance.
        case openEnded
        /// More phases or repeats than a Forge template allows, or a step outside its limits.
        case tooLong
        /// A sport intervals do not run in (strength, yoga and the like).
        case sport
        /// Something in the document that is not what the shape above describes.
        case unreadable
    }

    public enum Guidance: Equatable, Sendable {
        case guided(IntervalTemplate)
        case listed(NotGuidedReason)
    }

    /// Prefix of every template id made from the intervals.icu plan.
    public static let idPrefix = "icu."

    /// `icu.<event id>`, also the template's id when guided.
    public let id: String
    public let eventID: Int
    /// The local day, `yyyy-MM-dd`.
    public let day: String
    /// The local start as intervals.icu writes it, for ordering within a day.
    public let startLocal: String
    /// The event's name; nil when intervals.icu gave none (the shell words a fallback).
    public let name: String?
    /// intervals.icu's sport word (`Run`, `Ride`, ...).
    public let sport: String?
    public let description: String?
    /// Planned time in seconds: the event's moving time, else the document's.
    public let plannedSeconds: Int?
    public let guidance: Guidance

    public var template: IntervalTemplate? {
        if case .guided(let t) = guidance { return t }
        return nil
    }

    public var notGuidedReason: NotGuidedReason? {
        if case .listed(let r) = guidance { return r }
        return nil
    }

    /// Whether a template id belongs to the intervals.icu plan (never saved as the wearer's own).
    public static func isPlanTemplateID(_ id: String) -> Bool { id.hasPrefix(idPrefix) }

    /// The planned workout for one event, nil when the event has no day. `zones` is the wearer's current zone set,
    /// which the heart-rate targets are read against; nil lists every workout with a heart-rate target.
    public static func from(_ event: IntervalsICUEvent, zones: HRZoneSet?) -> IntervalsICUPlannedWorkout? {
        guard let day = event.day else { return nil }
        let id = idPrefix + String(event.id)
        let doc = event.workoutDoc.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) } as? [String: Any]
        let docSeconds = doc.flatMap { Reader.number($0["duration"]) }.flatMap { $0 > 0 && $0 < 1e7 ? Int($0) : nil }
        let guidance: Guidance
        if let sport = event.type, !Self.sportOffered(sport) {
            guidance = .listed(.sport)
        } else {
            switch Reader.template(doc: doc, zones: zones, id: id, name: event.name ?? "intervals.icu") {
            case .success(let t): guidance = .guided(t)
            case .failure(let reason): guidance = .listed(reason.reason)
            }
        }
        return IntervalsICUPlannedWorkout(id: id, eventID: event.id, day: day, startLocal: event.startDateLocal,
                                          name: event.name, sport: event.type, description: event.description,
                                          plannedSeconds: event.movingTime ?? docSeconds, guidance: guidance)
    }

    /// Endurance and interval sports run; strength, yoga, mobility and the like do not. intervals.icu's `Ride` and
    /// `VirtualRide` are not in Forge's sport table, so only the families that clearly are not intervals are refused.
    static func sportOffered(_ sport: String) -> Bool {
        if IntervalTemplate.offered(forSport: sport) { return true }
        switch SessionRatingPolicy.family(forSport: sport) {
        case .resistance, .lowLoad, .combat: return false
        default: return true
        }
    }
}

// MARK: - Reading the document

extension IntervalsICUPlannedWorkout {
    struct Failure: Error { let reason: NotGuidedReason }

    private struct Reader {
        typealias Phase = WorkoutGuidance.Phase
        let zones: HRZoneSet?
        /// The LTHR intervals.icu wrote into the document, for `%lthr` targets it did not resolve.
        let lthr: Double?

        static func template(doc: [String: Any]?, zones: HRZoneSet?, id: String,
                             name: String) -> Result<IntervalTemplate, Failure> {
            guard let doc, let steps = doc["steps"] as? [Any], !steps.isEmpty else { return .failure(.init(reason: .noSteps)) }
            let lthr = number(doc["lthr"]).flatMap { (80...230).contains($0) ? $0 : nil }
            return Reader(zones: zones, lthr: lthr).template(steps: steps, id: id, name: name)
        }

        private func template(steps: [Any], id: String, name: String) -> Result<IntervalTemplate, Failure> {
            var warmup: Phase?
            var cooldown: Phase?
            var blocks: [IntervalTemplate.Block] = []
            do {
                for (i, raw) in steps.enumerated() {
                    guard let step = raw as? [String: Any] else { throw Failure(reason: .unreadable) }
                    if step["reps"] != nil || step["steps"] != nil {
                        blocks.append(try block(step))
                        continue
                    }
                    if i == 0, Self.flag(step, "warmup") {
                        warmup = try phase(step, kind: .warmup)
                    } else if i == steps.count - 1, Self.flag(step, "cooldown"), !blocks.isEmpty {
                        cooldown = try phase(step, kind: .cooldown)
                    } else if Self.isRecovery(step), let last = blocks.last, last.repeats == 1, last.recovery == nil {
                        blocks[blocks.count - 1].recovery = try phase(step, kind: .recovery)
                    } else {
                        blocks.append(.init(work: try phase(step, kind: Self.isRecovery(step) ? .recovery : .work)))
                    }
                }
            } catch let failure as Failure {
                return .failure(failure)
            } catch {
                return .failure(.init(reason: .unreadable))
            }
            if blocks.isEmpty, let only = warmup {
                // A plan of a single warm-up step: run it as the one block.
                blocks = [.init(work: Phase(kind: .work, seconds: only.seconds, meters: only.meters,
                                            targetZone: only.targetZone))]
                warmup = nil
            }
            guard !blocks.isEmpty else { return .failure(.init(reason: .noSteps)) }
            let template = IntervalTemplate(id: id, name: name, warmup: warmup, blocks: blocks, cooldown: cooldown)
            guard template.isValid else {
                return .failure(.init(reason: template.phases.count > 64 ? .tooLong : .unreadable))
            }
            return .success(template)
        }

        /// A repeat group: one step (work), or two (work and recovery), done `reps` times.
        private func block(_ group: [String: Any]) throws -> IntervalTemplate.Block {
            guard let reps = Self.number(group["reps"]), reps.rounded() == reps, reps >= 1,
                  let inner = group["steps"] as? [Any], !inner.isEmpty else { throw Failure(reason: .unreadable) }
            guard reps <= Double(IntervalTemplate.Block.maxRepeats) else { throw Failure(reason: .tooLong) }
            let steps = try inner.map { raw -> [String: Any] in
                guard let s = raw as? [String: Any] else { throw Failure(reason: .unreadable) }
                if s["reps"] != nil || s["steps"] != nil { throw Failure(reason: .nestedRepeats) }
                return s
            }
            switch steps.count {
            case 1: return .init(work: try phase(steps[0], kind: .work), repeats: Int(reps))
            case 2: return .init(work: try phase(steps[0], kind: .work), recovery: try phase(steps[1], kind: .recovery),
                                 repeats: Int(reps))
            default: throw Failure(reason: .repeatShape)
            }
        }

        /// One step as a phase: its length (distance before time) and its heart-rate zone.
        private func phase(_ step: [String: Any], kind: Phase.Kind) throws -> Phase {
            let zone = try targetZone(step)
            if let meters = Self.number(step["distance"]), meters > 0 {
                guard (10...100_000).contains(meters) else { throw Failure(reason: .tooLong) }
                return Phase(kind: kind, meters: meters, targetZone: zone)
            }
            if Self.flag(step, "until_lap_press") && Self.number(step["duration"]) == nil {
                throw Failure(reason: .openEnded)
            }
            guard let seconds = Self.number(step["duration"]), seconds > 0 else { throw Failure(reason: .openEnded) }
            guard seconds <= 86_400 else { throw Failure(reason: .tooLong) }
            return Phase(kind: kind, seconds: seconds.rounded(), targetZone: zone)
        }

        /// The Forge zone for the step's heart-rate target; nil for a step that runs without one. Throws when the
        /// step's only target is power or pace, or a heart-rate target cannot be read.
        private func targetZone(_ step: [String: Any]) throws -> Int? {
            let resolved = step["_hr"] as? [String: Any]
            let written = step["hr"] as? [String: Any]
            let free = Self.flag(step, "freeride")
            guard resolved != nil || written != nil else {
                if free { return nil }
                if step["power"] != nil || step["_power"] != nil { throw Failure(reason: .powerTargets) }
                if step["pace"] != nil || step["_pace"] != nil { throw Failure(reason: .paceTargets) }
                return nil
            }
            if free || Self.flag(step, "ramp") { return nil }
            guard let zones else { throw Failure(reason: .noHeartRateZones) }
            let bpm: (Double, Double)
            if let resolved, let range = Self.range(resolved) {
                bpm = range
            } else if let written, let range = Self.range(written) {
                switch (written["units"] as? String)?.lowercased() {
                case "bpm": bpm = range
                case "%hr": bpm = (range.0 * zones.maxHR / 100, range.1 * zones.maxHR / 100)
                case "%lthr":
                    guard let lthr else { throw Failure(reason: .heartRateUnresolved) }
                    bpm = (range.0 * lthr / 100, range.1 * lthr / 100)
                default: throw Failure(reason: .heartRateUnresolved)
                }
            } else {
                throw Failure(reason: .unreadable)
            }
            let low = min(bpm.0, bpm.1), high = max(bpm.0, bpm.1)
            guard low.isFinite, high.isFinite, low >= 30, high <= 250 else { throw Failure(reason: .unreadable) }
            let zone = zones.zoneNumber(forBPM: (low + high) / 2)
            return (1...5).contains(zone) ? zone : nil
        }

        /// A target's range: `start` and `end`, else `value` as both ends.
        static func range(_ target: [String: Any]) -> (Double, Double)? {
            if let s = number(target["start"]), let e = number(target["end"]) { return (s, e) }
            return number(target["value"]).map { ($0, $0) }
        }

        static func isRecovery(_ step: [String: Any]) -> Bool {
            guard let intensity = (step["intensity"] as? String)?.lowercased() else { return false }
            return intensity == "recovery" || intensity == "rest"
        }

        static func flag(_ step: [String: Any], _ key: String) -> Bool {
            if let b = step[key] as? Bool { return b }
            if key == "warmup" || key == "cooldown" { return (step["intensity"] as? String)?.lowercased() == key }
            return false
        }

        static func number(_ value: Any?) -> Double? {
            if value is String { return nil }
            let d: Double
            if let i = value as? Int { d = Double(i) }
            else if let x = value as? Double { d = x }
            else if let n = value as? NSNumber { d = n.doubleValue }
            else { return nil }
            return d.isFinite ? d : nil
        }
    }
}
