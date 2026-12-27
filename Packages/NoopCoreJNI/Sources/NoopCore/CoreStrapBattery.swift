import Foundation
import StrandAnalytics

// Analysis migration required: no. A readout of values the app already stores; no derived value changes.

/// The one strap battery status on Android (iOS `StrapBatteryStatusReader` and `StrapBatteryCopy`): the battery page,
/// the strap settings' pill and the strap row at the head of Settings all resolve it here, through
/// `StrapBatteryStatus.resolve`, so none of them can claim a level the others do not. The host hands in the live
/// link, the newest stored reading and its clock; a clock time stands in the words as `time` and a day as `day`,
/// for the host to format from `readAt`.
enum CoreStrapBattery {
    static let time = "\u{1}"
    static let day = "\u{2}"

    struct Output: Encodable {
        let active: Bool
        let link: String
        let percent: Double?
        let readAt: Int?
        let isLive: Bool
        let charging: Bool
        /// "critical", "warning" or "positive": the level's band (`StrapBatteryDisplayState.tone`); nil without one.
        let tone: String?
        let linkText: String
        let wristText: String?
        /// The page's line under the ring: charging, or when the level was read.
        let headline: String?
        let runtime: String?
        /// The compact row: the level while live, otherwise the link and the last level with its stamp.
        let summary: String
        /// The strap settings' pill; nil without a level.
        let pill: String?
        let messageTitle: String?
        let messageDetail: String?
        /// The page's one action: "refresh", "searching" or "search"; nil while the strap is not the active device.
        let action: String?
        let actionTitle: String?
        let actionNote: String?
        let title: String
        let subtitle: String
        let accessibility: String
    }

    static func run(_ args: [String: Any]) -> Output {
        output(status(args), hoursLeft: (args["hoursLeft"] as? NSNumber)?.doubleValue)
    }

    /// The status from the host's link and stored reading, for this page and for Strap Health (`strap.health`).
    static func status(_ args: [String: Any]) -> StrapBatteryStatus {
        let connected = args["connected"] as? Bool ?? false
        let link: StrapBatteryStatus.Link = connected ? .connected : (args["searching"] as? Bool ?? false) ? .searching : .notConnected
        let stored = (args["stored"] as? [String: Any]).flatMap { s -> StrapBatteryStatus.Reading? in
            guard let p = (s["percent"] as? NSNumber)?.doubleValue, let t = (s["readAt"] as? NSNumber)?.intValue else { return nil }
            return StrapBatteryStatus.Reading(percent: p, readAt: t)
        }
        let now = (args["now"] as? NSNumber)?.intValue ?? Int(Date().timeIntervalSince1970)
        return StrapBatteryStatus.resolve(
            strapIsActive: args["active"] as? Bool ?? false, link: link,
            livePercent: (args["livePercent"] as? NSNumber)?.doubleValue,
            liveReadAt: (args["liveReadAt"] as? NSNumber)?.intValue,
            liveCharging: args["liveCharging"] as? Bool,
            stored: stored, wristThisLink: args["wrist"] as? Bool,
            now: now, calendar: .current)
    }

    static func output(_ status: StrapBatteryStatus, hoursLeft: Double?) -> Output {
        let linkText = Self.linkText(status.link)
        let whole = status.percent.map { Int64($0.rounded()) }
        let read = readText(status)
        let headline: String? = status.percent == nil ? nil
            : status.charging ? String(localized: "Charging") : (read ?? String(localized: "Time of reading not known"))
        var runtime: String?
        if status.isLive, !status.charging, let hours = hoursLeft, hours.isFinite, hours > 0 {
            runtime = hours < 48
                ? String(format: String(localized: "About %lld hours remaining"), Int64(hours.rounded()))
                : String(format: String(localized: "About %lld days remaining"), Int64((hours / 24).rounded()))
        }
        var summary = linkText
        var pill: String?
        if status.strapIsActive, let whole {
            let level = "\(whole)%"
            if status.isLive {
                summary = level
                pill = status.charging ? String(format: String(localized: "Battery %lld%% · Charging"), whole)
                    : String(format: String(localized: "Battery %lld%%"), whole)
            } else if let stamp = readStamp(status) {
                summary = String(format: String(localized: "%1$@ · last %2$@, %3$@"), linkText, level, stamp)
                pill = String(format: String(localized: "Battery %lld%% · %@"), whole, stamp)
            } else {
                summary = String(format: String(localized: "%1$@ · last %2$@"), linkText, level)
                pill = String(format: String(localized: "Battery %lld%%"), whole)
            }
        }
        var messageTitle: String?, messageDetail: String?
        if !status.strapIsActive {
            messageTitle = String(localized: "Your strap is not the active device")
            messageDetail = String(localized: "Another device is in use right now, so there is no strap level to show here.")
        } else if status.percent == nil {
            messageTitle = String(localized: "No battery reading yet")
            messageDetail = status.link == .connected
                ? String(localized: "The strap has not reported its level on this connection yet. It usually does within a few minutes.")
                : String(localized: "Your strap reports its level once it connects. Keep it close to this phone.")
        }
        var action: String?, actionTitle: String?, actionNote: String?
        if status.strapIsActive {
            switch status.link {
            case .connected:
                action = "refresh"; actionTitle = String(localized: "Refresh battery")
            case .searching:
                action = "searching"; actionTitle = String(localized: "Searching for your strap")
                actionNote = String(localized: "Keep the strap close to this phone. The level updates as soon as it connects.")
            case .notConnected:
                action = "search"
                actionTitle = status.percent == nil ? String(localized: "Connect your strap") : String(localized: "Search again")
            }
        }
        let wristText = status.onWrist.map { $0 ? String(localized: "On wrist") : String(localized: "Off wrist") }
        var parts: [String] = []
        if !status.strapIsActive {
            parts = [String(localized: "Your strap is not the active device")]
        } else {
            if let whole {
                parts.append(String(format: String(localized: "Strap battery %lld percent"), whole))
                if let headline { parts.append(headline) }
                if let runtime { parts.append(runtime) }
            } else {
                parts.append(String(localized: "No battery reading yet"))
            }
            parts.append(linkText)
            if let wristText { parts.append(wristText) }
        }
        var tone: String?
        if status.strapIsActive, let pct = status.percent {
            tone = pct < 15 ? "critical" : pct < 35 ? "warning" : "positive"
        }
        let linkName: String
        switch status.link {
        case .connected: linkName = "connected"
        case .searching: linkName = "searching"
        case .notConnected: linkName = "notConnected"
        }
        return Output(active: status.strapIsActive, link: linkName, percent: status.percent, readAt: status.readAt,
                      isLive: status.isLive, charging: status.charging, tone: tone, linkText: linkText,
                      wristText: wristText, headline: headline, runtime: runtime, summary: summary, pill: pill,
                      messageTitle: messageTitle, messageDetail: messageDetail, action: action,
                      actionTitle: actionTitle, actionNote: actionNote,
                      title: String(localized: "Strap battery"),
                      subtitle: String(localized: "The last level your strap reported, and when."),
                      accessibility: parts.joined(separator: ", "))
    }

    static func linkText(_ link: StrapBatteryStatus.Link) -> String {
        switch link {
        case .connected: return String(localized: "Connected")
        case .searching: return String(localized: "Searching")
        case .notConnected: return String(localized: "Not connected")
        }
    }

    /// iOS `StrapBatteryCopy.readText`, with the clock time and the day left to the host.
    static func readText(_ status: StrapBatteryStatus) -> String? {
        guard status.readAt != nil, let age = status.age else { return nil }
        switch age {
        case .justNow: return String(localized: "Read just now")
        case .today: return String(format: String(localized: "Read at %@"), time)
        case .yesterday: return String(format: String(localized: "Read yesterday at %@"), time)
        case .earlier: return String(format: String(localized: "Read on %1$@ at %2$@"), day, time)
        }
    }

    /// iOS `StrapBatteryCopy.readStamp`: nil for a reading from just now.
    static func readStamp(_ status: StrapBatteryStatus) -> String? {
        guard status.readAt != nil, let age = status.age else { return nil }
        switch age {
        case .justNow: return nil
        case .today: return time
        case .yesterday: return String(localized: "yesterday")
        case .earlier: return day
        }
    }
}
