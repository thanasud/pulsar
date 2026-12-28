import Foundation
import StrandCore
#if canImport(StrandDesign)
import StrandDesign
#endif

/// The words for `StrapHistoryAccess`. Twin of the Android `R.string.strap_access_*`; the Strap Health page reads them
/// here on both phones.
extension StrapHistoryAccess {
    var title: String? {
        switch self {
        case .locked: return String(localized: "Your strap is locked")
        case .heldBack: return String(localized: "Your strap sends no history")
        case .mayLock: return String(localized: "This firmware can lock your strap")
        case .open: return nil
        }
    }

    var detail: String? {
        switch self {
        case .heldBack:
            return String(localized: "Two offloads in a row brought no history. A strap whose clock was never set, or whose firmware holds the history back, does this. Live heart rate still works while your phone is near.")
        case .locked:
            #if canImport(StrandDesign)
            let effort = DomainTheme.effort.productName
            #else
            let effort = String(localized: "Effort")
            #endif
            return String(localized: "Its firmware keeps the stored data for the official app. Live heart rate, HRV and \(effort) still work while your phone is near, and Rhova finds your nights from them. Steps, skin temperature, blood oxygen and anything recorded while the phone was away are missing.")
        case .mayLock:
            return String(localized: "Firmware 50.43 and later can keep the stored data for the official app. Forge checks this in the first minutes after connecting.")
        case .open:
            return nil
        }
    }
}
