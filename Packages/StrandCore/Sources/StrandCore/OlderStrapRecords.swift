import Foundation
import WhoopProtocol
import WhoopStore

/// The question about records from before a strap was paired, and carrying the answer out. Both apps show the state
/// this returns and call the same three functions; only the card is theirs.
public enum OlderStrapRecords {
    public enum Phase: String, Codable, Sendable {
        /// Still coming in: nothing is asked before the numbers are final.
        case arriving
        /// Waiting for Keep or Delete, for as long as it takes.
        case ask
        /// Keep was said and is being carried out.
        case keeping
        /// Kept; what is left belongs to days that already held something.
        case leftOver
    }

    public struct Status: Codable, Equatable, Sendable, Identifiable {
        public let pairingId: Int64
        public let strapId: String
        public let phase: Phase
        /// Days with set-aside records that are still to be decided (in `leftOver`: that stayed out).
        public let days: Int
        public let firstTs: Int
        public let lastTs: Int
        public let pairedAt: Int
        /// Of `days`, how many Keep would leave out because they already hold something.
        public let occupiedDays: Int
        public var id: Int64 { pairingId }

        public init(pairingId: Int64, strapId: String, phase: Phase, days: Int, firstTs: Int, lastTs: Int,
                    pairedAt: Int, occupiedDays: Int) {
            self.pairingId = pairingId; self.strapId = strapId; self.phase = phase; self.days = days
            self.firstTs = firstTs; self.lastTs = lastTs; self.pairedAt = pairedAt; self.occupiedDays = occupiedDays
        }
    }

    public struct KeepResult: Codable, Equatable, Sendable {
        public var filledDays = 0
        public var skippedDays = 0
        public init(filledDays: Int = 0, skippedDays: Int = 0) {
            self.filledDays = filledDays; self.skippedDays = skippedDays
        }
    }

    /// After this long without another older record the question is asked even though nothing newer came: a strap
    /// that was put away right after pairing has handed over all it has.
    static let quietSeconds = 86_400

    /// Every pairing with something set aside, oldest first. Empty for everyone else.
    public static func status(store: WhoopStore, now: Date = Date(), calendar: Calendar = .current) async throws -> [Status] {
        var out: [Status] = []
        for pairing in try await store.strapPairingsWithWork() {
            let spans = try await store.heldStrapSpans(pairingId: pairing.id)
            let open = spans.filter { !$0.skipped }
            let shown = open.isEmpty ? spans : open
            guard let first = shown.map(\.firstTs).min(), let last = shown.map(\.lastTs).max() else { continue }
            let phase: Phase
            if open.isEmpty { phase = .leftOver }
            else if pairing.keepSince != nil { phase = .keeping }
            else if pairing.passedAt != nil
                || Int(now.timeIntervalSince1970) - (pairing.lastHeldAt ?? 0) >= quietSeconds { phase = .ask }
            else { phase = .arriving }
            let days = days(of: shown, pairedAt: pairing.pairedAt, calendar: calendar)
            var occupied = days.count
            if phase == .ask {
                occupied = 0
                for day in days where try await store.holdsData(from: day.from, to: day.askTo, day: day.askKey) { occupied += 1 }
            } else if phase != .leftOver { occupied = 0 }
            out.append(Status(pairingId: pairing.id, strapId: pairing.strapId, phase: phase, days: days.count,
                              firstTs: first, lastTs: last, pairedAt: pairing.pairedAt, occupiedDays: occupied))
        }
        return out
    }

    /// One local day with set-aside records. The day of the pairing counts only up to that moment: what came after is
    /// the wearer's and stays, and the night before it is one of the reasons to say Keep.
    struct Day: Equatable {
        let from: Int
        let to: Int
        let askTo: Int
        let askKey: String?
    }

    static func days(of spans: [HeldStrapSpan], pairedAt: Int, calendar: Calendar) -> [Day] {
        var out: [Day] = []
        for span in spans.sorted(by: { $0.bucket < $1.bucket }) {
            if let last = out.last, span.bucket < last.to { continue }
            let start = calendar.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(span.bucket)))
            guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { continue }
            let from = Int(start.timeIntervalSince1970), to = Int(calendar.startOfDay(for: end).timeIntervalSince1970)
            let parts = calendar.gregorianForDayKeys.dateComponents([.year, .month, .day], from: start)
            let key = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
            let isPairingDay = pairedAt < to
            out.append(Day(from: from, to: to, askTo: isPairingDay ? pairedAt : to, askKey: isPairingDay ? nil : key))
        }
        return out
    }

    /// Carry out Keep: every day that holds nothing is filled in, whole days only, oldest first, one transaction per
    /// day. A day that holds something is left alone and its records stay set aside. Also continues an interrupted
    /// one: a day that is in is no longer among the set-aside ones. Scoring the filled days is the caller's
    /// (`daysToScore`), since the pass runs with the app's own choices.
    ///
    /// `archiveUnreadable` receives the records of a filled day that no version of the decoder can read yet, before
    /// the day is moved; false leaves that day for another time. Nil where the host has archived them already.
    @discardableResult
    public static func keep(pairingId: Int64, store: WhoopStore, now: Date = Date(), calendar: Calendar = .current,
                            subLagInterp: Bool = false,
                            archiveUnreadable: (([[UInt8]], DeviceFamily) async -> Bool)? = nil) async throws -> KeepResult {
        try await gate.run {
            var result = KeepResult()
            guard let pairing = try await store.strapPairingsWithWork().first(where: { $0.id == pairingId }) else {
                return result
            }
            try await store.beginKeepingHeldRecords(pairingId: pairingId, now: Int(now.timeIntervalSince1970))
            let strapId = try await store.keptDayStrapId(pairing)
            let open = try await store.heldStrapSpans(pairingId: pairingId).filter { !$0.skipped }
            for day in days(of: open, pairedAt: pairing.pairedAt, calendar: calendar) {
                try Task.checkCancellation()
                if try await store.holdsData(from: day.from, to: day.askTo, day: day.askKey) {
                    try await store.skipHeldDay(pairingId: pairingId, from: day.from, to: day.to)
                    result.skippedDays += 1
                    continue
                }
                let records = try await store.heldStrapRecords(pairingId: pairingId, from: day.from, to: day.to)
                let decoded = await Task.detached(priority: .utility) {
                    decode(records, from: day.from, to: day.to, subLagInterp: subLagInterp)
                }.value
                if let archiveUnreadable {
                    for (family, frames) in decoded.unreadable where !frames.isEmpty {
                        guard await archiveUnreadable(frames, family) else { throw KeepError.archiveFailed }
                    }
                }
                try await store.keepHeldDay(pairingId: pairingId, from: day.from, to: day.to, streams: decoded.streams,
                                            strapId: strapId)
                result.filledDays += 1
            }
            try await store.endKeepingHeldRecords(pairingId: pairingId)
            scoreFailedAt.at = nil
            return result
        }
    }

    enum KeepError: Error { case archiveFailed }

    /// Carry out Delete: only what is set aside for this pairing, for good. The strap is sent nothing.
    public static func delete(pairingId: Int64, store: WhoopStore) async throws {
        try await gate.run { _ = try await store.deleteHeldRecords(pairingId: pairingId) }
    }

    /// Pairings whose Keep was said and not finished, for the host to continue at the next start.
    public static func unfinishedKeeps(store: WhoopStore) async throws -> [Int64] {
        try await store.strapPairingsWithWork().filter { $0.keepSince != nil }.map(\.id)
    }

    /// Filled days that no pass has scored yet: how many days back it has to reach, and what to note once it has.
    public struct ToScore: Codable, Equatable, Sendable {
        public let maxDays: Int
        public let pairings: [Int64: Int]
    }

    public static func toScore(store: WhoopStore, now: Date = Date(), calendar: Calendar = .current) async throws -> ToScore? {
        let open = try await store.strapPairingsWithWork().filter { $0.keepSince == nil }
        var pairings: [Int64: Int] = [:]
        for pairing in open { if let from = pairing.scoreFrom { pairings[pairing.id] = from } }
        guard let oldest = pairings.values.min() else { return nil }
        let start = calendar.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(oldest)))
        let days = calendar.dateComponents([.day], from: start, to: calendar.startOfDay(for: now)).day ?? 0
        // One more: the first filled day belongs to a window that starts the evening before.
        return ToScore(maxDays: max(21, days + 2), pairings: pairings)
    }

    public static func noteScored(_ scored: ToScore, store: WhoopStore) async throws {
        for (id, from) in scored.pairings { try await store.noteKeptDaysScored(pairingId: id, from: from) }
    }

    /// `toScore` for a host that asks every minute: nothing for an hour after a pass that did not get through, since
    /// one may reach back months. A finished Keep and a new start ask again at once.
    public static func scoreDue(store: WhoopStore, now: Date = Date()) async throws -> ToScore? {
        if let last = scoreFailedAt.at, abs(now.timeIntervalSince(last)) < 3600 { return nil }
        return try await toScore(store: store, now: now)
    }

    static let scoreFailedAt = Moment()

    final class Moment: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Date?
        var at: Date? {
            get { lock.withLock { value } }
            set { lock.withLock { value = newValue } }
        }
    }

    // MARK: decoding

    struct Decoded: Sendable {
        var streams: [Streams] = []
        var unreadable: [(DeviceFamily, [[UInt8]])] = []
    }

    /// The rows of one day, read with the clock each record arrived with. In portions, so a full day never has all of
    /// its parsed records in memory at once.
    static func decode(_ records: [HeldStrapRecords], from: Int, to: Int, subLagInterp: Bool,
                       portion: Int = 2_000) -> Decoded {
        struct Key: Hashable { let family: String; let device: Int; let wall: Int }
        // The same record can sit in two chunks the strap divided differently. Beats are numbered within a batch, so
        // a record read twice would count its beats twice.
        var seen = Set<[UInt8]>()
        var batches: [(key: Key, frames: [[UInt8]])] = []
        for group in records {
            let key = Key(family: group.family, device: group.deviceClockRef, wall: group.wallClockRef)
            let fresh = group.frames.filter { seen.insert($0).inserted }
            guard !fresh.isEmpty else { continue }
            if let last = batches.last, last.key == key, last.frames.count + fresh.count <= portion {
                batches[batches.count - 1].frames += fresh
            } else {
                batches.append((key, fresh))
            }
        }
        var out = Decoded()
        for batch in batches {
            let family = OlderStrapRecordRule.family(batch.key.family)
            var streams = extractHistoricalStreams(batch.frames.map { parseFrame($0, family: family) },
                                                   deviceClockRef: batch.key.device, wallClockRef: batch.key.wall,
                                                   family: family, subLagInterp: subLagInterp)
            // A beat is dated back from its record by the time it took, so the first record after midnight can date
            // one into the day before. That day may hold something already: whole days only.
            streams.rr.removeAll { $0.ts < from || $0.ts >= to }
            streams.ppgHr.removeAll { $0.ts < from || $0.ts >= to }
            out.streams.append(streams)
            let unreadable = rejectedHistoricalRecords(batch.frames, family: family)
            if !unreadable.isEmpty { out.unreadable.append((family, unreadable)) }
        }
        return out
    }

    /// One answer at a time: the Today card and the device card can both continue the same one.
    private static let gate = Gate()

    private actor Gate {
        private var last: Task<Void, Never>?
        func run<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) async throws -> T {
            let before = last
            let task = Task { () throws -> T in
                await before?.value
                return try await work()
            }
            last = Task { _ = try? await task.value }
            return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
        }
    }
}

extension DailyAnalysis {
    /// Runs `pass`, and takes the days a Keep filled in off the list only when it ran to its end and stored them.
    /// Otherwise they stay on it for a later pass. A pass dropped for a data delete needs no care here: the queue
    /// runs it again, with its window, before `pass` returns.
    @discardableResult
    public func scoringKeptOlderDays(store: WhoopStore, now: Date = Date(), _ pass: () async -> Void) async -> Bool {
        guard let due = try? await OlderStrapRecords.toScore(store: store, now: now),
              let oldest = due.pairings.values.min() else { await pass(); return false }
        let unfinishedBefore = unfinishedPasses
        // A day whose raw data cannot be read is scored from the rest once it failed this often, so it is only
        // waited for until then.
        let givenUp = Self.failedReads(host.storedString(Self.failedReadsKey)).filter { $0.value >= Self.maxFailedReads }
        await pass()
        let first = StoreReader.localDayKey(Date(timeIntervalSince1970: TimeInterval(oldest)))
        let owed = Self.owedDays(host.storedString(Self.owedDaysKey)).contains { $0 >= first && givenUp[$0] == nil }
        guard unfinishedPasses == unfinishedBefore, !owed,
              (try? await OlderStrapRecords.noteScored(due, store: store)) != nil else {
            OlderStrapRecords.scoreFailedAt.at = now
            return false
        }
        return true
    }
}
