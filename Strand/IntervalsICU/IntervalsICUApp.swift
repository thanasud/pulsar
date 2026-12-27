import Foundation
import StrandAnalytics
import StrandCore
import StrandImport
import WhoopStore

// The Apple shell of the intervals.icu lane (docs/fork/intervals-icu/PLAN.md, FACADE.md): the key in the Keychain,
// the one place a sync is built from what the app keeps, the route a workout upload carries, and the automatic runs
// after the daily analysis and after a saved workout. Every decision is in the core (`IntervalsICUSync`).
//
// Analysis migration required: no. Nothing derived changes; this only sends and fetches on the wearer's behalf.

/// The intervals.icu API key in the platform's secret store (the Keychain on Apple), exactly as `HevyCredentials`
/// keeps the Hevy key: one item under a fixed service, `ThisDeviceOnly`, never in UserDefaults, a log or a backup.
enum IntervalsICUKey {
    private static let service = "com.noop.intervalsicu"
    private static let account = "api-key"

    /// Stores (or replaces) the key; false when the write failed, so the page never says "connected" for a key it
    /// did not keep.
    @discardableResult
    static func save(_ key: String) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return false }
        return secretVault().write(data, service: service, account: account)
    }

    /// The stored key, or nil.
    static func load() -> String? {
        guard let data = secretVault().read(service: service, account: account),
              let key = String(data: data, encoding: .utf8), !key.isEmpty else { return nil }
        return key
    }

    static func clear() { secretVault().delete(service: service, account: account) }
}

/// What the app keeps for the lane outside the core, and the one builder of a sync from it.
enum IntervalsICUApp {
    /// The name intervals.icu gave for the athlete at the last connection test, for "Connected as …". Not secret.
    static let athleteNameKey = "intervalsICU.athleteName"

    /// Connected: an athlete id in the settings and a key in the Keychain.
    static var isConnected: Bool {
        !IntervalsICUSettings.load().athleteID.isEmpty && IntervalsICUKey.load() != nil
    }

    static var athleteName: String? {
        let name = UserDefaults.standard.string(forKey: athleteNameKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (name?.isEmpty ?? true) ? nil : name
    }

    static func setAthleteName(_ name: String?) {
        if let name, !name.isEmpty {
            UserDefaults.standard.set(name, forKey: athleteNameKey)
        } else {
            UserDefaults.standard.removeObject(forKey: athleteNameKey)
        }
    }

    /// Where the kept plan lives: the app's Caches directory, a copy of the wearer's calendar and never a backup's
    /// business (FACADE.md).
    static var planCacheDirectory: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("IntervalsICU", isDirectory: true)
    }

    /// The one plan cache the plan run writes and the interval start sheet reads.
    static var planCache: IntervalsICUPlanCache {
        planCacheDirectory.map(IntervalsICUPlanCache.shared(directory:)) ?? IntervalsICUPlanCache()
    }

    /// The wearer's current heart-rate zones, which the plan's heart-rate targets are read against.
    @MainActor
    static func currentZones() -> HRZoneSet { ProfileStore().hrZoneSet }

    /// Weights in the preview follow the body-measurement unit; intervals.icu always gets kg.
    static var previewInPounds: Bool { UnitPrefs.bodySystem == .imperial }

    /// A sync over the app's store with the stored settings, status and key. `apiKey` and `settings` replace the
    /// stored ones for a connection test before anything is saved. Nil when the store cannot be opened.
    @MainActor
    static func makeSync(repo: Repository, settings: IntervalsICUSettings = .load(), apiKey: String? = nil,
                         zones: HRZoneSet? = nil) async -> IntervalsICUSync? {
        guard let store = await repo.storeHandle() else { return nil }
        let key = apiKey ?? IntervalsICUKey.load() ?? ""
        let credentials = IntervalsICUCredentials(athleteID: settings.athleteID, apiKey: key)
        let suppressed = Set(UserDefaults.standard.stringArray(
            forKey: Repository.suppressedSleepWakeDaysDefaultsKey) ?? [])
        return IntervalsICUSync.standard(
            transport: IntervalsICUURLSessionTransport(credentials: credentials), credentials: credentials,
            reader: repo.storeReader(store), settings: settings, status: .load(), planCache: planCache,
            zones: zones, track: { row in await IntervalsICUApp.track(for: row, repo: repo) },
            suppressedSleepWakeDays: suppressed)
    }

    /// The route, measured point times and heights and the pauses Apple keeps outside the store, read the way
    /// `WorkoutFileExport` reads them for the FIT share button, so an upload and an exported file carry the same.
    @MainActor
    static func track(for row: WorkoutRow, repo: Repository) async -> IntervalsICUWorkoutExport.Track {
        let recordings = (try? await repo.workoutRecordings(for: row)) ?? []
        let segments = recordings.flatMap { $0.route?.segments ?? [] }
        let points: [RouteMath.LatLng] = {
            if !segments.isEmpty { return segments.flatMap { $0 } }
            guard let stored = RouteStore.load(startTs: row.startTs, sport: row.sport) else { return [] }
            let decoded = RouteMath.decode(stored.polyline)
            return decoded.count >= 2 ? decoded : []
        }()
        guard points.count >= 2 || !recordings.isEmpty else { return .none }
        let recorded = recordings.flatMap { $0.route?.points ?? [] }
        let measured = recorded.isEmpty
            ? (RouteStore.loadWithPoints(startTs: row.startTs, sport: row.sport)?.points ?? [])
            : recorded
        let aligned = measured.count == points.count && !points.isEmpty
        let pauses = recordings.flatMap { $0.timeline.pauses ?? [] }.map {
            RouteExporter.Pause(start: Int($0.startUnixSeconds), end: Int($0.endUnixSeconds ?? Double(row.endTs)))
        }
        return IntervalsICUWorkoutExport.Track(
            route: points.map { RoutePoint(lat: $0.lat, lon: $0.lon) },
            recordedTimes: aligned ? measured.map { Int($0.tMs / 1000) } : nil,
            elevations: aligned ? measured.map(\.altitudeM) : nil,
            pauses: pauses,
            activeDurationS: recordings.isEmpty ? nil : row.durationS)
    }
}

/// The automatic runs on Apple. The core decides what runs (a direction switched on AND set to automatic, a key
/// connected); this only picks the moments: after a daily analysis pass, at most every few hours so the passes a
/// strap sync triggers through the day do not each ask intervals.icu, and after a workout is saved. Never on an
/// app open of its own.
@MainActor
enum IntervalsICUAutoRunner {
    /// The least time between two automatic runs after analysis passes.
    static let minimumGapSeconds: TimeInterval = 3 * 3_600
    private static let lastRunKey = "intervalsICU.lastAutomaticRun"
    private static var running = false

    /// Called when a daily analysis pass finished writing (`AppAnalysisHost.passFinishedSink`).
    static func afterAnalysisPass(repo: Repository, now: Date = Date()) {
        guard !running, hasAutomaticDirection(IntervalsICUSettings.load()), IntervalsICUApp.isConnected else { return }
        let last = UserDefaults.standard.double(forKey: lastRunKey)
        guard last <= 0 || now.timeIntervalSince1970 - last >= minimumGapSeconds else { return }
        running = true
        UserDefaults.standard.set(now.timeIntervalSince1970, forKey: lastRunKey)
        Task { @MainActor in
            defer { Self.running = false }
            guard let sync = await IntervalsICUApp.makeSync(repo: repo, zones: IntervalsICUApp.currentZones())
            else { return }
            let result = await sync.automaticRun(now: now)
            let status = IntervalsICUStatus.saveChanges(await sync.statusChanges)
            if (result.counts[IntervalsICUDirection.download.rawValue] ?? 0) > 0 { await repo.refresh() }
            Self.noteLongFailures(status, now: now)
            // The planned sessions last, once the wearer sent them the first time; a wrong key or a request to back
            // off would answer them the same way.
            if result.stoppedBy == nil, IntervalsICUSettings.load().sendsPlannedSessions {
                _ = try? await IntervalsICUPlanOutModel.send(repo: repo)
            }
        }
    }

    /// Called after a workout the wearer recorded or confirmed was saved: sends it when workout upload is on and
    /// automatic (the core does nothing otherwise). A run already in flight for the same workout (the run after an
    /// analysis pass, a tap on the workout's button) is waited for in the core (`IntervalsICUUploadFlight`), so the
    /// file goes once; the status is merged by direction, so neither run's save undoes the other's.
    static func afterWorkoutSaved(repo: Repository) {
        let settings = IntervalsICUSettings.load()
        guard settings.isEnabled(.upload), settings.mode(.upload) == .automatic, IntervalsICUApp.isConnected
        else { return }
        Task { @MainActor in
            guard let sync = await IntervalsICUApp.makeSync(repo: repo, settings: settings) else { return }
            _ = try? await sync.run(.upload, automatic: true)
            IntervalsICUStatus.saveChanges(await sync.statusChanges)
        }
    }

    private static func hasAutomaticDirection(_ settings: IntervalsICUSettings) -> Bool {
        settings.sendsPlannedSessions
            || IntervalsICUDirection.allCases.contains { settings.isEnabled($0) && settings.mode($0) == .automatic }
    }

    /// A direction that has kept failing for three days (`IntervalsICUStatus.needsInbox`) gets one inbox line a
    /// day; the page says the same under that direction.
    private static func noteLongFailures(_ status: IntervalsICUStatus, now: Date) {
        let at = Int(now.timeIntervalSince1970)
        let failing = IntervalsICUDirection.allCases.filter { status.needsInbox($0, now: at) }
        guard !failing.isEmpty else { return }
        let day = IntervalsICUWellnessBuilder.dayKey(now)
        UpdateStore.shared.postOrRefreshAlert(
            key: "intervalsICU.failing.\(day)",
            title: String(localized: "intervals.icu has not worked for three days"),
            message: IntervalsICUText.inboxMessage(failing),
            expiresAt: now.addingTimeInterval(86_400), now: now)
    }
}
