import Foundation
import StrandCore

/// What a strap sync that brought nothing, or could not keep what it brought, says to the person wearing it. One text
/// for both phones: the iPhone and the Mac read it here, Android through `strap.syncProblem` (`CoreStrap`). The
/// decision which case applies stays where the sync ends (`BLEManager.exitBackfilling`, `WhoopBleClient`), and the
/// technical story goes to the strap log there.
///
/// Analysis migration required: no. Presentation only.
enum SyncProblemText {
    enum Problem: Equatable {
        /// The strap stopped answering before it handed over anything.
        case strapQuiet
        /// The strap's newest entry is dated ahead of today, so nothing was taken over (#324/#928).
        case clockAhead
        /// Nothing came and the strap's own newest entry is this old (#1683).
        case silentFor(days: Int)
        /// Nothing came and the strap says it holds no history at all, the sign of a stopped clock (#1754).
        case clockLost
        /// Nothing came and the strap's own clock was read back wrong (`StrapClockVerdict`).
        case clockWrong
        /// Nothing came although the strap goes on writing: not the clock, so no charging advice (#1754).
        case noMeasurements
        /// Entries came that NOOP cannot read yet; `lost` when some of them found no room to be kept.
        case unreadable(lost: Bool)
    }

    static func message(_ problem: Problem) -> String {
        switch problem {
        case .strapQuiet:
            return String(localized: "The last sync stopped early because the strap went quiet. NOOP tries again on its own.")
        case .clockAhead:
            return String(localized: "Your strap's clock is set to a day in the future, so NOOP did not take over its stored data. Charge the strap to 100%, restart it under Devices, then connect it again.")
        case .silentFor(let days):
            return String(localized: "The strap handed over no stored data. Its newest entry is about \(days) days old. If you have worn it since then, it has stopped saving. Charge it fully and connect it again. If that does not help, restart it under Devices.")
        case .clockLost:
            return String(localized: "The strap had no stored data to hand over. Usually that means its clock has lost the time. Charge it to 100%, then connect it again.")
        case .clockWrong:
            return clockWrongDetail
        case .noMeasurements:
            return String(localized: "The strap handed over no measured data. If this keeps happening, report the problem in Settings.")
        case .unreadable(let lost):
            return lost
                ? String(localized: "The strap sent entries NOOP can't read yet, and there was no room to keep all of them. Please report the problem in Settings.")
                : String(localized: "The strap sent entries NOOP can't read yet. They are kept on this device. Please report the problem in Settings.")
        }
    }

    /// The strap warning on Today and the sync line say the same about a wrong clock.
    static var clockWrongTitle: String { String(localized: "Your strap's clock is wrong") }
    static var clockWrongDetail: String {
        String(localized: "NOOP could not set it. Until the time is right, the strap only sends live heart rate and saves nothing for sleep, steps and recovery. Charge it to 100%, then connect it again.")
    }

    /// A finished sync that brought nothing, again and again. A clock known to be wrong is the reason; a dated
    /// silence says more than the other two; a clock known to be right is never called lost.
    static func emptySync(newestUnix: Int?, now: Int, noFlashCursor: Bool,
                          clock: StrapClockVerdict.Standing = .unknown) -> Problem {
        if clock == .wrong { return .clockWrong }
        if let newestUnix { return .silentFor(days: max(0, now - newestUnix) / 86_400) }
        return noFlashCursor && clock != .good ? .clockLost : .noMeasurements
    }

    /// The case Android names over the bridge; nil for a word nobody knows.
    static func problem(_ args: [String: Any], now: Int) -> Problem? {
        switch args["problem"] as? String {
        case "strapQuiet": return .strapQuiet
        case "clockAhead": return .clockAhead
        case "empty":
            return emptySync(newestUnix: (args["newestSec"] as? NSNumber)?.intValue, now: now,
                             noFlashCursor: args["noFlashCursor"] as? Bool ?? false,
                             clock: (args["clock"] as? String).flatMap(StrapClockVerdict.Standing.init(rawValue:)) ?? .unknown)
        default: return nil
        }
    }
}
