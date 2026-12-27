import Foundation
import WhoopStore

// The store is the ledger of workouts up and activities down: `IntervalsICULinkLedger` forwarded to the
// `intervals_icu_link` table (`IntervalsICULinkStore.swift` in WhoopStore). Two names for one row stay on purpose:
// `IntervalsICULinkRow` is the store's typed row, `IntervalsICULedgerLink` the String-kinded view the two directions
// (and their in-memory test fakes) use, so StrandCore's directions do not depend on how the store spells a kind.
//
// Analysis migration required: no.

extension IntervalsICULedgerLink {
    /// The ledger view of a stored row.
    public init(_ row: IntervalsICULinkRow) {
        self.init(kind: row.kind.rawValue, localKey: row.localKey, remoteID: row.remoteID, day: row.day,
                  payloadHash: row.payloadHash, updatedAt: row.updatedAt)
    }
}

extension WhoopStore: IntervalsICULinkLedger {
    public func ledgerLink(kind: String, localKey: String) async throws -> IntervalsICULedgerLink? {
        try await intervalsICULink(kind: IntervalsICULinkKind(rawValue: kind), localKey: localKey)
            .map(IntervalsICULedgerLink.init)
    }

    public func ledgerLinks(kind: String) async throws -> [IntervalsICULedgerLink] {
        try await intervalsICULinks(kind: IntervalsICULinkKind(rawValue: kind)).map(IntervalsICULedgerLink.init)
    }

    public func recordLedgerLink(_ link: IntervalsICULedgerLink) async throws {
        try await upsertIntervalsICULink(kind: IntervalsICULinkKind(rawValue: link.kind), localKey: link.localKey,
                                         remoteID: link.remoteID, day: link.day, payloadHash: link.payloadHash,
                                         updatedAt: link.updatedAt)
    }
}
