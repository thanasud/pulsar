import XCTest
import GRDB
import WhoopProtocol
import WhoopStore
import StrandAnalytics
@testable import StrandCore

/// Records from before a strap was paired: set aside before their chunk is acknowledged, out of every reader's sight,
/// and moved or removed only by the wearer's answer. Synthetic frames only.
@MainActor
final class OlderStrapRecordsTests: XCTestCase {
    private let strap = WhoopRowFold.canonicalId
    /// 2026-06-10 00:00 UTC, and the strap is paired at 10:00 that day.
    private let pairingDay = 1_781_049_600
    private var pairedAt: Int { pairingDay + 10 * 3600 }
    private let dayLength = 86_400
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c
    }()
    private var now: Date { Date(timeIntervalSince1970: TimeInterval(pairedAt + 3600)) }

    private func day(_ back: Int) -> Int { pairingDay - back * dayLength }

    private func record(_ ts: Int, hr: UInt8 = 60) -> [UInt8] { syntheticV24Frame(unix: ts, hr: hr, rr: [1000]) }

    /// A history record whose checksum is wrong, so nothing of it can be read.
    private func damaged(_ ts: Int) -> [UInt8] {
        var frame = record(ts)
        frame[frame.count - 1] ^= 0xff
        return frame
    }

    private func historyEnd(trim: UInt32) -> [UInt8] {
        func le32(_ v: UInt32) -> [UInt8] { (0..<4).map { UInt8((v >> (8 * UInt32($0))) & 0xff) } }
        return frameFromPayload(le32(1_781_000_000) + [0, 0] + le32(0) + le32(trim), type: 49, seq: 0, cmd: 2)
    }

    private func paired(_ store: WhoopStore, _ peripheral: String = "AA:01", at: Int? = nil) async throws -> StrapPairing {
        _ = try WhoopRowFold.takeOver(writer: store.registryWriter, peripheralId: peripheral, model: "4.0",
                                      nickname: nil, makeActive: true)
        try await store.registryWriter.write { [pairedAt] db in
            try db.execute(sql: "UPDATE strapPairing SET pairedAt = ? WHERE peripheralId = ?",
                           arguments: [at ?? pairedAt, peripheral])
        }
        let pairing = try await store.strapPairing(strapId: strap)
        return try XCTUnwrap(pairing)
    }

    private final class Log { var acked: [UInt32] = []; var lines: [String] = [] }

    private func backfiller(_ store: any BackfillStoreWriting) -> (Backfiller, Log) {
        let log = Log()
        let b = Backfiller(store: store, deviceId: strap, ackTrim: { trim, _ in log.acked.append(trim) },
                           log: { log.lines.append($0) })
        b.begin(family: .whoop4)
        return (b, log)
    }

    private func send(_ b: Backfiller, _ frames: [[UInt8]], trim: UInt32) async {
        for frame in frames { await b.ingest(frame) }
        await b.ingest(historyEnd(trim: trim))
    }

    /// The end of a chunk as a WHOOP 5.0 or MG frames it.
    private func historyEnd5(trim: UInt32) -> [UInt8] {
        func le32(_ v: UInt32) -> [UInt8] { (0..<4).map { UInt8((v >> (8 * UInt32($0))) & 0xff) } }
        return puffinCommandFrame(cmd: 2, seq: 0, payload: le32(1_781_000_000) + [0, 0] + le32(0) + le32(trim), type: 49)
    }

    private func hr(_ store: WhoopStore) async throws -> [Int] {
        try await store.registryWriter.read { try Int.fetchAll($0, sql: "SELECT ts FROM hrSample ORDER BY ts") }
    }

    private func held(_ store: WhoopStore) async throws -> Int {
        try await store.registryWriter.read { try Int.fetchOne($0, sql: "SELECT COALESCE(SUM(records), 0) FROM olderStrapRecord") ?? 0 }
    }

    /// One record a minute over `minutes`, from `start`.
    private func stretch(_ start: Int, minutes: Int) -> [[UInt8]] { (0..<minutes).map { record(start + $0 * 60) } }

    // MARK: the rule

    private func split(_ frames: [[UInt8]], at moment: Int? = nil) -> OlderStrapRecordRule.Split {
        OlderStrapRecordRule.split(frames: frames, parsed: frames.map { parseFrame($0, family: .whoop4) },
                                   clock: HistoricalRecordClock(deviceClockRef: 0, wallClockRef: 0), family: .whoop4,
                                   pairedAt: moment ?? pairedAt)
    }

    func testARecordGoesByItsOwnTimeAlone() {
        let frames = [record(pairedAt - 1), record(pairedAt), record(pairedAt + 1), record(pairedAt - 3600)]
        let s = split(frames)
        XCTAssertEqual(s.rest, [1, 2])
        XCTAssertEqual(s.older.flatMap(\.frames), [frames[3], frames[0]])
        XCTAssertTrue(s.reachedPairing)
    }

    func testAnUnreadableRecordGoesWithItsNeighbour() {
        let before = record(pairedAt - 60), after = record(pairedAt + 60)
        XCTAssertEqual(split([damaged(1), before, damaged(2), after, damaged(3)]).rest, [3, 4])
        // Nothing dated at all: the ordinary way, where it is archived as before.
        XCTAssertEqual(split([damaged(1), damaged(2)]).rest, [0, 1])
    }

    func testAnImpossibleTimeStaysOnTheOrdinaryPath() {
        // A strap whose clock sat near zero: not "older", and not set aside as if it were.
        let s = split([record(1_000_000), record(pairedAt - 60)])
        XCTAssertEqual(s.rest, [0])
        XCTAssertFalse(s.reachedPairing)
    }

    func testAChunkIsGroupedByQuarterHours() {
        let s = split(stretch(day(2), minutes: 40))
        XCTAssertEqual(s.older.map(\.bucket), [day(2), day(2) + 900, day(2) + 1800])
        XCTAssertEqual(s.older.map(\.frames.count), [15, 15, 10])
    }

    // MARK: the offload

    func testOlderRecordsAreSetAsideAndAcknowledgedAndNewerOnesArrive() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await paired(store)
        let (b, log) = backfiller(store)
        await send(b, stretch(day(3), minutes: 30), trim: 1)
        await send(b, stretch(day(1), minutes: 30), trim: 2)
        await send(b, [record(pairedAt - 60), record(pairedAt + 60)], trim: 3)
        await send(b, stretch(pairedAt + 120, minutes: 5), trim: 4)
        XCTAssertEqual(log.acked, [1, 2, 3, 4], log.lines.joined(separator: "\n"))
        let rows = try await hr(store)
        XCTAssertEqual(rows, [pairedAt + 60] + (0..<5).map { pairedAt + 120 + $0 * 60 })
        let count = try await held(store)
        XCTAssertEqual(count, 61)
        // One line while they come and one when the strap got past the pairing, with dates and counts only.
        let lines = log.lines.filter { $0.contains("Older strap records") }
        XCTAssertEqual(lines.count, 2, lines.joined(separator: "\n"))
        XCTAssertTrue(lines[1].contains("61 set aside, dated 2026-06-07 to 2026-06-10"), lines[1])
        XCTAssertFalse(lines.contains { $0.contains("AA:01") })
    }

    /// Days without the phone, or with Bluetooth off: what was recorded since the pairing is the wearer's however late
    /// it comes, over as many connections as it takes. Nothing is set aside and nothing is asked. WHOOP 4.0.
    func testDaysWithoutThePhoneAreStoredWhenTheyArriveLate() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await paired(store, at: day(9))
        let own = [8, 5, 2].map(day)
        for (i, start) in own.enumerated() {
            // Bluetooth comes back: the same strap connects again, which opens no new pairing.
            _ = try WhoopRowFold.takeOver(writer: store.registryWriter, peripheralId: "AA:01", model: "4.0",
                                          nickname: nil, makeActive: true)
            let (b, log) = backfiller(store)
            await send(b, stretch(start, minutes: 5), trim: UInt32(i + 1))
            XCTAssertEqual(log.acked, [UInt32(i + 1)], log.lines.joined(separator: "\n"))
        }
        let rows = try await hr(store)
        XCTAssertEqual(rows, own.flatMap { start in (0..<5).map { start + $0 * 60 } })
        // When it was recorded and when it came in are two things.
        let times = try await store.latestStrapTimes(deviceId: strap)
        XCTAssertEqual(times.live, own[2] + 240)
        XCTAssertEqual(Double(times.arrived ?? 0), Date().timeIntervalSince1970, accuracy: 120)
        let count = try await held(store)
        XCTAssertEqual(count, 0)
        let questions = try await OlderStrapRecords.status(store: store, now: now, calendar: calendar)
        XCTAssertEqual(questions, [])
    }

    /// The same two rules on a WHOOP 5.0 and MG: older than the pairing is set aside, since then is stored, however late.
    func testAWhoop5FollowsTheSameRule() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await paired(store, at: day(4))
        let log = Log()
        for (trim, back) in [(UInt32(1), 6), (2, 3), (3, 1)] {
            let b = Backfiller(store: store, deviceId: strap, ackTrim: { trim, _ in log.acked.append(trim) },
                               log: { log.lines.append($0) })
            b.begin(family: .whoop5)
            for i in 0..<5 { await b.ingest(syntheticV18Frame(unix: day(back) + i * 60)) }
            await b.ingest(historyEnd5(trim: trim))
        }
        XCTAssertEqual(log.acked, [1, 2, 3], log.lines.joined(separator: "\n"))
        let rows = try await hr(store)
        XCTAssertEqual(rows, [3, 1].flatMap { back in (0..<5).map { day(back) + $0 * 60 } })
        let count = try await held(store)
        XCTAssertEqual(count, 5)
    }

    /// The store that refuses exactly one of the calls.
    @MainActor private final class Refusing: BackfillStoreWriting, OlderStrapRecordStoring {
        let base: WhoopStore
        var refuseHold = false, refusePairing = false
        init(_ base: WhoopStore) { self.base = base }
        struct Refused: Error {}
        func insert(_ streams: Streams, deviceId: String) async throws
            -> (hr: Int, rr: Int, events: Int, battery: Int, spo2: Int, skinTemp: Int, resp: Int, gravity: Int) {
            try await base.insert(streams, deviceId: deviceId)
        }
        #if canImport(Compression)
        func enqueueRawBatch(_ meta: RawBatchMeta, frames: [[UInt8]]) async throws {}
        #endif
        func setCursor(_ name: String, _ value: Int) async throws { try await base.setCursor(name, value) }
        func cursor(_ name: String) async throws -> Int? { try await base.cursor(name) }
        func strapPairing(strapId: String) async throws -> StrapPairing? {
            if refusePairing { throw Refused() }
            return try await base.strapPairing(strapId: strapId)
        }
        func holdOlderStrapRecords(_ groups: [HeldStrapRecords], pairingId: Int64, now: Int) async throws -> Int {
            if refuseHold { throw Refused() }
            return try await base.holdOlderStrapRecords(groups, pairingId: pairingId, now: now)
        }
        func noteStrapPairingPassed(_ pairingId: Int64, now: Int) async throws {
            try await base.noteStrapPairingPassed(pairingId, now: now)
        }
        func heldStrapSpans(pairingId: Int64) async throws -> [HeldStrapSpan] {
            try await base.heldStrapSpans(pairingId: pairingId)
        }
    }

    func testAFailedSetAsideHoldsTheAckAndNothingIsStored() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await paired(store)
        let refusing = Refusing(store)
        for step in 0..<2 {
            refusing.refuseHold = step == 0
            refusing.refusePairing = step == 1
            let (b, log) = backfiller(refusing)
            await send(b, [record(pairedAt - 60), record(pairedAt + 60)], trim: 1)
            XCTAssertEqual(log.acked, [], "step \(step)")
            let rows = try await hr(store)
            XCTAssertEqual(rows, [], "step \(step)")
        }
        // The strap sends the same chunk again: now it is stored once and acknowledged.
        refusing.refusePairing = false
        let (b, log) = backfiller(refusing)
        await send(b, [record(pairedAt - 60), record(pairedAt + 60)], trim: 1)
        XCTAssertEqual(log.acked, [1])
        let (again, second) = backfiller(refusing)
        await send(again, [record(pairedAt - 60), record(pairedAt + 60)], trim: 1)
        XCTAssertEqual(second.acked, [1])
        let count = try await held(store), rows = try await hr(store)
        XCTAssertEqual(count, 1)
        XCTAssertEqual(rows, [pairedAt + 60])
    }

    /// The update must not be noticed by anyone whose strap is already paired.
    func testAStrapPairedBeforeTheUpdateStoresEverythingAsBefore() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.registryWriter.write { db in
            try db.execute(sql: "INSERT INTO hrSample (deviceId, ts, bpm) VALUES ('my-whoop', 1700000000, 60)")
            try db.execute(sql: "UPDATE pairedDevice SET peripheralId = 'AA:01' WHERE id = 'my-whoop'")
        }
        let (b, log) = backfiller(store)
        await send(b, stretch(day(9), minutes: 20), trim: 1)
        XCTAssertEqual(log.acked, [1])
        let rows = try await hr(store)
        XCTAssertEqual(rows.count, 21)
        let status = try await OlderStrapRecords.status(store: store, now: now, calendar: calendar)
        XCTAssertEqual(status, [])
        XCTAssertFalse(log.lines.contains { $0.contains("Older strap records") })
    }

    // MARK: the question

    func testNothingOlderMeansNoQuestion() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await paired(store)
        let (b, _) = backfiller(store)
        await send(b, stretch(pairedAt + 60, minutes: 5), trim: 1)
        let status = try await OlderStrapRecords.status(store: store, now: now, calendar: calendar)
        XCTAssertEqual(status, [])
    }

    /// Five days on the strap; day 3 is one the wearer already has.
    private func question(_ store: WhoopStore) async throws -> OlderStrapRecords.Status {
        _ = try await paired(store)
        try await store.insert(Streams(hr: [HRSample(ts: day(3) + 7200, bpm: 55)]), deviceId: "whoop-other")
        let (b, _) = backfiller(store)
        for back in [4, 3, 2, 1] { await send(b, stretch(day(back) + 3600, minutes: 60), trim: UInt32(10 - back)) }
        await send(b, stretch(pairingDay + 3600, minutes: 60), trim: 10)
        let arriving = try await OlderStrapRecords.status(store: store, now: Date(), calendar: calendar)
        XCTAssertEqual(arriving.first?.phase, .arriving, "no question before the numbers are final")
        await send(b, stretch(pairedAt + 60, minutes: 5), trim: 11)
        let status = try await OlderStrapRecords.status(store: store, now: now, calendar: calendar)
        XCTAssertEqual(status.count, 1)
        return try XCTUnwrap(status.first)
    }

    func testTheQuestionNamesDaysAndDatesAndWhatKeepLeavesOut() async throws {
        let store = try await WhoopStore.inMemory()
        let q = try await question(store)
        XCTAssertEqual(q.phase, .ask)
        XCTAssertEqual(q.days, 5)
        XCTAssertEqual(q.firstTs, day(4) + 3600)
        XCTAssertEqual(q.lastTs, pairingDay + 3600 + 59 * 60)
        XCTAssertEqual(q.occupiedDays, 1)
        // Asked again a year later: still there, still unanswered, nothing moved.
        let later = try await OlderStrapRecords.status(store: store, now: now.addingTimeInterval(365 * 86_400), calendar: calendar)
        XCTAssertEqual(later.first?.phase, .ask)
        let count = try await held(store)
        XCTAssertEqual(count, 300)
    }

    /// A strap that was put away right after pairing never hands over anything newer: the question comes all the same.
    func testAQuietDayAsksToo() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await paired(store)
        let (b, _) = backfiller(store)
        await send(b, stretch(day(2), minutes: 10), trim: 1)
        let soon = try await OlderStrapRecords.status(store: store, now: Date(), calendar: calendar)
        XCTAssertEqual(soon.first?.phase, .arriving)
        let later = try await OlderStrapRecords.status(store: store, now: Date().addingTimeInterval(86_401), calendar: calendar)
        XCTAssertEqual(later.first?.phase, .ask)
    }

    func testKeepFillsEmptyDaysOnlyAndSaysWhatStayedOut() async throws {
        let store = try await WhoopStore.inMemory()
        let q = try await question(store)
        let result = try await OlderStrapRecords.keep(pairingId: q.pairingId, store: store, now: now, calendar: calendar)
        XCTAssertEqual(result, .init(filledDays: 4, skippedDays: 1))
        let mine = try await store.registryWriter.read { [strap] db in
            try Int.fetchAll(db, sql: "SELECT ts FROM hrSample WHERE deviceId = ? ORDER BY ts", arguments: [strap])
        }
        XCTAssertEqual(mine.count, 4 * 60 + 5)
        XCTAssertFalse(mine.contains { $0 >= day(3) && $0 < day(2) }, "a day that holds something gets nothing added")
        // The night before the pairing came in beside what the strap recorded after it.
        XCTAssertTrue(mine.contains(pairingDay + 3600))
        let left = try await OlderStrapRecords.status(store: store, now: now, calendar: calendar)
        XCTAssertEqual(left.first?.phase, .leftOver)
        XCTAssertEqual(left.first?.days, 1)
        let count = try await held(store)
        XCTAssertEqual(count, 60, "the day that stayed out is still there")
        // What is filled in waits to be scored, once.
        let toScore = try await OlderStrapRecords.toScore(store: store, now: now, calendar: calendar)
        XCTAssertEqual(toScore?.pairings, [q.pairingId: day(4)])
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(toScore).maxDays, 21)
        try await OlderStrapRecords.noteScored(try XCTUnwrap(toScore), store: store)
        let after = try await OlderStrapRecords.toScore(store: store, now: now, calendar: calendar)
        XCTAssertNil(after)
        // The leftover can still be deleted.
        try await OlderStrapRecords.delete(pairingId: q.pairingId, store: store)
        let gone = try await OlderStrapRecords.status(store: store, now: now, calendar: calendar)
        XCTAssertEqual(gone, [])
    }

    func testAnInterruptedKeepGoesOnWhereItStopped() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await paired(store)
        let (b, _) = backfiller(store)
        await send(b, stretch(day(3), minutes: 30) + [damaged(1)], trim: 1)
        await send(b, stretch(day(2), minutes: 30) + [damaged(2)], trim: 2)
        await send(b, stretch(pairedAt + 60, minutes: 2), trim: 3)
        let id = try await XCTUnwrapAsync(await OlderStrapRecords.status(store: store, now: now, calendar: calendar).first).pairingId
        // The second day's unreadable record cannot be archived: that day stays whole where it is.
        var calls = 0
        do {
            _ = try await OlderStrapRecords.keep(pairingId: id, store: store, now: now, calendar: calendar,
                                                 archiveUnreadable: { _, _ in calls += 1; return calls < 2 })
            XCTFail("the archive refused")
        } catch {}
        let half = try await hr(store)
        XCTAssertEqual(half.count, 32)
        let keeping = try await OlderStrapRecords.status(store: store, now: now, calendar: calendar)
        XCTAssertEqual(keeping.first?.phase, .keeping)
        XCTAssertEqual(keeping.first?.days, 1)
        let open = try await OlderStrapRecords.unfinishedKeeps(store: store)
        XCTAssertEqual(open, [id])
        let toScore = try await OlderStrapRecords.toScore(store: store, now: now, calendar: calendar)
        XCTAssertNil(toScore, "scored once it is finished")
        let rest = try await OlderStrapRecords.keep(pairingId: id, store: store, now: now, calendar: calendar,
                                                    archiveUnreadable: { _, _ in true })
        XCTAssertEqual(rest, .init(filledDays: 1, skippedDays: 0))
        let whole = try await hr(store)
        XCTAssertEqual(whole.count, 62)
        let done = try await OlderStrapRecords.status(store: store, now: now, calendar: calendar)
        XCTAssertEqual(done, [])
    }

    /// Kept days read exactly as if they had come in the ordinary way.
    func testAKeptDayEqualsTheSameDayStoredDirectly() async throws {
        let frames = stretch(day(2) + 60, minutes: 120)
        let direct = try await WhoopStore.inMemory(), kept = try await WhoopStore.inMemory()
        let (d, _) = backfiller(direct)
        await send(d, Array(frames[..<70]), trim: 1)
        await send(d, Array(frames[70...]), trim: 2)
        _ = try await paired(kept)
        let (k, _) = backfiller(kept)
        await send(k, Array(frames[..<70]), trim: 1)
        await send(k, Array(frames[70...]), trim: 2)
        await k.ingest(record(pairedAt + 60))
        let id = try await XCTUnwrapAsync(await kept.strapPairing(strapId: strap)).id
        try await OlderStrapRecords.keep(pairingId: id, store: kept, now: now, calendar: calendar)
        for table in ["hrSample", "rrInterval", "gravitySample"] {
            let sql = "SELECT * FROM \(table) ORDER BY 1, 2, 3"
            let a = try await direct.registryWriter.read { try Row.fetchAll($0, sql: sql).map(\.description) }
            let b = try await kept.registryWriter.read { try Row.fetchAll($0, sql: sql).map(\.description) }
            XCTAssertFalse(a.isEmpty, table)
            XCTAssertEqual(a, b, table)
        }
    }

    /// The strap is handing over history, only none of it counts yet: Today must not say that nothing arrives.
    func testNoWarningThatHistoryIsMissingWhileOlderRecordsArrive() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await paired(store)
        let since = Date().addingTimeInterval(-7200)
        let facts = StrapLinkFacts(hasStrap: true, connected: true, connectedSince: since, handshakeOff: false,
                                   pairingRefused: false)
        let silent = await TodayStateLine.strapReading(store: store, deviceId: strap, facts: facts, now: Date())
        XCTAssertEqual(silent.warning?.kind, .noHistory)
        let (b, _) = backfiller(store)
        await send(b, stretch(day(2), minutes: 5), trim: 1)
        let arriving = await TodayStateLine.strapReading(store: store, deviceId: strap, facts: facts, now: Date())
        XCTAssertNil(arriving.warning)
        XCTAssertNil(arriving.lastHistoryTs, "none of them is the wearer's history")
        XCTAssertEqual(Double(arriving.lastContactTs ?? 0), Date().timeIntervalSince1970, accuracy: 120, "it was in contact now, not in June")
    }

    // MARK: another strap, or none, while the question is open

    func testAReplacedStrapKeepsItsQuestionAndTheNewOneHasItsOwn() async throws {
        let store = try await WhoopStore.inMemory()
        let q = try await question(store)
        let second = try await paired(store, "BB:02", at: pairedAt + 86_400)
        XCTAssertNotEqual(second.id, q.pairingId)
        let (b, _) = backfiller(store)
        await send(b, stretch(day(8), minutes: 30), trim: 1)
        await send(b, stretch(pairedAt + 86_460, minutes: 2), trim: 2)
        let both = try await OlderStrapRecords.status(store: store, now: now.addingTimeInterval(86_400), calendar: calendar)
        XCTAssertEqual(both.map(\.pairingId), [q.pairingId, second.id])
        XCTAssertEqual(both.map(\.phase), [.ask, .ask])
        // Deleting one leaves the other.
        try await OlderStrapRecords.delete(pairingId: q.pairingId, store: store)
        let left = try await OlderStrapRecords.status(store: store, now: now.addingTimeInterval(86_400), calendar: calendar)
        XCTAssertEqual(left.map(\.pairingId), [second.id])
        XCTAssertEqual(left.first?.days, 1)
    }

    func testAnUnpairedStrapCanStillBeKept() async throws {
        let store = try await WhoopStore.inMemory()
        let q = try await question(store)
        try DeviceRegistryStore(dbQueue: store.registryWriter).archive(strap)
        let open = try await OlderStrapRecords.status(store: store, now: now, calendar: calendar)
        XCTAssertEqual(open.map(\.phase), [.ask])
        let result = try await OlderStrapRecords.keep(pairingId: q.pairingId, store: store, now: now, calendar: calendar)
        XCTAssertEqual(result.filledDays, 4)
    }

    // MARK: nobody else reads them

    func testNoReaderSeesSetAsideRecords() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await paired(store)
        let (b, _) = backfiller(store)
        await send(b, stretch(day(2), minutes: 600), trim: 1)
        await send(b, stretch(day(1), minutes: 600), trim: 2)
        let before = try await held(store)
        XCTAssertEqual(before, 1200)

        let times = try await store.latestStrapTimes(deviceId: strap)
        XCTAssertNil(times.history); XCTAssertNil(times.live)
        let earliest = try await store.earliestHeartRateSampleTs()
        XCTAssertNil(earliest)

        // Scoring: the resolver every pass reads through finds no sample, no night and no day.
        let reader = StoreReader(store: store, activeDeviceId: strap, registeredWhoopIds: [strap])
        let reason = await MissingNightRead.reason(
            reader: reader, now: day(1) + 11 * 3600,
            window: SleepWindow(bedtimeMinute: 0, wakeMinute: 8 * 60, source: .standard), calendar: calendar)
        XCTAssertNil(reason)

        // Every table but the two of this feature is as empty as in a store where nothing arrived.
        let untouched = try await WhoopStore.inMemory()
        _ = try await paired(untouched)
        func counts(_ s: WhoopStore) async throws -> [String: Int] {
            try await s.registryWriter.read { db in
                var out: [String: Int] = [:]
                for table in try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table'")
                where !["strapPairing", "olderStrapRecord", "sqlite_sequence", "cursors"].contains(table) {
                    out[table] = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \"\(table)\"")
                }
                return out
            }
        }
        let withHeld = try await counts(store), without = try await counts(untouched)
        XCTAssertEqual(withHeld, without)

        // The readable export, raw included, names none of it.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("older-export-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let summary = try await ReadableExport.writeFolder(
            store: store, to: folder, options: .init(includeRaw: true, appVersion: "13.2"), extras: [])
        XCTAssertFalse(summary.files.contains { $0.name.lowercased().contains("older") })
        XCTAssertFalse(summary.files.contains { $0.name.contains("heart_rate") && $0.rows > 0 })
    }

    /// The table is named in the few files that own it. A new reader has to be put on this list, in the open.
    func testOnlyTheOwnersNameTheTable() throws {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { packages.deleteLastPathComponent() }
        let root = packages.deletingLastPathComponent()
        let owners: Set<String> = ["StrapPairingStore.swift", "DeviceRegistryStore.swift", "RestoreSafetyNet.swift"]
        var found: Set<String> = []
        for folder in ["Packages", "Strand", "StrandiOS", "StrandiOSShared", "StrandiOSWidgets", "android/app/src/main"] {
            guard let files = FileManager.default.enumerator(at: root.appendingPathComponent(folder),
                                                             includingPropertiesForKeys: nil) else { continue }
            for case let url as URL in files {
                if [".build", "Tests"].contains(url.lastPathComponent) { files.skipDescendants(); continue }
                guard ["swift", "kt"].contains(url.pathExtension),
                      let text = try? String(contentsOf: url, encoding: .utf8), text.contains("olderStrapRecord")
                else { continue }
                found.insert(url.lastPathComponent)
            }
        }
        XCTAssertTrue(found.contains("StrapPairingStore.swift"))
        XCTAssertEqual(found.subtracting(owners), [])
    }

    // MARK: backup and restore

    func testABackupLeavesThemOutAndARestoreOnThisPhoneKeepsThem() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("older-backup-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let live = dir.appendingPathComponent("live.sqlite"), backup = dir.appendingPathComponent("NOOP.noopbak")
        let store = try await WhoopStore(path: live.path)
        let q = try await question(store)
        try BackupArchive.writeVerified(dbURL: live, to: backup, settingsJSON: nil,
                                        manifestJSON: BackupArchive.manifestJSON(appVersion: "1", appBuild: "1", platform: "test"),
                                        scratchRoot: dir)
        XCTAssertEqual(BackupArchive.verifyWritten(at: backup), .intact)
        let stillHere = try await held(store)
        XCTAssertEqual(stillHere, 300, "writing a backup changes nothing here")

        // Another phone: the restored store opens and has no question, since nothing of it came along.
        let other = dir.appendingPathComponent("other.sqlite")
        guard case .imported = BackupArchive.restore(from: backup, toDatabaseAt: other.path, scratchRoot: dir,
                                                     applySettings: { _ in }) else { return XCTFail("restore failed") }
        let elsewhere = try await WhoopStore(path: other.path)
        let nothing = try await OlderStrapRecords.status(store: elsewhere, now: now, calendar: calendar)
        XCTAssertEqual(nothing, [])

        // This phone: the question is still open afterwards.
        try await store.checkpointWAL()
        guard case .imported(let rollback) = BackupArchive.restore(from: backup, toDatabaseAt: live.path, scratchRoot: dir,
                                                                   applySettings: { _ in }) else { return XCTFail("restore failed") }
        // The file kept for a rollback has none of them, or a later Delete would leave a copy behind.
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertEqual(names.filter { $0.hasPrefix(rollback.lastPathComponent) }, [rollback.lastPathComponent])
        let old = try await WhoopStore(path: rollback.path)
        let copied = try await held(old)
        XCTAssertEqual(copied, 0)
        let restored = try await WhoopStore(path: live.path)
        let again = try await OlderStrapRecords.status(store: restored, now: now, calendar: calendar)
        XCTAssertEqual(again.first?.days, q.days)
        XCTAssertEqual(again.first?.phase, .ask)
    }

    private func XCTUnwrapAsync<T>(_ value: T?) async throws -> T { try XCTUnwrap(value) }
}
