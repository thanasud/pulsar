import Foundation

/// Whether a connected WHOOP 5.0/MG gives its stored history to NOOP, from what the strap itself said.
///
/// Three facts, strongest first: the lock state in the strap's revision-3 hello (`HelloLockState`), an
/// offload that answered but banked nothing twice in a row, and the firmware version. The version alone
/// proves nothing (a strap freed with a lock bypass reports a stock-looking version), so it only raises
/// a caution before the stronger facts arrive. One resolver for every screen that states it, so the
/// pairing step, the Devices card and Today can never disagree.
public enum StrapHistoryAccess: String, Equatable, Sendable {
    /// The strap says it is locked: history and some sensor streams stay on the strap.
    case locked = "locked"
    /// The strap answered offloads but sent no history, twice in a row.
    case heldBack = "held_back"
    /// The firmware is one that can lock and the strap has not said yet.
    case mayLock = "may_lock"
    /// Nothing to warn about: unlocked, an older firmware, or not a 5/MG.
    case open = "open"

    /// Firmware 50.43 and later can hold the history back.
    static func firmwareCanLock(_ version: String?) -> Bool {
        guard let parts = version?.split(separator: ".").compactMap({ Int($0) }), parts.count >= 2 else { return false }
        return parts[0] == 50 && parts[1] >= 43
    }

    /// - Parameters:
    ///   - lockState: the decoded hello lock state ("locked", "unlocked", "not_initialised"), nil when none.
    ///   - historyEmpty: the empty-offload streak crossed its threshold.
    ///   - firmware: the strap's firmware version, nil when not yet read.
    public static func assess(isWhoop5: Bool, lockState: String?, historyEmpty: Bool, firmware: String?) -> StrapHistoryAccess {
        guard isWhoop5 else { return .open }
        switch lockState {
        case "locked": return .locked
        case "unlocked": return historyEmpty ? .heldBack : .open
        default: break
        }
        if historyEmpty { return .heldBack }
        return firmwareCanLock(firmware) ? .mayLock : .open
    }

    /// The public page that explains the firmware and what can be done about it.
    public static let helpURL = URL(string: "https://dx23876.github.io/forge/firmware/")!
}
