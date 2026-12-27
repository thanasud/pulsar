#if os(iOS)
import Foundation
import HealthKit
import StrandAnalytics
import StrandCore
import StrandDesign
import StrandTraining
import StrandWatchLink
import WhoopStore

/// Builds the training pack the watch runs a strength session from, out of what the phone's own Training
/// tab reads: the followed plan's routines, the exercises they and the recent workouts use, the newest
/// finished workout per exercise (the "last time" prefill), what is still open today (`PlannedToday`,
/// the same rule the Training tab applies), the logger's settings, and every sport the watch can record
/// with the HealthKit activity type the phone's Health export writes for each. For the guided session on the
/// wrist it adds the active Studio plan's endurance sessions of today and the stored athlete profile, both read
/// from the core as the phone's Studio card reads them (`StudioPlan.guidedEnduranceSessions(on:)`,
/// `AthleteModelPass.latest`); the watch turns them into steps with the same `GuidedScript`.
@MainActor
enum WatchTrainingPackBuilder {
    struct Output {
        /// Stamped: `revision` is filled in.
        let pack: WatchTrainingPack
        /// Today's planned routines no saved workout of today was run from, in plan order.
        let openToday: [TrainingRoutine]
        /// Exercises in the order their animations are worth the watch's space: today's plan first,
        /// then every routine, then recent workouts.
        let mediaOrder: [TrainingExercise]
    }

    /// How far back workouts count as "recent" for the exercise list.
    static let recentDays = 60
    /// A cap on the history the pack carries; one workout usually covers several exercises.
    static let maxHistory = 60

    /// The sports the watch's picker lists until the wearer changes the list, by NOOP's sport label
    /// (`KnownWorkoutType`).
    nonisolated static let defaultSports: [KnownWorkoutType] = [
        .running, .walking, .hiking, .cycling, .treadmillRun, .indoorCycle, .rowMachine, .elliptical, .hiit, .yoga,
    ]
    nonisolated static var defaultSportIds: [String] { defaultSports.map(\.rawValue) }

    /// Every sport the watch can record and the wearer can add to its list: all named sports except the
    /// strength ones, which run in the strength logger with sets and reps.
    static var catalogue: [KnownWorkoutType] {
        let strength: Set<KnownWorkoutType> = [.strength, .bodybuilding, .weightlifting]
        return KnownWorkoutType.allCases.filter { !strength.contains($0) }
    }

    /// Done outside: the watch records the route and the altimeter.
    static let outdoorSports: Set<KnownWorkoutType> = [
        .running, .walking, .nordicWalking, .hiking, .cycling, .openWaterSwim, .rowing, .golf, .discGolf, .skiing,
        .snowboarding, .snowshoeing, .surfing, .kayaking, .sailing, .kiteboarding, .motocross, .inlineSkating,
        .skydiving,
    ]
    /// The sports whose distance the watch measures (walking, running and cycling distance).
    static let distanceSports: Set<KnownWorkoutType> = [.running, .walking, .nordicWalking, .hiking, .cycling]

    static func build(repo: Repository, now: Date = Date()) async -> Output {
        let plan = await repo.nativeTrainingPlan(weekStartsOn: TrainingPreferences.weekStart)
        let catalog = await repo.nativeTrainingExercises()
        let workouts = await repo.nativeWorkouts(days: 365)
        // The active Studio plan's strength routines of today live in a resting program of their own, so
        // `TrainingPlan` never holds them: they are read from the core as the phone's plan card reads them
        // (`StudioPlanSync.todayRoutines`) and carried next to the followed program's routines.
        var studioToday: [TrainingRoutine] = []
        if let store = await repo.storeHandle() {
            studioToday = StudioSessionText.routines(
                await StudioPlanSync.todayRoutines(store: store, today: Repository.localDayKey(now),
                                                   now: Int(now.timeIntervalSince1970)),
                of: (try? await store.activeStudioPlan())?.plan)
        }
        let known = Set(plan.routines.map(\.id))
        let routines = plan.routines + studioToday.filter { !known.contains($0.id) }

        let plannedToday = TrainingHubModel.routines(in: plan, on: now)
        let planOpenIds = PlannedToday.openRoutineIds(plannedToday.map(\.id), day: TrainingHubModel.dayString(now),
                                                      workouts: workouts)
        let planOpen = planOpenIds.compactMap { id in plannedToday.first { $0.id == id } }
        // Studio routines come after the followed program's, each once.
        let openToday = planOpen + studioToday.filter { routine in !planOpen.contains { $0.id == routine.id } }
        let openIds = openToday.map(\.id)

        // The exercises worth carrying, in media priority order.
        var order: [String] = []
        var used = Set<String>()
        func take(_ id: String) { if used.insert(id).inserted { order.append(id) } }
        for routine in openToday { routine.exercises.forEach { take($0.exerciseId) } }
        for routine in routines { routine.exercises.forEach { take($0.exerciseId) } }
        let newestFirst = workouts.sorted { $0.startedAt > $1.startedAt }
        let recentFloor = Int(now.timeIntervalSince1970) - recentDays * 86_400
        for workout in newestFirst where workout.startedAt >= recentFloor {
            workout.exercises.forEach { take($0.exerciseId) }
        }

        // The newest finished workout for each exercise, each workout once.
        var history: [NativeWorkout] = []
        var covered = Set<String>()
        for workout in newestFirst {
            let fresh = Set(workout.exercises.map(\.exerciseId)).intersection(used).subtracting(covered)
            guard !fresh.isEmpty else { continue }
            covered.formUnion(fresh)
            history.append(workout)
            if history.count >= maxHistory || covered.count == used.count { break }
        }

        let byId = Dictionary(catalog.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let mediaOrder = order.compactMap { byId[$0] }
        let exercises = catalog.filter { used.contains($0.id) }

        let settings = WatchTrainingPack.Settings(
            weightUnit: TrainingPreferences.weightUnit.symbol,
            defaultRestSeconds: UserDefaults.standard.object(forKey: TrainingPreferences.defaultRestKey) as? Int
                ?? TrainingPreferences.defaultRestSeconds,
            // The phone's logger starts the rest timer when a set is completed; the watch follows it.
            autoStartRest: true,
            // The watch asks for the same rating after each set as the phone's logger shows.
            effortScale: TrainingPreferences.effort.rawValue)

        // The Studio: today's endurance sessions of the plan being followed and the athlete profile. Without an
        // active plan all three stay nil, so the pack (and its revision) is the one an older phone sent.
        var studioDay: String?
        var studioSessions: [StudioSession]?
        var athleteProfile: AthleteProfile?
        if let store = await repo.storeHandle(),
           let studioPlan = (try? await store.activeStudioPlan())?.plan {
            let day = Repository.localDayKey(now)
            let sessions = studioPlan.guidedEnduranceSessions(on: day)
            studioDay = day
            studioSessions = sessions
            // Only carried when there is something to guide: the profile changes daily and would re-send the pack.
            if !sessions.isEmpty { athleteProfile = await AthleteModelPass.latest(store: store) }
        }

        let pack = WatchTrainingPack(revision: "", generatedAt: now, routines: routines, exercises: exercises,
                                     history: history, plannedRoutineIds: openIds, settings: settings,
                                     cardioSports: cardioSports(),
                                     // Records and progress over the whole year, by the phone's own estimate.
                                     progress: WatchStrengthProgress.build(
                                        workouts: workouts, definitions: catalog, exerciseIds: used, now: now,
                                        oneRepMax: LiftMetrics.estimatedOneRepMaxKg),
                                     studioDay: studioDay, studioSessions: studioSessions,
                                     athleteProfile: athleteProfile,
                                     plannedDay: openIds.isEmpty ? nil : Repository.localDayKey(now)).stamped()
        return Output(pack: pack, openToday: openToday, mediaOrder: mediaOrder)
    }

    /// The cardio sports with the activity type `HealthKitBridge` maps each label to, so a session the
    /// watch saves lands in Health as the same kind of workout the phone would have written.
    static func cardioSports() -> [WatchTrainingPack.CardioSport] {
        catalogue.map { type in
            let label = type.rawValue
            return WatchTrainingPack.CardioSport(
                id: label, name: WorkoutSource.displaySport(label), symbol: sportSymbol(label),
                activityTypeRaw: HealthKitBridge.activityType(forSport: label).rawValue,
                isOutdoor: outdoorSports.contains(type), tracksDistance: distanceSports.contains(type))
        }
    }
}
#endif
