import Foundation
import WatchKit

/// Wake-up alarm on the watch for a wearer without a strap. The phone hands over a wake window
/// (earliest, latest); the watch stores it and schedules a smart-alarm WKExtendedRuntimeSession at `earliest`.
/// Inside the session it plays the alarm haptic repeatedly until the wearer stops it or `latest` passes.
///
/// Platform limits: the session can only be scheduled by the watch app itself (a phone message is
/// received only while the app runs or is woken by WatchConnectivity), a session runs at most 30 minutes,
/// and the app must have been opened at least once. The `alarm` background mode is required.
final class WatchSmartAlarm: NSObject, WKExtendedRuntimeSessionDelegate {
    static let shared = WatchSmartAlarm()

    /// Context/message key carrying the window: a `[Double]` of two epoch seconds (earliest, latest).
    static let messageKey = "smartAlarmWindow"
    static let maxWindow: TimeInterval = 30 * 60

    private static let earliestKey = "smartAlarm.earliest"
    private static let latestKey = "smartAlarm.latest"

    private var session: WKExtendedRuntimeSession?
    private var stopped = false

    // MARK: Pure decisions (no WatchKit)

    /// A window is valid when it ends after it starts, is at most 30 minutes long and has not ended yet.
    static func isValid(earliest: Date, latest: Date, now: Date) -> Bool {
        latest > earliest && latest.timeIntervalSince(earliest) <= maxWindow && latest > now
    }

    /// When to start the session: at `earliest`, or right away when `earliest` has passed but the window is
    /// still open. Nil when the window is invalid.
    static func startDate(earliest: Date, latest: Date, now: Date) -> Date? {
        guard isValid(earliest: earliest, latest: latest, now: now) else { return nil }
        return max(earliest, now)
    }

    /// Reads the two epoch seconds out of a phone message; nil when the key is missing or malformed.
    static func window(from message: [String: Any]) -> (earliest: Date, latest: Date)? {
        guard let raw = message[messageKey] as? [Double], raw.count == 2 else { return nil }
        return (Date(timeIntervalSince1970: raw[0]), Date(timeIntervalSince1970: raw[1]))
    }

    // MARK: Storage and scheduling

    /// Stores a window from the phone and schedules it. An invalid window clears the stored one.
    func apply(message: [String: Any], now: Date = Date()) {
        guard let w = Self.window(from: message) else { return }
        set(earliest: w.earliest, latest: w.latest, now: now)
    }

    func set(earliest: Date, latest: Date, now: Date = Date()) {
        guard Self.isValid(earliest: earliest, latest: latest, now: now) else { cancel(); return }
        let d = UserDefaults.standard
        d.set(earliest.timeIntervalSince1970, forKey: Self.earliestKey)
        d.set(latest.timeIntervalSince1970, forKey: Self.latestKey)
        schedule(now: now)
    }

    /// Re-schedules the stored window; call at every watch app launch because a session does not survive
    /// a restart of the app.
    func schedule(now: Date = Date()) {
        let d = UserDefaults.standard
        guard d.object(forKey: Self.earliestKey) != nil else { return }
        let earliest = Date(timeIntervalSince1970: d.double(forKey: Self.earliestKey))
        let latest = Date(timeIntervalSince1970: d.double(forKey: Self.latestKey))
        guard let start = Self.startDate(earliest: earliest, latest: latest, now: now) else { cancel(); return }
        session?.invalidate()
        stopped = false
        let s = WKExtendedRuntimeSession()
        s.delegate = self
        session = s
        s.start(at: start)
    }

    func cancel() {
        let d = UserDefaults.standard
        d.removeObject(forKey: Self.earliestKey)
        d.removeObject(forKey: Self.latestKey)
        session?.invalidate()
        session = nil
    }

    /// The wearer dismissed the alarm.
    func stop() {
        stopped = true
        session?.invalidate()
    }

    // MARK: WKExtendedRuntimeSessionDelegate

    func extendedRuntimeSessionDidStart(_ extendedRuntimeSession: WKExtendedRuntimeSession) {
        ring(extendedRuntimeSession)
    }

    func extendedRuntimeSessionWillExpire(_ extendedRuntimeSession: WKExtendedRuntimeSession) {}

    func extendedRuntimeSession(_ extendedRuntimeSession: WKExtendedRuntimeSession,
                                didInvalidateWith reason: WKExtendedRuntimeSessionInvalidationReason, error: Error?) {
        if session === extendedRuntimeSession { session = nil }
    }

    /// Repeats the alarm haptic until the wearer stops it or the window's latest time passes.
    private func ring(_ s: WKExtendedRuntimeSession) {
        let latest = Date(timeIntervalSince1970: UserDefaults.standard.double(forKey: Self.latestKey))
        // The handler names the next haptic through its argument and returns the pause before it (more than
        // 0 and at most 60 seconds). Repeating ends when the session is invalidated or the wearer stops it.
        s.notifyUser(hapticType: .notification) { [weak self] nextHaptic in
            guard let self, !self.stopped, Date() < latest else {
                s.invalidate()
                return 60
            }
            nextHaptic.pointee = .notification
            return 3
        }
    }
}
