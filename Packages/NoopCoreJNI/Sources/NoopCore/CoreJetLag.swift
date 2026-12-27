import Foundation
import StrandCore
import WhoopStore

/// The jet-lag plan for Android (Forge wave 2): the same detection, plan, card and one notification as the iPhone
/// (`JetLag`, `JetLagBook` in StrandCore), over the same store. The host passes its UTC offset and clock; the words
/// are the host's. The caffeine cut-off uses the caffeine log's own decay model (`CaffeineDecay`), compiled into this
/// library from the app. Analysis migration required: no.
enum CoreJetLag {
    struct Observed: Encodable {
        let detected: JetLag.Trip?
        /// True when the host may post the one notification for the detected trip now.
        let notify: Bool
    }

    struct Page: Encodable {
        let trip: JetLag.Trip?
        let plan: JetLag.Plan?
        /// The trip's shift from home in minutes, east ahead (`JetLag.Trip.shiftMinutes`), also when no plan is needed.
        let shiftMinutes: Int?
        /// The device's UTC offset in minutes the host passed, for the entry form's starting point.
        let deviceOffsetMinutes: Int
    }

    /// The caffeine model's lead before bedtime, in minutes.
    static var caffeineLeadMinutes: Int { Int((CaffeineDecay.cutoffLeadHours() * 60).rounded()) }

    static func run(_ op: String, args: [String: Any], store: WhoopStore, reader: StoreReader) async -> String? {
        let book = JetLagBook(store: store)
        let now = (args["now"] as? Int) ?? Int(Date().timeIntervalSince1970)
        let today = (args["today"] as? String) ?? StoreReader.localDayKey(Date(timeIntervalSince1970: TimeInterval(now)))
        let offset = (args["offsetMinutes"] as? Int) ?? TimeZone.current.secondsFromGMT() / 60
        switch op {
        case "jetlag.observe":
            // One look at the zone; `background` true when no screen of the app is in front, so a notification is
            // the only way to say it.
            let detected = await book.observe(deviceOffsetMinutes: offset, today: today, now: now)
            var notify = false
            if let trip = detected, (args["background"] as? Bool) == true {
                notify = await book.mayNotify(trip, today: today, now: now)
            }
            return CoreRead.json(Observed(detected: detected, notify: notify))
        case "jetlag.card":
            return CoreRead.json(await book.card(reader: reader, today: today, now: now,
                                                 caffeineLeadMinutes: caffeineLeadMinutes))
        case "jetlag.page":
            let state = await book.state()
            let plan = await book.plan(reader: reader, now: now, caffeineLeadMinutes: caffeineLeadMinutes)
            return CoreRead.json(Page(trip: state.trip, plan: plan, shiftMinutes: state.trip?.shiftMinutes,
                                       deviceOffsetMinutes: offset))
        case "jetlag.planTrip":
            guard let destination = args["destinationOffsetMinutes"] as? Int, let start = args["startDay"] as? String else {
                return #"{"ok":false}"#
            }
            let home = (args["homeOffsetMinutes"] as? Int) ?? offset
            await book.planTrip(homeOffsetMinutes: home, destinationOffsetMinutes: destination, startDay: start, now: now)
            return #"{"ok":true}"#
        case "jetlag.decline":
            await book.decline(now: now)
            return #"{"ok":true}"#
        case "jetlag.remove":
            await book.removeTrip()
            return #"{"ok":true}"#
        case "jetlag.opened":
            // The card's "See the plan": the wearer acted on it.
            guard let trip = await book.state().trip else { return #"{"ok":false}"# }
            await ConversationLedger.Book(store: store).acted(JetLag.cardID(trip), now: now)
            return #"{"ok":true}"#
        default:
            return nil
        }
    }
}
