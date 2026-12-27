import XCTest
@testable import NoopCore

/// Android's "Undo restore" goes through `backup.safetyNet.*` (package E): the same record and rule as the Apple
/// apps, with the file paths handed back for Kotlin to delete.
final class CoreBackupSafetyNetTests: XCTestCase {
    private let suite = "CoreBackupSafetyNetTests"
    private var defaults: UserDefaults!

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    private func call(_ op: String, _ args: [String: Any] = [:], now: Date = Date()) -> [String: Any] {
        let line = CoreBackupChecks.safetyNet(op, args, now: now, defaults: defaults)
        return (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] ?? [:]
    }

    func testTheUndoIsOfferedAfterTheRestoreLandedAndTheCopyGoesWithClear() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("safety-\(UUID().uuidString).noopbak")
        try Data("x".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        XCTAssertEqual(call("backup.safetyNet.recordCopy", ["path": file.path])["ok"] as? Bool, true)
        XCTAssertNil(call("backup.safetyNet.offer")["path"], "nothing to undo before the restore landed")
        XCTAssertNil(call("backup.safetyNet.landed")["remove"])
        XCTAssertEqual(call("backup.safetyNet.offer")["path"] as? String, file.path)
        XCTAssertEqual(call("backup.safetyNet.clear")["remove"] as? String, file.path)
        XCTAssertNil(call("backup.safetyNet.offer")["path"])
    }

    func testARestoreThatFailedDropsItsCopyAndALandedOneStays() {
        // Review 2026-12-18 #2: Android calls `dropUnused` when a restore fails and before one without a copy.
        XCTAssertEqual(call("backup.safetyNet.recordCopy", ["path": "/data/before-restore.noopbak"])["ok"] as? Bool, true)
        XCTAssertEqual(call("backup.safetyNet.dropUnused")["remove"] as? String, "/data/before-restore.noopbak")
        XCTAssertNil(call("backup.safetyNet.landed")["remove"])
        XCTAssertNil(call("backup.safetyNet.offer")["path"], "a later restore without a copy offers no undo")

        XCTAssertEqual(call("backup.safetyNet.recordCopy", ["path": "/data/before-restore.noopbak"])["ok"] as? Bool, true)
        XCTAssertNil(call("backup.safetyNet.landed")["remove"])
        XCTAssertNil(call("backup.safetyNet.dropUnused")["remove"], "the copy of a restore that landed stays")
    }

    func testARelativePathIsRefused() {
        XCTAssertEqual(call("backup.safetyNet.recordCopy", ["path": "before.noopbak"])["error"] as? String, "invalid")
    }
}
