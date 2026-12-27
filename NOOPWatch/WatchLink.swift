import Foundation
import Observation
import WatchConnectivity
import WatchKit
import WidgetKit
import StrandDesign
import StrandWatchLink

// MARK: - WatchLink — the watch's one connection to the phone
//
// The only WCSession delegate on the watch. It receives the phone's state bundle (application context),
// the training pack and exercise media (files) and acks (user info); it sends the wearer's entries
// (user info, held in the outbox until acked) and finished workouts (files, held until acked).
//
// The phone is the brain: nothing here computes a score. Values the wearer just entered show at once
// through the optimistic ledger and drop out of it as soon as the phone's bundle contains them, so an
// entry is counted once, never twice. Everything received is persisted, so the app and its complications
// start from the last known state with an honest "as of" age.
//
// `WatchScoreStore` stays as a type alias for older call sites.
typealias WatchScoreStore = WatchLink

@Observable
final class WatchLink: NSObject, WCSessionDelegate {
    /// The one link. App Intents (Siri, Shortcuts, the Action button) run in the app process and log
    /// through it too.
    static let shared = WatchLink()

    // MARK: State the views read

    /// The phone's latest state. nil = nothing has ever synced.
    private(set) var bundle: WatchStateBundle?
    /// The three scores (decoded from the bundle, or the legacy context key).
    private(set) var snapshot: WatchScoreSnapshot?
    private(set) var fitness: FitnessWidgetSnapshot?
    private(set) var goals: GoalWidgetSnapshot?
    /// The wearer's routines, exercises and "last time" values, for a session without the phone.
    private(set) var trainingPack: WatchTrainingPack?
    private(set) var mediaManifest: WatchMediaManifest?
    /// Entries made here and not yet in the phone's bundle. Mirrored into the App Group so the
    /// complications count them too.
    private(set) var ledger = WatchOptimisticLedger() {
        didSet {
            guard ledger != oldValue else { return }
            if let data = try? WatchLinkCoder.encoder().encode(ledger) {
                UserDefaults(suiteName: Self.suiteName)?.set(data, forKey: Self.ledgerKey)
            }
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
    /// Readings of spoken sentences the phone sent back, waiting for the wearer to confirm.
    private(set) var utteranceProposals: [WatchAck.UtteranceProposal] = []
    /// The phone refused an entry (for a short notice).
    private(set) var lastRejection: WatchAck.Rejection?
    /// Finished workouts waiting for the phone.
    private(set) var pendingWorkoutIds: [UUID] = []
    /// The phone speaks a newer contract: the views say "update the app" instead of guessing.
    private(set) var needsAppUpdate = false
    private(set) var isReachable = false
    /// The phone's live strength session, mirrored (the companion mode). After it ended it stays here with how
    /// it ended (`isRunning` false) until the next one.
    private(set) var strengthWorkout: StrengthWorkoutCompanionState?
    /// Why a companion button did nothing, shown for a few seconds.
    private(set) var companionNotice: String?
    @ObservationIgnored private var companionNoticeItem: DispatchWorkItem?

    /// The watch shows only the Forge design.
    var forgeDesign: Bool { true }

    // MARK: Storage

    static let suiteName: String = WatchScoreSnapshot.appGroupId
    /// The bundle as received, in the App Group, for the complications.
    static let bundleKey = "noop.watch.bundle"
    /// The optimistic ledger (JSON of `WatchOptimisticLedger`), for the complications.
    static let ledgerKey = "noop.watch.ledger"

    @ObservationIgnored private let outbox: WatchOutbox
    @ObservationIgnored private var requestedLatestForCurrentReachability = false
    @ObservationIgnored private var flushTimer: Timer?

    static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    static var mediaDirectory: URL { documents.appendingPathComponent("ExerciseMedia", isDirectory: true) }
    private static var packURL: URL { documents.appendingPathComponent("training-pack.json") }
    private static var manifestURL: URL { documents.appendingPathComponent("media-manifest.json") }
    private static var pendingWorkoutsDirectory: URL {
        documents.appendingPathComponent("PendingWorkouts", isDirectory: true)
    }

    private override init() {
        outbox = WatchOutbox(storage: FileOutboxStorage(url: Self.documents.appendingPathComponent("outbox.json")))
        super.init()
        for w in outbox.pending where w.countsAsEntry { ledger.add(w) }
        loadPersisted()
        activate()
        flushTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.flush() }
    }

    // MARK: Reading

    /// The watch's local day, the day every entry made here belongs to.
    var today: String { WatchWrite.dayKey(for: Date()) }

    var hydrationMl: Double { ledger.hydrationMl(bundle: bundle, day: today) }
    var caffeineMg: Double { ledger.caffeineMg(bundle: bundle, day: today) }
    var mood: Int? { ledger.mood(bundle: bundle, day: today) }
    var activityStatusId: String? { ledger.activityStatusId(bundle: bundle, day: today) }
    var isWaitingForPhone: Bool { ledger.isWaiting || !pendingWorkoutIds.isEmpty }

    /// The local file of an exercise's animation, when the media pack holds one.
    func mediaURL(forExercise id: String) -> URL? {
        guard let item = mediaManifest?.items.first(where: { $0.exerciseId == id }) else { return nil }
        let url = Self.mediaDirectory.appendingPathComponent(item.fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    // MARK: Writing

    /// Stores an entry for the phone and counts it at once. Implausible values are refused here.
    @discardableResult
    func log(_ kind: WatchWrite.Kind, source: String = "tap", id: UUID = UUID()) -> WatchWrite? {
        let write = WatchWrite(id: id, day: today, loggedAt: Date(), kind: kind, source: source)
        guard write.isPlausible else { return nil }
        if write.countsAsEntry { ledger.add(write) }
        outbox.enqueue(write)
        flush()
        return write
    }

    /// The wearer confirmed (some of) the phone's reading of a sentence.
    func confirm(_ proposal: WatchAck.UtteranceProposal, writes: [WatchWrite]) {
        utteranceProposals.removeAll { $0.utteranceId == proposal.utteranceId }
        for w in writes { log(w.kind, source: "voice", id: w.id) }
    }

    func dismiss(_ proposal: WatchAck.UtteranceProposal) {
        utteranceProposals.removeAll { $0.utteranceId == proposal.utteranceId }
    }

    func clearRejection() { lastRejection = nil }

    /// Hands a finished workout to the phone; kept on disk until the phone acks its id.
    func sendCompletedWorkout(_ workout: WatchCompletedWorkout) {
        let dir = Self.pendingWorkoutsDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("\(workout.id.uuidString).json")
        guard let data = try? WatchLinkCoder.encode(WatchEnvelope(kind: WatchCompletedWorkout.kind, payload: workout))
        else { return }
        try? data.write(to: url, options: .atomic)
        refreshPendingWorkouts()
        transferWorkout(at: url, id: workout.id)
    }

    /// Sends what is due: unconfirmed entries past their retry pause, and pending workouts not in flight.
    func flush() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        for write in outbox.due(now: Date()) {
            guard let data = try? WatchLinkCoder.encode(WatchEnvelope(kind: WatchWrite.kind, id: write.id, payload: write))
            else { continue }
            session.transferUserInfo([WatchLinkKey.write: data])
        }
        if session.isReachable, !outbox.isEmpty {
            session.sendMessage([WatchLinkKey.requestLatest: true], replyHandler: nil, errorHandler: nil)
        }
        let inFlight = Set(session.outstandingFileTransfers.map(\.file.fileURL.lastPathComponent))
        for id in pendingWorkoutIds {
            let url = Self.pendingWorkoutsDirectory.appendingPathComponent("\(id.uuidString).json")
            if !inFlight.contains(url.lastPathComponent) { transferWorkout(at: url, id: id) }
        }
    }

    private func transferWorkout(at url: URL, id: UUID) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        WCSession.default.transferFile(url, metadata: [WatchLinkKey.fileKind: WatchFileKind.completedWorkout.rawValue,
                                                       WatchLinkKey.fileRevision: id.uuidString])
    }

    private func refreshPendingWorkouts() {
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.pendingWorkoutsDirectory,
                                                                  includingPropertiesForKeys: nil)) ?? []
        let ids = files.compactMap { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) }
        DispatchQueue.main.async { self.pendingWorkoutIds = ids }
    }

    // MARK: Companion mode (the phone's live strength session)

    func send(_ kind: StrengthWorkoutCompanionCommand.Kind) {
        guard let state = strengthWorkout, WCSession.isSupported() else { return }
        let command = StrengthWorkoutCompanionCommand(
            sessionId: state.sessionId, expectedRevision: state.revision, kind: kind)
        guard let data = try? JSONEncoder().encode(command) else { return }
        let answered: (([String: Any]) -> Void)? = kind != .finish ? nil : { reply in
            let answer = (reply[StrengthWorkoutCompanionCommand.answerKey] as? String)
                .flatMap(StrengthWorkoutCompanionCommand.Answer.init)
            DispatchQueue.main.async { [weak self] in
                switch answer {
                case .done, nil: break   // the phone's state ends the recording
                case .noCompletedSet:
                    self?.showCompanionNotice(String(localized: "Complete at least one set before finishing."))
                case .notSaved: self?.showCompanionNotice(String(localized: "The workout could not be saved."))
                // The phone no longer has this session, so nothing there will end the recording.
                case .unknownSession: WatchWorkoutSession.shared.endByWearer()
                }
            }
        }
        WCSession.default.sendMessage([StrengthWorkoutCompanionState.commandKey: data], replyHandler: answered) { _ in
            DispatchQueue.main.async { [weak self] in
                self?.showCompanionNotice(String(localized: "iPhone out of reach"))
                // The recording still ends here; the sets stay open on the phone.
                if kind == .finish { WatchWorkoutSession.shared.endByWearer() }
            }
        }
    }

    private func showCompanionNotice(_ text: String) {
        WKInterfaceDevice.current().play(.failure)
        companionNotice = text
        companionNoticeItem?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.companionNotice = nil }
        companionNoticeItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: item)
    }

    func sendTelemetry(bpm: Int?, sampleCount: Int) {
        guard let state = strengthWorkout, WCSession.isSupported() else { return }
        let value = StrengthWorkoutCompanionTelemetry(
            sessionId: state.sessionId, bpm: bpm, sampleCount: sampleCount,
            recordedAtTs: Int(Date().timeIntervalSince1970))
        guard let data = try? JSONEncoder().encode(value) else { return }
        WCSession.default.sendMessage([StrengthWorkoutCompanionTelemetry.messageKey: data],
                                      replyHandler: nil, errorHandler: nil)
    }

    // MARK: Live heart rate for the phone

    /// Until when the phone wants the wrist's heart rate (its last keep-alive plus the timeout). Main queue.
    @ObservationIgnored private var phoneWantsHeartRateUntil: Date?
    @ObservationIgnored private var phoneRequestWatchdog: Timer?

    /// Whether the phone asked for the heart rate within the last `keepAliveTimeout`.
    func phoneWantsHeartRate(now: Date = Date()) -> Bool {
        (phoneWantsHeartRateUntil ?? .distantPast) > now
    }

    /// The phone asked (a keep-alive, or `startWatchApp` itself). Main queue.
    func phoneAskedForHeartRate(workout: Bool) {
        phoneWantsHeartRateUntil = Date().addingTimeInterval(WatchLiveHeartRateLink.keepAliveTimeout)
        guard phoneRequestWatchdog == nil else { return }
        // Checked every few seconds; a running workout session keeps the app (and this timer) alive with the
        // wrist down.
        phoneRequestWatchdog = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            self?.checkPhoneHeartRateRequest()
        }
    }

    /// The phone no longer wants the heart rate: stop streaming, and end the session it started (never saved,
    /// `WatchWorkoutSession.endPhoneRequested`; the message's save flag is ignored). Main queue.
    func phoneStoppedHeartRate() {
        clearPhoneRequest()
        WatchWorkoutSession.shared.endPhoneRequested()
    }

    /// The phone stopped asking without saying so (closed, out of range): after the timeout, the session it
    /// started ends as `phoneStoppedHeartRate` would have ended it.
    private func checkPhoneHeartRateRequest() {
        guard !phoneWantsHeartRate() else { return }
        clearPhoneRequest()
        WatchWorkoutSession.shared.endPhoneRequested()
    }

    private func clearPhoneRequest() {
        phoneWantsHeartRateUntil = nil
        phoneRequestWatchdog?.invalidate()
        phoneRequestWatchdog = nil
    }

    /// One new heart rate of the running session. The phone's strength companion gets its telemetry as before;
    /// any other session sends a live sample while the phone asks for one (a session the phone started always
    /// does). Nothing is queued: `sendMessage` reaches a reachable phone or is dropped. Main queue.
    func streamHeartRate(bpm: Int, sampleCount: Int, purpose: WatchSessionDescriptor.Purpose) {
        if purpose == .companion {
            sendTelemetry(bpm: bpm, sampleCount: sampleCount)
            return
        }
        guard purpose == .phoneRequested || phoneWantsHeartRate() else { return }
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else { return }
        let kind: WatchLiveHeartRateSample.Session
        switch purpose {
        case .phoneRequested: kind = .phoneRequested
        case .cardio: kind = .cardio
        case .strength: kind = .strength
        case .companion: kind = .companion
        }
        let sample = WatchLiveHeartRateSample(bpm: bpm, sampleCount: sampleCount,
                                              recordedAtTs: Date().timeIntervalSince1970, session: kind)
        guard let data = try? JSONEncoder().encode(sample) else { return }
        session.sendMessage([WatchLiveHeartRateLink.sampleKey: data], replyHandler: nil, errorHandler: nil)
    }

    // MARK: Receiving

    private func activate() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
    }

    private func loadPersisted() {
        let defaults = UserDefaults(suiteName: Self.suiteName)
        if let data = defaults?.data(forKey: Self.bundleKey),
           let env = try? WatchLinkCoder.decode(WatchStateBundle.self, kind: WatchStateBundle.kind, from: data) {
            publish(env.payload)
        } else {
            snapshot = WatchScoreSnapshot.load()
        }
        if let data = try? Data(contentsOf: Self.packURL),
           let env = try? WatchLinkCoder.decode(WatchTrainingPack.self, kind: WatchTrainingPack.kind, from: data) {
            trainingPack = env.payload
        }
        if let data = try? Data(contentsOf: Self.manifestURL),
           let env = try? WatchLinkCoder.decode(WatchMediaManifest.self, kind: WatchMediaManifest.kind, from: data) {
            mediaManifest = env.payload
        }
        refreshPendingWorkouts()
    }

    /// Sets the observed state from a bundle. Main thread only.
    private func publish(_ bundle: WatchStateBundle) {
        self.bundle = bundle
        ledger.reconcile(with: bundle)
        let decoder = JSONDecoder()
        if let data = bundle.scoreSnapshot, let snap = try? decoder.decode(WatchScoreSnapshot.self, from: data) {
            snapshot = snap
        }
        fitness = bundle.fitness.flatMap { try? decoder.decode(FitnessWidgetSnapshot.self, from: $0) }
        goals = bundle.goals.flatMap { try? decoder.decode(GoalWidgetSnapshot.self, from: $0) }
    }

    /// `authoritative` marks the phone's application context (or its answer to "send me the latest"), the only
    /// places the strength session is always part of. An ack or a complication push carries none, and reading that
    /// as "the session ended" took the companion page away in the middle of a workout.
    private func apply(context: [String: Any], authoritative: Bool) {
        if context[WatchSmartAlarm.messageKey] != nil { WatchSmartAlarm.shared.apply(message: context) }
        if let data = context[WatchLinkKey.bundle] as? Data {
            do {
                let env = try WatchLinkCoder.decode(WatchStateBundle.self, kind: WatchStateBundle.kind, from: data)
                let previous = bundle
                UserDefaults(suiteName: Self.suiteName)?.set(data, forKey: Self.bundleKey)
                if let snap = env.payload.scoreSnapshot.flatMap({ try? JSONDecoder().decode(WatchScoreSnapshot.self, from: $0) }) {
                    snap.save()
                }
                DispatchQueue.main.async {
                    self.needsAppUpdate = false
                    self.publish(env.payload)
                    if env.payload.headlineDiffers(from: previous) { WidgetCenter.shared.reloadAllTimelines() }
                }
            } catch WatchLinkDecodeError.newerSchema {
                DispatchQueue.main.async { self.needsAppUpdate = true }
            } catch {}
        } else if let data = context[WatchScoreSnapshot.contextKey] as? Data,
                  let snap = try? JSONDecoder().decode(WatchScoreSnapshot.self, from: data) {
            // An older phone app: scores only.
            snap.save()
            DispatchQueue.main.async {
                self.snapshot = snap
                WidgetCenter.shared.reloadAllTimelines()
            }
        }
        guard authoritative else { return }
        let state = (context[StrengthWorkoutCompanionState.contextKey] as? Data)
            .flatMap { try? JSONDecoder().decode(StrengthWorkoutCompanionState.self, from: $0) }
        DispatchQueue.main.async {
            self.strengthWorkout = state
            WatchWorkoutSession.shared.follow(state, mayStart: false)
        }
    }

    private func apply(ack data: Data) {
        guard let env = try? WatchLinkCoder.decode(WatchAck.self, kind: WatchAck.kind, from: data) else { return }
        let ack = env.payload
        outbox.settle(ack)
        // Applied entries leave the ledger when the bundle contains them; refused ones leave now.
        let refused = Set(ack.rejected.map(\.id)).union(ack.utteranceProposals.map(\.utteranceId))
        for id in ack.applied {
            let url = Self.pendingWorkoutsDirectory.appendingPathComponent("\(id.uuidString).json")
            try? FileManager.default.removeItem(at: url)
        }
        // A refused workout is set aside, not deleted: it is sent no more, and the wearer's sets are not lost.
        for id in ack.rejected.map(\.id) {
            let name = "\(id.uuidString).json"
            let url = Self.pendingWorkoutsDirectory.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            let aside = Self.documents.appendingPathComponent("RefusedWorkouts", isDirectory: true)
            try? FileManager.default.createDirectory(at: aside, withIntermediateDirectories: true)
            try? FileManager.default.moveItem(at: url, to: aside.appendingPathComponent(name))
        }
        refreshPendingWorkouts()
        DispatchQueue.main.async {
            self.ledger.settle(ids: refused)
            self.utteranceProposals.append(contentsOf: ack.utteranceProposals)
            if let last = ack.rejected.last { self.lastRejection = last }
        }
    }

    private func requestLatestIfReachable(_ session: WCSession) {
        guard session.activationState == .activated, session.isReachable,
              !requestedLatestForCurrentReachability else { return }
        requestedLatestForCurrentReachability = true
        session.sendMessage([WatchLinkKey.requestLatest: true, WatchScoreSnapshot.requestLatestKey: true]) { [weak self] reply in
            self?.apply(context: reply, authoritative: true)
        } errorHandler: { [weak self] _ in
            self?.requestedLatestForCurrentReachability = false
        }
    }

    // MARK: WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState,
                 error: Error?) {
        apply(context: session.receivedApplicationContext, authoritative: true)
        DispatchQueue.main.async {
            self.isReachable = session.isReachable
            self.flush()
        }
        requestLatestIfReachable(session)
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        apply(context: applicationContext, authoritative: true)
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        if let data = userInfo[WatchLinkKey.ack] as? Data { apply(ack: data) }
        // A complication transfer carries the bundle too.
        if userInfo[WatchLinkKey.bundle] != nil { apply(context: userInfo, authoritative: false) }
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        // The phone's live heart-rate request carries nothing else.
        let keepAlive = message[WatchLiveHeartRateLink.keepAliveKey] as? Bool
        let stop = message[WatchLiveHeartRateLink.stopKey] as? Bool
        if keepAlive != nil || stop != nil {
            DispatchQueue.main.async {
                if let keepAlive { self.phoneAskedForHeartRate(workout: keepAlive) }
                if stop != nil { self.phoneStoppedHeartRate() }
            }
            return
        }
        if let data = message[WatchLinkKey.ack] as? Data { apply(ack: data) }
        apply(context: message, authoritative: false)
    }

    /// Files are deleted when this returns, so each is moved or decoded here.
    func session(_ session: WCSession, didReceive file: WCSessionFile) {
        guard let raw = file.metadata?[WatchLinkKey.fileKind] as? String, let kind = WatchFileKind(rawValue: raw)
        else { return }
        let fm = FileManager.default
        switch kind {
        case .trainingPack:
            guard let data = try? Data(contentsOf: file.fileURL),
                  let env = try? WatchLinkCoder.decode(WatchTrainingPack.self, kind: WatchTrainingPack.kind, from: data)
            else { return }
            try? data.write(to: Self.packURL, options: .atomic)
            DispatchQueue.main.async { self.trainingPack = env.payload }
        case .mediaManifest:
            guard let data = try? Data(contentsOf: file.fileURL),
                  let env = try? WatchLinkCoder.decode(WatchMediaManifest.self, kind: WatchMediaManifest.kind, from: data)
            else { return }
            try? data.write(to: Self.manifestURL, options: .atomic)
            let stored = Set((try? fm.contentsOfDirectory(atPath: Self.mediaDirectory.path)) ?? [])
            for name in env.payload.stale(stored: stored) {
                try? fm.removeItem(at: Self.mediaDirectory.appendingPathComponent(name))
            }
            DispatchQueue.main.async { self.mediaManifest = env.payload }
        case .mediaItem:
            guard let name = file.metadata?[WatchLinkKey.fileName] as? String, !name.contains("/") else { return }
            try? fm.createDirectory(at: Self.mediaDirectory, withIntermediateDirectories: true)
            let target = Self.mediaDirectory.appendingPathComponent(name)
            try? fm.removeItem(at: target)
            try? fm.moveItem(at: file.fileURL, to: target)
        case .completedWorkout:
            break
        }
    }

    func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {}

    func sessionReachabilityDidChange(_ session: WCSession) {
        DispatchQueue.main.async { self.isReachable = session.isReachable }
        if session.isReachable {
            requestLatestIfReachable(session)
            DispatchQueue.main.async { self.flush() }
        } else {
            requestedLatestForCurrentReachability = false
        }
    }
}

extension WatchWrite {
    /// An entry the Log page counts and lists. A spoken sentence waits for its reading, and a changed
    /// workout list is a setting, not an entry.
    var countsAsEntry: Bool {
        switch kind {
        case .rawUtterance, .sportList: return false
        default: return true
        }
    }
}
