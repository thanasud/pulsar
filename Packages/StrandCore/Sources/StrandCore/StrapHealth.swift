import Foundation
import StrandAnalytics
import WhoopStore

/// How the strap is doing, judged once for the Strap Health page on every device: what stands in the way, if anything,
/// and the readings the page shows beside it. It adds no opinion of its own to facts another rule already judges: the
/// sync warning is `StrapSyncHealth`'s (the one Today shows), the clock `StrapClockVerdict`'s, the missing night
/// `MissingNightRule`'s and the level `StrapBatteryStatus`'s.
///
/// Analysis migration required: no. A readout of stored samples and of the link.
public enum StrapHealth {
    /// The one thing the page leads with. Only the first that holds is said: a strap that is out of reach cannot be
    /// judged on its clock, and advice for tonight comes after a fault that keeps data from arriving at all.
    public enum Finding: Equatable, Sendable {
        case noStrap
        /// Data is not arriving; the same warning as on Today.
        case sync(StrapSyncWarning)
        /// Out of reach, and nearly empty when it was last heard.
        case flat(percent: Int)
        case batteryLow(percent: Int)
        /// The strap reported that it was off the wrist for most of last night.
        case offWrist
        /// It was recording last night but hardly found a pulse.
        case noPulse
        /// It handed last night over and there is hardly anything in it.
        case hardlyRecorded
        /// Most of last night has not been handed over yet.
        case nightPending
        /// Nothing has ever been handed over.
        case waiting
        /// Connected again after a while apart, and handing over what it stored meanwhile.
        case catchingUp
        /// Connected, its newest data is hours old and nothing has come in yet.
        case justBack
        /// Not connected right now and not for long: no fault, whether Bluetooth is off or the phone stayed at home.
        case apart
        case good
    }

    /// Under this the level may not last the night; the lowest band every battery readout colours.
    public static let lowPercent = 15.0
    /// A strap heard last at this level and silent for hours may simply be empty.
    public static let emptyPercent = 10.0

    public struct Reading: Equatable, Sendable {
        public let facts: StrapLinkFacts
        public let strap: TodayStateLine.StrapReading
        public let battery: StrapBatteryStatus
        public let night: StrapNight?
        public let finding: Finding

        public init(facts: StrapLinkFacts, strap: TodayStateLine.StrapReading, battery: StrapBatteryStatus, night: StrapNight?) {
            self.facts = facts; self.strap = strap; self.battery = battery; self.night = night
            finding = StrapHealth.finding(facts: facts, strap: strap, battery: battery, night: night)
        }

        /// The clock line, on the same terms as the warning: a wrong time counts only until newer history has arrived.
        public var clock: Clock {
            let clock = facts.clock
            switch clock.standing {
            case .good: return .right(at: clock.observedAt)
            case .wrong:
                return (strap.lastHistoryTs ?? 0) <= clock.observedAt ? .wrong(at: clock.observedAt) : .wrongBefore(at: clock.observedAt)
            case .unknown: return clock.evidence == .noAnswer ? .silent(at: clock.observedAt) : .notChecked
            }
        }
    }

    public enum Clock: Equatable, Sendable {
        case right(at: Int), wrong(at: Int)
        /// It was wrong, and history has arrived since, which a strap with a wrong clock does not store.
        case wrongBefore(at: Int)
        case silent(at: Int)
        /// Never asked: a 5.0 or MG, or a strap not connected since the check exists.
        case notChecked
    }

    public static func finding(facts: StrapLinkFacts, strap: TodayStateLine.StrapReading, battery: StrapBatteryStatus,
                               night: StrapNight?) -> Finding {
        guard facts.hasStrap, battery.strapIsActive else { return .noStrap }
        if let warning = strap.warning {
            if warning.kind == .outOfRange, let percent = battery.percent, percent <= emptyPercent {
                return .flat(percent: Int(percent.rounded()))
            }
            return .sync(warning)
        }
        if battery.isLive, !battery.charging, let percent = battery.percent, percent < lowPercent {
            return .batteryLow(percent: Int(percent.rounded()))
        }
        // Before the night is judged: what is still on its way cannot be missing. Without any history yet, what comes in
        // was recorded before the strap was paired.
        if facts.connected, StrapSyncHealth.isCatchingUp(lastHistoryTs: strap.lastHistoryTs, lastArrivalTs: strap.lastArrivalTs,
                                                         nowTs: strap.nowTs) { return .catchingUp }
        guard strap.lastHistoryTs != nil else { return .waiting }
        // Connected again and nothing has come in yet: too early for a warning, and too early to say that data arrives.
        let behind = StrapSyncHealth.isBehind(lastHistoryTs: strap.lastHistoryTs, nowTs: strap.nowTs)
        let fine: Finding = !facts.connected ? .apart : behind ? .justBack : .good
        guard let night else { return fine }
        switch night.reason {
        case .offWrist: return .offWrist
        case .hardlyRecorded:
            let judged = night.end - night.start - night.seconds(.pending)
            return Double(night.recordedSeconds) >= Double(judged) * MissingNightRule.recordedShare ? .noPulse : .hardlyRecorded
        case nil: return night.mostlyPending && (facts.connected || facts.radio != .off) ? .nightPending : fine
        }
    }

    /// The page's reading at `now`. `window` is the usual sleep window, for a night the app has not found.
    public static func read(reader: StoreReader, facts: StrapLinkFacts, battery: StrapBatteryStatus, window: SleepWindow,
                            now: Date = Date(), calendar: Calendar = .current) async -> Reading {
        let strap = await TodayStateLine.strapReading(store: reader.store, deviceId: reader.activeDeviceId, facts: facts, now: now)
        guard facts.hasStrap, battery.strapIsActive else { return Reading(facts: facts, strap: strap, battery: battery, night: nil) }
        let night = await lastNight(reader: reader, window: window, now: Int(now.timeIntervalSince1970), calendar: calendar)
        return Reading(facts: facts, strap: strap, battery: battery, night: night)
    }

    /// The last finished night: the main sleep the app found in it, else the usual sleep window. Before the usual wake
    /// time that is still the night before.
    static func lastNight(reader: StoreReader, window: SleepWindow, now: Int, calendar: Calendar) async -> StrapNight? {
        func usual(_ at: Int) -> (start: Int, end: Int) {
            MissingNightRule.lastNight(now: at, bedtimeMinute: window.bedtimeMinute, wakeMinute: window.wakeMinute, calendar: calendar)
        }
        var bounds = usual(now)
        if bounds.end > now {
            let yesterday = calendar.date(byAdding: .day, value: -1, to: Date(timeIntervalSince1970: TimeInterval(now)))
            bounds = usual(yesterday.map { Int($0.timeIntervalSince1970) } ?? now - 86_400)
        }
        let sleep = await EnergyModelRefresh.sleepIntervals(reader: reader, from: bounds.start, to: now)
            .filter { $0.end - $0.start >= MissingNightRule.mainNightSeconds && $0.end > bounds.start && $0.end <= now }
            .max { $0.end < $1.end }
        let night = sleep ?? bounds
        let bucket = MissingNightRule.coverageBucket
        var arrivedUntil = 0
        var motion = Set<Int>()
        for id in reader.rawPhysiologyReadIds {
            arrivedUntil = max(arrivedUntil, (try? await reader.store.gravityFingerprint(deviceId: id, from: night.start, to: now))?.maxTs ?? 0)
            motion.formUnion((try? await reader.store.motionBucketStarts(deviceId: id, from: night.start, to: night.end,
                                                                        bucketSeconds: bucket)) ?? [])
        }
        let pulse = Set(await reader.hrBuckets(from: night.start, to: night.end, bucketSeconds: bucket).map(\.ts))
        let off = await EnergyModelRefresh.offWristIntervals(reader: reader, from: night.start, to: now)
        return StrapNight.resolve(start: night.start, end: night.end, isSleep: sleep != nil,
                                  arrivedUntil: arrivedUntil > 0 ? arrivedUntil : nil, pulse: pulse, motion: motion, offWrist: off)
    }
}
