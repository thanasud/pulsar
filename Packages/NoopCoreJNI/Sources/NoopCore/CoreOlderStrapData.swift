import Foundation
import StrandCore
import WhoopStore

/// Records from before a strap was paired, for Android: the question with its words, Keep, Delete and what an
/// interrupted Keep still has to do (`OlderStrapRecords`). The scoring of filled days is a pass with the app's own
/// choices, so Kotlin starts it when `older.toScore` says so; the pass itself notes them (`CoreAnalysis.run`).
enum CoreOlderStrapData {
    struct Question: Encodable {
        let id: Int64
        let phase: String
        let words: OlderStrapRecordsText.Words
    }

    private struct Answer: Encodable {
        let questions: [Question]
        let confirm: OlderStrapRecordsText.Confirm
        /// Keeps that were said and not finished, for the app to carry on.
        let unfinished: [Int64]
    }

    static func run(_ op: String, _ args: [String: Any]) async -> String? {
        guard let store = ShadowSession.storeAndPath?.store else { return #"{"error":"noStore"}"# }
        let id = (args["id"] as? NSNumber)?.int64Value
        switch op {
        case "older.status":
            guard let statuses = try? await OlderStrapRecords.status(store: store),
                  let unfinished = try? await OlderStrapRecords.unfinishedKeeps(store: store) else { return #"{"error":"readFailed"}"# }
            return CoreRead.json(Answer(questions: statuses.map {
                Question(id: $0.pairingId, phase: $0.phase.rawValue, words: OlderStrapRecordsText.words($0))
            }, confirm: .current, unfinished: unfinished))
        case "older.keep":
            guard let id else { return #"{"error":"invalid"}"# }
            // Records no decoder reads yet are in the app's own archive already: Kotlin puts them there before the ack.
            do {
                let result = try await OlderStrapRecords.keep(pairingId: id, store: store,
                                                              subLagInterp: args["subLagInterp"] as? Bool ?? false)
                return CoreRead.json(["text": OlderStrapRecordsText.kept(result)])
            } catch { return CoreRead.json(["error": "keepFailed", "text": OlderStrapRecordsText.keepFailed]) }
        case "older.delete":
            guard let id else { return #"{"error":"invalid"}"# }
            do {
                try await OlderStrapRecords.delete(pairingId: id, store: store)
                return CoreRead.json(["text": OlderStrapRecordsText.deleted])
            } catch { return CoreRead.json(["error": "deleteFailed", "text": OlderStrapRecordsText.deleteFailed]) }
        case "older.toScore":
            // Whether filled days wait for a pass over the whole history.
            let due = (try? await OlderStrapRecords.scoreDue(store: store)) != nil
            return CoreRead.json(["due": due])
        case "older.held":
            // Which of these frames (hex, from the app's archive of undecodable records) are set aside, for one question or
            // for any: the archive writes none of them back, and drops them when they are deleted. Answers with their places.
            let frames = (args["frames"] as? [String] ?? []).map(Self.bytes)
            do {
                let held = try await store.heldFrames(among: Set(frames.compactMap { $0 }), pairingId: id)
                return CoreRead.json(["held": frames.indices.filter { frames[$0].map(held.contains) ?? false }])
            } catch { return #"{"error":"readFailed"}"# }
        default:
            return nil
        }
    }

    private static func bytes(_ hex: String) -> [UInt8]? {
        let digits = Array(hex.utf8)
        guard digits.count % 2 == 0 else { return nil }
        func value(_ c: UInt8) -> UInt8? {
            switch c {
            case 48...57: return c - 48
            case 97...102: return c - 87
            case 65...70: return c - 55
            default: return nil
            }
        }
        var out: [UInt8] = []
        out.reserveCapacity(digits.count / 2)
        for i in stride(from: 0, to: digits.count, by: 2) {
            guard let high = value(digits[i]), let low = value(digits[i + 1]) else { return nil }
            out.append(high << 4 | low)
        }
        return out
    }
}
