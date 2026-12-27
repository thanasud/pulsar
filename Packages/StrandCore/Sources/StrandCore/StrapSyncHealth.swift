import Foundation
import WhoopStore

/// When a switched-off WHOOP 5/MG handshake is tried again.
///
/// After three unanswered handshakes the app stops sending it (#1635): a strap that refuses it drops the link a
/// few seconds after every write, while live heart rate keeps working without it. Without the handshake there is
/// no history offload, so the switch-off traded the wearer's motion, steps and sleep data for a quiet link, and it
/// never expired. On 2026-12-07 one bad evening switched it off for a strap that had handshaken fine for months,
/// and two days of history stayed on the strap.
///
/// So the switch-off now expires. Each automatic retry is ONE handshake on one connect (one dropped link at most
/// when the strap still refuses), charged before it is written, and the wait grows after each: an hour, three,
/// then six for good. A switch-off from before this schedule has no time stamp and is tried on the next connect.
/// A genuine bond ends the switch-off and the count.
public enum HelloRetrySchedule {
    /// The wait before retry n+1, given n retries already spent.
    public static func delay(afterRetries retries: Int) -> TimeInterval {
        switch retries {
        case ..<1: return 3_600
        case 1: return 3 * 3_600
        default: return 6 * 3_600
        }
    }

    /// Whether the switched-off handshake may be tried on this connect.
    public static func isDue(latchedAt: Date?, retries: Int, now: Date) -> Bool {
        guard let latchedAt else { return true }
        return now.timeIntervalSince(latchedAt) >= delay(afterRetries: retries)
    }
}

/// What this device's system says about Bluetooth for the strap, as far as it said anything. Only the three causes the
/// system names stop a strap from being found; everything else (starting up, resetting, not asked yet) is `unknown`,
/// which claims nothing.
public enum StrapRadioState: String, Codable, CaseIterable, Sendable {
    case ready, off, notAllowed, unsupported, unknown

    /// The system named a reason why no strap can be reached.
    public var isProblem: Bool { self == .off || self == .notAllowed || self == .unsupported }
}

/// One link to the strap that has ended.
public struct StrapLink: Equatable, Sendable {
    public let start: Date
    public let end: Date

    public init(start: Date, end: Date) {
        self.start = start
        self.end = end
    }

    /// How many the BLE layer keeps, newest last: with links of a few seconds they still add up to `settle`.
    public static let kept = 600
}

/// What the app knows about the strap's link at this moment. The store supplies the rest (`StrapSyncHealth.read`).
public struct StrapLinkFacts: Equatable, Sendable {
    /// A WHOOP strap is set up as the active device. Nothing to warn about without one.
    public var hasStrap: Bool
    public var connected: Bool
    /// When the current link came up; nil while there is none.
    public var connectedSince: Date?
    /// The links of this strap that ended since the app started, oldest first (`StrapLink.kept`).
    public var earlierLinks: [StrapLink]
    /// The 5/MG handshake is switched off for this strap (`HelloSuppressionStore`).
    public var handshakeOff: Bool
    /// The strap refused to pair and automatic reconnects are paused for it.
    public var pairingRefused: Bool
    /// Whether the strap gives its stored history (`StrapHistoryAccess`): a locked strap names the warning.
    public var historyAccess: StrapHistoryAccess
    /// What the system says about Bluetooth: a radio that is off explains a strap that is not reached.
    public var radio: StrapRadioState
    /// What is known about the strap's own clock: with the wrong time it stores nothing.
    public var clock: StrapClockVerdict

    public init(hasStrap: Bool, connected: Bool, connectedSince: Date?, handshakeOff: Bool, pairingRefused: Bool,
                historyAccess: StrapHistoryAccess = .open, radio: StrapRadioState = .unknown,
                clock: StrapClockVerdict = .unchecked, earlierLinks: [StrapLink] = []) {
        self.hasStrap = hasStrap
        self.connected = connected
        self.connectedSince = connectedSince
        self.handshakeOff = handshakeOff
        self.pairingRefused = pairingRefused
        self.historyAccess = historyAccess
        self.radio = radio
        self.clock = clock
        self.earlierLinks = earlierLinks
    }
}

/// The one warning Today shows when the strap's data stops arriving.
public struct StrapSyncWarning: Equatable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// The strap is reachable (or was a moment ago) but its history does not arrive: only live heart rate.
        case noHistory
        /// The strap has not been reachable for hours. Not a pairing fault: out of range, flat or left behind.
        case outOfRange
        /// This device cannot reach any strap: Bluetooth is off, not allowed or missing (`radio` says which).
        case noBluetooth
    }

    public enum Cause: String, Codable, Sendable {
        /// `locked`: the strap's firmware holds the history back; reconnecting does not help.
        case handshakeOff, pairingRefused, locked, unknown
        /// The strap gave a wrong time after it was set, so it stores nothing (`StrapClockVerdict`).
        case clockWrong
        /// The link breaks off again and again before the history comes over (`StrapSyncHealth.keepsDropping`).
        case linkDrops
        /// What the system said about Bluetooth (`StrapRadioState`).
        case bluetoothOff, bluetoothNotAllowed, bluetoothUnsupported
    }

    public var kind: Kind
    public var cause: Cause
    /// The last history (or, out of range, the last contact); nil when there never was any.
    public var since: Date?
    /// A day or longer: the strap's memory is finite, so the wearer should act soon.
    public var urgent: Bool

    public init(kind: Kind, cause: Cause, since: Date?, urgent: Bool) {
        self.kind = kind
        self.cause = cause
        self.since = since
        self.urgent = urgent
    }

    /// The Bluetooth state this warning stands for, or nil when it is about the strap.
    public var radio: StrapRadioState? {
        switch cause {
        case .bluetoothOff: return .off
        case .bluetoothNotAllowed: return .notAllowed
        case .bluetoothUnsupported: return .unsupported
        case .handshakeOff, .pairingRefused, .locked, .unknown, .clockWrong, .linkDrops: return nil
        }
    }
}

/// Whether the strap's data is arriving, judged by the outcome rather than by the causes the BLE layer knows.
///
/// The measure is when history last arrived. A known cause (handshake switched off, pairing refused) only names
/// the warning; a connected strap without history and without a known cause still warns, so a failure nobody has
/// met yet is not silent. Every screen that says whether the strap syncs reads it through here.
public enum StrapSyncHealth {
    /// History may lag this far behind before it is a fault. An offload runs about hourly.
    public static let historyGap: TimeInterval = 3 * 3_600
    /// A new link gets this long to offload what it holds before a missing history counts.
    public static let settle: TimeInterval = 20 * 60
    /// Out of reach this long is worth a word.
    public static let outOfRangeAfter: TimeInterval = 6 * 3_600
    /// From here on the warning asks the wearer to act soon.
    public static let urgentAfter: TimeInterval = 24 * 3_600

    /// How far a noted moment may lie ahead of now before it counts as one from a clock that ran ahead.
    static let clockTolerance: TimeInterval = 60

    /// `lastHistoryAt` is when the newest history was recorded, `lastArrivalAt` when some last came in. A walk without the
    /// phone, a night with Bluetooth off or a week away is no fault: the strap stores its data and hands it over later,
    /// oldest first, which can take hours. While something new keeps coming, nothing is wrong.
    ///
    /// `olderArrivedAt` is when records from before the pairing were last set aside. They show that the strap hands over
    /// history, so nothing is missing yet; they say nothing about its clock, since they were recorded long before.
    public static func warning(_ facts: StrapLinkFacts, lastHistoryAt: Date?, lastSeenAt: Date?, lastArrivalAt: Date? = nil,
                               olderArrivedAt: Date? = nil, now: Date) -> StrapSyncWarning? {
        guard facts.hasStrap else { return nil }
        let historyAge = lastHistoryAt.map { now.timeIntervalSince($0) } ?? .infinity
        let historyLate = historyAge > historyGap
        let urgent = historyAge >= urgentAfter
        // What the strap handed over from before its pairing: it delivers, so the wearer's own history is only waiting.
        let historyMissing = historyLate && !isRecent(olderArrivedAt, within: historyGap, now: now)
        let contact = [lastHistoryAt, lastSeenAt, lastArrivalAt, olderArrivedAt].compactMap { $0 }
            .filter { $0.timeIntervalSince(now) <= clockTolerance }.max()
        // Without Bluetooth nothing else about the strap can be known, so this comes first: no other cause may stand in
        // for it, and "out of reach" would send the wearer looking for the strap. A held link proves the radio works,
        // whatever was last heard about it. Switched off, it is the wearer's choice and gets the hours a walk gets; an
        // app that may not use it, or a device without it, will not mend by waiting and is named at once.
        if !facts.connected, let cause = bluetoothCause(facts.radio) {
            if cause == .bluetoothOff, let contact, now.timeIntervalSince(contact) <= outOfRangeAfter { return nil }
            return StrapSyncWarning(kind: .noBluetooth, cause: cause, since: contact,
                                    urgent: contact.map { now.timeIntervalSince($0) >= urgentAfter } ?? false)
        }
        if historyMissing, facts.pairingRefused {
            return StrapSyncWarning(kind: .noHistory, cause: .pairingRefused, since: lastHistoryAt, urgent: urgent)
        }
        if historyMissing, facts.handshakeOff {
            return StrapSyncWarning(kind: .noHistory, cause: .handshakeOff, since: lastHistoryAt, urgent: urgent)
        }
        // The strap said it is locked: no settle wait, it already told us. Only its own word names the lock; an
        // empty offload has other causes (a clock never set) and keeps the plain no-history warning below.
        if historyMissing, facts.historyAccess == .locked {
            return StrapSyncWarning(kind: .noHistory, cause: .locked, since: lastHistoryAt, urgent: false)
        }
        // The strap gave its time and it is wrong: known at once, and between links too. History that arrived after
        // that reading means the clock has been right since. Not urgent: nothing is waiting on the strap.
        if historyLate, facts.clock.standing == .wrong,
           (lastHistoryAt.map { Int($0.timeIntervalSince1970) } ?? 0) <= facts.clock.observedAt {
            return StrapSyncWarning(kind: .noHistory, cause: .clockWrong, since: lastHistoryAt, urgent: false)
        }
        if historyMissing, !isDelivering(lastArrivalAt: lastArrivalAt, now: now) {
            if facts.connected, let since = facts.connectedSince, now.timeIntervalSince(since) >= settle {
                return StrapSyncWarning(kind: .noHistory, cause: .unknown, since: lastHistoryAt, urgent: urgent)
            }
            if keepsDropping(facts, lastHistoryAt: lastHistoryAt, lastArrivalAt: lastArrivalAt, now: now) {
                return StrapSyncWarning(kind: .noHistory, cause: .linkDrops, since: lastHistoryAt, urgent: urgent)
            }
        }
        if facts.connected { return nil }
        guard let contact, now.timeIntervalSince(contact) > outOfRangeAfter else { return nil }
        return StrapSyncWarning(kind: .outOfRange, cause: .unknown, since: contact,
                                urgent: now.timeIntervalSince(contact) >= urgentAfter)
    }

    /// So many ended links make a pattern; two short visits near the phone do not.
    static let dropsForAPattern = 3

    /// Whether the strap keeps losing its link before anything comes over. No single link then lasts for `settle`, so
    /// their time is added up instead. Only the time in which history was overdue counts, and an arrival starts the count
    /// again: a day of coming and going, where each visit hands something over, never adds up. Once the last link is
    /// longer ago than `settle` the strap is simply away.
    static func keepsDropping(_ facts: StrapLinkFacts, lastHistoryAt: Date?, lastArrivalAt: Date?, now: Date) -> Bool {
        let arrival = lastArrivalAt.flatMap { $0.timeIntervalSince(now) <= clockTolerance ? $0 : nil }
        let from = [lastHistoryAt?.addingTimeInterval(historyGap), arrival].compactMap { $0 }.max() ?? .distantPast
        let ended = facts.earlierLinks.filter { $0.end > max(from, $0.start) && $0.end <= now }
        guard ended.count >= dropsForAPattern, let last = ended.map(\.end).max(),
              facts.connected || now.timeIntervalSince(last) < settle else { return false }
        var linked: TimeInterval = 0
        if facts.connected, let since = facts.connectedSince { linked = max(0, now.timeIntervalSince(max(since, from))) }
        for link in ended { linked += link.end.timeIntervalSince(max(link.start, from)) }
        return linked >= settle
    }

    /// Whether new history came in just now, by the clock it arrived at and not by when it was recorded.
    public static func isDelivering(lastArrivalAt: Date?, now: Date) -> Bool {
        isRecent(lastArrivalAt, within: settle, now: now)
    }

    /// Whether a connected strap is still handing over what it stored earlier: its newest history is old, and more came
    /// in just now. Until that is through, nothing recorded lately can be called missing.
    public static func isCatchingUp(lastHistoryTs: Int?, lastArrivalTs: Int?, nowTs: Int) -> Bool {
        isBehind(lastHistoryTs: lastHistoryTs, nowTs: nowTs)
            && isDelivering(lastArrivalAt: lastArrivalTs.map { Date(timeIntervalSince1970: TimeInterval($0)) },
                            now: Date(timeIntervalSince1970: TimeInterval(nowTs)))
    }

    /// Whether the newest history is older than an ordinary gap between two offloads, or there is none.
    public static func isBehind(lastHistoryTs: Int?, nowTs: Int) -> Bool {
        lastHistoryTs.map { nowTs - $0 > Int(historyGap) } ?? true
    }

    /// A moment noted while the phone's clock ran ahead lies in the future and proves nothing about now.
    private static func isRecent(_ moment: Date?, within span: TimeInterval, now: Date) -> Bool {
        guard let moment else { return false }
        return (-clockTolerance..<span).contains(now.timeIntervalSince(moment))
    }

    private static func bluetoothCause(_ radio: StrapRadioState) -> StrapSyncWarning.Cause? {
        switch radio {
        case .off: return .bluetoothOff
        case .notAllowed: return .bluetoothNotAllowed
        case .unsupported: return .bluetoothUnsupported
        case .ready, .unknown: return nil
        }
    }

    /// The warning for the strap stored under `deviceId`, with its last history and last contact from the store.
    public static func read(store: WhoopStore, deviceId: String, facts: StrapLinkFacts,
                            now: Date = Date()) async -> StrapSyncWarning? {
        guard facts.hasStrap else { return nil }
        guard let times = try? await store.latestStrapTimes(deviceId: deviceId) else { return nil }
        return warning(facts, lastHistoryAt: times.history.map { Date(timeIntervalSince1970: TimeInterval($0)) },
                       lastSeenAt: times.live.map { Date(timeIntervalSince1970: TimeInterval($0)) },
                       lastArrivalAt: times.arrived.map { Date(timeIntervalSince1970: TimeInterval($0)) }, now: now)
    }
}
