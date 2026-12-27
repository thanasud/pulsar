import Foundation
import StrandCore

/// The undo bar's rule on Android (decision 7, 2026-12-17): how long the bar stands and whether a delete is
/// confirmed first, from the same `UndoDelete` iOS reads. Needs no store.
enum CoreUndoDelete {
    struct PolicyWire: Encodable { var confirm: Bool; var seconds: Double; var failureSeconds: Double }

    static func run(_ op: String, _ args: [String: Any]) -> String? {
        switch op {
        case "undo.policy":
            let kind = UndoDelete.Kind(rawValue: args["kind"] as? String ?? "") ?? .foodEntry
            let count = (args["count"] as? NSNumber)?.intValue ?? 1
            return CoreRead.json(PolicyWire(confirm: UndoDelete.needsConfirmation(kind, count: count),
                                            seconds: UndoDelete.duration(screenReader: args["screenReader"] as? Bool ?? false),
                                            failureSeconds: UndoDelete.failureSeconds))
        default:
            return nil
        }
    }
}
