import XCTest
@testable import StrandCore
import WhoopStore
import GRDB

/// "Undo restore" (package E, 2026-12-17): offered only after a restore that landed, while its safety copy exists, for
/// a month; a new copy replaces the old one and clears its "restored" mark.
final class RestoreSafetyNetTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "RestoreSafetyNetTests"

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    private let t0 = Date(timeIntervalSince1970: 1_766_000_000)

    func testNoUndoBeforeTheRestoreLanded() {
        RestoreSafetyNet.recordCopy(path: "/db/before-restore.noopbak", at: t0, defaults: defaults)
        XCTAssertNil(RestoreSafetyNet.offer(RestoreSafetyNet.record(defaults: defaults), now: t0, fileExists: { _ in true }))
    }

    func testUndoIsOfferedForAMonthWhileTheFileIsThere() {
        RestoreSafetyNet.recordCopy(path: "/db/before-restore.noopbak", at: t0, defaults: defaults)
        XCTAssertNil(RestoreSafetyNet.restoreLanded(at: t0.addingTimeInterval(60), defaults: defaults))
        let record = RestoreSafetyNet.record(defaults: defaults)
        XCTAssertEqual(record?.path, "/db/before-restore.noopbak")
        XCTAssertNotNil(RestoreSafetyNet.offer(record, now: t0.addingTimeInterval(86_400), fileExists: { _ in true }))
        XCTAssertNil(RestoreSafetyNet.offer(record, now: t0.addingTimeInterval(86_400), fileExists: { _ in false }),
                     "a copy that is gone cannot be put back")
        XCTAssertNil(RestoreSafetyNet.offer(record, now: t0.addingTimeInterval(31 * 86_400), fileExists: { _ in true }))
    }

    func testANewCopyStartsOverAndClearRemovesIt() {
        RestoreSafetyNet.recordCopy(path: "/db/a", at: t0, defaults: defaults)
        RestoreSafetyNet.restoreLanded(at: t0, defaults: defaults)
        RestoreSafetyNet.recordCopy(path: "/db/b", at: t0.addingTimeInterval(10), defaults: defaults)
        XCTAssertNil(RestoreSafetyNet.record(defaults: defaults)?.restoredAt)
        RestoreSafetyNet.clear(defaults: defaults)
        XCTAssertNil(RestoreSafetyNet.record(defaults: defaults))
        XCTAssertNil(RestoreSafetyNet.restoreLanded(at: t0, defaults: defaults))
        XCTAssertNil(RestoreSafetyNet.record(defaults: defaults), "no copy, nothing to mark")
    }

    func testASecondRestoreWithoutItsOwnCopyDropsTheOldOne() {
        // The undo restores the copy itself, and a restore by another way has no copy of its own: either way the
        // old copy no longer undoes the latest restore.
        RestoreSafetyNet.recordCopy(path: "/db/a", at: t0, defaults: defaults)
        RestoreSafetyNet.restoreLanded(at: t0, defaults: defaults)
        XCTAssertEqual(RestoreSafetyNet.restoreLanded(at: t0.addingTimeInterval(60), defaults: defaults), "/db/a")
        XCTAssertNil(RestoreSafetyNet.record(defaults: defaults))
    }

    func testAFailedRestoreLeavesNoCopyForALaterRestoreToPromote() {
        // Review 2026-12-18 #2: a copy was written, its restore failed; a later restore without a copy landed and
        // used to mark the old copy, so "Undo restore" put back the data from before the first attempt.
        RestoreSafetyNet.recordCopy(path: "/db/a", at: t0, defaults: defaults)
        XCTAssertEqual(RestoreSafetyNet.dropUnused(defaults: defaults), "/db/a", "the failed restore's copy goes")
        XCTAssertNil(RestoreSafetyNet.record(defaults: defaults))
        XCTAssertNil(RestoreSafetyNet.restoreLanded(at: t0.addingTimeInterval(60), defaults: defaults))
        XCTAssertNil(RestoreSafetyNet.offer(RestoreSafetyNet.record(defaults: defaults),
                                            now: t0.addingTimeInterval(120), fileExists: { _ in true }))
    }

    func testDropUnusedKeepsTheCopyOfARestoreThatLanded() {
        // A restore without a copy that then fails, or an undo that fails, leaves the data as it was: the undo
        // offered before is still true.
        RestoreSafetyNet.recordCopy(path: "/db/a", at: t0, defaults: defaults)
        RestoreSafetyNet.restoreLanded(at: t0, defaults: defaults)
        XCTAssertNil(RestoreSafetyNet.dropUnused(defaults: defaults))
        XCTAssertNotNil(RestoreSafetyNet.record(defaults: defaults)?.restoredAt)
        XCTAssertNil(RestoreSafetyNet.dropUnused(defaults: UserDefaults(suiteName: suite + ".empty")!))
    }

    func testANewStoreHasNothingToKeepAndAnEntryIsKept() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("safety-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent("noop.sqlite").path
        XCTAssertTrue(RestoreSafetyNet.nothingToKeep(databaseAt: path), "no file yet")

        let store = try await WhoopStore(path: path)
        XCTAssertTrue(RestoreSafetyNet.nothingToKeep(databaseAt: path), "a freshly migrated store holds nothing")
        try await store.registryWriter.write { db in
            try db.execute(sql: "INSERT INTO cursors (name, value) VALUES ('read:hr', 1)")
        }
        XCTAssertTrue(RestoreSafetyNet.nothingToKeep(databaseAt: path), "bookkeeping is not the wearer's data")
        try await store.registryWriter.write { db in
            try db.execute(sql: "INSERT INTO coreSetting (key, value) VALUES ('food.goal.kcal', 2400)")
        }
        XCTAssertFalse(RestoreSafetyNet.nothingToKeep(databaseAt: path), "one entry of the wearer's is kept")
        try await store.registryWriter.write { db in try db.execute(sql: "DELETE FROM coreSetting") }
        XCTAssertTrue(RestoreSafetyNet.nothingToKeep(databaseAt: path))
        try await store.registryWriter.write { db in try db.execute(sql: "UPDATE trainingProgram SET title = 'Push'") }
        XCTAssertFalse(RestoreSafetyNet.nothingToKeep(databaseAt: path), "the seeded plan, once named, is the wearer's")
    }

    func testAnUnreadableStoreCountsAsData() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("safety-\(UUID().uuidString).sqlite")
        try Data(repeating: 0x5A, count: 4096).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertFalse(RestoreSafetyNet.nothingToKeep(databaseAt: file.path))
    }
}
