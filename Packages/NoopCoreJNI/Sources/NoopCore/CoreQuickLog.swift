import Foundation
import StrandCore
import WhoopStore

/// One tap away from the journal page on Android (`QuickLog`): what the Log widget and the plus sheet can log, the
/// write and its undo. The iPhone calls the same functions directly.
enum CoreQuickLog {
    struct UndoWire: Decodable { var change: JournalBook.WriteChange }

    static func run(_ op: String, args: [String: Any], json: String, reader: StoreReader) async -> String {
        func string(_ key: String) -> String? { args[key] as? String }
        func double(_ key: String) -> Double? { (args[key] as? NSNumber)?.doubleValue }
        func int(_ key: String) -> Int? { (args[key] as? NSNumber)?.intValue }
        let now = int("at").map { Date(timeIntervalSince1970: TimeInterval($0)) } ?? Date()
        switch op {
        case "journal.quickBoard":
            // `waterMl` only while water is tracked.
            let drink = int("waterMl").map { QuickLog.Water(ml: $0, name: String(localized: "Water")) }
            return CoreRead.json(await QuickLog.board(reader: reader, languageTag: string("lang") ?? "en", water: drink, now: now))
        case "journal.quickLog":
            // `token` is what the tapped tile carried; with `current` the tile's token now and when it was last logged,
            // a tap on an older drawing or a double tap is told apart from a new entry.
            guard let id = string("id"), let token = string("token") else { return #"{"error":"args"}"# }
            if let current = string("current"),
               !QuickLog.counts(token: token, current: current, loggedAt: int("loggedAt"), now: now) {
                return CoreRead.json(QuickLog.Receipt(logged: false, day: LogicalDay.key(now), at: Int(now.timeIntervalSince1970),
                                                      change: .init(added: [], replaced: [])))
            }
            do {
                return CoreRead.json(try await QuickLog.log(store: reader.store, id: id, token: token, amount: double("amount"),
                                                            unit: string("unit"), scale: int("scale"), at: now))
            } catch { return #"{"error":"write"}"# }
        case "journal.undo":
            guard let wire = try? JSONDecoder().decode(UndoWire.self, from: Data(json.utf8)) else { return #"{"error":"args"}"# }
            do { return CoreRead.json(["ok": try await JournalBook.undo(wire.change, store: reader.store)]) }
            catch { return #"{"error":"write"}"# }
        default: return #"{"error":"unknownOp"}"#
        }
    }
}
