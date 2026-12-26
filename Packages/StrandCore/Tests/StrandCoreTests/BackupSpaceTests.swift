import XCTest
import GRDB
import StrandCore
import WhoopStore

/// The free space a backup asks for before it starts, so a full phone is told so instead of being filled up.
final class BackupSpaceTests: XCTestCase {
    private var dir: URL!
    private let margin: Int64 = 64 * 1024 * 1024

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("backup-space-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    /// An open WAL store like the app's, with `rows` rows of 4 KB.
    private func pool(rows: Int) throws -> DatabasePool {
        let pool = try DatabasePool(path: dir.appendingPathComponent("live.sqlite").path)
        try pool.write { db in
            try db.execute(sql: "CREATE TABLE sample (id INTEGER PRIMARY KEY, blob BLOB)")
            for _ in 0..<rows {
                try db.execute(sql: "INSERT INTO sample (blob) VALUES (?)", arguments: [Data(repeating: 0x5A, count: 4_096)])
            }
        }
        return pool
    }

    /// The rows are still in the write-ahead log here, as they are when a sync keeps the checkpoint from running.
    func testTheAnswerCoversTheCopyIncludingWhatIsStillInTheLog() throws {
        let live = try pool(rows: 2_000)
        let needed = try XCTUnwrap(BackupArchive.spaceNeeded(toBackUpDatabaseAt: live.path))
        let copy = dir.appendingPathComponent("copy.sqlite").path
        try LiveDatabaseCopy.copy(fromPath: live.path, toPath: copy)
        let copied = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: copy)[.size] as? NSNumber).int64Value
        XCTAssertGreaterThan(copied, 8_000_000, "precondition: the copy holds the rows from the log")
        XCTAssertGreaterThanOrEqual(needed - margin, copied)
        XCTAssertLessThan(needed - margin, copied * 5 / 4, "nor much more than the copy, or it refuses backups that fit")
    }

    func testDeletedRowsAreNotAskedFor() throws {
        let live = try pool(rows: 2_000)
        let before = try XCTUnwrap(BackupArchive.spaceNeeded(toBackUpDatabaseAt: live.path))
        try live.write { db in try db.execute(sql: "DELETE FROM sample WHERE id > 200") }
        let after = try XCTUnwrap(BackupArchive.spaceNeeded(toBackUpDatabaseAt: live.path))
        XCTAssertLessThan(after - margin, (before - margin) / 2)
    }

    func testAMissingDatabaseHasNoAnswer() {
        XCTAssertNil(BackupArchive.spaceNeeded(toBackUpDatabaseAt: dir.appendingPathComponent("none.sqlite").path))
    }
}
