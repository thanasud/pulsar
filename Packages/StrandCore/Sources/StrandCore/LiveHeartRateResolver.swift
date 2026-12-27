import Foundation

/// Where a heart rate shown as "now" came from. Every reading carries one, so a screen can name it and a
/// workout can refuse to stitch two of them into one trace.
public enum LiveHeartRateSource: String, Codable, Equatable, Sendable, CaseIterable {
    /// A Bluetooth strap or ring streaming right now.
    case strap
    /// A session NOOP's Apple Watch app is running, streaming to the phone.
    case watch
    /// The newest reading another app or the watch itself left in Apple Health. Not live: it is shown
    /// with its age and never recorded into a workout.
    case healthRecent

    /// Measured this moment (a strap or the watch's session), as opposed to the last stored reading.
    public var isLive: Bool { self != .healthRecent }
}

/// One heart rate with its source and the moment it was measured (for a live source, the moment it
/// reached the phone).
public struct LiveHeartRateReading: Equatable, Sendable {
    public var bpm: Int
    public var source: LiveHeartRateSource
    public var measuredAt: Date

    public init(bpm: Int, source: LiveHeartRateSource, measuredAt: Date) {
        self.bpm = bpm
        self.source = source
        self.measuredAt = measuredAt
    }

    /// Whole minutes since the reading, never negative. Read with the same `now` the reading was
    /// resolved with, so the figure and its age cannot come from two clocks.
    public func ageMinutes(at now: Date) -> Int {
        max(0, Int(now.timeIntervalSince(measuredAt) / 60))
    }
}

/// The ONE resolver for "the heart rate right now". Every phone surface that shows a live heart rate (the
/// Today tile, Your day, Live, the Lock Screen banner, a cardio workout, a Live Session) reads its answer,
/// so two of them can never show different figures or name different sources for the same moment.
///
/// The order: a Bluetooth strap or ring that is connected and reporting; else a running Apple Watch
/// session that reported within `watchFreshFor`; else, for a wearer without a Bluetooth device, the newest
/// Apple Health reading of the last `healthRecentWithin`, shown with its age; else nothing.
///
/// Pure: the app gathers the facts and passes them in with one clock.
public enum LiveHeartRateResolver {

    /// What the wearer's active device is, which decides whether an old Apple Health figure may stand in.
    public enum Wearer: String, Equatable, Sendable {
        /// A Bluetooth strap or ring. When it is not connected, Live says so and offers the connect step;
        /// an Apple Health figure in its place would hide the dropped link.
        case bluetooth
        /// The Apple Watch is the active device.
        case appleWatch
        /// No device yet, or a source without a live stream (Health only).
        case other

        /// Whether the newest Apple Health reading may answer when nothing streams.
        public var offersHealthRecent: Bool { self != .bluetooth }
    }

    /// Readings outside this range are sensor noise, not a heart rate (the same clamp `AppModel` applies to
    /// the strap's stream).
    public static let plausible: ClosedRange<Int> = 30...220
    /// A watch sample older than this no longer counts as live. The watch's workout builder delivers heart
    /// rate every one to five seconds; three missed deliveries mean the session is gone or out of range.
    public static let watchFreshFor: TimeInterval = 15
    /// The oldest Apple Health reading still offered, with its age. Older than an hour says nothing about now.
    public static let healthRecentWithin: TimeInterval = 60 * 60
    /// A Health sample stamped this far ahead of the phone's clock is accepted (a watch clock a little
    /// ahead) and shown as "now"; further ahead it is refused as a wrong date.
    public static let clockSkewTolerance: TimeInterval = 120

    /// The facts, as the app last saw them.
    public struct Inputs: Equatable, Sendable {
        public var wearer: Wearer
        /// The strap's link is up (`LiveState.connected`).
        public var strapConnected: Bool
        /// The strap's display heart rate (the smoothed one, else the raw one).
        public var strapBpm: Int?
        /// The watch session's last heart rate and when it reached the phone.
        public var watchBpm: Int?
        public var watchReceivedAt: Date?
        /// The newest Apple Health heart rate (not written by NOOP) and when it was measured.
        public var healthBpm: Int?
        public var healthMeasuredAt: Date?

        public init(wearer: Wearer, strapConnected: Bool = false, strapBpm: Int? = nil,
                    watchBpm: Int? = nil, watchReceivedAt: Date? = nil,
                    healthBpm: Int? = nil, healthMeasuredAt: Date? = nil) {
            self.wearer = wearer
            self.strapConnected = strapConnected
            self.strapBpm = strapBpm
            self.watchBpm = watchBpm
            self.watchReceivedAt = watchReceivedAt
            self.healthBpm = healthBpm
            self.healthMeasuredAt = healthMeasuredAt
        }
    }

    /// The heart rate to show now, or nil when there is none worth showing.
    public static func resolve(_ inputs: Inputs, now: Date) -> LiveHeartRateReading? {
        if let live = live(inputs, now: now) { return live }
        guard inputs.wearer.offersHealthRecent,
              let bpm = inputs.healthBpm, plausible.contains(bpm),
              let at = inputs.healthMeasuredAt,
              at.timeIntervalSince(now) <= clockSkewTolerance,
              now.timeIntervalSince(at) <= healthRecentWithin else { return nil }
        return LiveHeartRateReading(bpm: bpm, source: .healthRecent, measuredAt: min(at, now))
    }

    /// Only a reading measured this moment (strap or watch session): what a workout or a Live Session may
    /// record, and what a surface that promises "now" may show.
    public static func live(_ inputs: Inputs, now: Date) -> LiveHeartRateReading? {
        if inputs.strapConnected, let bpm = inputs.strapBpm, plausible.contains(bpm) {
            return LiveHeartRateReading(bpm: bpm, source: .strap, measuredAt: now)
        }
        if let bpm = inputs.watchBpm, plausible.contains(bpm), let at = inputs.watchReceivedAt,
           at.timeIntervalSince(now) <= clockSkewTolerance, now.timeIntervalSince(at) <= watchFreshFor {
            return LiveHeartRateReading(bpm: bpm, source: .watch, measuredAt: min(at, now))
        }
        return nil
    }
}

/// How the phone's request for a watch session stands, for the one line Live shows about it. Each case
/// says only what the phone observed: whether the watch app is installed, whether starting it failed, and
/// whether samples arrived.
public enum LiveHeartRateWatchStatus: String, Equatable, Sendable, CaseIterable {
    /// Nothing on screen wants the watch's heart rate.
    case idle
    /// No paired watch has NOOP's watch app, so there is nothing to start.
    case notInstalled
    /// The phone asked the watch to start and is waiting for the first sample.
    case asking
    /// Samples are arriving.
    case streaming
    /// Starting the watch app was refused (the system reported an error).
    case couldNotStart
    /// The phone asked, and no sample arrived in `answerWithin`, or the samples stopped.
    case noAnswer

    /// How long the phone waits for the first sample before saying the watch did not answer. Starting the
    /// watch app and its workout session takes a few seconds on a wrist that is down.
    public static let answerWithin: TimeInterval = 20

    /// - Parameters:
    ///   - wanted: a screen or a workout holds a request for the watch's heart rate.
    ///   - watchAppInstalled: nil while the phone does not know yet (the link has not activated).
    ///   - askedAt: when the current request asked the watch to start; nil when it has not asked.
    ///   - startFailed: the system answered the start with an error.
    ///   - lastSampleAt: when the newest watch sample reached the phone.
    public static func resolve(wanted: Bool, watchAppInstalled: Bool?, askedAt: Date?, startFailed: Bool,
                               lastSampleAt: Date?, now: Date) -> LiveHeartRateWatchStatus {
        guard wanted else { return .idle }
        if let at = lastSampleAt, now.timeIntervalSince(at) <= LiveHeartRateResolver.watchFreshFor,
           at.timeIntervalSince(now) <= LiveHeartRateResolver.clockSkewTolerance {
            return .streaming
        }
        if watchAppInstalled == false { return .notInstalled }
        if startFailed { return .couldNotStart }
        if let askedAt, now.timeIntervalSince(askedAt) < answerWithin, lastSampleAt.map({ $0 < askedAt }) ?? true {
            return .asking
        }
        return .noAnswer
    }

    /// How long the phone waits after asking before it asks the watch again, while the request still holds and
    /// the watch has not answered or its samples stopped (the session ended on the wrist, the app was closed).
    public static let askAgainAfter: TimeInterval = 30

    /// Whether to ask the watch to start again: the request holds, the watch is silent or could not start, and
    /// the last ask is at least `askAgainAfter` old. Never while it streams, is still being asked, or the app
    /// is not installed (asking again cannot help there).
    public func shouldAskAgain(lastAskedAt: Date?, now: Date) -> Bool {
        guard self == .noAnswer || self == .couldNotStart, let lastAskedAt else { return false }
        return now.timeIntervalSince(lastAskedAt) >= Self.askAgainAfter
    }
}

/// Keeps a recording to one source. The first live reading it admits fixes the source; readings from any
/// other source, and every Apple Health reading, are refused, so a workout's trace never switches from the
/// strap to the watch (or back) without anyone seeing it.
public struct LiveHeartRateSourceLock: Equatable, Sendable {
    public private(set) var source: LiveHeartRateSource?

    public init(source: LiveHeartRateSource? = nil) {
        self.source = source
    }

    /// The reading's heart rate when it may be recorded, else nil.
    public mutating func admit(_ reading: LiveHeartRateReading?) -> Int? {
        guard let reading, reading.source.isLive else { return nil }
        if let source, source != reading.source { return nil }
        source = reading.source
        return reading.bpm
    }

    public mutating func reset() { source = nil }
}
