import Foundation
import StrandAnalytics
import StrandCore
import StrandTraining
import WhoopStore

/// The Training Studio's `studio.editor.*` pages on Android (see `CoreStudio` and
/// `docs/fork/android/STUDIO-PARITY.md`): the strength editor and its set rows, the "Why this exercise" sheet, the swap
/// sheet, the builder's strength card, the endurance step builder and the step sheet. Every edit is an op that applies
/// the change through the shared rules the iPhone views call (`StudioEditorLogic.swift`) and answers the edited
/// Codable with the page's view model, so Kotlin never edits a session itself.
///
/// Analysis migration required: no.
@MainActor
enum CoreStudioEditor {
    static func run(_ op: String, _ args: [String: Any], studio: StudioController,
                    host: CoreStudio.Host) async -> String? {
        switch op {
        case "studio.editor.strength":
            if !studio.loaded { await studio.load(repo: host) }
            guard var session = CoreStudio.decode(StudioSession.self, args["session"]) else { return CoreStudio.error("session") }
            let detailed = bool(args["detailed"])
            if let edit = args["edit"] as? [String: Any] { strengthEdit(edit, &session) }
            return answer("session", CoreStudio.encode(session),
                          strengthView(session, detailed: detailed, exercises: studio.exercises))
        case "studio.editor.setRow":
            guard var set = CoreStudio.decode(StudioSet.self, args["set"]) else { return CoreStudio.error("set") }
            if let edit = args["edit"] as? [String: Any] { setEdit(edit, &set) }
            return answer("set", CoreStudio.encode(set), setRowView(set, detailed: bool(args["detailed"])))
        case "studio.editor.why":
            guard let exercise = CoreStudio.decode(StudioExercise.self, args["exercise"]) else { return CoreStudio.error("exercise") }
            return CoreStudio.object(whyView(exercise))
        case "studio.editor.swapOptions":
            if !studio.loaded { await studio.load(repo: host) }
            guard let exercise = CoreStudio.decode(StudioExercise.self, args["exercise"]),
                  let session = CoreStudio.decode(StudioSession.self, args["session"]),
                  let setup = CoreStudio.decode(StudioSetup.self, args["setup"]) else { return CoreStudio.error("swap") }
            let options = StudioSwap.options(for: exercise.exerciseId, session: session, setup: setup,
                                             catalogue: studio.exercises, held: StudioStrengthEdit.held())
            return CoreStudio.object(["options": options.map { ["id": $0.id, "title": ExerciseNameText.title($0)] }])
        case "studio.editor.prefs":
            guard var prefs = CoreStudio.decode(StudioStrengthPrefs.self, args["prefs"]),
                  let recommended = CoreStudio.decode(StudioStrengthPrefs.self, args["recommended"]) else {
                return CoreStudio.error("prefs")
            }
            if let edit = args["edit"] as? [String: Any] { prefsEdit(edit, &prefs, recommended: recommended) }
            return answer("prefs", CoreStudio.encode(prefs), prefsView(prefs, recommended: recommended))
        case "studio.editor.endurance":
            guard var session = CoreStudio.decode(StudioSession.self, args["session"]) else { return CoreStudio.error("session") }
            if let edit = args["edit"] as? [String: Any] { enduranceEdit(edit, &session) }
            return answer("session", CoreStudio.encode(session), enduranceView(session, detailed: bool(args["detailed"])))
        case "studio.editor.step":
            guard var step = CoreStudio.decode(StudioStep.self, args["step"]),
                  let family = PlannedDay.Family(rawValue: args["family"] as? String ?? "") else { return CoreStudio.error("step") }
            if let edit = args["edit"] as? [String: Any] { stepEdit(edit, &step) }
            return answer("step", CoreStudio.encode(step), stepView(step, family: family, detailed: bool(args["detailed"])))
        default:
            return nil
        }
    }

    // MARK: Helpers

    private static func answer(_ key: String, _ value: Any?, _ view: [String: Any]) -> String {
        CoreStudio.object([key: value ?? NSNull(), "view": view])
    }

    private static func bool(_ raw: Any?) -> Bool { (raw as? NSNumber)?.boolValue ?? (raw as? Bool) ?? false }
    private static func int(_ raw: Any?) -> Int? { (raw as? NSNumber)?.intValue }

    /// A stepper as Android draws it: the value as the iPhone shows it and whether each button is enabled.
    private static func stepper<V: Comparable>(_ value: V, in range: ClosedRange<V>, text: String) -> [String: Any] {
        ["value": text, "down": StudioStepperRule.can(value, up: false, in: range),
         "up": StudioStepperRule.can(value, up: true, in: range)]
    }

    // MARK: Strength editor (StudioStrengthEditor)

    private static func strengthEdit(_ edit: [String: Any], _ session: inout StudioSession) {
        let index = int(edit["index"]) ?? 0
        switch edit["do"] as? String {
        case "delete": StudioStrengthEdit.delete(at: index, in: &session)
        case "move": StudioStrengthEdit.move(index, by: int(edit["by"]) ?? 0, in: &session)
        case "add":
            if let id = edit["exerciseId"] as? String { StudioStrengthEdit.add(exerciseId: id, in: &session) }
        case "swap":
            if let entry = edit["entryId"] as? String, let id = edit["exerciseId"] as? String {
                StudioStrengthEdit.swap(entryId: entry, to: id, in: &session)
            }
        case "addSet": StudioStrengthEdit.addSet(exercise: index, in: &session)
        case "deleteSet":
            StudioStrengthEdit.deleteSets(exercise: index, offsets: IndexSet(integer: int(edit["set"]) ?? 0), in: &session)
        case "set":
            if let value = CoreStudio.decode(StudioSet.self, edit["value"]) {
                StudioStrengthEdit.replaceSet(exercise: index, set: int(edit["set"]) ?? 0, with: value, in: &session)
            }
        case "rest":
            let exercises = StudioStrengthEdit.exercises(session)
            guard exercises.indices.contains(index) else { return }
            let next = StudioStepperRule.next(exercises[index].restSeconds, up: bool(edit["up"]),
                                              step: StudioStrengthEdit.restStep, in: StudioStrengthEdit.restRange)
            StudioStrengthEdit.setRest(exercise: index, seconds: next, in: &session)
        case "superset": StudioStrengthEdit.toggleSuperset(at: index, in: &session)
        default: break
        }
    }

    private static func strengthView(_ session: StudioSession, detailed: Bool,
                                     exercises catalogue: [TrainingExercise]) -> [String: Any] {
        let items = StudioStrengthEdit.exercises(session)
        let rows: [[String: Any]] = items.enumerated().map { index, exercise in
            let entry = catalogue.first { $0.id == exercise.exerciseId }
            var row: [String: Any] = [
                "id": exercise.id, "exerciseId": exercise.exerciseId, "number": index + 1,
                "name": entry.map { ExerciseNameText.title($0) } ?? exercise.exerciseId,
                "summary": StudioStrengthEdit.summary(exercise, detailed: detailed),
                "exercise": CoreStudio.encode(exercise) ?? NSNull(),
                "why": whyView(exercise),
                "rest": StudioStepText.length(.seconds(exercise.restSeconds)),
                "restDown": StudioStepperRule.can(exercise.restSeconds, up: false, in: StudioStrengthEdit.restRange),
                "restUp": StudioStepperRule.can(exercise.restSeconds, up: true, in: StudioStrengthEdit.restRange),
                "hasNext": index + 1 < items.count,
                "joined": StudioStrengthEdit.joined(items, at: index),
                "sets": exercise.sets.map { s -> [String: Any] in
                    ["set": CoreStudio.encode(s) ?? NSNull(), "row": setRowView(s, detailed: detailed)]
                },
            ]
            if let entry {
                // `TrainingExercisePicture`: the muscles the exercise works, for the body figure without media.
                let anatomy = TrainingMuscleProjection.anatomy(for: entry)
                row["picture"] = ["primary": anatomy?.primaryMuscleIds ?? [], "secondary": anatomy?.secondaryMuscleIds ?? []]
            }
            return row
        }
        return ["tint": StudioKind.tint(.strength).token, "exercises": rows]
    }

    // MARK: Set row (StudioSetRow)

    private static func setEdit(_ edit: [String: Any], _ set: inout StudioSet) {
        let up = bool(edit["up"])
        switch edit["do"] as? String {
        case "kind":
            if let kind = StudioSet.Kind(rawValue: edit["kind"] as? String ?? "") { set.kind = kind }
        case "repsMin":
            StudioSetEdit.setRepsMin(StudioStepperRule.next(StudioSetEdit.repsMin(set), up: up, step: 1,
                                                            in: StudioSetEdit.repsRange), in: &set)
        case "repsMax":
            StudioSetEdit.setRepsMax(StudioStepperRule.next(StudioSetEdit.repsMax(set), up: up, step: 1,
                                                            in: StudioSetEdit.repsRange), in: &set)
        case "rir":
            set.rir = StudioStepperRule.next(StudioSetEdit.rir(set), up: up, step: StudioSetEdit.rirStep,
                                             in: StudioSetEdit.rirRange)
        case "percent":
            set.percent1RM = StudioStepperRule.next(StudioSetEdit.percent(set), up: up, step: StudioSetEdit.percentStep,
                                                    in: StudioSetEdit.percentRange)
        case "tempo": StudioSetEdit.setTempo(edit["text"] as? String ?? "", in: &set)
        default: break
        }
    }

    private static func setRowView(_ set: StudioSet, detailed: Bool) -> [String: Any] {
        var out: [String: Any] = [
            "kind": set.kind.rawValue, "kindText": StudioSetText.kind(set.kind), "reps": StudioSetText.reps(set),
            "kinds": StudioSet.Kind.allCases.map { ["raw": $0.rawValue, "text": StudioSetText.kind($0)] },
            "repsMin": stepper(StudioSetEdit.repsMin(set), in: StudioSetEdit.repsRange, text: "\(StudioSetEdit.repsMin(set))"),
            "repsMax": stepper(StudioSetEdit.repsMax(set), in: StudioSetEdit.repsRange, text: "\(StudioSetEdit.repsMax(set))"),
            "rir": stepper(StudioSetEdit.rir(set), in: StudioSetEdit.rirRange, text: StudioSetEdit.rirText(set)),
            "tempo": set.tempo ?? "",
        ]
        if let rir = set.rir { out["reserve"] = StudioSetText.reserve(rir, detailed: detailed) }
        if detailed {
            out["percent"] = stepper(StudioSetEdit.percent(set), in: StudioSetEdit.percentRange,
                                     text: StudioSetEdit.percentText(set))
        }
        return out
    }

    // MARK: Why (StudioReasonChip, StudioWhySheet)

    private static func whyView(_ exercise: StudioExercise) -> [String: Any] {
        let reasons = StudioExerciseWhy.reasons(exercise)
        var out: [String: Any] = [
            "first": StudioStrengthText.reason(reasons[0]),
            "reasons": reasons.map { ["text": StudioStrengthText.reason($0), "symbol": StudioWhySymbol.symbol($0)] },
            "value": reasons.map(StudioStrengthText.reason).joined(separator: ", "),
            "tint": StudioKind.tint(.strength).token,
        ]
        if reasons.count > 1 { out["more"] = "+" + String(reasons.count - 1) }
        if let v = exercise.variant { out["variant"] = StudioStrengthText.variant(v) }
        return out
    }

    // MARK: Strength card (StudioStrengthPrefsCard)

    private static func prefsEdit(_ edit: [String: Any], _ prefs: inout StudioStrengthPrefs,
                                  recommended: StudioStrengthPrefs) {
        let raw = edit["value"] as? String
        switch edit["do"] as? String {
        case "style": if let v = raw.flatMap(StudioStrengthStyle.init(rawValue:)) { prefs.style = v }
        case "length": if let v = raw.flatMap(StudioSessionLength.init(rawValue:)) { prefs.length = v }
        case "supersets": if let v = raw.flatMap(StudioSupersetUse.init(rawValue:)) { prefs.supersets = v }
        case "rotation": if let v = raw.flatMap(StudioRotation.init(rawValue:)) { prefs.rotation = v }
        case "focus":
            if let r = raw.flatMap(TrainingBodyRegion.init(rawValue:)) { StudioStrengthPrefsEdit.toggleFocus(r, in: &prefs) }
        case "recommended": prefs = StudioStrengthPrefsEdit.reset(prefs, to: recommended)
        case "progression": prefs.progression = raw.flatMap(ProgressionPolicy.init(rawValue:))
        case "programme": prefs.programme = raw.flatMap { StudioProgrammes.ids.contains($0) ? $0 : nil }
        default: break
        }
    }

    private static func prefsView(_ p: StudioStrengthPrefs, recommended r: StudioStrengthPrefs) -> [String: Any] {
        let style = StudioStrengthPrefsEdit.style(p, r), length = StudioStrengthPrefsEdit.length(p, r)
        let rotation = StudioStrengthPrefsEdit.rotation(p, r), supersets = StudioStrengthPrefsEdit.supersets(p, r)
        var out: [String: Any] = [
            "tint": StudioKind.tint(.strength).token,
            "matches": StudioStrengthPrefsEdit.matchesRecommendation(p, r),
            "styleCaption": StudioStrengthText.styleCaption(style),
            "styles": StudioStrengthStyle.allCases.map {
                ["raw": $0.rawValue, "text": StudioStrengthText.style($0), "picked": $0 == style] as [String: Any]
            },
            "minutes": length.minutes, "length": length.rawValue,
            "lengths": StudioSessionLength.allCases.map {
                ["raw": $0.rawValue, "text": StudioStrengthText.length($0), "picked": $0 == length] as [String: Any]
            },
            "supersets": StudioSupersetUse.allCases.map {
                ["raw": $0.rawValue, "text": StudioStrengthText.supersets($0), "picked": $0 == supersets] as [String: Any]
            },
            "rotations": StudioRotation.allCases.map {
                ["raw": $0.rawValue, "text": StudioStrengthText.rotation($0), "picked": $0 == rotation] as [String: Any]
            },
            "regions": StudioStrengthPrefsEdit.regions.map {
                ["raw": $0.rawValue, "text": StudioRegionText.name($0),
                 "picked": StudioStrengthPrefsEdit.focused(p, $0)] as [String: Any]
            },
            "progression": p.progression?.rawValue ?? NSNull(),
            "programmes": StudioProgrammes.ids.map { ["id": $0, "name": StudioProgrammes.programme($0)?.name ?? $0] },
            "programme": p.programme ?? NSNull(),
        ]
        if let programme = p.programme.flatMap(StudioProgrammes.programme) { out["attribution"] = programme.attribution }
        return out
    }

    // MARK: Endurance editor (StudioEnduranceEditor)

    private static func ref(_ edit: [String: Any]) -> StudioStepRef {
        StudioStepRef(top: int(edit["top"]) ?? 0, child: int(edit["child"]))
    }

    private static func enduranceEdit(_ edit: [String: Any], _ session: inout StudioSession) {
        let top = int(edit["top"]) ?? 0
        switch edit["do"] as? String {
        case "delete": StudioEnduranceEdit.delete(ref(edit), in: &session)
        case "addChild": StudioEnduranceEdit.addChild(group: top, in: &session)
        case "repeats":
            let steps = StudioEnduranceEdit.steps(session)
            guard steps.indices.contains(top) else { return }
            StudioEnduranceEdit.setRepeats(group: top, StudioStepperRule.next(
                steps[top].repeats, up: bool(edit["up"]), step: 1, in: StudioEnduranceEdit.repeatsRange), in: &session)
        case "append":
            if bool(edit["repeat"]) {
                StudioEnduranceEdit.append(StudioEnduranceEdit.repeatSet(), in: &session)
            } else if let role = StudioStep.Role(rawValue: edit["role"] as? String ?? "") {
                StudioEnduranceEdit.append(StudioStepText.template(role), in: &session)
            }
        case "replace":
            if let step = CoreStudio.decode(StudioStep.self, edit["step"]) {
                StudioEnduranceEdit.replace(ref(edit), with: step, in: &session)
            }
        default: break
        }
    }

    private static func stepRow(_ step: StudioStep, top: Int, child: Int?, detailed: Bool) -> [String: Any] {
        ["top": top, "child": child ?? NSNull(), "id": step.id, "symbol": StudioStepText.symbol(step.role),
         "hard": StudioEnduranceEdit.isHard(step), "title": StudioEnduranceEdit.title(step),
         "target": StudioStepText.target(step.target, detailed: detailed), "length": StudioStepText.length(step.length),
         "tip": StudioStepText.tip(step.cue) ?? NSNull(), "step": CoreStudio.encode(step) ?? NSNull()]
    }

    private static func enduranceView(_ session: StudioSession, detailed: Bool) -> [String: Any] {
        let steps = StudioEnduranceEdit.steps(session)
        let bars = StudioProfileBar.bars(for: session)
        let items: [[String: Any]] = steps.enumerated().map { index, step in
            guard step.isGroup else { return ["group": false, "row": stepRow(step, top: index, child: nil, detailed: detailed)] }
            return ["group": true, "top": index, "id": step.id, "repeats": step.repeats,
                    "repeatsDown": StudioStepperRule.can(step.repeats, up: false, in: StudioEnduranceEdit.repeatsRange),
                    "repeatsUp": StudioStepperRule.can(step.repeats, up: true, in: StudioEnduranceEdit.repeatsRange),
                    "children": step.children.enumerated().map { c, child in
                        stepRow(child, top: index, child: c, detailed: detailed)
                    }]
        }
        return [
            "tint": StudioKind.tint(session.family).token, "family": session.family.rawValue,
            "bars": CoreStudioKit.profileBars(bars),
            // Which step each drawn bar opens, so a tap on any repeat opens the step it repeats.
            "barRefs": bars.map { bar -> Any in
                guard let r = StudioEnduranceEdit.ref(ofFlattened: bar.id, in: steps) else { return NSNull() }
                return ["top": r.top, "child": r.child ?? NSNull()] as [String: Any]
            },
            "maxHeight": bars.map(\.height).max() ?? 0.3,
            "profileValue": StudioEnduranceEdit.profileValue(bars: bars.count, minutes: session.minutes),
            "items": items,
            "roles": StudioStep.Role.allCases.map { ["raw": $0.rawValue, "text": StudioStepText.role($0)] },
        ]
    }

    // MARK: Step sheet (StudioStepSheet)

    private static func stepEdit(_ edit: [String: Any], _ step: inout StudioStep) {
        let up = bool(edit["up"])
        let raw = edit["value"] as? String ?? ""
        switch edit["do"] as? String {
        case "role": if let r = StudioStep.Role(rawValue: raw) { step.role = r }
        case "lengthKind": if let k = StudioStepEdit.LengthKind(rawValue: raw) { StudioStepEdit.setLengthKind(k, in: &step) }
        case "targetKind": if let k = StudioStepEdit.TargetKind(rawValue: raw) { StudioStepEdit.setTargetKind(k, in: &step) }
        case "zone": if let z = int(edit["zone"]) { step.target = .zone(min(max(z, 1), 5)) }
        case "effort": if let e = StudioEffort(rawValue: raw) { step.target = .effort(e) }
        case "seconds":
            if case .seconds(let s) = step.length {
                StudioStepEdit.setSeconds(StudioStepperRule.next(s, up: up, step: StudioStepEdit.secondsStep(s),
                                                                 in: StudioStepEdit.secondsRange), in: &step)
            }
        case "meters":
            if case .meters(let m) = step.length {
                StudioStepEdit.setMeters(StudioStepperRule.next(m, up: up, step: StudioStepEdit.metersStep(m),
                                                                in: StudioStepEdit.metersRange), in: &step)
            }
        case "bpm":
            if case .untilHeartRateBelow(let bpm, let cap) = step.length {
                step.length = .untilHeartRateBelow(bpm: StudioStepperRule.next(bpm, up: up, step: StudioStepEdit.bpmStep,
                                                                               in: StudioStepEdit.bpmRange), maxSeconds: cap)
            }
        case "cap":
            if case .untilHeartRateBelow(let bpm, let cap) = step.length {
                step.length = .untilHeartRateBelow(bpm: bpm, maxSeconds: StudioStepperRule.next(
                    cap, up: up, step: StudioStepEdit.capStep, in: StudioStepEdit.capRange))
            }
        case "paceFast":
            if case .pace(let fast, let slow) = step.target {
                StudioStepEdit.setPaceFast(StudioStepperRule.next(fast, up: up, step: StudioStepEdit.paceStep,
                                                                  in: StudioStepEdit.paceFastRange), slow: slow, in: &step)
            }
        case "paceSlow":
            if case .pace(let fast, let slow) = step.target {
                StudioStepEdit.setPaceSlow(StudioStepperRule.next(slow, up: up, step: StudioStepEdit.paceStep,
                                                                  in: StudioStepEdit.paceSlowRange), fast: fast, in: &step)
            }
        case "heartLow":
            if case .heartRate(let low, let high) = step.target {
                StudioStepEdit.setHeartLow(StudioStepperRule.next(low, up: up, step: 1, in: StudioStepEdit.heartLowRange),
                                           high: high, in: &step)
            }
        case "heartHigh":
            if case .heartRate(let low, let high) = step.target {
                StudioStepEdit.setHeartHigh(StudioStepperRule.next(high, up: up, step: 1, in: StudioStepEdit.heartHighRange),
                                            low: low, in: &step)
            }
        case "powerLow":
            if case .power(let low, let high) = step.target {
                StudioStepEdit.setPowerLow(StudioStepperRule.next(low, up: up, step: StudioStepEdit.powerStep,
                                                                  in: StudioStepEdit.powerLowRange), high: high, in: &step)
            }
        case "powerHigh":
            if case .power(let low, let high) = step.target {
                StudioStepEdit.setPowerHigh(StudioStepperRule.next(high, up: up, step: StudioStepEdit.powerStep,
                                                                   in: StudioStepEdit.powerHighRange), low: low, in: &step)
            }
        default: break
        }
    }

    private static func stepView(_ step: StudioStep, family: PlannedDay.Family, detailed: Bool) -> [String: Any] {
        var out: [String: Any] = [
            "title": StudioStepText.role(step.role), "role": step.role.rawValue,
            "roles": StudioStep.Role.allCases.map { ["raw": $0.rawValue, "text": StudioStepText.role($0)] },
            "lengthKind": StudioStepEdit.lengthKind(step).rawValue,
            "lengthKinds": StudioStepEdit.lengthKinds(detailed: detailed).map(\.rawValue),
            "targetKind": StudioStepEdit.targetKind(step).rawValue,
            "targetKinds": detailed ? StudioStepEdit.targetKinds(family).map(\.rawValue) : [],
            "effort": StudioStepEdit.effort(step).rawValue,
            "efforts": StudioEffort.allCases.map { ["raw": $0.rawValue, "text": StudioKind.effortWord($0)] },
        ]
        switch step.length {
        case .seconds(let s):
            out["seconds"] = stepper(s, in: StudioStepEdit.secondsRange, text: StudioStepText.length(step.length))
        case .meters(let m):
            out["meters"] = stepper(m, in: StudioStepEdit.metersRange, text: StudioStepText.length(step.length))
        case .untilHeartRateBelow(let bpm, let cap):
            out["bpm"] = stepper(bpm, in: StudioStepEdit.bpmRange, text: "\(bpm)")
            out["bpmValue"] = bpm
            out["cap"] = stepper(cap, in: StudioStepEdit.capRange, text: StudioStepText.length(.seconds(cap)))
        case .open:
            break
        }
        switch step.target {
        case .zone(let z):
            out["zone"] = z
        case .pace(let fast, let slow):
            out["paceFast"] = stepper(fast, in: StudioStepEdit.paceFastRange, text: StudioStepText.pace(fast) + " /km")
            out["paceSlow"] = stepper(slow, in: StudioStepEdit.paceSlowRange, text: StudioStepText.pace(slow) + " /km")
        case .heartRate(let low, let high):
            out["heartLow"] = stepper(low, in: StudioStepEdit.heartLowRange, text: "\(low)")
            out["heartHigh"] = stepper(high, in: StudioStepEdit.heartHighRange, text: "\(high)")
            out["heartLowValue"] = low
            out["heartHighValue"] = high
        case .power(let low, let high):
            out["powerLow"] = stepper(low, in: StudioStepEdit.powerLowRange, text: "\(low)")
            out["powerHigh"] = stepper(high, in: StudioStepEdit.powerHighRange, text: "\(high)")
            out["powerLowValue"] = low
            out["powerHighValue"] = high
        default:
            break
        }
        return out
    }
}
