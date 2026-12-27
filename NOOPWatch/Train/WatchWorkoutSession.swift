import Foundation
import Observation
import WatchKit
import StrandDesign
import StrandWatchLink
#if canImport(HealthKit)
import HealthKit
#endif
#if canImport(CoreLocation)
import CoreLocation
#endif
#if canImport(CoreMotion)
import CoreMotion
#endif

// MARK: - WatchWorkoutSession — the one HKWorkoutSession on the wrist
//
// Every recording the watch makes runs through this object: a cardio session of any sport, indoors or
// out; the HKWorkoutSession under a strength session logged on the watch; and the physiological
// recording beside the phone's own strength logger (the companion mode). One owner, so two recordings
// can never run at once and the app delegate has one place to hand a recovered or phone-started workout.
//
// Every number comes from HealthKit's builder (heart rate, energy, distance), the altimeter (elevation
// gain) or the session's own clock; a metric stays nil until its first real sample and the views draw a
// dash. Outdoors, a route is recorded from Core Location and attached to the saved workout.
//
// What the running session is for (`descriptor`) is written to disk when it starts, so a relaunch after
// a crash knows what the recovered HKWorkoutSession belonged to.
//
// Delegates stay NSObject extensions that hop to the main queue: the watch target compiles with minimal
// concurrency checking because of a compiler crash around HKLiveWorkoutBuilderDelegate.

/// What a recording is for. Persisted for crash recovery.
struct WatchSessionDescriptor: Codable, Equatable {
    /// `phoneRequested`: the phone started the session (`HKHealthStore.startWatchApp`) because a phone screen or
    /// a phone workout wants the wrist's heart rate. It streams to the phone and is never handed to the phone as
    /// a workout of its own; when it ends it is discarded (the phone keeps its own record).
    enum Purpose: String, Codable { case companion, cardio, strength, phoneRequested }

    /// The session id: HKMetadataKeyExternalUUID on the saved workout and the id the phone stores it by.
    var id: UUID
    var purpose: Purpose
    var activityTypeRaw: UInt
    var isOutdoor: Bool
    /// The cardio sport id (the training pack's, or a built-in one).
    var sportId: String?
    var title: String
    var symbol: String
    var tracksDistance: Bool
    var isWaterSport: Bool
    var startedAt: Date
    /// The phone's canonical session this recording belongs to, stamped on the saved workout so the phone pairs it
    /// with the sets even when the two did not start together.
    var trainingSessionId: UUID?
}

/// One lap the wearer marked.
struct WatchLap: Codable, Equatable, Identifiable {
    var index: Int
    var start: Date
    var end: Date
    var distanceMeters: Double?
    /// Time on the workout's clock, pauses left out.
    var activeS: TimeInterval?
    var id: Int { index }
    var duration: TimeInterval { activeS ?? end.timeIntervalSince(start) }
}

/// One automatic split: a whole kilometre (or mile) and the time it took, pauses left out.
struct WatchSplit: Codable, Equatable, Identifiable {
    var index: Int
    var duration: TimeInterval
    var id: Int { index }
}

/// What a finished recording holds, for the summary and for the phone.
struct WatchSessionResult: Equatable {
    var descriptor: WatchSessionDescriptor
    var start: Date
    var end: Date
    var duration: TimeInterval
    var healthKitWorkoutId: UUID?
    var distanceMeters: Double?
    var activeKcal: Double?
    var avgBpm: Double?
    var maxBpm: Double?
    var elevationGainMeters: Double?
    var laps: [WatchLap]
    /// Seconds spent in each heart-rate zone (index 1...5), pauses left out; empty without zones.
    var zoneSeconds: [Int: TimeInterval] = [:]
    var splits: [WatchSplit] = []
    /// The system ended the recording before the wearer did.
    var endedEarly = false
}

/// What HealthKit does not keep of a running session, so a relaunch in the middle of it loses none of it.
private struct WatchSessionProgress: Codable {
    var id: UUID
    var laps: [WatchLap]
    var splits: [WatchSplit]
    var zoneSeconds: [Int: TimeInterval]
    var elevationGainMeters: Double?
    var goalReached: Bool
    var lapStart: Date?
    var lapStartElapsed: TimeInterval
    var lapStartDistance: Double
    var lastSplitElapsed: TimeInterval
}

@Observable
final class WatchWorkoutSession: NSObject {
    /// The one session, so the app delegate can hand it a recovered or phone-started workout.
    static let shared = WatchWorkoutSession()

    /// The metadata key that names the NOOP sport on a saved workout.
    static let sportMetadataKey = "com.noop.watch.sport"

    enum Phase: Equatable {
        case unavailable   // HealthKit not on this device at all
        case denied        // workout write authorization refused
        case idle          // ready to start
        case requesting    // auth prompt in flight
        case active        // recording
        case paused        // recording, paused
        case ending        // finishing and saving to HealthKit
        case saved         // saved, showing the recap
    }

    private(set) var phase: Phase = .idle
    /// What the current (or just finished) recording is for. nil when idle.
    private(set) var descriptor: WatchSessionDescriptor?
    /// Live wrist heart rate (whole BPM), nil before the first sample.
    private(set) var bpm: Int?
    private(set) var avgBpm: Int?
    private(set) var maxBpm: Int?
    /// Active energy in whole kcal, nil before the first sample.
    private(set) var activeKcal: Int?
    /// Distance in metres, nil before the first sample or for a sport without distance.
    private(set) var distanceMeters: Double?
    /// Elevation climbed in metres, from the barometric altimeter; nil without one.
    private(set) var elevationGainMeters: Double?
    /// The heart-rate zone of `bpm`, as the phone's profile defines the zones; nil without zones.
    private(set) var zone: Int?
    /// Accumulated duration; the views read `liveElapsed()` on each tick.
    private(set) var elapsed: TimeInterval = 0
    private(set) var sampleCount = 0
    private(set) var laps: [WatchLap] = []
    /// Seconds in each heart-rate zone so far (index 1...5), counted on the workout's own clock.
    private(set) var zoneSeconds: [Int: TimeInterval] = [:]
    /// Whole kilometres (or miles) done so far.
    private(set) var splits: [WatchSplit] = []
    /// The split just completed, shown for a few seconds as a card; nil otherwise.
    var announcedSplit: WatchSplit?
    /// Pace over the last stretch (seconds per km or mile), nil until enough distance is covered or
    /// while standing still.
    private(set) var currentPace: TimeInterval?
    /// The options this session runs with (views, goal, alerts, media), fixed at its start.
    private(set) var options = WatchSportOptions().resolved(.standard)
    /// The goal was reached; the wrist was told once.
    private(set) var goalReached = false
    /// The finished recording, until `reset()`.
    private(set) var result: WatchSessionResult?
    /// Non-nil only while recording beside the phone's strength logger (companion mode). A separately
    /// started watch workout therefore cannot be paused or ended by a phone command.
    var strengthSessionId: UUID? { descriptor?.purpose == .companion ? companionSessionId : nil }

    @ObservationIgnored private var companionSessionId: UUID?
    @ObservationIgnored private var lapStart: Date?
    @ObservationIgnored private var lapStartDistance: Double = 0
    @ObservationIgnored private var lapStartElapsed: TimeInterval = 0
    @ObservationIgnored private var progressSavedAt: Date?
    /// The phone session the wearer ended here by hand while the phone was out of reach: its next change must not
    /// start a second recording.
    @ObservationIgnored private var endedByWearer: UUID? {
        get { UserDefaults.standard.string(forKey: Self.endedByWearerKey).flatMap(UUID.init) }
        set { UserDefaults.standard.set(newValue?.uuidString, forKey: Self.endedByWearerKey) }
    }
    private static let endedByWearerKey = "noop.watch.endedCompanionSession"
    /// The last thing the phone's session did that this recording followed. Only a change is followed, so a pause
    /// on the wrist that has not reached the phone yet is not undone by the phone's next message.
    @ObservationIgnored private var followedPhase: StrengthWorkoutCompanionState.Phase?
    /// The pause came from the phone. It went on again before HealthKit had paused: the recording then still has to
    /// be resumed, although the phone says nothing new.
    @ObservationIgnored private var pausedByPhone = false
    /// A recording thrown away while HealthKit was still saving it.
    @ObservationIgnored private var discardedId: UUID?
    /// Workout-clock time of the last heart-rate sample, so zone time grows by the stretch it covered.
    @ObservationIgnored private var lastZoneElapsed: TimeInterval?
    @ObservationIgnored private var lastSplitElapsed: TimeInterval = 0
    /// (workout-clock time, distance) pairs of the last minute, for the current pace.
    @ObservationIgnored private var paceWindow: [(elapsed: TimeInterval, meters: Double)] = []
    @ObservationIgnored private var pendingEnd: ((WatchSessionResult) -> Void)?

    private static var descriptorURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("active-watch-session.json")
    }

    private static var progressURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("active-watch-session-progress.json")
    }

    #if canImport(HealthKit)
    @ObservationIgnored private let store = HKHealthStore()
    @ObservationIgnored private var session: HKWorkoutSession?
    @ObservationIgnored private var builder: HKLiveWorkoutBuilder?
    @ObservationIgnored private var route: WatchRouteRecorder?
    @ObservationIgnored private let hrUnit = HKUnit.count().unitDivided(by: .minute())

    /// The distance series a builder may collect, whichever the sport produces.
    private static let distanceIdentifiers: [HKQuantityTypeIdentifier] = [
        .distanceWalkingRunning, .distanceCycling, .distanceSwimming, .distanceWheelchair,
        .distanceDownhillSnowSports,
    ]

    private var shareTypes: Set<HKSampleType> {
        var set: Set<HKSampleType> = [HKObjectType.workoutType(), HKSeriesType.workoutRoute()]
        let ids: [HKQuantityTypeIdentifier] = [.activeEnergyBurned, .heartRate] + Self.distanceIdentifiers
        for id in ids { if let t = HKQuantityType.quantityType(forIdentifier: id) { set.insert(t) } }
        return set
    }

    private var readTypes: Set<HKObjectType> {
        var set: Set<HKObjectType> = [HKObjectType.workoutType()]
        let ids: [HKQuantityTypeIdentifier] = [.activeEnergyBurned, .heartRate] + Self.distanceIdentifiers
        for id in ids { if let t = HKQuantityType.quantityType(forIdentifier: id) { set.insert(t) } }
        return set
    }
    #endif

    #if canImport(CoreMotion)
    @ObservationIgnored private var altimeter: CMAltimeter?
    @ObservationIgnored private var climbBase: Double?
    #endif

    override init() {
        super.init()
        refreshAvailability()
    }

    private func refreshAvailability() {
        #if canImport(HealthKit)
        guard HKHealthStore.isHealthDataAvailable() else { phase = .unavailable; return }
        let status = store.authorizationStatus(for: HKObjectType.workoutType())
        phase = (status == .sharingDenied) ? .denied : .idle
        #else
        phase = .unavailable
        #endif
    }

    /// The "Allow access" button: asks again; HealthKit shows nothing when everything is decided.
    func requestAuthorization() {
        #if canImport(HealthKit)
        guard HKHealthStore.isHealthDataAvailable() else { phase = .unavailable; return }
        phase = .requesting
        store.requestAuthorization(toShare: shareTypes, read: readTypes) { [weak self] _, _ in
            DispatchQueue.main.async { self?.refreshAvailability() }
        }
        #endif
    }

    /// True while a recording runs or its recap is showing.
    var isBusy: Bool {
        switch phase {
        case .requesting, .active, .paused, .ending, .saved: return true
        case .idle, .denied, .unavailable: return false
        }
    }

    // MARK: Starting

    /// Records beside the phone's strength logger (companion mode).
    func start(strengthSessionId: UUID? = nil) {
        guard !isBusy || phase == .saved else { return }
        companionSessionId = strengthSessionId
        #if canImport(HealthKit)
        let raw = HKWorkoutActivityType.functionalStrengthTraining.rawValue
        #else
        let raw: UInt = 0
        #endif
        start(WatchSessionDescriptor(
            id: strengthSessionId ?? UUID(), purpose: .companion, activityTypeRaw: raw, isOutdoor: false,
            sportId: nil, title: String(localized: "Functional strength"),
            symbol: "figure.strengthtraining.functional", tracksDistance: false, isWaterSport: false,
            startedAt: Date()))
    }

    /// Starts a recording. Authorization is asked every time (HealthKit answers at once when nothing is
    /// undecided), so types added in a later version, such as the route, are offered too.
    func start(_ descriptor: WatchSessionDescriptor) {
        guard !isBusy || phase == .saved else { return }
        clearMetrics()
        self.descriptor = descriptor
        options = WatchSportOptionsStore.shared.resolved(for: descriptor.sportId)
        persistDescriptor()
        #if canImport(HealthKit)
        guard HKHealthStore.isHealthDataAvailable() else { phase = .unavailable; return }
        phase = .requesting
        store.requestAuthorization(toShare: shareTypes, read: readTypes) { [weak self] _, _ in
            DispatchQueue.main.async {
                guard let self, self.descriptor?.id == descriptor.id else { return }
                if self.store.authorizationStatus(for: HKObjectType.workoutType()) == .sharingDenied {
                    self.phase = .denied
                } else {
                    self.begin(descriptor)
                }
            }
        }
        #else
        phase = .unavailable
        #endif
    }

    #if canImport(HealthKit)
    static func configuration(for descriptor: WatchSessionDescriptor) -> HKWorkoutConfiguration {
        let config = HKWorkoutConfiguration()
        config.activityType = HKWorkoutActivityType(rawValue: descriptor.activityTypeRaw) ?? .other
        config.locationType = descriptor.isOutdoor ? .outdoor : .indoor
        if config.activityType == .swimming {
            config.swimmingLocationType = descriptor.isOutdoor ? .openWater : .pool
            if !descriptor.isOutdoor { config.lapLength = HKQuantity(unit: .meter(), doubleValue: 25) }
        }
        return config
    }

    private func begin(_ descriptor: WatchSessionDescriptor) {
        let config = Self.configuration(for: descriptor)
        do {
            let session = try HKWorkoutSession(healthStore: store, configuration: config)
            let builder = session.associatedWorkoutBuilder()
            builder.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: config)
            session.delegate = self
            builder.delegate = self
            self.session = session
            self.builder = builder

            var metadata: [String: Any] = [
                HKMetadataKeyExternalUUID: descriptor.id.uuidString,
                HKMetadataKeyIndoorWorkout: !descriptor.isOutdoor,
                Self.sportMetadataKey: descriptor.sportId ?? descriptor.purpose.rawValue,
            ]
            if let id = descriptor.purpose == .companion ? companionSessionId : descriptor.trainingSessionId {
                metadata[StrengthWorkoutCompanionState.healthKitSessionMetadataKey] = id.uuidString
            }
            builder.addMetadata(metadata) { _, _ in
                let begin = Date()
                session.startActivity(with: begin)
                builder.beginCollection(withStart: begin) { [weak self] _, _ in
                    DispatchQueue.main.async {
                        // Discarded, or failed, while it was starting.
                        // The session may report "running" before this, so the phase says nothing here.
                        guard let self, self.session === session, self.lapStart == nil,
                              self.phase != .ending, self.phase != .saved else { return }
                        if self.phase != .paused { self.phase = .active }
                        self.lapStart = begin
                        self.startSensors(for: descriptor)
                        // The phone's session may have ended or paused in the meantime.
                        if descriptor.purpose == .companion {
                            self.follow(WatchLink.shared.strengthWorkout, mayStart: false)
                        }
                    }
                }
            }
            WKInterfaceDevice.current().play(.start)
        } catch {
            phase = .idle
            self.descriptor = nil
            clearPersistedDescriptor()
        }
    }
    #endif

    // MARK: Pause, laps

    func pause() {
        #if canImport(HealthKit)
        session?.pause()
        #endif
    }

    func resume() {
        pausedByPhone = false
        #if canImport(HealthKit)
        session?.resume()
        #endif
    }

    func togglePause() {
        if phase == .paused { resume() } else if phase == .active { pause() }
    }

    /// Marks a lap: the stretch since the last mark, with the distance covered in it.
    func markLap() {
        guard phase == .active, let start = lapStart else { return }
        let now = Date()
        let clock = liveElapsed()
        let total = distanceMeters ?? 0
        let lap = WatchLap(index: laps.count + 1, start: start, end: now,
                           distanceMeters: distanceMeters == nil ? nil : max(0, total - lapStartDistance),
                           activeS: max(0, clock - lapStartElapsed))
        laps.append(lap)
        lapStart = now
        lapStartElapsed = clock
        lapStartDistance = total
        saveProgress()
        #if canImport(HealthKit)
        let event = HKWorkoutEvent(type: .lap, dateInterval: DateInterval(start: start, end: now), metadata: nil)
        builder?.addWorkoutEvents([event]) { _, _ in }
        #endif
        WKInterfaceDevice.current().play(.click)
    }

    /// Live elapsed time for a ticking clock: the builder's pause-aware elapsed time while it exists, the
    /// stored value after (the recap). Read on each TimelineView tick, independent of sample arrival.
    func liveElapsed() -> TimeInterval {
        #if canImport(HealthKit)
        return builder?.elapsedTime ?? elapsed
        #else
        return elapsed
        #endif
    }

    // MARK: Ending

    /// Stops, saves the workout (with its route outdoors) and shows the recap. `completion` receives the
    /// result on the main queue. A cardio session is handed to the phone here, the moment HealthKit has it.
    func end(completion: ((WatchSessionResult) -> Void)? = nil) {
        #if canImport(HealthKit)
        guard let session, let builder, let descriptor, phase == .active || phase == .paused else {
            if let descriptor { completion?(emptyResult(for: descriptor)) }
            return
        }
        pendingEnd = completion
        close(session, builder, descriptor, early: false)
        #else
        if let descriptor { completion?(emptyResult(for: descriptor)) }
        #endif
    }

    #if canImport(HealthKit)
    /// Saves what the builder holds. `early`: the system ended the session, not the wearer.
    private func close(_ session: HKWorkoutSession, _ builder: HKLiveWorkoutBuilder,
                       _ descriptor: WatchSessionDescriptor, early: Bool) {
        phase = .ending
        let stop = Date()
        if let start = lapStart, stop.timeIntervalSince(start) > 1, !laps.isEmpty { markFinalLap(until: stop) }
        stopSensors()
        if !early { session.stopActivity(with: stop) }
        elapsed = builder.elapsedTime
        var closing: [String: Any] = [:]
        if let gain = elevationGainMeters {
            closing[HKMetadataKeyElevationAscended] = HKQuantity(unit: .meter(), doubleValue: gain)
        }
        let finish = {
            builder.endCollection(withEnd: stop) { [weak self] _, _ in
                builder.finishWorkout { [weak self] workout, _ in
                    session.end()
                    if let workout { self?.route?.finish(with: workout) }
                    DispatchQueue.main.async {
                        self?.finished(workout: workout, descriptor: descriptor, end: stop, early: early)
                    }
                }
            }
        }
        if closing.isEmpty { finish() } else { builder.addMetadata(closing) { _, _ in finish() } }
    }

    /// The system ended or failed the session on its own. What was recorded until then is saved like any other
    /// workout; it used to be dropped without a word.
    private func endedBySystem(_ session: HKWorkoutSession) {
        guard session === self.session, phase != .ending, phase != .saved else { return }
        guard let builder, let descriptor, descriptor.purpose != .phoneRequested,
              phase == .active || phase == .paused else {
            // It never got going, or only streamed to the phone: nothing to keep.
            discard()
            return
        }
        close(session, builder, descriptor, early: true)
    }
    #endif

    /// Throws the recording away: nothing is saved to HealthKit and nothing goes to the phone.
    /// One HealthKit has already, or is just saving, is taken out again.
    func discard() {
        #if canImport(HealthKit)
        if phase == .ending { discardedId = descriptor?.id }
        if let id = result?.healthKitWorkoutId, result?.descriptor.id == descriptor?.id { deleteWorkout(id) }
        pendingEnd = nil
        stopSensors()
        route?.discard()
        builder?.discardWorkout()
        session?.end()
        session = nil
        builder = nil
        route = nil
        #endif
        reset()
    }

    /// Follows the phone's strength session: pause and resume with it, end with it, go with it when it is thrown
    /// away. Called for every state the phone sends, whichever page is on screen; only the companion page may start
    /// a recording (`mayStart`). A recording that is not the companion's (a watch-only workout) is never adopted
    /// or ended here. Main queue.
    func follow(_ state: StrengthWorkoutCompanionState?, mayStart: Bool) {
        guard let state else { return }
        let isMine = strengthSessionId == state.sessionId
        if state.isRunning, descriptor?.purpose == .companion, !isMine {
            // The phone runs another session: this one is over, its recap is in the way.
            if phase == .saved { reset() } else { end() }
        }
        let mayRecord = endedByWearer != state.sessionId
        let changed = followedPhase != state.phase
        if isMine, phase == .active || phase == .paused { followedPhase = state.phase }
        switch state.phase {
        case .active:
            if phase == .paused, isMine {
                if changed || pausedByPhone { resume() }
            } else if descriptor?.purpose == .phoneRequested, isBusy, mayRecord {
                // The phone woke the watch before it said what for.
                endPhoneRequested()
                start(strengthSessionId: state.sessionId)
            } else if mayStart, phase == .idle, mayRecord {
                start(strengthSessionId: state.sessionId)
            }
        case .paused:
            if phase == .active, isMine, changed {
                pause()
                pausedByPhone = true
            }
        case .finishing, .completed:
            guard isMine else { break }
            switch phase {
            case .active, .paused: end()
            // Never recorded (no Health access): nothing to show, and the page belongs to the workout list again.
            case .denied, .unavailable, .idle: reset()
            case .requesting, .ending, .saved: break
            }
        case .discarded:
            if isMine { discard() }
        }
    }

    /// `completion` runs once a recording that is just being saved is saved. False when none is.
    func whenSaved(_ completion: @escaping (WatchSessionResult) -> Void) -> Bool {
        guard phase == .ending else { return false }
        pendingEnd = completion
        return true
    }

    /// "End" while the phone is out of reach: the recording ends here and stays ended.
    func endByWearer() {
        endedByWearer = strengthSessionId
        end()
    }

    /// Ends the session the phone asked for, and only that one, without saving it to Health. The phone keeps its
    /// own record of anything it measured (a cardio workout stores the heart rate the watch streamed), so a saved
    /// copy here would come back through the Health import as a second workout over the same minutes. No recap
    /// stays on the wrist, and nothing is handed to the phone.
    func endPhoneRequested() {
        guard descriptor?.purpose == .phoneRequested else { return }
        switch phase {
        case .ending:
            break
        case .active, .paused, .requesting, .saved, .idle, .denied, .unavailable:
            discard()
        }
    }

    /// Clears the recap; another recording can start.
    func reset() {
        clearMetrics()
        descriptor = nil
        result = nil
        companionSessionId = nil
        clearPersistedDescriptor()
        refreshAvailability()
    }

    private func clearMetrics() {
        bpm = nil
        avgBpm = nil
        maxBpm = nil
        activeKcal = nil
        distanceMeters = nil
        elevationGainMeters = nil
        zone = nil
        elapsed = 0
        sampleCount = 0
        laps = []
        zoneSeconds = [:]
        splits = []
        announcedSplit = nil
        currentPace = nil
        lastZoneElapsed = nil
        lastSplitElapsed = 0
        goalReached = false
        paceWindow = []
        lapStart = nil
        lapStartDistance = 0
        lapStartElapsed = 0
        progressSavedAt = nil
        followedPhase = nil
        pausedByPhone = false
        result = nil
    }

    private func markFinalLap(until end: Date) {
        guard let start = lapStart else { return }
        let total = distanceMeters ?? 0
        laps.append(WatchLap(index: laps.count + 1, start: start, end: end,
                             distanceMeters: distanceMeters == nil ? nil : max(0, total - lapStartDistance),
                             activeS: max(0, liveElapsed() - lapStartElapsed)))
    }

    private func emptyResult(for descriptor: WatchSessionDescriptor) -> WatchSessionResult {
        WatchSessionResult(descriptor: descriptor, start: descriptor.startedAt, end: Date(),
                           duration: Date().timeIntervalSince(descriptor.startedAt), healthKitWorkoutId: nil,
                           distanceMeters: nil, activeKcal: nil, avgBpm: nil, maxBpm: nil,
                           elevationGainMeters: nil, laps: [], zoneSeconds: zoneSeconds, splits: splits)
    }

    #if canImport(HealthKit)
    private func deleteWorkout(_ id: UUID) {
        store.deleteObjects(of: HKObjectType.workoutType(), predicate: HKQuery.predicateForObject(with: id)) { _, _, _ in }
    }

    /// Main queue. The saved workout's own numbers win over the live ones where HealthKit has them.
    private func finished(workout: HKWorkout?, descriptor: WatchSessionDescriptor, end: Date, early: Bool) {
        if discardedId == descriptor.id {
            discardedId = nil
            if let workout { deleteWorkout(workout.uuid) }
            return
        }
        if let duration = workout?.duration { elapsed = duration }
        let start = workout?.startDate ?? descriptor.startedAt
        let result = WatchSessionResult(
            descriptor: descriptor, start: start, end: workout?.endDate ?? end, duration: elapsed,
            healthKitWorkoutId: workout?.uuid, distanceMeters: distanceMeters,
            activeKcal: activeKcal.map(Double.init), avgBpm: avgBpm.map(Double.init),
            maxBpm: maxBpm.map(Double.init), elevationGainMeters: elevationGainMeters, laps: laps,
            zoneSeconds: zoneSeconds, splits: splits, endedEarly: early)
        self.result = result
        session = nil
        builder = nil
        route = nil
        phase = .saved
        clearPersistedDescriptor()
        WKInterfaceDevice.current().play(early ? .failure : .success)
        if descriptor.purpose == .cardio { Self.sendCardio(result) }
        let completion = pendingEnd
        pendingEnd = nil
        completion?(result)
    }
    #endif

    /// Hands a finished cardio session to the phone, which stores it by its id.
    static func sendCardio(_ result: WatchSessionResult) {
        let cardio = WatchCompletedWorkout.Cardio(
            sportId: result.descriptor.sportId ?? "other", distanceMeters: result.distanceMeters,
            activeKcal: result.activeKcal, avgHr: result.avgBpm, maxHr: result.maxBpm,
            elevationGainMeters: result.elevationGainMeters, durationS: result.duration)
        WatchLink.shared.sendCompletedWorkout(WatchCompletedWorkout(
            id: result.descriptor.id, start: result.start, end: result.end,
            healthKitWorkoutId: result.healthKitWorkoutId, strength: nil, cardio: cardio))
    }

    // MARK: Sensors beside HealthKit (route, altimeter)

    private func startSensors(for descriptor: WatchSessionDescriptor) {
        #if canImport(HealthKit) && canImport(CoreLocation)
        if descriptor.isOutdoor && descriptor.tracksDistance && route == nil {
            let recorder = WatchRouteRecorder(store: store)
            recorder.start()
            route = recorder
        }
        #endif
        #if canImport(CoreMotion)
        if descriptor.purpose == .cardio, descriptor.isOutdoor, CMAltimeter.isRelativeAltitudeAvailable(),
           altimeter == nil {
            let altimeter = CMAltimeter()
            self.altimeter = altimeter
            climbBase = nil
            altimeter.startRelativeAltitudeUpdates(to: .main) { [weak self] data, _ in
                guard let self, let data, self.phase == .active else { return }
                self.recordAltitude(data.relativeAltitude.doubleValue)
            }
        }
        #endif
    }

    private func stopSensors() {
        #if canImport(CoreMotion)
        altimeter?.stopRelativeAltitudeUpdates()
        altimeter = nil
        #endif
        #if canImport(HealthKit) && canImport(CoreLocation)
        route?.stop()
        #endif
    }

    /// Climb is counted against the lowest point since the last counted metre, so barometric noise of
    /// less than a metre around a level path adds nothing.
    private func recordAltitude(_ altitude: Double) {
        #if canImport(CoreMotion)
        guard let base = climbBase else {
            climbBase = altitude
            elevationGainMeters = elevationGainMeters ?? 0
            return
        }
        if altitude >= base + 1 {
            elevationGainMeters = (elevationGainMeters ?? 0) + (altitude - base)
            climbBase = altitude
        } else if altitude < base {
            climbBase = altitude
        }
        #endif
    }

    // MARK: Recovery and the phone

    #if canImport(HealthKit)
    /// Asks HealthKit for the session that was running when the app went away.
    /// `done` runs on the main queue once a session, if there was one, is back.
    func recoverActiveWorkout(done: (() -> Void)? = nil) {
        store.recoverActiveWorkoutSession { [weak self] session, _ in
            DispatchQueue.main.async {
                if let session { self?.recover(session) }
                done?()
            }
        }
    }

    /// The app was relaunched while a workout ran: take the recovered session back.
    func recover(_ session: HKWorkoutSession) {
        guard self.session == nil else { return }
        let builder = session.associatedWorkoutBuilder()
        builder.dataSource = HKLiveWorkoutDataSource(healthStore: store,
                                                     workoutConfiguration: session.workoutConfiguration)
        session.delegate = self
        builder.delegate = self
        self.session = session
        self.builder = builder
        let restored = Self.loadPersistedDescriptor() ?? Self.inferredDescriptor(for: session.workoutConfiguration,
                                                                                 start: builder.startDate ?? Date())
        descriptor = restored
        if restored.purpose == .companion { companionSessionId = restored.id }
        phase = session.state == .paused ? .paused : .active
        elapsed = builder.elapsedTime
        restoreProgress(id: restored.id, builder: builder)
        startSensors(for: restored)
        // A session the phone asked for keeps running only while the phone keeps asking: one more timeout from
        // now, after which it ends on its own (`WatchLink.checkPhoneHeartRateRequest`).
        if restored.purpose == .phoneRequested { WatchLink.shared.phoneAskedForHeartRate(workout: false) }
        switch restored.purpose {
        case .companion:
            follow(WatchLink.shared.strengthWorkout, mayStart: false)
        case .strength where WatchStrengthSessionModel.shared.draft?.id != restored.id:
            // The sets were saved or thrown away without it: nobody is left to end it.
            end { [weak self] _ in self?.reset() }
        default:
            break
        }
    }

    /// Laps, splits, zone times and climb from before the relaunch; HealthKit keeps none of them.
    private func restoreProgress(id: UUID, builder: HKLiveWorkoutBuilder) {
        lapStart = Date()
        lapStartElapsed = elapsed
        for identifier in Self.distanceIdentifiers {
            guard let type = HKQuantityType.quantityType(forIdentifier: identifier),
                  let meters = builder.statistics(for: type)?.sumQuantity()?.doubleValue(for: .meter()) else { continue }
            distanceMeters = max(distanceMeters ?? 0, meters)
        }
        lapStartDistance = distanceMeters ?? 0
        guard let data = try? Data(contentsOf: Self.progressURL),
              let saved = try? JSONDecoder().decode(WatchSessionProgress.self, from: data), saved.id == id else { return }
        laps = saved.laps
        splits = saved.splits
        zoneSeconds = saved.zoneSeconds
        elevationGainMeters = saved.elevationGainMeters
        goalReached = saved.goalReached
        lapStart = saved.lapStart ?? lapStart
        lapStartElapsed = saved.lapStartElapsed
        lapStartDistance = saved.lapStartDistance
        lastSplitElapsed = saved.lastSplitElapsed
    }

    /// The phone asked the watch to start a workout (HKHealthStore.startWatchApp). A strength configuration
    /// while the phone's strength logger runs is the companion; anything else is the phone asking for the wrist's
    /// heart rate (its Live page or a cardio workout recorded on the phone), a `phoneRequested` session. A session
    /// already running here is left alone: it streams to the phone while the phone keeps asking.
    func startFromPhone(_ configuration: HKWorkoutConfiguration) {
        WatchLink.shared.phoneAskedForHeartRate(workout: false)
        // A recap of the wearer's own workout stays on the wrist until they close it; the phone keeps asking
        // (`LiveHeartRateWatchStatus.shouldAskAgain`) and gets its session once the recap is gone.
        guard !isBusy else { return }
        let strength: Set<HKWorkoutActivityType> = [.traditionalStrengthTraining, .functionalStrengthTraining]
        if strength.contains(configuration.activityType), let state = WatchLink.shared.strengthWorkout,
           state.isRunning {
            start(strengthSessionId: state.sessionId)
            return
        }
        start(Self.phoneRequestedDescriptor(for: configuration, start: Date()))
    }

    /// The descriptor of a session the phone asked for: the phone's activity type (so the watch measures heart
    /// rate as it does for that sport), no route, no distance, no NOOP sport of its own.
    static func phoneRequestedDescriptor(for configuration: HKWorkoutConfiguration, start: Date) -> WatchSessionDescriptor {
        WatchSessionDescriptor(
            id: UUID(), purpose: .phoneRequested, activityTypeRaw: configuration.activityType.rawValue,
            isOutdoor: configuration.locationType == .outdoor, sportId: nil,
            title: String(localized: "Heart rate for iPhone"), symbol: "heart.fill",
            tracksDistance: false, isWaterSport: false, startedAt: start)
    }

    /// A descriptor for a workout this app did not describe itself (recovered without a file, or started
    /// by the phone): matched to a cardio sport by its activity type.
    static func inferredDescriptor(for configuration: HKWorkoutConfiguration, start: Date) -> WatchSessionDescriptor {
        let outdoor = configuration.locationType == .outdoor
        let sport = WatchCardioSport.available(pack: WatchLink.shared.trainingPack)
            .first { $0.activityTypeRaw == configuration.activityType.rawValue && $0.isOutdoor == outdoor }
            ?? WatchCardioSport.available(pack: WatchLink.shared.trainingPack)
            .first { $0.activityTypeRaw == configuration.activityType.rawValue }
        return WatchSessionDescriptor(
            id: UUID(), purpose: .cardio, activityTypeRaw: configuration.activityType.rawValue,
            isOutdoor: outdoor, sportId: sport?.id ?? "other",
            title: sport?.name ?? String(localized: "Workout"), symbol: sport?.symbol ?? "figure.mixed.cardio",
            tracksDistance: sport?.tracksDistance ?? false, isWaterSport: sport?.isWaterSport ?? false,
            startedAt: start)
    }
    #endif

    private func persistDescriptor() {
        guard let descriptor, let data = try? JSONEncoder().encode(descriptor) else { return }
        try? data.write(to: Self.descriptorURL, options: .atomic)
    }

    private func clearPersistedDescriptor() {
        try? FileManager.default.removeItem(at: Self.descriptorURL)
        try? FileManager.default.removeItem(at: Self.progressURL)
    }

    /// At every lap and split, and otherwise every half minute.
    private func saveProgress(every interval: TimeInterval = 0) {
        guard let descriptor, descriptor.purpose == .cardio, phase == .active || phase == .paused else { return }
        if interval > 0, let at = progressSavedAt, Date().timeIntervalSince(at) < interval { return }
        progressSavedAt = Date()
        let progress = WatchSessionProgress(
            id: descriptor.id, laps: laps, splits: splits, zoneSeconds: zoneSeconds,
            elevationGainMeters: elevationGainMeters, goalReached: goalReached, lapStart: lapStart,
            lapStartElapsed: lapStartElapsed, lapStartDistance: lapStartDistance, lastSplitElapsed: lastSplitElapsed)
        guard let data = try? JSONEncoder().encode(progress) else { return }
        try? data.write(to: Self.progressURL, options: .atomic)
    }

    static func loadPersistedDescriptor() -> WatchSessionDescriptor? {
        guard let data = try? Data(contentsOf: descriptorURL) else { return nil }
        return try? JSONDecoder().decode(WatchSessionDescriptor.self, from: data)
    }

    #if DEBUG
    /// A session that shows sample numbers and never touches HealthKit, for the screenshot screens.
    static func demo(result withResult: Bool = false) -> WatchWorkoutSession {
        let s = WatchWorkoutSession()
        let now = Date()
        let descriptor = WatchCardioSport.builtIn.first.map { $0.descriptor(outdoor: true) }
        s.descriptor = descriptor
        s.options.goal = .distance(meters: 8_000)
        s.phase = withResult ? .saved : .active
        s.bpm = 152
        s.avgBpm = 147
        s.maxBpm = 171
        s.activeKcal = 318
        s.distanceMeters = 5_240
        s.elevationGainMeters = 38
        s.zone = 3
        s.elapsed = 1_712
        s.zoneSeconds = [1: 140, 2: 420, 3: 760, 4: 330, 5: 62]
        // Splits and pace that agree with 5.24 km in 28:32, in the demo locale's unit.
        let perUnit = 1_712 / (5_240 / WatchTrainFormat.metersPerUnit)
        s.splits = (0..<Int(5_240 / WatchTrainFormat.metersPerUnit)).map {
            WatchSplit(index: $0 + 1, duration: perUnit + [9, -4, 6, -7, 2][$0 % 5])
        }
        s.currentPace = perUnit - 6
        s.laps = (1...5).map { i in
            WatchLap(index: i, start: now.addingTimeInterval(Double(i - 6) * 330),
                     end: now.addingTimeInterval(Double(i - 5) * 330), distanceMeters: 1_000)
        }
        if withResult, let descriptor {
            s.result = WatchSessionResult(descriptor: descriptor, start: now.addingTimeInterval(-1_712), end: now,
                                          duration: 1_712, healthKitWorkoutId: UUID(), distanceMeters: 5_240,
                                          activeKcal: 318, avgBpm: 147, maxBpm: 171, elevationGainMeters: 38,
                                          laps: s.laps, zoneSeconds: s.zoneSeconds, splits: s.splits)
        }
        return s
    }
    #endif

    /// Main queue. The zone the phone's profile puts this heart rate in, and the time the last stretch
    /// spent in the zone it was in. A tap marks a change only when the wearer asked for zone alerts.
    private func updateZone(for bpm: Int, elapsed now: TimeInterval) {
        if let zone, let last = lastZoneElapsed, now > last, phase == .active {
            // A gap longer than a minute (no samples) is not credited to a zone.
            zoneSeconds[zone, default: 0] += min(now - last, 60)
        }
        lastZoneElapsed = now
        let newZone = WatchLink.shared.bundle?.profile?.zone(forBpm: bpm)
        if let newZone, let zone, newZone != zone, descriptor?.purpose == .cardio,
           options.showsZones, options.zoneAlerts {
            WKInterfaceDevice.current().play(newZone > zone ? .directionUp : .directionDown)
            WatchVoiceCoach.shared.say(WatchVoiceCoach.zone(newZone))
        }
        zone = newZone
    }

    /// Main queue. How far along the goal is, 0...1; nil for an open session.
    func goalProgress(elapsed: TimeInterval) -> Double? {
        options.goal.progress(elapsed: elapsed, meters: distanceMeters, kcal: activeKcal)
    }

    /// Main queue. One tap and the success chime when the goal is reached, once per session.
    private func checkGoal() {
        guard !goalReached, phase == .active, descriptor?.purpose == .cardio,
              let progress = goalProgress(elapsed: elapsed), progress >= 1 else { return }
        goalReached = true
        WKInterfaceDevice.current().play(.success)
    }

    /// Main queue. Distance moved: the current pace over the last 20 to 60 seconds, and a split at each
    /// whole kilometre or mile.
    private func updateDistance(_ meters: Double, elapsed now: TimeInterval) {
        distanceMeters = meters
        paceWindow.append((now, meters))
        paceWindow.removeAll { now - $0.elapsed > 60 }
        if let first = paceWindow.first, now - first.elapsed >= 20, meters - first.meters >= 20 {
            let perUnit = (now - first.elapsed) / ((meters - first.meters) / WatchTrainFormat.metersPerUnit)
            currentPace = perUnit < 60 * 60 ? perUnit : nil
        } else if let first = paceWindow.first, now - first.elapsed >= 20 {
            currentPace = nil   // standing still
        }
        let done = Int(meters / WatchTrainFormat.metersPerUnit)
        guard done > splits.count, phase == .active else { return }
        // Several units at once (a late first sample) share the time evenly.
        let count = done - splits.count
        let each = max(0, now - lastSplitElapsed) / Double(count)
        for _ in 0..<count { splits.append(WatchSplit(index: splits.count + 1, duration: each)) }
        lastSplitElapsed = now
        saveProgress()
        if options.splitAlerts, let last = splits.last {
            announcedSplit = last
            WKInterfaceDevice.current().play(.notification)
            WatchVoiceCoach.shared.say(WatchVoiceCoach.split(index: last.index, duration: last.duration,
                                                             miles: WatchTrainFormat.usesMiles))
        }
    }
}

// MARK: - HealthKit delegates

#if canImport(HealthKit)
extension WatchWorkoutSession: HKWorkoutSessionDelegate {
    func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
                        from fromState: HKWorkoutSessionState, date: Date) {
        DispatchQueue.main.async { [weak self] in
            guard let self, workoutSession === self.session, self.phase != .ending, self.phase != .saved else { return }
            switch toState {
            case .running:
                if self.phase == .paused { WKInterfaceDevice.current().play(.start) }
                self.phase = .active
            case .paused:
                self.phase = .paused
                // Height changed during the pause (a lift, a car) is no climb.
                self.climbBase = nil
                WKInterfaceDevice.current().play(.stop)
                if self.pausedByPhone { self.follow(WatchLink.shared.strengthWorkout, mayStart: false) }
            case .stopped, .ended:
                self.endedBySystem(workoutSession)
            default:
                break
            }
        }
    }

    func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        DispatchQueue.main.async { [weak self] in
            self?.endedBySystem(workoutSession)
        }
    }
}

extension WatchWorkoutSession: HKLiveWorkoutBuilderDelegate {
    func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {
        let elapsedNow = workoutBuilder.elapsedTime
        DispatchQueue.main.async { [weak self] in
            guard let self, workoutBuilder === self.builder else { return }
            self.elapsed = elapsedNow
        }
    }

    func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        var newBpm: Int?
        var newAvg: Int?
        var newMax: Int?
        var newKcal: Int?
        var newDistance: Double?

        if let hrType = HKQuantityType.quantityType(forIdentifier: .heartRate), collectedTypes.contains(hrType),
           let stats = workoutBuilder.statistics(for: hrType) {
            newBpm = stats.mostRecentQuantity().map { Int($0.doubleValue(for: hrUnit).rounded()) }
            newAvg = stats.averageQuantity().map { Int($0.doubleValue(for: hrUnit).rounded()) }
            newMax = stats.maximumQuantity().map { Int($0.doubleValue(for: hrUnit).rounded()) }
        }
        if let eType = HKQuantityType.quantityType(forIdentifier: .activeEnergyBurned),
           collectedTypes.contains(eType),
           let total = workoutBuilder.statistics(for: eType)?.sumQuantity()?.doubleValue(for: .kilocalorie()) {
            newKcal = Int(total.rounded())
        }
        for id in Self.distanceIdentifiers {
            guard let type = HKQuantityType.quantityType(forIdentifier: id), collectedTypes.contains(type),
                  let meters = workoutBuilder.statistics(for: type)?.sumQuantity()?.doubleValue(for: .meter())
            else { continue }
            newDistance = max(newDistance ?? 0, meters)
        }
        let elapsedNow = workoutBuilder.elapsedTime
        DispatchQueue.main.async { [weak self] in
            guard let self, workoutBuilder === self.builder else { return }
            if let newBpm {
                self.bpm = newBpm
                self.sampleCount += 1
                self.updateZone(for: newBpm, elapsed: elapsedNow)
                // Every running session reaches the phone: the companion's telemetry, or the live heart-rate
                // sample while the phone asks for it (`WatchLink.streamHeartRate`).
                if let purpose = self.descriptor?.purpose {
                    WatchLink.shared.streamHeartRate(bpm: newBpm, sampleCount: self.sampleCount, purpose: purpose)
                }
            }
            if let newAvg { self.avgBpm = newAvg }
            if let newMax { self.maxBpm = newMax }
            if let newKcal { self.activeKcal = newKcal }
            if let newDistance { self.updateDistance(newDistance, elapsed: elapsedNow) }
            self.elapsed = elapsedNow
            self.checkGoal()
            self.saveProgress(every: 30)
        }
    }
}
#endif

// MARK: - WatchRouteRecorder — the outdoor route

#if canImport(HealthKit) && canImport(CoreLocation)
/// Feeds Core Location fixes into an HKWorkoutRouteBuilder and attaches the route to the saved workout.
/// Created on the main queue, so its delegate callbacks arrive there.
final class WatchRouteRecorder: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private let builder: HKWorkoutRouteBuilder
    private var running = false

    init(store: HKHealthStore) {
        builder = HKWorkoutRouteBuilder(healthStore: store, device: nil)
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.activityType = .fitness
        manager.distanceFilter = 5
    }

    func start() {
        running = true
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways: manager.startUpdatingLocation()
        default: break
        }
    }

    func stop() {
        running = false
        manager.stopUpdatingLocation()
    }

    func finish(with workout: HKWorkout) {
        builder.finishRoute(with: workout, metadata: nil) { _, _ in }
    }

    func discard() {
        stop()
        builder.discard()
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard running else { return }
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways: manager.startUpdatingLocation()
        default: break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        // Coarse fixes (cell or Wi-Fi) would draw a jagged route; only good GPS fixes are kept.
        let good = locations.filter { $0.horizontalAccuracy >= 0 && $0.horizontalAccuracy <= 50 }
        guard running, !good.isEmpty else { return }
        builder.insertRouteData(good) { _, _ in }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
#endif
