import XCTest
import WhoopStore
@testable import StrandCore

/// The shared night editing (`SleepNightEdit`).
///
/// The case that brought this code into being is the first test: a night stored only in the COMPUTED
/// lane. The Apple apps could always correct one; Android looked its rows up a second time in the
/// imported lane alone, found nothing, and said nothing, so a wearer whose recent nights NOOP scores
/// itself could not correct a single one of them (2026-11-21). Both platforms now come through here.
final class SleepNightEditTests: XCTestCase {
    private let imported = "my-whoop"
    private let computed = "my-whoop-noop"
    private var ownerIds: [String] { [computed, imported] }

    /// A night at a fixed instant, so nothing here depends on the clock the test runs at.
    private let bed = 1_700_000_000
    private var wake: Int { bed + 8 * 3_600 }
    private var now: Int { wake + 3_600 }

    private func session(start: Int, end: Int) -> CachedSleepSession {
        .init(startTs: start, endTs: end, efficiency: 0.9, restingHr: 52, avgHrv: 60,
              stagesJSON: "[{\"start\":\(start),\"end\":\(end),\"stage\":\"light\"}]")
    }

    private func storedRow(_ store: WhoopStore, _ deviceId: String,
                           _ startTs: Int) async throws -> CachedSleepSession? {
        try await store.sleepSessions(deviceId: deviceId, from: startTs - 10, to: startTs + 10, limit: 4)
            .first { $0.startTs == startTs }
    }

    func testCorrectsANightThatOnlyTheComputedLaneHolds() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await store.upsertSleepSessions([session(start: bed, end: wake)], deviceId: computed)
        let keys = [SleepNightEdit.BlockKey(deviceId: computed, startTs: bed)]

        let group = await SleepNightEdit.rows(store: store, ownerIds: ownerIds, keys: keys)
        XCTAssertEqual(group.count, 1, "the night's own key must find its row in the computed lane")

        let result = await SleepNightEdit.editTimes(store: store, ownerIds: ownerIds, group: group,
                                                    newStartTs: bed + 1_800, newEndTs: wake - 1_800,
                                                    now: now)
        guard case .success(let done) = result else { return XCTFail("expected a correction, got \(result)") }
        XCTAssertEqual(done.edited, 1)
        XCTAssertTrue(done.requiresLocalRescore, "a computed row was touched, so the day must be scored again")
        let row = try await storedRow(store, computed, bed)
        XCTAssertEqual(row?.effectiveStartTs, bed + 1_800)
        XCTAssertEqual(row?.endTs, wake - 1_800)
    }

    /// Two rows can share a detected onset across the lanes, and only the block the night names says
    /// which one was drawn. The planner builds its clipped fragments without a device, so reading the
    /// lane off a fragment yields nil and the resolution falls back to "computed first" — which would
    /// rewrite a row the wearer never looked at while their night stayed as it was.
    func testTheBlockDecidesWhichLaneIsWritten() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await store.upsertSleepSessions([session(start: bed, end: wake)], deviceId: computed)
        _ = try await store.upsertSleepSessions([session(start: bed, end: wake)], deviceId: imported)
        let keys = [SleepNightEdit.BlockKey(deviceId: imported, startTs: bed)]

        let group = await SleepNightEdit.rows(store: store, ownerIds: ownerIds, keys: keys)
        XCTAssertEqual(group.first?.deviceId, imported,
                       "the row must come back stamped with the lane it was read from")

        let result = await SleepNightEdit.editTimes(store: store, ownerIds: ownerIds, group: group,
                                                    newStartTs: bed + 1_800, newEndTs: wake, now: now)
        guard case .success = result else { return XCTFail("expected a correction, got \(result)") }
        let touched = try await storedRow(store, imported, bed)
        let untouched = try await storedRow(store, computed, bed)
        XCTAssertEqual(touched?.effectiveStartTs, bed + 1_800, "the drawn row carries the correction")
        XCTAssertEqual(untouched?.effectiveStartTs, bed, "the other lane's row must not be touched")
    }

    /// The same for taking a night out: the key names the lane, and the other row stays.
    func testTheBlockDecidesWhichLaneIsRetired() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await store.upsertSleepSessions([session(start: bed, end: wake)], deviceId: computed)
        _ = try await store.upsertSleepSessions([session(start: bed, end: wake)], deviceId: imported)

        let retired = await SleepNightEdit.deleteNight(store: store, ownerIds: ownerIds,
                                                       detectedStartTs: bed, preferring: imported)
        XCTAssertEqual(retired?.ownerDeviceId, imported)
        let gone = try await storedRow(store, imported, bed)
        let kept = try await storedRow(store, computed, bed)
        XCTAssertNil(gone)
        XCTAssertNotNil(kept, "a row in the other lane is not the one the wearer deleted")
    }

    func testANightWithNoRowsIsRefusedByName() async throws {
        let store = try await WhoopStore.inMemory()
        let result = await SleepNightEdit.editTimes(store: store, ownerIds: ownerIds, group: [],
                                                    newStartTs: bed, newEndTs: wake, now: now)
        guard case .failure(let why) = result else { return XCTFail("an empty night cannot be corrected") }
        XCTAssertEqual(why, .noBlocks, "the one thing this must never do is look like success")
    }

    func testAWindowOverlappingNothingIsRefusedWithoutWriting() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await store.upsertSleepSessions([session(start: bed, end: wake)], deviceId: computed)
        let group = await SleepNightEdit.rows(
            store: store, ownerIds: ownerIds,
            keys: [SleepNightEdit.BlockKey(deviceId: computed, startTs: bed)])

        let far = bed + 48 * 3_600
        let result = await SleepNightEdit.editTimes(store: store, ownerIds: ownerIds, group: group,
                                                    newStartTs: far, newEndTs: far + 3_600,
                                                    now: far + 7_200)
        guard case .failure(let why) = result else { return XCTFail("a window off the night must be refused") }
        XCTAssertEqual(why, .noOverlap)
        let row = try await storedRow(store, computed, bed)
        XCTAssertEqual(row?.endTs, wake, "a refusal must leave the night exactly as it was")
    }

    func testAnImpossibleWindowIsRefused() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await store.upsertSleepSessions([session(start: bed, end: wake)], deviceId: computed)
        let group = await SleepNightEdit.rows(
            store: store, ownerIds: ownerIds,
            keys: [SleepNightEdit.BlockKey(deviceId: computed, startTs: bed)])

        let result = await SleepNightEdit.editTimes(store: store, ownerIds: ownerIds, group: group,
                                                    newStartTs: wake, newEndTs: bed, now: now)
        guard case .failure(let why) = result else { return XCTFail("an inverted window must be refused") }
        XCTAssertEqual(why, .invalidWindow)
    }

    /// Only a fragment whose window GREW is staged again: the planner can reshape stages that exist but
    /// cannot invent the ones for time the old window never covered, while a window that only narrows has
    /// nothing uncovered to stage.
    func testOnlyAGrownWindowIsStagedAgain() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await store.upsertSleepSessions([session(start: bed, end: wake)], deviceId: computed)
        let keys = [SleepNightEdit.BlockKey(deviceId: computed, startTs: bed)]

        var asked: [(Int, Int)] = []
        let narrower = await SleepNightEdit.rows(store: store, ownerIds: ownerIds, keys: keys)
        _ = await SleepNightEdit.editTimes(store: store, ownerIds: ownerIds, group: narrower,
                                           newStartTs: bed + 600, newEndTs: wake - 600, now: now,
                                           restage: { start, end in asked.append((start, end)); return nil })
        XCTAssertTrue(asked.isEmpty, "narrowing a night must not re-stage it")

        let grown = await SleepNightEdit.rows(store: store, ownerIds: ownerIds, keys: keys)
        _ = await SleepNightEdit.editTimes(store: store, ownerIds: ownerIds, group: grown,
                                           newStartTs: bed - 1_800, newEndTs: wake, now: now,
                                           restage: { start, end in asked.append((start, end)); return nil })
        XCTAssertEqual(asked.count, 1, "a night that grew is staged again from the raw streams")
    }

    func testRetiringANightAndPuttingItBack() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await store.upsertSleepSessions([session(start: bed, end: wake)], deviceId: computed)

        guard let retired = await SleepNightEdit.deleteNight(store: store, ownerIds: ownerIds,
                                                             detectedStartTs: bed) else {
            return XCTFail("the night was there to retire")
        }
        XCTAssertEqual(retired.ownerDeviceId, computed, "it must be restored where it came from")
        XCTAssertTrue(retired.writesTombstone, "a detected night needs a marker or it comes straight back")
        var gone = try await storedRow(store, computed, bed)
        XCTAssertNil(gone)

        await SleepNightEdit.restore(store: store, rows: [retired])
        gone = try await storedRow(store, computed, bed)
        XCTAssertEqual(gone?.endTs, wake)
    }

    /// A pass that ran between the deletion and the undo must not cost the wearer their correction.
    func testUndoBringsBackACorrectionAfterTheNightWasDetectedAgain() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await store.upsertSleepSessions([session(start: bed, end: wake)], deviceId: computed)
        let group = await SleepNightEdit.rows(store: store, ownerIds: ownerIds,
                                              keys: [.init(deviceId: computed, startTs: bed)])
        _ = await SleepNightEdit.editTimes(store: store, ownerIds: ownerIds, group: group,
                                           newStartTs: bed, newEndTs: wake - 3_600, now: now,
                                           restage: { _, _ in nil })
        let retired = await SleepNightEdit.deleteNight(store: store, ownerIds: ownerIds, detectedStartTs: bed)
        _ = try await store.upsertSleepSessions([session(start: bed, end: wake)], deviceId: computed)
        await SleepNightEdit.restore(store: store, rows: [try XCTUnwrap(retired)])
        let back = try await storedRow(store, computed, bed)
        XCTAssertEqual(back?.endTs, wake - 3_600)
        XCTAssertEqual(back?.userEdited, true)
    }

    func testRetiringANightThatIsNotThereSaysSo() async throws {
        let store = try await WhoopStore.inMemory()
        let answer = await SleepNightEdit.deleteNight(store: store, ownerIds: ownerIds, detectedStartTs: bed)
        XCTAssertNil(answer, "nothing was deleted, so nothing may be reported as deleted")
    }

    // MARK: - Rows that share a detected onset (tester report 2026-12-15)

    /// A shortened night whose cut-off tail is stored in BOTH lanes under one onset. Both tail rows fall
    /// outside the new window, so both are retired. Keyed by the onset alone, both deletions were sent to
    /// the first lane's row; the second found nothing, and the whole correction failed with "Saving the
    /// new sleep times failed".
    func testATailStoredInBothLanesIsRetiredFromBoth() async throws {
        let store = try await WhoopStore.inMemory()
        let tail = wake + 600
        _ = try await store.upsertSleepSessions([session(start: bed, end: wake),
                                                 session(start: tail, end: tail + 7_200)], deviceId: computed)
        _ = try await store.upsertSleepSessions([session(start: tail, end: tail + 3_600)], deviceId: imported)
        let group = await SleepNightEdit.rows(
            store: store, ownerIds: ownerIds,
            keys: [.init(deviceId: computed, startTs: bed), .init(deviceId: computed, startTs: tail),
                   .init(deviceId: imported, startTs: tail)])
        XCTAssertEqual(group.count, 3, "two lanes holding one onset are two rows of the night")

        let (result, detail) = await SleepNightEdit.editTimesExplained(
            store: store, ownerIds: ownerIds, group: group,
            newStartTs: bed, newEndTs: wake - 1_800, now: tail + 8 * 3_600)
        guard case .success(let done) = result else {
            return XCTFail("expected the shortened night to be saved, got \(result) (\(detail ?? "no detail"))")
        }
        XCTAssertEqual(Set(done.retired.map(\.ownerDeviceId)), [computed, imported],
                       "each tail row is retired from its own lane")
        let computedTail = try await storedRow(store, computed, tail)
        let importedTail = try await storedRow(store, imported, tail)
        XCTAssertNil(computedTail)
        XCTAssertNil(importedTail)
        let night = try await storedRow(store, computed, bed)
        XCTAssertEqual(night?.endTs, wake - 1_800)
    }

    /// The same pair inside the window: each lane's row takes the correction. Keyed by the onset alone,
    /// the first lane's row was written twice and the other lane's row kept its old window, so the night
    /// went on drawing the edge the wearer had just moved.
    func testANightStoredInBothLanesIsCorrectedInBoth() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await store.upsertSleepSessions([session(start: bed, end: wake)], deviceId: computed)
        _ = try await store.upsertSleepSessions([session(start: bed, end: wake - 3_600)], deviceId: imported)
        let group = await SleepNightEdit.rows(
            store: store, ownerIds: ownerIds,
            keys: [.init(deviceId: computed, startTs: bed), .init(deviceId: imported, startTs: bed)])

        let result = await SleepNightEdit.editTimes(store: store, ownerIds: ownerIds, group: group,
                                                    newStartTs: bed + 600, newEndTs: wake - 600, now: now)
        guard case .success(let done) = result else { return XCTFail("expected a correction, got \(result)") }
        XCTAssertEqual(done.edited, 2)
        let computedRow = try await storedRow(store, computed, bed)
        let importedRow = try await storedRow(store, imported, bed)
        XCTAssertEqual(computedRow?.userEdited, true)
        XCTAssertEqual(importedRow?.userEdited, true, "the other lane's row must not keep its old window")
    }

    /// The same block named twice is one row, not two writes to it.
    func testABlockNamedTwiceIsWrittenOnce() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await store.upsertSleepSessions([session(start: bed, end: wake)], deviceId: computed)
        let stored = try await storedRow(store, computed, bed)
        let row = try XCTUnwrap(stored)

        let result = await SleepNightEdit.editTimes(store: store, ownerIds: ownerIds, group: [row, row],
                                                    newStartTs: bed, newEndTs: wake - 1_800, now: now)
        guard case .success(let done) = result else { return XCTFail("expected a correction, got \(result)") }
        XCTAssertEqual(done.edited, 1)
    }

    // MARK: - A page drawn from rows that have changed since

    /// An analysis pass re-detected the night with an onset a few seconds off while the editor was open.
    func testANightDetectedAgainInBetweenIsStillCorrected() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await store.upsertSleepSessions([session(start: bed + 40, end: wake)], deviceId: computed)
        let nap = wake + 6 * 3_600
        _ = try await store.upsertSleepSessions([session(start: nap, end: nap + 1_800)], deviceId: computed)
        let drawn = CachedSleepSession(startTs: bed, endTs: wake, efficiency: nil, restingHr: nil,
                                       avgHrv: nil, stagesJSON: nil, deviceId: computed)

        let result = await SleepNightEdit.editTimes(store: store, ownerIds: ownerIds, group: [drawn],
                                                    newStartTs: bed + 600, newEndTs: wake - 600,
                                                    now: nap + 7_200)
        guard case .success = result else { return XCTFail("expected a correction, got \(result)") }
        let row = try await storedRow(store, computed, bed + 40)
        XCTAssertEqual(row?.effectiveStartTs, bed + 600)
        XCTAssertEqual(row?.endTs, wake - 600)
        let untouched = try await storedRow(store, computed, nap)
        XCTAssertEqual(untouched?.userEdited, false, "a nap beside the night is not the night")

        // The bridge resolves its keys first and must find the same row.
        let keyed = await SleepNightEdit.rows(store: store, ownerIds: ownerIds,
                                              keys: [.init(deviceId: computed, startTs: bed, window: bed..<wake)])
        XCTAssertEqual(keyed.map(\.startTs), [bed + 40])
        let blind = await SleepNightEdit.rows(store: store, ownerIds: ownerIds,
                                              keys: [.init(deviceId: computed, startTs: bed)])
        XCTAssertTrue(blind.isEmpty, "a key without its window stays exact")
    }

    /// The first correction retired the tail; the page still showed it, and the second one was refused.
    func testASecondCorrectionFromTheOldPageIsSaved() async throws {
        let store = try await WhoopStore.inMemory()
        let tail = wake + 600
        _ = try await store.upsertSleepSessions([session(start: bed, end: wake),
                                                 session(start: tail, end: tail + 3_600)], deviceId: computed)
        let drawn = await SleepNightEdit.rows(store: store, ownerIds: ownerIds,
                                              keys: [.init(deviceId: computed, startTs: bed),
                                                     .init(deviceId: computed, startTs: tail)])
        for end in [wake - 600, wake - 1_200, tail + 1_800] {
            let result = await SleepNightEdit.editTimes(store: store, ownerIds: ownerIds, group: drawn,
                                                        newStartTs: bed, newEndTs: end, now: tail + 8 * 3_600)
            guard case .success = result else { return XCTFail("expected a correction, got \(result)") }
            let row = try await storedRow(store, computed, bed)
            XCTAssertEqual(row?.endTs, end)
        }
    }

    // MARK: - A restore that has not been followed by a relaunch

    /// A backup restore deletes the live database file and copies the backup to its path while the store
    /// stays open (the app asks for a relaunch). The open writer still holds the old, unlinked file, and a
    /// correction written there either fails because the row is not in it, or "succeeds" into a file the
    /// next launch never opens. It must be refused by name instead, and the restored file left as it is.
    func testACorrectionAfterARestoreWithoutRelaunchIsRefusedByName() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sleep-edit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let live = dir.appendingPathComponent("store.sqlite")
        let backup = dir.appendingPathComponent("backup.sqlite")

        let store = try await WhoopStore(path: live.path)
        _ = try await store.upsertSleepSessions([session(start: bed, end: wake)], deviceId: computed)
        try await store.checkpointWAL()
        try FileManager.default.copyItem(at: live, to: backup)
        let group = await SleepNightEdit.rows(store: store, ownerIds: ownerIds,
                                              keys: [.init(deviceId: computed, startTs: bed)])
        XCTAssertEqual(group.count, 1)

        // What `BackupArchive.restore` does to the live path under an open store.
        for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: live.path + suffix) }
        try FileManager.default.copyItem(at: backup, to: live)

        let (result, detail) = await SleepNightEdit.editTimesExplained(
            store: store, ownerIds: ownerIds, group: group,
            newStartTs: bed, newEndTs: wake - 1_800, now: now)
        guard case .failure(let why) = result else {
            return XCTFail("a write to the replaced file must be refused, got \(result)")
        }
        XCTAssertEqual(why, .storeReplaced)
        let said = try XCTUnwrap(detail, "the refusal must say what the store observed")
        XCTAssertFalse(said.contains(computed), "the log line names lanes, never a device id")

        let relaunched = try await WhoopStore(path: live.path)
        let restored = try await storedRow(relaunched, computed, bed)
        XCTAssertEqual(restored?.endTs, wake, "the restored night is exactly as the backup held it")
        XCTAssertEqual(restored?.userEdited, false)
    }

    /// A refusal after planning carries its cause; a success carries none.
    func testOnlyARefusalCarriesADetail() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await store.upsertSleepSessions([session(start: bed, end: wake)], deviceId: computed)
        let group = await SleepNightEdit.rows(store: store, ownerIds: ownerIds,
                                              keys: [.init(deviceId: computed, startTs: bed)])
        let saved = await SleepNightEdit.editTimesExplained(store: store, ownerIds: ownerIds, group: group,
                                                            newStartTs: bed, newEndTs: wake - 600, now: now)
        XCTAssertNil(saved.detail)

        // A block whose row has gone since the night was drawn, with nothing in its place.
        _ = try await store.deleteSleepSession(deviceId: computed, startTs: bed)
        let gone = CachedSleepSession(startTs: bed + 99, endTs: wake, efficiency: nil, restingHr: nil,
                                      avgHrv: nil, stagesJSON: nil, deviceId: computed)
        let refused = await SleepNightEdit.editTimesExplained(store: store, ownerIds: ownerIds, group: [gone],
                                                              newStartTs: bed + 99, newEndTs: wake - 600,
                                                              now: now)
        guard case .failure(let why) = refused.result else { return XCTFail("a vanished row cannot be edited") }
        XCTAssertEqual(why, .ownerUnresolved)
        XCTAssertNotNil(refused.detail)
    }
}
