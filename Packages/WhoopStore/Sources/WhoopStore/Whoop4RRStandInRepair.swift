import Foundation
import GRDB
import WhoopProtocol

/// What `repairWhoop4StandInBeats` found, for the log line of the rebuild.
public struct Whoop4RRStandInRepair: Equatable, Sendable {
    /// Rows whose raw v24 frame is still kept and shows the stand-in bit.
    public var markedFromFrames = 0
    /// Rows without a kept frame that the stored heart rate of the same second contradicts.
    public var markedFromRecords = 0
    /// Rows at a stand-in value that stay beats: nothing stored says otherwise.
    public var leftAsBeats = 0

    public init(markedFromFrames: Int = 0, markedFromRecords: Int = 0, leftAsBeats: Int = 0) {
        self.markedFromFrames = markedFromFrames
        self.markedFromRecords = markedFromRecords
        self.leftAsBeats = leftAsBeats
    }

    public var marked: Int { markedFromFrames + markedFromRecords }
}

/// The repair of WHOOP 4.0 stand-in intervals stored before the decoder left them out (AI-42,
/// DX23876/noop#134). A stored R-R row carries no flag, so the repair needs evidence beside the value:
///
/// 1. **The raw frame**, where research capture kept it (`rawBatch`): decoded again, its bit decides.
/// 2. **The same second's record.** A row is marked only when all of this holds:
///    - it came from the strap's history or carries no label (never a live or ring beat),
///    - the second has a row only the v24 layout (and its twin v12) writes (`respSample`),
///    - the heart rate the strap stored for that second contradicts the interval by at least a sixth: under
///      150 bpm for 333 ms, under 100 for 500 (the rule the 5/MG fill uses, #2371), over 30 for 2400,
///    - and on this very strap the value piles up: at least `minimumCount` such rows and `spikeRatio` times as many
///      as any value up to `neighbourMs` away. Real beats spread over neighbouring milliseconds, so a pile on one
///      exact limit is what the strap wrote, not what the heart did. A firmware without stand-ins has no pile
///      and loses nothing. The ratio and the count are this repair's own choice, not a published figure; on the
///      reporter's strap 500 ms outnumbered its fullest neighbour about 370 to 1.
///
/// Everything else stays a beat and is counted as such. A row is MARKED `tsSuspect = 1`, the flag every
/// scoring read already filters (#1073, #2371), never deleted or changed in value, so the mark can be undone.
extension WhoopStore {
    static let standInMinimumCount = 20
    static let standInSpikeRatio = 10
    static let standInNeighbourMs = 20
    /// One statement covers this many seconds, so no transaction holds the store for long.
    static let standInSliceSeconds = 14 * 86_400

    /// The stored heart rates that contradict each stand-in value.
    static let standInContradiction: [(valueMs: Int, sql: String)] = [
        (333, "h.bpm < 150"), (500, "h.bpm < 100"), (2400, "h.bpm > 30"),
    ]

    /// A history or unlabelled row in a second that holds a v24-layout record. `r` is `rrInterval`.
    private static let standInRowSQL = """
        r.deviceId = :d AND r.ts >= :from AND r.ts < :to
        AND (r.srcChannel = 8 OR (r.srcChannel IS NULL AND (r.transport IS NULL OR r.transport = 2)))
        AND r.tsSuspect IS NULL
        """
    private static func standInEvidenceSQL(_ contradiction: String) -> String {
        """
        EXISTS (SELECT 1 FROM hrSample h WHERE h.deviceId = r.deviceId AND h.ts = r.ts AND h.bpm > 0 AND \(contradiction))
        AND EXISTS (SELECT 1 FROM respSample p WHERE p.deviceId = r.deviceId AND p.ts = r.ts)
        """
    }

    /// Marks the stored stand-ins of every WHOOP 4.0 in the store. Safe to run again and to stop between slices.
    public func repairWhoop4StandInBeats() async throws -> Whoop4RRStandInRepair {
        var report = Whoop4RRStandInRepair()
        #if canImport(Compression)
        let kept = try await standInsFromKeptFrames()
        #else
        let kept = KeptFrameBeats()
        #endif
        for deviceId in try await rrDeviceIds() {
            try Task.checkCancellation()
            guard let span = try await standInSpan(deviceId: deviceId) else { continue }
            let standIns = kept.standIns[deviceId] ?? []
            let beats = (kept.beats[deviceId] ?? []).subtracting(standIns)
            report.markedFromFrames += try markFromFrames(deviceId: deviceId, standIns: standIns)
            let values = try await pilingValues(deviceId: deviceId, span: span)
            for from in stride(from: span.lowerBound, through: span.upperBound, by: Self.standInSliceSeconds) {
                try Task.checkCancellation()
                let to = from + Self.standInSliceSeconds
                report.markedFromRecords += try markFromRecords(deviceId: deviceId, from: from, to: to, values: values,
                                                                keeping: beats)
                report.leftAsBeats += try await standInCandidates(deviceId: deviceId, from: from, to: to)
            }
        }
        return report
    }

    /// Every device id with R-R rows, one key seek each (a DISTINCT would walk the whole table).
    private func rrDeviceIds() async throws -> [String] {
        try await asyncRead { db in
            var ids: [String] = []
            var last = ""
            while let next = try String.fetchOne(db, sql: "SELECT MIN(deviceId) FROM rrInterval WHERE deviceId > ?",
                                                 arguments: [last]) {
                ids.append(next)
                last = next
            }
            return ids
        }
    }

    /// First and last beat of a device that can hold v24 records at all, or nil: another brand, or no row of a
    /// kind only that layout writes.
    private func standInSpan(deviceId: String) async throws -> ClosedRange<Int>? {
        try await asyncRead { db in
            let brand = try String.fetchOne(db, sql: "SELECT brand FROM pairedDevice WHERE id = ?", arguments: [deviceId])
            if let brand, !brand.isEmpty, brand.lowercased() != "whoop" { return nil }
            guard try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM respSample WHERE deviceId = ?)",
                                    arguments: [deviceId]) == true,
                  let row = try Row.fetchOne(db, sql: "SELECT MIN(ts) AS a, MAX(ts) AS b FROM rrInterval WHERE deviceId = ?",
                                             arguments: [deviceId]),
                  let first: Int = row["a"], let last: Int = row["b"] else { return nil }
            return first...last
        }
    }

    /// The stand-in values that pile up on this strap, over the rows the heart rate contradicts.
    private func pilingValues(deviceId: String, span: ClosedRange<Int>) async throws -> [Int] {
        var counts: [Int: [Int: Int]] = [:]
        let n = Self.standInNeighbourMs
        for from in stride(from: span.lowerBound, through: span.upperBound, by: Self.standInSliceSeconds) {
            try Task.checkCancellation()
            for (value, contradiction) in Self.standInContradiction {
                let slice = try await asyncRead { db in
                    try Row.fetchAll(db, sql: """
                        SELECT r.rrMs AS ms, COUNT(*) AS n FROM rrInterval r
                        WHERE \(Self.standInRowSQL) AND r.rrMs BETWEEN :lo AND :hi
                        AND \(Self.standInEvidenceSQL(contradiction)) GROUP BY r.rrMs
                        """, arguments: ["d": deviceId, "from": from, "to": from + Self.standInSliceSeconds,
                                         "lo": value - n, "hi": value + n])
                        .map { (ms: $0["ms"] as Int, n: $0["n"] as Int) }
                }
                for row in slice { counts[value, default: [:]][row.ms, default: 0] += row.n }
            }
        }
        return Self.standInContradiction.map(\.valueMs).filter { Self.pilesUp($0, counts: counts[$0] ?? [:]) }
    }

    static func pilesUp(_ value: Int, counts: [Int: Int]) -> Bool {
        let own = counts[value] ?? 0
        let neighbour = counts.filter { $0.key != value }.values.max() ?? 0
        return own >= standInMinimumCount && own >= neighbour * standInSpikeRatio
    }

    private func markFromRecords(deviceId: String, from: Int, to: Int, values: [Int],
                                 keeping beats: Set<BeatKey>) throws -> Int {
        guard !values.isEmpty else { return 0 }
        let kept = beats.filter { $0.ts >= from && $0.ts < to }
        return try syncWrite { db in
            // A kept frame that shows a real beat outranks the inference, inside the same transaction.
            let protected = try kept.filter { key in
                try Bool.fetchOne(db, sql: """
                    SELECT EXISTS(SELECT 1 FROM rrInterval WHERE deviceId = ? AND ts = ? AND rrMs = ? AND tsSuspect IS NULL)
                    """, arguments: [deviceId, key.ts, key.rrMs]) == true
            }
            var marked = 0
            for (value, contradiction) in Self.standInContradiction where values.contains(value) {
                try db.execute(sql: """
                    UPDATE rrInterval AS r SET tsSuspect = 1
                    WHERE \(Self.standInRowSQL) AND r.rrMs = :v AND \(Self.standInEvidenceSQL(contradiction))
                    """, arguments: ["d": deviceId, "from": from, "to": to, "v": value])
                marked += db.changesCount
            }
            for key in protected {
                try db.execute(sql: """
                    UPDATE rrInterval SET tsSuspect = NULL WHERE deviceId = ? AND ts = ? AND rrMs = ? AND tsSuspect = 1
                    """, arguments: [deviceId, key.ts, key.rrMs])
                marked -= db.changesCount
            }
            return marked
        }
    }

    private func markFromFrames(deviceId: String, standIns: Set<BeatKey>) throws -> Int {
        guard !standIns.isEmpty else { return 0 }
        return try syncWrite { db in
            var marked = 0
            for key in standIns {
                try db.execute(sql: """
                    UPDATE rrInterval SET tsSuspect = 1 WHERE deviceId = ? AND ts = ? AND rrMs = ? AND tsSuspect IS NULL
                    AND (srcChannel = 8 OR (srcChannel IS NULL AND (transport IS NULL OR transport = 2)))
                    """, arguments: [deviceId, key.ts, key.rrMs])
                marked += db.changesCount
            }
            return marked
        }
    }

    /// Rows still read as beats that sit on a stand-in value.
    private func standInCandidates(deviceId: String, from: Int, to: Int) async throws -> Int {
        let values = Whoop4RRStandIn.valuesMs.map(String.init).joined(separator: ", ")
        return try await asyncRead { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM rrInterval r WHERE \(Self.standInRowSQL) AND r.rrMs IN (\(values))",
                             arguments: ["d": deviceId, "from": from, "to": to]) ?? 0
        }
    }

    struct BeatKey: Hashable { let ts: Int; let rrMs: Int }
    /// What kept v24 frames say about the stored rows at a stand-in value, by device.
    struct KeptFrameBeats { var standIns: [String: Set<BeatKey>] = [:]; var beats: [String: Set<BeatKey>] = [:] }

    #if canImport(Compression)
    /// Every kept v24 frame decoded again. A row was stored either on the frame's own second or spread back over the
    /// record (`RrBatchTimestamps`, #1118), depending on the build that stored it, so both are returned.
    private func standInsFromKeptFrames() async throws -> KeptFrameBeats {
        let batches = try await asyncRead { db in
            try Row.fetchAll(db, sql: """
                SELECT batchId, deviceId, deviceClockRef, wallClockRef FROM rawBatch ORDER BY capturedAt ASC
                """).map { (id: $0["batchId"] as String, deviceId: $0["deviceId"] as String,
                            device: $0["deviceClockRef"] as Int, wall: $0["wallClockRef"] as Int) }
        }
        var kept = KeptFrameBeats()
        for batch in batches {
            try Task.checkCancellation()
            // A blob that no longer opens tells nothing about its rows; they are judged like any other row.
            guard let frames = try? await rawFrames(batchId: batch.id) else { continue }
            for frame in frames where frame.count > Whoop4RRStandIn.flagOffset && frame[4] == 47 && frame[5] == 24 {
                let parsed = parseFrame(frame, family: .whoop4, collectFields: false)
                guard parsed.ok, parsed.parsed["hist_version"]?.intValue == 24 else { continue }
                let streams = extractHistoricalStreams([parsed], deviceClockRef: batch.device, wallClockRef: batch.wall,
                                                       family: .whoop4)
                let ownSecond = streams.hr.first?.ts ?? streams.gravity.first?.ts
                func keys(_ rows: [RRInterval]) -> [BeatKey] {
                    rows.filter { Whoop4RRStandIn.valuesMs.contains($0.rrMs) }.flatMap { row in
                        [BeatKey(ts: row.ts, rrMs: row.rrMs)] + (ownSecond.map { [BeatKey(ts: $0, rrMs: row.rrMs)] } ?? [])
                    }
                }
                kept.standIns[batch.deviceId, default: []].formUnion(keys(streams.rrStandIns.intervals))
                kept.beats[batch.deviceId, default: []].formUnion(keys(streams.rr))
            }
        }
        return kept
    }
    #endif
}
