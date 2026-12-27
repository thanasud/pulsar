import Foundation
import StrandCore

/// "How accurate is Forge?" for Android (iOS `AccuracyView`): the same page the iPhone shows, worded by the shared
/// `AccuracyText` over the core's `AccuracyClaims`, in the wearer's language through `CoreLocalization`. No store and
/// no session: the page is a fixed table.
///
/// - `accuracy.page` `{}`: `{"title","intro","footer","sections":[{"id","title","note","rows":[{"id","title","text",
///   "basis":[…],"limit","link"}]}]}`.
///
/// Analysis migration required: no. Presentation only.
enum CoreAccuracy {
    static func run(_ op: String, _ args: [String: Any]) -> String? {
        switch op {
        case "accuracy.page": return CoreRead.json(AccuracyText.page())
        default: return nil
        }
    }
}
