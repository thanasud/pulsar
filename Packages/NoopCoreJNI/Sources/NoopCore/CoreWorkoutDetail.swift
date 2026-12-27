import Foundation
import StrandCore
import StrandTraining
import WhoopStore

/// The three levels of the logger for Android (`WorkoutDetail`): the level that stands, an offer when one is due, and
/// the guided page's one set. The words are the iPhone's (`WorkoutDetailText`).
enum CoreWorkoutDetail {
    struct Level: Encodable { let key: String, title: String, line: String }
    struct Offer: Encodable { let key: String, title: String, body: String, take: String, leave: String, offered: String }
    struct Page: Encodable {
        let level: String, menu: String, levels: [Level], everything: String
        var offer: Offer?
        /// What the logger stores for `guidedSinceKey` as its workout opens, 0 while the level is not guided.
        var guidedSince = 0
    }

    /// `stored`, `offered` and `guidedSince` are the host's settings (`WorkoutDetail.key`, `offeredKey`,
    /// `guidedSinceKey`); `offer.offered` is what the host stores for `offeredKey` once the offer was answered.
    static func page(store: WhoopStore, stored: String?, offered: String?, guidedSince: Int?) async -> Page {
        let starts = ((try? await store.nativeWorkouts(from: 0, to: Int.max, limit: 50)) ?? []).map(\.startedAt)
        let start = ((try? await store.workoutDraft()) ?? nil)?.startedAt ?? Int(Date().timeIntervalSince1970)
        let since = WorkoutDetail.guidedSince(stored: stored, kept: guidedSince, start: start)
        var page = Page(level: WorkoutDetail.resolve(stored).rawValue, menu: WorkoutDetailText.menu,
                        levels: WorkoutDetail.allCases.map {
                            Level(key: $0.rawValue, title: WorkoutDetailText.title($0), line: WorkoutDetailText.line($0))
                        }, everything: WorkoutDetailText.everything)
        page.guidedSince = since ?? 0
        if let level = WorkoutDetail.offer(stored: stored, offered: offered, starts: starts, guidedSince: since) {
            page.offer = Offer(key: level.rawValue, title: WorkoutDetailText.offerTitle(level),
                               body: WorkoutDetailText.offerBody(level), take: WorkoutDetailText.offerTake(level),
                               leave: WorkoutDetailText.offerLeave(level), offered: WorkoutDetail.adding(level, to: offered))
        }
        return page
    }

    struct Step: Encodable {
        /// Whether the guided page can lead through this workout at all.
        let leads: Bool
        /// The draft entry and set to show; both nil once every set is done.
        var exercise: String?, set: String?
        var label: String?, progress: String?, next: String?
        let done: String, howTo: String, allDone: String, finish: String
    }

    static func step(store: WhoopStore) async -> Step? {
        guard let draft = (try? await store.workoutDraft()) ?? nil else { return nil }
        var out = Step(leads: GuidedLogStep.leads(draft), done: WorkoutDetailText.done, howTo: WorkoutDetailText.howTo,
                       allDone: WorkoutDetailText.allDone, finish: WorkoutDetailText.finish)
        guard let step = GuidedLogStep(draft) else { return out }
        out.exercise = draft.exercises[step.exerciseIndex].id.uuidString
        out.set = draft.exercises[step.exerciseIndex].sets[step.setIndex].id.uuidString
        out.label = WorkoutDetailText.set(step, in: draft)
        out.progress = WorkoutDetailText.progress(step)
        if let next = step.next {
            let id = draft.exercises[next].exerciseId
            let title = ((try? await store.trainingExercises()) ?? []).first { $0.id == id }.map(ExerciseNameText.title) ?? id
            out.next = WorkoutDetailText.next(title)
        }
        return out
    }

    /// The guided page's minus and plus: the steps of the iPhone's logger (`NativeWorkoutSessionModel.adjust…`), the
    /// weight by the exercise's own step. The saved draft, nil when it did not save.
    static func adjust(store: WhoopStore, set id: String, field: String, up: Bool, prefs: CoreGymCoach.StepPrefs) async -> WorkoutDraft? {
        guard var draft = (try? await store.workoutDraft()) ?? nil,
              let e = draft.exercises.firstIndex(where: { $0.sets.contains { $0.id.uuidString == id } }),
              let s = draft.exercises[e].sets.firstIndex(where: { $0.id.uuidString == id }) else { return nil }
        let sign = up ? 1 : -1
        var weightStep = 0.0
        if field == "weight" {
            let entry = draft.exercises[e]
            let definition = ((try? await store.trainingExercises()) ?? []).first { $0.id == entry.exerciseId }
            weightStep = prefs.step(for: GymCoachReads.equipmentIds(entry, definition: definition))
        }
        NativeWorkoutEngine.editSet(s, ofExercise: e, in: &draft) { set in
            switch field {
            case "weight": set.weightKg = max(0, (set.weightKg ?? 0) + Double(sign) * weightStep)
            case "reps": set.reps = max(0, (set.reps ?? 0) + sign)
            case "left":
                set.leftReps = max(0, (set.leftReps ?? set.reps ?? 0) + sign)
                set.rightReps = set.rightReps ?? set.reps
                set.reps = nil
            case "right":
                set.rightReps = max(0, (set.rightReps ?? set.reps ?? 0) + sign)
                set.leftReps = set.leftReps ?? set.reps
                set.reps = nil
            case "seconds": set.durationS = max(0, (set.durationS ?? 0) + sign * 5)
            case "distance": set.distanceM = max(0, (set.distanceM ?? 0) + Double(sign) * 10)
            default: break
            }
        }
        draft.updatedAt = max(draft.updatedAt + 1, Int(Date().timeIntervalSince1970))
        guard (try? await store.saveWorkoutDraft(draft)) != nil else { return nil }
        return draft
    }
}
