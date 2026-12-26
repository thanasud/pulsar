#if os(iOS)
import Foundation
import WhoopStore

/// One line above Add. A deletion keeps the entries so Undo can save them again, and the photo ids until the line goes.
struct FoodActionNotice: Equatable {
    let id: UUID
    var text: String
    var canUndo: Bool
    var undoEntries: [FoodLogEntry]
    var photoIds: [String]
}
#endif
