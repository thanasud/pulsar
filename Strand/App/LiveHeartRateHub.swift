import Foundation
import Combine
import StrandCore
import WhoopStore

/// What on the phone asks for the Apple Watch's live heart rate. Each is counted on its own, so a cardio
/// workout and the Live page opened during it balance separately.
enum LiveHeartRateDemand: Hashable {
    /// The Live page is on screen.
    case liveScreen
    /// A cardio workout recorded on the phone is running (from start to end, minimised or not).
    case cardioWorkout
    /// A Live Session (the guardian) is running.
    case liveSession
    /// A breathing or biofeedback session is open: it paces on the heart rate, so a watch wearer's watch is asked
    /// for its live session as for the Live page.
    case breathing

    /// A workout's heart rate is recorded on the phone (the keep-alive says so; the watch still discards its
    /// session at the end, since the phone's record is the one that counts).
    var recordsWorkout: Bool { self == .cardioWorkout }
}

/// Starts and ends the watch's session for the hub. iOS supplies it (`WatchLiveHeartRateDriver`); on macOS it
/// stays nil and the watch tier never answers.
@MainActor
protocol LiveHeartRateWatchDriver: AnyObject {
    /// Whether NOOP's watch app is installed on a paired watch; nil while the phone does not know yet.
    var watchAppInstalled: Bool? { get }
    /// Asks the watch to start a session (`HKHealthStore.startWatchApp`). `sport` names the phone workout's
    /// sport, nil for the Live page. `completion` says whether the system accepted the start.
    func startSession(sport: String?, completion: @escaping @MainActor (Bool) -> Void)
    /// Repeats the request (`WatchLiveHeartRateLink.keepAliveKey`); `workout` when a phone workout holds it.
    func keepAlive(workout: Bool)
    /// Nothing wants the heart rate any more (`WatchLiveHeartRateLink.stopKey`): save or discard the session.
    func stopSession(save: Bool)
}

/// The phone's one live heart rate: the facts every source reports, run through `LiveHeartRateResolver` with
/// one clock, published as one `reading`. Every surface that shows "the heart rate now" reads this, never
/// `LiveState.heartRate` or `AppModel.bpm` on its own (AGENTS.md, two readouts of one fact).
///
/// It also owns the on-demand watch session: the first `acquire` asks the watch to start one (only for a wearer
/// whose active device is the Apple Watch), the last `release` ends it. Nothing here runs all day: without a
/// demand or a screen showing a reading, no timer ticks and Apple Health is not read.
@MainActor
final class LiveHeartRateHub: ObservableObject {
    /// The heart rate to show now, with its source; nil when there is none worth showing.
    @Published private(set) var reading: LiveHeartRateReading?
    /// The clock `reading` was resolved with. A reading's age is read against this, never against a second clock.
    @Published private(set) var resolvedAt: Date = Date()
    /// How the request for the watch's session stands, for Live's one line about it.
    @Published private(set) var watchStatus: LiveHeartRateWatchStatus = .idle
    /// The active device's kind, as the resolver needs it.
    @Published private(set) var wearer: LiveHeartRateResolver.Wearer = .bluetooth

    /// Only a reading measured this moment (strap or watch), for anything that promises "now" or records.
    var live: LiveHeartRateReading? { reading.flatMap { $0.source.isLive ? $0 : nil } }

    /// Set by the iOS app.
    var driver: LiveHeartRateWatchDriver?
    /// Reads the newest Apple Health heart rate not written by NOOP within the resolver's window. Set by the
    /// iOS app; nil on macOS.
    var fetchHealthRecent: (@MainActor () async -> (bpm: Int, at: Date)?)?
    /// Told after each watch sample, so a running phone workout records it (`AppModel.captureWorkoutSample`).
    var onWatchSample: (@MainActor () -> Void)?

    private var inputs = LiveHeartRateResolver.Inputs(wearer: .bluetooth)
    private var demands: [LiveHeartRateDemand: Int] = [:]
    private var viewers = 0
    private var askedAt: Date?
    private var startFailed = false
    /// A phone workout held the current request at some point, so the watch saves the session when it ends.
    private var sessionHeldWorkout = false
    private var sessionRequested = false
    /// The sport the current request named, so asking again starts the same kind of session.
    private var requestedSport: String?
    private var keepAliveTimer: Timer?
    private var tickTimer: Timer?
    private var healthFetchedAt: Date?
    private var healthFetchInFlight = false

    static let tickInterval: TimeInterval = 5
    /// Apple Health is read again at most this often while something shows the reading.
    static let healthRefreshInterval: TimeInterval = 60

    init() {}

    private var demandCount: Int { demands.values.reduce(0, +) }

    // MARK: Facts

    /// The strap's link and display figure (`AppModel.bpm`, else the raw `LiveState.heartRate`).
    func updateStrap(connected: Bool, bpm: Int?) {
        guard inputs.strapConnected != connected || inputs.strapBpm != bpm else { return }
        inputs.strapConnected = connected
        inputs.strapBpm = bpm
        resolve()
    }

    /// The registry's active device changed.
    func updateWearer(_ wearer: LiveHeartRateResolver.Wearer) {
        guard self.wearer != wearer else { return }
        self.wearer = wearer
        inputs.wearer = wearer
        // A device switch while something wants the reading: ask the watch now, or end the session asked of it.
        if wearer == .appleWatch, demandCount > 0 {
            requestWatchSessionIfNeeded(sport: nil)
        } else if wearer != .appleWatch {
            endWatchSession()
        }
        if demandCount > 0 || viewers > 0 { refreshHealthIfDue() }
        resolve()
    }

    /// One heart rate from the watch's running session (the live sample, or the strength companion's
    /// telemetry), stamped with the phone's own clock when it arrived.
    func receiveWatchSample(bpm: Int?, now: Date = Date()) {
        guard let bpm else { return }
        inputs.watchBpm = bpm
        inputs.watchReceivedAt = now
        resolve(now: now)
        onWatchSample?()
    }

    // MARK: Demand

    /// A screen or a workout wants the live heart rate. For a watch wearer the first one asks the watch to
    /// start its session. Balanced by `release` with the same demand.
    func acquire(_ demand: LiveHeartRateDemand, sport: String? = nil) {
        demands[demand, default: 0] += 1
        if demand.recordsWorkout { sessionHeldWorkout = true }
        requestWatchSessionIfNeeded(sport: sport)
        if sessionRequested, demand.recordsWorkout { sendKeepAlive() }
        startTicking()
        refreshHealthIfDue()
        resolve()
    }

    func release(_ demand: LiveHeartRateDemand) {
        guard let count = demands[demand], count > 0 else { return }
        demands[demand] = count > 1 ? count - 1 : nil
        if demandCount == 0 { endWatchSession() }
        stopTickingIfIdle()
        resolve()
    }

    /// A screen showing the reading appeared: keep its age honest and Apple Health fresh while it is up.
    func attachViewer() {
        viewers += 1
        startTicking()
        refreshHealthIfDue()
        resolve()
    }

    func detachViewer() {
        viewers = max(0, viewers - 1)
        stopTickingIfIdle()
    }

    private func requestWatchSessionIfNeeded(sport: String?) {
        guard !sessionRequested, wearer == .appleWatch else { return }
        #if DEBUG
        if let mode = LiveHeartRateDemo.mode, mode != .strap {
            sessionRequested = true
            askedAt = Date()
            startFailed = false
            if mode == .session { LiveHeartRateDemo.startWatchFeed(into: self) }
            return
        }
        #endif
        guard let driver, driver.watchAppInstalled != false else { return }
        sessionRequested = true
        requestedSport = sport
        askWatchToStart(driver)
        sendKeepAlive()
        keepAliveTimer?.invalidate()
        let timer = Timer(timeInterval: WatchLiveHeartRateKeepAlive.interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sendKeepAlive() }
        }
        RunLoop.main.add(timer, forMode: .common)
        keepAliveTimer = timer
    }

    private func askWatchToStart(_ driver: LiveHeartRateWatchDriver, now: Date = Date()) {
        askedAt = now
        startFailed = false
        driver.startSession(sport: requestedSport) { [weak self] accepted in
            guard let self, self.sessionRequested else { return }
            if !accepted { self.startFailed = true }
            self.resolve()
        }
    }

    /// The request still holds but the watch went silent (its session ended on the wrist, the app closed, it was
    /// out of range past its own timeout) or could not start: ask it again, at most every `askAgainAfter`.
    private func askAgainIfSilent(now: Date) {
        guard sessionRequested, let driver, driver.watchAppInstalled != false,
              watchStatus.shouldAskAgain(lastAskedAt: askedAt, now: now) else { return }
        #if DEBUG
        if let mode = LiveHeartRateDemo.mode, mode != .strap { return }
        #endif
        askWatchToStart(driver, now: now)
    }

    private func sendKeepAlive() {
        guard sessionRequested else { return }
        driver?.keepAlive(workout: demands.keys.contains { $0.recordsWorkout })
    }

    private func endWatchSession() {
        keepAliveTimer?.invalidate()
        keepAliveTimer = nil
        if sessionRequested {
            #if DEBUG
            if let mode = LiveHeartRateDemo.mode, mode != .strap {
                LiveHeartRateDemo.stopWatchFeed()
            } else {
                driver?.stopSession(save: sessionHeldWorkout)
            }
            #else
            driver?.stopSession(save: sessionHeldWorkout)
            #endif
        }
        sessionRequested = false
        requestedSport = nil
        sessionHeldWorkout = false
        askedAt = nil
        startFailed = false
    }

    // MARK: Clock

    private func startTicking() {
        guard tickTimer == nil else { return }
        let timer = Timer(timeInterval: Self.tickInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshHealthIfDue()
                self?.resolve()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
    }

    private func stopTickingIfIdle() {
        guard demandCount == 0, viewers == 0 else { return }
        tickTimer?.invalidate()
        tickTimer = nil
    }

    private func refreshHealthIfDue(now: Date = Date()) {
        guard wearer.offersHealthRecent, !healthFetchInFlight,
              healthFetchedAt.map({ now.timeIntervalSince($0) >= Self.healthRefreshInterval }) ?? true else { return }
        #if DEBUG
        if LiveHeartRateDemo.mode == .recent {
            healthFetchedAt = now
            inputs.healthBpm = LiveHeartRateDemo.recentBpm
            inputs.healthMeasuredAt = LiveHeartRateDemo.recentAt
            resolve(now: now)
            return
        }
        // The session demo shows the watch's own feed; a simulator photo asks Health nothing.
        if LiveHeartRateDemo.mode == .session { healthFetchedAt = now; return }
        #endif
        guard let fetchHealthRecent else { return }
        healthFetchInFlight = true
        healthFetchedAt = now
        Task { @MainActor [weak self] in
            let latest = await fetchHealthRecent()
            guard let self else { return }
            self.healthFetchInFlight = false
            self.inputs.healthBpm = latest?.bpm
            self.inputs.healthMeasuredAt = latest?.at
            self.resolve()
        }
    }

    /// Runs the resolver with one clock and publishes only what changed.
    private func resolve(now: Date = Date()) {
        let next = LiveHeartRateResolver.resolve(inputs, now: now)
        let ageMoved = next.map { $0.ageMinutes(at: now) != $0.ageMinutes(at: resolvedAt) } ?? false
        if next != reading || ageMoved {
            reading = next
            resolvedAt = now
        }
        let status = LiveHeartRateWatchStatus.resolve(
            wanted: wantsWatch, watchAppInstalled: watchAppInstalledFact, askedAt: askedAt,
            startFailed: startFailed, lastSampleAt: inputs.watchReceivedAt, now: now)
        if status != watchStatus { watchStatus = status }
        askAgainIfSilent(now: now)
    }

    /// Something on screen wants the live heart rate, the wearer's device is the Apple Watch, and this phone can
    /// ask it (the iOS app, or the DEBUG demo). macOS has no watch to ask, so it says nothing about one.
    private var wantsWatch: Bool {
        guard demandCount > 0, wearer == .appleWatch else { return false }
        #if DEBUG
        if let mode = LiveHeartRateDemo.mode, mode != .strap { return true }
        #endif
        return driver != nil
    }

    private var watchAppInstalledFact: Bool? {
        #if DEBUG
        if let mode = LiveHeartRateDemo.mode, mode != .strap { return mode == .session }
        #endif
        return driver?.watchAppInstalled
    }

    /// The resolver's wearer for the registry's active device: the Apple Watch, a Bluetooth strap or ring, or
    /// neither. An unresolvable active id counts as Bluetooth (the WHOOP-first default `activeIsWhoop` keeps),
    /// so an old Apple Health figure never stands in before the registry has said otherwise.
    nonisolated static func wearer(activeId: String?, devices: [PairedDevice]) -> LiveHeartRateResolver.Wearer {
        guard let activeId else { return .bluetooth }
        if activeId == AppleWatchDevice.deviceId { return .appleWatch }
        guard let device = devices.first(where: { $0.id == activeId }) else { return .bluetooth }
        switch device.sourceKind {
        case .liveAppleWatch: return .appleWatch
        case .liveBLE, .historyBLE, .ftms, .huami, .oura: return .bluetooth
        default: return .other
        }
    }
}

/// The phone's side of `WatchLiveHeartRateLink.keepAliveInterval`, kept here so the hub (shared with macOS)
/// needs no watch-link import.
enum WatchLiveHeartRateKeepAlive {
    static let interval: TimeInterval = 20
}

#if DEBUG
/// `--demo-watch-hr <strap|session|recent>`: simulated live heart rate for simulator photos of the three
/// states, since a simulator has neither a strap nor a wrist.
///
/// - `strap`: a connected strap streaming (fed into `LiveState` by `AppModel`), any install.
/// - `session`: a running Apple Watch session, fed into the hub about once a second while a demand holds it.
///   Needs an install whose active device is the Apple Watch (setup "Apple Watch", `--health-seed`).
/// - `recent`: no session (the watch app counts as not installed) and an Apple Health reading of 72, stamped
///   four minutes before the hub first reads it. Same install as `session`.
enum LiveHeartRateDemo {
    static let argument = "--demo-watch-hr"

    enum Mode: String { case strap, session, recent }

    static let mode: Mode? = {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: argument), args.indices.contains(i + 1) else { return nil }
        return Mode(rawValue: args[i + 1])
    }()

    static let recentBpm = 72
    static let recentAt = Date().addingTimeInterval(-4 * 60)

    /// A gentle, plausible pulse for the demo feeds.
    static func bpm(at date: Date, base: Double) -> Int {
        Int((base + 6 * sin(date.timeIntervalSince1970 / 7)).rounded())
    }

    @MainActor private static var watchTimer: Timer?
    @MainActor private static var strapTimer: Timer?

    /// `strap`: a connected strap reporting about once a second, written into `LiveState` as the BLE path
    /// would, so every reader downstream (the smoothing, the resolver, a workout) runs as with a real strap.
    @MainActor static func startStrapFeedIfRequested(_ live: LiveState) {
        guard mode == .strap, strapTimer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak live] _ in
            Task { @MainActor in
                guard let live else { return }
                if !live.connected { live.connected = true }
                live.heartRate = LiveHeartRateDemo.bpm(at: Date(), base: 68)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        strapTimer = timer
    }

    @MainActor static func startWatchFeed(into hub: LiveHeartRateHub) {
        watchTimer?.invalidate()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak hub] _ in
            Task { @MainActor in
                let now = Date()
                hub?.receiveWatchSample(bpm: LiveHeartRateDemo.bpm(at: now, base: 84), now: now)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        watchTimer = timer
    }

    @MainActor static func stopWatchFeed() {
        watchTimer?.invalidate()
        watchTimer = nil
    }
}
#endif
