import Foundation

/// When one history record was recorded: the one rule that turns a record's own time into a wall time, used where
/// its rows are written (`extractHistoricalStreams`) and where a chunk is divided at the moment a strap was paired.
public struct HistoricalRecordClock: Sendable {
    public let deviceClockRef: Int
    public let wallClockRef: Int
    public let sessionOldestUnix: Int?
    public let sessionNewestUnix: Int?
    /// The "now" a record cannot be later than.
    public let wallNow: Int

    public init(deviceClockRef: Int, wallClockRef: Int, sessionOldestUnix: Int? = nil, sessionNewestUnix: Int? = nil,
                wallNow: Int? = nil) {
        self.deviceClockRef = deviceClockRef
        self.wallClockRef = wallClockRef
        self.sessionOldestUnix = sessionOldestUnix
        self.sessionNewestUnix = sessionNewestUnix
        // A record genuinely can't post-date its own capture, so the ground truth for "future" is the LIVE wall
        // clock. The LATER of the live clock and `wallClockRef`, so neither a synthetic/older ref
        // (RawHistoryArchive's identity `wallClockRef == 0`, unit fixtures, or a session ref a hair behind a
        // just-captured record) nor a paused live clock wrongly rejects a real record. (#547)
        self.wallNow = wallNow ?? max(wallClockRef, Int(Date().timeIntervalSince1970))
    }

    /// The time a record's own stamp stands for, before asking whether it is plausible.
    ///
    /// FIX #72: type-47 `unix` and EVENT `event_timestamp` are the strap RTC's own real-unix seconds.
    /// When the strap RTC is grossly stale (it sat unused for months, so its clock is months behind),
    /// those land far in the past — live HR works but all offloaded history is misdated. Correct them by
    /// the (wall - device) clock offset, but ONLY when the strap is grossly stale, and SNAPPED to a 5-min
    /// grid so the same record re-syncs to the SAME corrected ts (offloaded rows dedupe by (deviceId, ts);
    /// an un-snapped, slightly-different offset on re-sync would duplicate every row). For a normal or
    /// identity clockRef the offset is ~0 (< threshold) → rawTs is returned unchanged (current behavior).
    public func candidate(_ rawTs: Int) -> Int {
        let snapGranularity = 300            // 5 min
        let clockOffset = wallClockRef - deviceClockRef
        if abs(clockOffset) <= histStaleClockThresholdSec { return rawTs }
        // sign-aware round-half-up snap to the nearest `snapGranularity`
        let snapped = (clockOffset >= 0
            ? (clockOffset + snapGranularity / 2)
            : (clockOffset - snapGranularity / 2)) / snapGranularity * snapGranularity
        let corrected = rawTs + snapped
        // A fully-drained strap whose RTC has reset to ~epoch (year ~1971) reports a near-zero
        // deviceClockRef while its offloaded frames still carry the true-unix rawTs. clockOffset is
        // then ~decades, and this "correction" hurls every historical sample into the future
        // (observed in the field: year 2081), which silently breaks sleep & recovery because the
        // night never lands on the right day. A historical record can never post-date its own
        // capture, so when corrected overshoots wall time the offset was bogus — keep the raw ts.
        // The genuine stale case (strap behind real time) has corrected <= wallClockRef, so this
        // guard is a no-op there. (PR #471, @cataboysbusiness-debug)
        return corrected <= wallClockRef + snapGranularity ? corrected : rawTs
    }

    /// Whether a resolved time is one a record can have (#547): on or after the floor, not in the future, and not
    /// months outside the range the strap itself reported.
    public func isPlausible(_ ts: Int) -> Bool {
        isPlausibleHistoricalUnix(ts, wallNow: wallNow, sessionOldestUnix: sessionOldestUnix,
                                  sessionNewestUnix: sessionNewestUnix)
    }

    /// What a frame of an offload says about when it was recorded.
    public enum RecordTime: Equatable, Sendable {
        case at(Int)
        /// It carries a time, but not one a record can have. The extractor drops it and says so.
        case implausible
        /// A history record whose time cannot be read: damaged, or a layout without one.
        case unreadable
        /// Not a dated record: a reply, console text, bookkeeping.
        case none
    }

    public func time(of parsed: ParsedFrame, raw: [UInt8], family: DeviceFamily) -> RecordTime {
        let typeIndex = family == .whoop5 ? 8 : 4
        guard parsed.ok, parsed.crcOK != false else {
            return raw.count > typeIndex && Int(raw[typeIndex]) == 47 ? .unreadable : .none
        }
        let own: Int?
        switch parsed.typeName {
        case "HISTORICAL_DATA": own = parsed.parsed["unix"]?.intValue.map(candidate)
        case "EVENT": own = parsed.parsed["event_timestamp"]?.intValue.map(candidate)
        case "REALTIME_RAW_DATA":
            own = parsed.parsed["timestamp"]?.intValue.map { wallClockRef + ($0 - deviceClockRef) }
        default: return .none
        }
        guard let own else { return parsed.typeName == "HISTORICAL_DATA" ? .unreadable : .none }
        return isPlausible(own) ? .at(own) : .implausible
    }
}
