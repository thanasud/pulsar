import Foundation
import StrandAnalytics
import StrandCore
import WhoopStore

/// `today.stateLine`: the one line under Today's rings on Android (`TodayStateLine`, plan "lebendig" step 2.6), worded
/// by the same `TodayStateLineText.line` the iPhone's `dayAnswer` reads. The host hands in what only it knows: the
/// strap's link facts (the same JSON `strap.syncHealth` takes), whether an offload runs, its recalibration epochs and
/// the score's name as its rings show it. The carried Charge comes from the core's own `TodaySnapshot`, and a night
/// still on the strap from the coach's rule (`TodayStateLine.nightStillOnStrap`), which Android has no coach to ask.
enum CoreTodayState {
    struct Out: Encodable, Equatable {
        /// The line, or nil for an ordinary day.
        var line: String?
    }

    static func run(_ args: [String: Any], reader: StoreReader, now: Date = Date()) async -> String {
        CoreRead.json(Out(line: await line(args, reader: reader, now: now)))
    }

    static func line(_ args: [String: Any], reader: StoreReader, now: Date = Date()) async -> String? {
        func date(_ key: String) -> Date? { (args[key] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) } }
        // The strap warning card's tick (`nowSec`), so the line and the card read the strap on one clock.
        let now = date("nowSec") ?? now
        let facts = CoreStrap.linkFacts(args)
        let snapshot = await CoreTodaySnapshot.snapshot(reader: reader, day: nil,
                                                        hrvEpoch: (args["hrvEpoch"] as? NSNumber)?.doubleValue ?? 0,
                                                        recoveryEpoch: (args["recoveryEpoch"] as? NSNumber)?.doubleValue ?? 0,
                                                        now: now)
        var carried: (day: String, anchorDay: String)?
        if case .carried(_, let day, let anchor) = snapshot.charge { carried = (day, anchor) }
        let pending = await nightPending(reader: reader, fetching: args["fetching"] as? Bool ?? false, now: now)
        let name = (args["chargeName"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Charge"
        let restName = (args["restName"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Rest"
        // An empty ring speaks once the first-week line has gone, as on the iPhone.
        let firstWeekShown = !(await CoreHelp.firstWeek(reader: reader, now: now)["line"] ?? "").isEmpty
        let strap = await TodayStateLine.strapReading(store: reader.store, deviceId: ShadowSession.activeDeviceId,
                                                      facts: facts, now: now)
        return await TodayStateLineText.line(reader: reader, deviceId: ShadowSession.activeDeviceId, facts: facts,
                                             nightPending: pending, carried: carried,
                                             restCarried: snapshot.restCarriedDay,
                                             ringsEmpty: snapshot.emptyRings(firstWeekShown: firstWeekShown),
                                             strap: strap, chargeName: name, restName: restName, now: now)
    }

    /// Last night while it is still on the strap, by the coach's rule over the core's store.
    static func nightPending(reader: StoreReader, fetching: Bool, now: Date) async -> UnsettledNightReadout.Reading? {
        let nowTs = Int(now.timeIntervalSince1970)
        let latest = await reader.unionSleepSessions(from: nowTs - 2 * 86_400, to: nowTs + 3_600, limit: 50)
            .max { $0.endTs < $1.endTs }?.endTs
        let (deadline, confirmed) = await MainActor.run {
            (AICoachEngine.briefDeadlineSeconds, CoachBriefStamp.wakeConfirmed(today: LogicalDay.key(now)))
        }
        guard let wake = TodayStateLine.nightStillOnStrap(
            latestNightEndTs: latest, lastHrSampleTs: await reader.unionLatestHRSampleTs(), nowTs: nowTs,
            wakeConfirmed: confirmed, deadlineSeconds: deadline)
        else { return nil }
        return UnsettledNightReadout.reading(wakeTs: wake, fetching: fetching)
    }
}
