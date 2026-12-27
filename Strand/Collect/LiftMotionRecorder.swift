import Combine
import Foundation
import StrandTraining

/// Records labelled strap motion for the one live strength session. Failures are a strap-log line;
/// none of them are thrown back at the workout.
@MainActor
final class LiftMotionRecorder {
    private let ble: BLEManager
    private let live: LiveState
    private let store: ImuSessionFileStore
    private let logLine: (String) -> Void
    /// Names of a draft's exercises, by exercise id.
    var titles: (WorkoutDraft) -> [String: String] = { _ in [:] }

    private var cancellables: Set<AnyCancellable> = []
    private var draftWatch: AnyCancellable?
    private var session: NativeWorkoutSessionModel?
    private var labels: LiftMotionLabels?
    private var activeId: String?
    private var firstStart = 0
    private var captureLive = false
    private var armFailed = false
    private var saveFailed = false

    init(ble: BLEManager, live: LiveState, store: ImuSessionFileStore = .shared, logLine: @escaping (String) -> Void) {
        self.ble = ble
        self.live = live
        self.store = store
        self.logLine = logLine
        // `@Published` sends before the value lands, and the capture checks the values themselves: hop once.
        live.$encryptedBond
            .receive(on: DispatchQueue.main)
            .sink { [weak self] bonded in if !bonded { self?.captureLive = false } }
            .store(in: &cancellables)
        // Bumped once per connect when the handshake is through, the first moment a command is safe.
        live.$connectSettled
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.onLink() }
            .store(in: &cancellables)
    }

    func attach(_ session: NativeWorkoutSessionModel?) {
        guard let session else {
            stopCapture()
            clear()
            return
        }
        if self.session !== session {
            stopCapture()
            clear()
            self.session = session
            draftWatch = session.$draft.receive(on: DispatchQueue.main)
                .sink { [weak self] draft in self?.draftChanged(draft) }
        }
        followSwitch()
    }

    func preferencesChanged() { followSwitch() }

    func finish(_ workout: NativeWorkout) {
        guard let id = activeId else { return }
        stopCapture()
        var labels = self.labels ?? LiftMotionLabels(sessionId: id, startedAtTs: firstStart)
        if let draft = session?.draft {
            _ = labels.update(from: draft, titles: titles(draft), now: workout.endedAt)
        }
        labels.endedAtTs = workout.endedAt
        labels.batteryEnd = batteryPercent
        store.complete(id: id, toMs: Int64(workout.endedAt) * 1_000)
        labels.coveredSeconds = store.coveredSeconds(id)
        self.labels = labels
        save(labels)
    }

    func discard() {
        let id = activeId
        stopCapture()
        clear()
        guard let id else { return }
        if !store.deleteFiles(id) { log("Lift motion: recording files were not deleted") }
        store.remove(id: id)
        removeLabels(id)
    }

    /// Open `lift-` windows left from a previous launch. A window with no labelled set is deleted.
    func closeStrays(keeping draftIds: Set<UUID>) {
        let keep = Set(draftIds.map(Self.sessionId))
        for id in store.openWindowIds(prefix: "lift-") where !keep.contains(id) {
            if var labels = load(id), !labels.sets.isEmpty {
                let end = labels.sets.map(\.completedAtTs).max() ?? labels.startedAtTs
                store.complete(id: id, toMs: Int64(end) * 1_000)
                labels.endedAtTs = end
                labels.coveredSeconds = store.coveredSeconds(id)
                save(labels)
            } else {
                if !store.deleteFiles(id) { log("Lift motion: a leftover recording was not deleted") }
                store.remove(id: id)
                removeLabels(id)
            }
        }
    }

    private func followSwitch() {
        guard let session else { return }
        guard wantsCapture(session) else {
            stopCapture()
            return
        }
        enroll(session)
        if !captureLive { openAndArm() }
    }

    private func onLink() {
        guard let session, wantsCapture(session) else { return }
        enroll(session)
        // The device id is only known once the link is up, and a mismatch drops every frame.
        openAndArm()
    }

    private func draftChanged(_ draft: WorkoutDraft) {
        if var labels {
            if labels.update(from: draft, titles: titles(draft), now: Int(Date().timeIntervalSince1970)) {
                self.labels = labels
                save(labels)
            }
        }
        guard let session, wantsCapture(session), !captureLive else { return }
        enroll(session)
        openAndArm()
    }

    private func wantsCapture(_ session: NativeWorkoutSessionModel) -> Bool {
        TrainingPreferences.recordMotionWhileLifting && ble.isWhoop5 && !session.isRetrospective
            && !ActiveSessionController.isStale(session.draft, now: Int(Date().timeIntervalSince1970))
    }

    private var batteryPercent: Int? { live.batteryPct.map { Int($0.rounded()) } }

    private func enroll(_ session: NativeWorkoutSessionModel) {
        let id = Self.sessionId(session.draft.id)
        if activeId != id || labels == nil {
            activeId = id
            armFailed = false
            saveFailed = false
            var labels = load(id) ?? LiftMotionLabels(sessionId: id, startedAtTs: session.draft.startedAt,
                                                      batteryStart: batteryPercent)
            if labels.batteryStart == nil { labels.batteryStart = batteryPercent }
            firstStart = labels.startedAtTs
            self.labels = labels
        }
        guard var labels else { return }
        if labels.update(from: session.draft, titles: titles(session.draft), now: Int(Date().timeIntervalSince1970)) {
            self.labels = labels
            save(labels)
        }
    }

    private func openAndArm() {
        guard let id = activeId, live.connected, live.encryptedBond else { return }
        store.start(id: id, deviceId: ble.deviceId, fromMs: Int64(firstStart) * 1_000)
        if ble.startGroundTruthRawCapture(sessionId: id) {
            captureLive = true
            armFailed = false
        } else if !captureLive && !armFailed {
            armFailed = true
            log("Lift motion: capture did not start")
        }
    }

    private func stopCapture() {
        guard captureLive else { return }
        ble.stopGroundTruthRawCapture()
        captureLive = false
    }

    private func clear() {
        draftWatch = nil
        session = nil
        labels = nil
        activeId = nil
        firstStart = 0
        armFailed = false
        saveFailed = false
    }

    private func save(_ labels: LiftMotionLabels) {
        do {
            let data = try JSONEncoder().encode(labels)
            try data.write(to: try labelURL(labels.sessionId), options: .atomic)
            saveFailed = false
        } catch {
            guard !saveFailed else { return }
            saveFailed = true
            log("Lift motion: labels were not saved")
        }
    }

    private func load(_ id: String) -> LiftMotionLabels? {
        guard let url = try? labelURL(id), FileManager.default.fileExists(atPath: url.path) else { return nil }
        do { return try JSONDecoder().decode(LiftMotionLabels.self, from: Data(contentsOf: url)) }
        catch {
            log("Lift motion: labels could not be read")
            return nil
        }
    }

    private func removeLabels(_ id: String) {
        guard let url = try? labelURL(id) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    private func labelURL(_ id: String) throws -> URL {
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                appropriateFor: nil, create: true)
        let directory = base.appendingPathComponent("OpenWhoop/LiftLabels", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("\(id).json")
    }

    private func log(_ line: String) { logLine(line) }

    private static func sessionId(_ draftId: UUID) -> String { "lift-\(draftId.uuidString)" }

    /// Closed `lift-` windows only. An open capture and any raw-data session stay out.
    static func finishedRecordingIds() -> [String] {
        ImuSessionFileStore.shared.finishedWindowIds(prefix: "lift-")
    }

    static func finishedByteCount() -> Int64 {
        let store = ImuSessionFileStore.shared
        var bytes: Int64 = 0
        for id in store.finishedWindowIds(prefix: "lift-") {
            bytes += store.byteSize(id)
            if let url = labelFileURL(id),
               let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                bytes += Int64(size)
            }
        }
        return bytes
    }

    /// Zip paths `<id>/<file>` for labels and `.imus` of finished recordings. The caller reads the bytes.
    static func finishedFiles() -> [(name: String, url: URL)] {
        let store = ImuSessionFileStore.shared
        var files: [(String, URL)] = []
        for id in store.finishedWindowIds(prefix: "lift-") {
            if let label = labelFileURL(id), FileManager.default.fileExists(atPath: label.path) {
                files.append(("\(id)/\(label.lastPathComponent)", label))
            }
            for url in store.fileURLs(id) {
                files.append(("\(id)/\(url.lastPathComponent)", url))
            }
        }
        return files
    }

    static func deleteFinishedRecordings() {
        let store = ImuSessionFileStore.shared
        for id in store.finishedWindowIds(prefix: "lift-") {
            guard store.deleteFiles(id) else { continue }
            store.remove(id: id)
            if let url = labelFileURL(id) { try? FileManager.default.removeItem(at: url) }
        }
    }

    static func labelFileURL(_ id: String) -> URL? {
        guard let base = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                       appropriateFor: nil, create: false) else { return nil }
        return base.appendingPathComponent("OpenWhoop/LiftLabels", isDirectory: true)
            .appendingPathComponent("\(id).json")
    }
}
