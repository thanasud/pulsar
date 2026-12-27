import Foundation

/// The live heart-rate hop between the phone and the watch: while a phone screen or a phone workout wants
/// the watch's heart rate, the phone keeps asking (`keepAliveKey`) and the watch streams every new reading of
/// its running workout session (`sampleKey`). The phone starts that session itself with
/// `HKHealthStore.startWatchApp(with:)`; it ends it with `stopKey`, or the watch ends it on its own when the
/// asking stops for `keepAliveTimeout` (the phone app was closed or went out of range).
///
/// All three travel as `sendMessage` dictionaries, never queued: a heart rate that arrives late is not live.
public enum WatchLiveHeartRateLink {
    /// phone -> watch: the phone still wants the heart rate. The value is a Bool: true when a workout on the
    /// phone holds the request, so the watch saves its session to Health when it ends instead of discarding it.
    public static let keepAliveKey = "noop.liveHR.keepAlive"
    /// phone -> watch: nothing on the phone wants the heart rate any more. The value is a Bool with the same
    /// meaning as the keep-alive's: save the session (a workout was recorded) or discard it (Live only).
    public static let stopKey = "noop.liveHR.stop"
    /// watch -> phone: one JSON-encoded `WatchLiveHeartRateSample`.
    public static let sampleKey = "noop.liveHR.sample"

    /// How often the phone repeats its request while it holds one.
    public static let keepAliveInterval: TimeInterval = 20
    /// The watch stops streaming, and ends a session the phone started, when no request arrived for this long.
    public static let keepAliveTimeout: TimeInterval = 75
}

/// One heart rate from the watch's running workout session.
public struct WatchLiveHeartRateSample: Codable, Equatable, Sendable {
    /// What the session on the watch is: one the phone asked for, or one the wearer started on the watch.
    public enum Session: String, Codable, Sendable {
        case phoneRequested
        case cardio
        case strength
        case companion
    }

    public var bpm: Int
    /// Samples the session has collected so far.
    public var sampleCount: Int
    /// When the watch measured it (the watch's clock, unix seconds).
    public var recordedAtTs: Double
    public var session: Session

    public init(bpm: Int, sampleCount: Int, recordedAtTs: Double, session: Session) {
        self.bpm = bpm
        self.sampleCount = max(0, sampleCount)
        self.recordedAtTs = recordedAtTs
        self.session = session
    }
}
