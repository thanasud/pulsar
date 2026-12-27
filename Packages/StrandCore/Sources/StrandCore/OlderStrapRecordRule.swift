import Foundation
import WhoopProtocol
import WhoopStore

/// Which records of a history chunk are older than the pairing of the strap they come from.
///
/// Decided by the record's own time alone, resolved exactly as the extractor resolves it. The rule never guesses:
/// - A record dated before the pairing is set aside.
/// - One dated at or after it goes the ordinary way.
/// - One whose time is not possible (a strap with a wrong clock) goes the ordinary way too, where it is dropped and
///   named in the strap log as before.
/// - A history record whose time cannot be read lies in the chunk between dated ones and goes with its neighbour. In
///   a chunk without a single dated record everything goes the ordinary way.
public enum OlderStrapRecordRule {
    public struct Split: Sendable {
        /// Per quarter of an hour, oldest first.
        public var older: [HeldStrapRecords] = []
        /// Indices of the frames that go the ordinary way, in order.
        public var rest: [Int] = []
        /// Whether a record dated at or after the pairing is among them: the strap has got past it.
        public var reachedPairing = false
    }

    public static func split(frames: [[UInt8]], parsed: [ParsedFrame], clock: HistoricalRecordClock,
                             family: DeviceFamily, pairedAt: Int) -> Split {
        let times = zip(parsed, frames).map { clock.time(of: $0, raw: $1, family: family) }
        // What an unreadable record goes with: the last dated one before it, else the first one after.
        var neighbour: Int?
        for case .at(let ts) in times { neighbour = ts; break }

        var split = Split()
        var groups: [Int: (first: Int, last: Int, frames: [[UInt8]])] = [:]
        for (index, time) in times.enumerated() {
            let ts: Int?
            switch time {
            case .at(let own): neighbour = own; ts = own
            case .unreadable: ts = neighbour
            case .implausible, .none: ts = nil
            }
            guard let ts, ts < pairedAt else {
                if case .at = time { split.reachedPairing = true }
                split.rest.append(index)
                continue
            }
            let bucket = HeldStrapRecords.bucket(of: ts)
            var group = groups[bucket] ?? (ts, ts, [])
            group.first = min(group.first, ts)
            group.last = max(group.last, ts)
            group.frames.append(frames[index])
            groups[bucket] = group
        }
        split.older = groups.sorted { $0.key < $1.key }.map { _, group in
            HeldStrapRecords(firstTs: group.first, lastTs: group.last, family: family == .whoop5 ? "whoop5" : "whoop4",
                             deviceClockRef: clock.deviceClockRef, wallClockRef: clock.wallClockRef, frames: group.frames)
        }
        return split
    }

    static func family(_ name: String) -> DeviceFamily { name == "whoop5" ? .whoop5 : .whoop4 }

    /// The one line about it in the strap log: counts and dates.
    static func logLine(spans: [HeldStrapSpan], pairedAt: Int, complete: Bool) -> String? {
        let open = spans.filter { !$0.skipped }
        guard let first = open.map(\.firstTs).min(), let last = open.map(\.lastTs).max() else { return nil }
        let records = open.reduce(0) { $0 + $1.records }
        return "Older strap records: \(records) set aside, dated \(BadClockDiagnostics.isoDay(first)) to "  // i18n: ignore strap log
            + "\(BadClockDiagnostics.isoDay(last)), before the strap was paired on \(BadClockDiagnostics.isoDay(pairedAt)); "
            + (complete ? "the strap has got past that day" : "more may follow") + ". Not scored, waiting for an answer."
    }
}

/// What the Backfiller asks of a store that keeps older records apart. A store without it (the test spies) has no
/// pairings, and every record goes the ordinary way.
public protocol OlderStrapRecordStoring: AnyObject {
    func strapPairing(strapId: String) async throws -> StrapPairing?
    @discardableResult
    func holdOlderStrapRecords(_ groups: [HeldStrapRecords], pairingId: Int64, now: Int) async throws -> Int
    func noteStrapPairingPassed(_ pairingId: Int64, now: Int) async throws
    func heldStrapSpans(pairingId: Int64) async throws -> [HeldStrapSpan]
}

extension WhoopStore: OlderStrapRecordStoring {}
