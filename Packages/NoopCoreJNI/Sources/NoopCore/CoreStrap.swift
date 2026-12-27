import Foundation
import StrandCore

/// Whether the strap's data arrives, for Android: the expiring handshake switch-off (`HelloRetrySchedule`) and the
/// warning Today shows (`StrapSyncHealth`). The BLE layer supplies what only it knows; the store supplies when the
/// strap last delivered history and anything at all. Times cross the bridge as unix seconds.
enum CoreStrap {
    struct Warning: Encodable, Equatable {
        let kind: String
        let cause: String
        let sinceSec: Int?
        let urgent: Bool
        /// The shared words for a cause whose text lives in the core; nil where Android has its own.
        var title: String?
        var detail: String?
    }

    static func wire(_ warning: StrapSyncWarning?) -> String {
        guard let warning else { return "null" }
        let words: (title: String, detail: String)?
        switch warning.cause {
        case .clockWrong: words = (SyncProblemText.clockWrongTitle, SyncProblemText.clockWrongDetail)
        case .linkDrops: words = (StrapSyncWarningText.linkDropsTitle, StrapSyncWarningText.linkDropsDetail)
        default: words = nil
        }
        return CoreRead.json(Warning(kind: warning.kind.rawValue, cause: warning.cause.rawValue,
                                     sinceSec: warning.since.map { Int($0.timeIntervalSince1970) },
                                     urgent: warning.urgent,
                                     title: words?.title, detail: words?.detail))
    }

    /// The strap's link facts as Kotlin's `strapLinkFactsJson()` sends them: one parser for the warning card and
    /// Today's state line, so the two readouts of the strap stand on the same facts.
    static func linkFacts(_ args: [String: Any]) -> StrapLinkFacts {
        StrapLinkFacts(hasStrap: args["hasStrap"] as? Bool ?? false,
                       connected: args["connected"] as? Bool ?? false,
                       connectedSince: date(args["connectedSinceSec"]),
                       handshakeOff: args["handshakeOff"] as? Bool ?? false,
                       pairingRefused: args["pairingRefused"] as? Bool ?? false,
                       historyAccess: (args["historyAccess"] as? String)
                           .flatMap(StrapHistoryAccess.init(rawValue:)) ?? .open,
                       radio: (args["radio"] as? String).flatMap(StrapRadioState.init(rawValue:)) ?? .unknown,
                       clock: StrapClockVerdict(stored: args["clock"] as? String),
                       // Pairs of unix seconds, start and end.
                       earlierLinks: (args["earlierLinks"] as? [[NSNumber]] ?? []).compactMap {
                           guard $0.count == 2, let start = date($0[0]), let end = date($0[1]) else { return nil }
                           return StrapLink(start: start, end: end)
                       })
    }

    static func date(_ value: Any?) -> Date? {
        (value as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
    }

    /// What Android gets back from one step of the clock exchange.
    struct ClockStep: Codable, Equatable {
        /// The exchange after the step, to be handed back with the next one. Not for reading.
        let exchange: String
        let output: StrapClockExchange.Output
        let wakeAt: Double?
        /// Only for `due`.
        let gate: StrapClockExchange.OffloadGate?
        /// `StrapClockVerdict.stored`, for the preferences and `linkFacts`.
        let verdict: String
        let standing: StrapClockVerdict.Standing
    }

    /// `strap.clock`: one step of `StrapClockExchange` for Android, which keeps the exchange as text between two steps
    /// and only transports. Pure, so `CoreCall` answers it without the settings snapshot. nil for an unknown event.
    static func clockStep(_ args: [String: Any]) -> String? {
        func number(_ key: String) -> NSNumber? { args[key] as? NSNumber }
        var exchange = (args["exchange"] as? String)
            .flatMap { try? JSONDecoder().decode(StrapClockExchange.self, from: Data($0.utf8)) }
            ?? StrapClockExchange(last: StrapClockVerdict(stored: args["last"] as? String))
        let now = number("now")?.doubleValue ?? Date().timeIntervalSince1970
        var output = StrapClockExchange.Output()
        var gate: StrapClockExchange.OffloadGate?
        switch args["event"] as? String {
        case "begin":
            output = exchange.begin(leadIn: (args["leadIn"] as? [NSNumber] ?? []).map(\.uint8Value), now: now)
        case "tick": output = exchange.tick(now: now)
        case "reply":
            guard let command = number("command")?.uint8Value else { return nil }
            output = exchange.reply(command: command, number: number("number")?.intValue,
                                    clock: number("clock")?.intValue, now: now)
        case "live":
            guard let time = number("time")?.intValue else { return nil }
            output = exchange.liveTime(time, now: now)
        case "newest":
            guard let time = number("time")?.intValue else { return nil }
            output = exchange.newestRecord(time, now: now)
        case "due": gate = exchange.offloadDue()
        default: return nil
        }
        return CoreRead.json(ClockStep(exchange: CoreRead.json(exchange), output: output, wakeAt: exchange.wakeAt,
                                       gate: gate, verdict: exchange.verdict.stored, standing: exchange.verdict.standing))
    }

    static func run(_ op: String, _ args: [String: Any]) async -> String? {
        let now = date(args["nowSec"]) ?? Date()
        switch op {
        case "strap.helloRetryDue":
            let due = HelloRetrySchedule.isDue(latchedAt: date(args["latchedAtSec"]),
                                               retries: (args["retries"] as? NSNumber)?.intValue ?? 0, now: now)
            return due ? "true" : "false"
        case "strap.syncHealth":
            let facts = linkFacts(args)
            guard let (store, _) = ShadowSession.storeAndPath else { return "null" }
            // The reading Today's state line reads too (`TodayStateLine.strapReading`): Android passes both the same
            // `nowSec`, so the card and "No data from your strap since" stand on one clock.
            return wire(await TodayStateLine.strapReading(store: store, deviceId: ShadowSession.activeDeviceId,
                                                          facts: facts, now: now).warning)
        case "strap.health":
            // The Strap Health page (`StrapHealthPage`): the link facts, the battery page's own arguments and the alarm's
            // wake time for the usual sleep window, all on one `nowSec`.
            guard let reader = ShadowSession.reader else { return "null" }
            let host = (args["host"] as? String).flatMap(StrapRadioText.Host.init(rawValue:)) ?? .current
            // The demo build has a history but no strap (`StrapHealthDemo`), as the iPhone's demo data.
            let demo = args["demo"] as? Bool ?? false
            let battery = demo ? StrapHealthDemo.battery(now)
                : CoreStrapBattery.status(args.merging(["now": now.timeIntervalSince1970]) { $1 })
            let window = await SleepWindowRead.current(
                reader: reader, now: Int(now.timeIntervalSince1970),
                alarmWakeMinute: (args["alarmWakeMinute"] as? NSNumber)?.intValue,
                sleepNeedMinutes: (args["sleepNeedMinutes"] as? NSNumber)?.intValue)
            var reading = await StrapHealth.read(reader: reader, facts: demo ? StrapHealthDemo.facts(now) : linkFacts(args),
                                                 battery: battery, window: window, now: now)
            if demo { reading = StrapHealthDemo.reading(kind: args["demoKind"] as? String, now: now) }
            return CoreRead.json(StrapHealthText.page(reading, now: now, host: host))
        case "strap.radioText":
            // The iPhone's words for the same state (`StrapRadioText`); null when there is nothing to say.
            guard let radio = (args["radio"] as? String).flatMap(StrapRadioState.init(rawValue:)),
                  let host = (args["host"] as? String).flatMap(StrapRadioText.Host.init(rawValue:)),
                  let words = StrapRadioText.words(radio, host: host) else { return "null" }
            return CoreRead.json(words)
        case "strap.syncProblem":
            // The iPhone's words for a sync that brought nothing (`SyncProblemText`); null for an unknown case.
            guard let problem = SyncProblemText.problem(args, now: Int(now.timeIntervalSince1970)) else { return "null" }
            return CoreRead.json(["text": SyncProblemText.message(problem)])
        case "strap.historyAccess":
            // `StrapHistoryAccess`: one resolver for the pairing step, the Devices card and Today.
            return StrapHistoryAccess.assess(isWhoop5: args["isWhoop5"] as? Bool ?? false,
                                             lockState: args["lockState"] as? String,
                                             historyEmpty: args["historyEmpty"] as? Bool ?? false,
                                             firmware: args["firmware"] as? String).rawValue
        default:
            return nil
        }
    }
}
