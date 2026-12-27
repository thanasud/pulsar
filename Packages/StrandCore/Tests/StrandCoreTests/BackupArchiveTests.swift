import XCTest
import ZIPFoundation
import GRDB
import StrandCore
import WhoopProtocol
import WhoopStore

/// A `.noopbak` written by the core restores through the core, on every platform the core runs on: the archive
/// verifies after writing, the restore keeps the previous store beside the new one, and a settings entry reaches
/// the caller only after the swap.
final class BackupArchiveTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("backup-archive-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func store(at name: String, day: String) async throws -> URL {
        let url = dir.appendingPathComponent(name)
        let store = try await WhoopStore(path: url.path)
        _ = try await store.upsertDailyMetrics([
            DailyMetric(day: day, totalSleepMin: 420, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil,
                        disturbances: nil, restingHr: 50, avgHrv: 70, recovery: 80, strain: nil,
                        exerciseCount: nil)
        ], deviceId: "my-whoop")
        try await store.checkpointWAL()
        return url
    }

    func testAWrittenBackupVerifiesAndRestoresOverAnotherStore() async throws {
        let source = try await store(at: "source.sqlite", day: "2026-10-01")
        let live = try await store(at: "live.sqlite", day: "2026-09-01")
        let backup = dir.appendingPathComponent("NOOP.noopbak")
        try BackupArchive.writeVerified(dbURL: source, to: backup, settingsJSON: Data("{}".utf8),
                                        manifestJSON: BackupArchive.manifestJSON(appVersion: "1", appBuild: "1",
                                                                                platform: "test"),
                                        scratchRoot: dir)
        XCTAssertEqual(BackupArchive.verifyWritten(at: backup), .intact)

        var appliedSettings: Data?
        var replacedBeforeSwap: Bool?
        let outcome = BackupArchive.restore(from: backup, toDatabaseAt: live.path, scratchRoot: dir,
                                            willReplaceDatabase: {
                                                // Called while the live file is still the old store.
                                                replacedBeforeSwap = FileManager.default.fileExists(atPath: live.path)
                                            },
                                            applySettings: { appliedSettings = $0 })
        XCTAssertEqual(replacedBeforeSwap, true, "an open store hears of the swap before its file goes")
        guard case .imported(let sidecar) = outcome else { return XCTFail("restore failed: \(outcome)") }
        XCTAssertTrue(FileManager.default.fileExists(atPath: sidecar.path), "the previous store is kept beside")
        XCTAssertEqual(appliedSettings, Data("{}".utf8))

        let restored = try await WhoopStore(path: live.path)
        let days = try await restored.dailyMetrics(deviceId: "my-whoop", from: "2026-01-01", to: "2026-12-31")
        XCTAssertEqual(days.map(\.day), ["2026-10-01"], "the backup's rows replaced the live store's")
    }

    /// #2885: a backup written while the app keeps writing holds a database that opens.
    ///
    /// The exporter used to stream the LIVE file into the archive with the pool open, so a WAL checkpoint
    /// could rewrite pages under the reader and the archive ended up around a torn database — complete ZIP,
    /// passing container check, failing `quick_check` at restore. Nothing looked inside the archive, which is
    /// why two daily backups were lost before anyone noticed. The write now archives a consistent snapshot,
    /// and this pins the promise that failed: a backup that finishes restores.
    func testABackupWrittenWhileTheStoreIsBusyRestores() async throws {
        let source = try await store(at: "busy.sqlite", day: "2026-09-01")
        let store = try await WhoopStore(path: source.path)
        // Writes land all through the archive write, exactly as a strap sync does during a daily backup.
        let writing = Task {
            for second in 0..<400 {
                _ = try? await store.insert(Streams(hr: [HRSample(ts: 1_760_000_000 + second, bpm: 60)]),
                                            deviceId: "my-whoop")
            }
        }
        let backup = dir.appendingPathComponent("busy.noopbak")
        try BackupArchive.writeVerified(dbURL: source, to: backup, settingsJSON: nil,
                                        manifestJSON: BackupArchive.manifestJSON(appVersion: "1", appBuild: "1",
                                                                                 platform: "test"),
                                        scratchRoot: dir)
        await writing.value

        XCTAssertEqual(BackupArchive.verifyWritten(at: backup), .intact)
        // The point: the database INSIDE the archive, which is what nobody checked before.
        let live = dir.appendingPathComponent("restored.sqlite")
        let outcome = BackupArchive.restore(from: backup, toDatabaseAt: live.path, scratchRoot: dir,
                                            willReplaceDatabase: {}, applySettings: { _ in })
        guard case .imported = outcome else { return XCTFail("restore failed: \(outcome)") }
        XCTAssertNil(DatabaseIntegrity.quickCheckFailure(atPath: live.path),
                     "the archived database is whole, not a mix of pages from before and after a checkpoint")
        let restored = try await WhoopStore(path: live.path)
        let days = try await restored.dailyMetrics(deviceId: "my-whoop", from: "2026-01-01", to: "2026-12-31")
        XCTAssertEqual(days.map(\.day), ["2026-09-01"], "the snapshot holds what was committed before the write began")
    }

    /// No snapshot is left behind in the scratch directory once the archive is written: a copy of the whole
    /// store sitting around would cost as much room again, on a device that just needed it.
    func testTheSnapshotIsRemovedAfterTheWrite() async throws {
        let source = try await store(at: "tidy.sqlite", day: "2026-10-02")
        let backup = dir.appendingPathComponent("tidy.noopbak")
        try BackupArchive.writeVerified(dbURL: source, to: backup, settingsJSON: nil,
                                        manifestJSON: BackupArchive.manifestJSON(appVersion: "1", appBuild: "1",
                                                                                 platform: "test"),
                                        scratchRoot: dir)
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: dir.path)
            .filter { $0.hasPrefix("backup-snapshot-") }
        XCTAssertEqual(leftovers, [], "the snapshot is cleaned up: \(leftovers)")
    }

    /// The rollback copy kept beside a restore holds the live store as it stood, including rows committed into
    /// the WAL but not yet checkpointed into the main file while the store is open.
    func testTheRollbackCopyIncludesRowsStillInTheWAL() async throws {
        let source = try await store(at: "source.sqlite", day: "2026-10-01")
        let liveURL = dir.appendingPathComponent("live.sqlite")
        let live = try await WhoopStore(path: liveURL.path)
        _ = try await live.upsertDailyMetrics([
            DailyMetric(day: "2026-09-02", totalSleepMin: 400, efficiency: nil, deepMin: nil, remMin: nil,
                        lightMin: nil, disturbances: nil, restingHr: 52, avgHrv: 65, recovery: 70, strain: nil,
                        exerciseCount: nil)
        ], deviceId: "my-whoop")
        XCTAssertTrue(FileManager.default.fileExists(atPath: liveURL.path + "-wal"), "precondition: a WAL is open")
        let backup = dir.appendingPathComponent("NOOP.noopbak")
        try BackupArchive.writeVerified(dbURL: source, to: backup, settingsJSON: Data("{}".utf8),
                                        manifestJSON: BackupArchive.manifestJSON(appVersion: "1", appBuild: "1",
                                                                                platform: "test"),
                                        scratchRoot: dir)
        let outcome = BackupArchive.restore(from: backup, toDatabaseAt: liveURL.path, scratchRoot: dir,
                                            applySettings: { _ in })
        guard case .imported(let sidecar) = outcome else { return XCTFail("restore failed: \(outcome)") }
        _ = live
        let kept = try await WhoopStore(path: sidecar.path)
        let days = try await kept.dailyMetrics(deviceId: "my-whoop", from: "2026-01-01", to: "2026-12-31")
        XCTAssertEqual(days.map(\.day), ["2026-09-02"], "the rollback copy holds the row that was only in the WAL")
    }

    /// The swap must need nothing that can still fail. As it starts, everything it could fall back on disappears
    /// (the extracted backup and the snapshot): the restore used to delete the live store first, find nothing to
    /// copy, find nothing to roll back to, and report the data as kept with no store left.
    func testTheStoreIsNeverMissingOnceTheSwapStarts() async throws {
        let (dir, backup, live) = try await backupAndLiveStore()
        let scratch = dir.appendingPathComponent("scratch")
        let outcome = BackupArchive.restore(from: backup, toDatabaseAt: live.path, scratchRoot: scratch,
                                            willReplaceDatabase: {
                                                let fm = FileManager.default
                                                try? fm.removeItem(at: scratch)
                                                for name in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
                                                where name.hasPrefix("whoop-replaced") {
                                                    try? fm.removeItem(at: dir.appendingPathComponent(name))
                                                }
                                            }, applySettings: { _ in })
        guard case .imported = outcome else { return XCTFail("\(outcome)") }
        let count = try await bpms(live)
        XCTAssertEqual(count, [61])
    }

    /// An app killed as the swap starts: the files as they lie on disk at that moment open as the old store, with
    /// the rows that were still only in its WAL.
    func testAKillBeforeTheSwapLeavesTheOldStore() async throws {
        let (dir, backup, live) = try await backupAndLiveStore()
        let open = try await WhoopStore(path: live.path)
        try await open.insert(Streams(hr: [HRSample(ts: 1_700_000_100, bpm: 73)]), deviceId: "d")
        let crash = dir.appendingPathComponent("crash")
        let outcome = BackupArchive.restore(from: backup, toDatabaseAt: live.path,
                                            scratchRoot: dir.appendingPathComponent("scratch"),
                                            willReplaceDatabase: {
                                                let fm = FileManager.default
                                                try? fm.createDirectory(at: crash, withIntermediateDirectories: true)
                                                for name in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
                                                where name.hasPrefix("live.sqlite") {
                                                    try? fm.copyItem(at: dir.appendingPathComponent(name),
                                                                     to: crash.appendingPathComponent(name))
                                                }
                                            }, applySettings: { _ in })
        guard case .imported = outcome else { return XCTFail("\(outcome)") }
        let old = try await bpms(crash.appendingPathComponent("live.sqlite"))
        XCTAssertEqual(old, [72, 73])
        let new = try await bpms(live)
        XCTAssertEqual(new, [61], "the old WAL is not replayed into the restored store")
        let left = try FileManager.default.contentsOfDirectory(atPath: dir.path)
            .filter { $0.contains(".incoming") || $0.contains(".replaced") }
        XCTAssertEqual(left, [])
    }

    /// The backup cannot be laid beside the store (no room, no permission): the store is not touched, no write to
    /// it is distrusted, and the same restore works once there is room.
    func testARestoreThatCannotLandLeavesTheStoreAndCanBeRetried() async throws {
        let (dir, backup, live) = try await backupAndLiveStore()
        let store = dir.appendingPathComponent("store")
        try FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
        let path = store.appendingPathComponent("live.sqlite")
        for suffix in ["", "-wal", "-shm"] where FileManager.default.fileExists(atPath: live.path + suffix) {
            try FileManager.default.moveItem(atPath: live.path + suffix, toPath: path.path + suffix)
        }
        let before = try Data(contentsOf: path)
        func restore(_ swap: @escaping () -> Void) -> BackupArchive.RestoreOutcome {
            BackupArchive.restore(from: backup, toDatabaseAt: path.path, scratchRoot: dir.appendingPathComponent("scratch"),
                                  willReplaceDatabase: swap, applySettings: { _ in })
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: store.path)
        let failed = restore { XCTFail("nothing was swapped") }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: store.path)
        guard case .failure(.copyFailedKept) = failed else { return XCTFail("\(failed)") }
        XCTAssertEqual(try Data(contentsOf: path), before)
        let retried = restore {}
        guard case .imported = retried else { return XCTFail("the retry: \(retried)") }
        let new = try await bpms(path)
        XCTAssertEqual(new, [61])
    }

    /// Two restores within one second each keep their own rollback copy.
    func testRapidRestoresKeepBothSnapshots() async throws {
        let (dir, backup, live) = try await backupAndLiveStore()
        func restore() throws -> URL {
            let result = BackupArchive.restore(from: backup, toDatabaseAt: live.path, scratchRoot: dir,
                                               applySettings: { _ in })
            guard case .imported(let url) = result else {
                XCTFail("\(result)")
                throw CocoaError(.fileWriteUnknown)
            }
            return url
        }
        let first = try restore()
        let imported = try await bpms(live)
        XCTAssertEqual(imported, [61])
        let second = try restore()
        XCTAssertNotEqual(first.path, second.path)
        let original = try await bpms(first)
        XCTAssertEqual(original, [72])
    }

    /// The rename fails after the WAL was set aside. By then the old store's file holds the WAL's commits itself,
    /// which is what an app killed at that point is left with.
    func testARenameThatFailsLeavesTheOldStoreWithItsWALCommits() async throws {
        let (dir, backup, live) = try await backupAndLiveStore()
        let open = try await WhoopStore(path: live.path)
        try await open.insert(Streams(hr: [HRSample(ts: 1_700_000_100, bpm: 73)]), deviceId: "d")
        let fm = FileManager.default
        let before = dir.appendingPathComponent("before.sqlite")
        try fm.copyItem(at: live, to: before)
        let result = BackupArchive.restore(from: backup, toDatabaseAt: live.path, scratchRoot: dir,
                                           willReplaceDatabase: {
            for name in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] where name.contains(".incoming-") {
                try? fm.removeItem(at: dir.appendingPathComponent(name))
            }
        }, didReplaceDatabase: { XCTFail("nothing was replaced, so nothing may be distrusted") },
        applySettings: { _ in XCTFail("settings applied") })
        guard case .failure(.copyFailedKept) = result else { return XCTFail("\(result)") }
        let alone = dir.appendingPathComponent("alone.sqlite")
        try fm.copyItem(at: live, to: alone)
        let main = try await bpms(alone), old = try await bpms(before), kept = try await bpms(live)
        XCTAssertEqual(old, [72], "precondition: 73 was only in the WAL")
        XCTAssertEqual(main, [72, 73])
        XCTAssertEqual(kept, [72, 73])
        withExtendedLifetime(open) {}
    }

    /// A manual copy picked together with its WAL: the WAL's rows are in the restored store, and the picked files
    /// are not needed once the swap starts and are not changed before it.
    func testLegacyWALIsStagedBeforeSwap() async throws {
        let (dir, _, live) = try await backupAndLiveStore()
        let source = dir.appendingPathComponent("source.sqlite")
        let open = try await WhoopStore(path: source.path)
        try await open.insert(Streams(hr: [HRSample(ts: 1_700_000_100, bpm: 63)]), deviceId: "d")
        let picked = dir.appendingPathComponent("picked.sqlite")
        for suffix in ["", "-wal"] {
            try FileManager.default.copyItem(atPath: source.path + suffix, toPath: picked.path + suffix)
        }
        let picks = ["", "-wal"].map { URL(fileURLWithPath: picked.path + $0) }
        let bytes = try picks.map { try Data(contentsOf: $0) }
        let result = BackupArchive.restore(from: picked, toDatabaseAt: live.path, scratchRoot: dir,
                                            willReplaceDatabase: {
            XCTAssertEqual(try? picks.map { try Data(contentsOf: $0) }, bytes)
            picks.forEach { try? FileManager.default.removeItem(at: $0) }
        }, applySettings: { _ in })
        guard case .imported = result else { return XCTFail("\(result)") }
        let restored = try await bpms(live)
        XCTAssertEqual(restored, [61, 63])
    }

    func testDamagedStageDoesNotClaimRollback() async throws {
        let (dir, _, live) = try await backupAndLiveStore()
        let picked = dir.appendingPathComponent("picked.sqlite")
        try Data(contentsOf: dir.appendingPathComponent("source.sqlite")).prefix(512).write(to: picked)
        try Data().write(to: URL(fileURLWithPath: picked.path + "-shm"))
        let result = BackupArchive.restore(from: picked, toDatabaseAt: live.path, scratchRoot: dir,
                                            willReplaceDatabase: { XCTFail("swap started") }, applySettings: { _ in })
        guard case .failure(.damaged) = result else { return XCTFail("\(result)") }
    }

    /// A connection that keeps reading stops the old WAL from being folded in. The restore then replaces nothing,
    /// says so and leaves no copy behind; once the reader is done, the same restore works.
    func testARestoreIsRefusedWhileTheOldWALCannotBeFolded() async throws {
        let (dir, backup, live) = try await backupAndLiveStore()
        var configuration = Configuration()
        configuration.allowsUnsafeTransactions = true
        let reader = try DatabaseQueue(path: live.path, configuration: configuration)
        try await reader.writeWithoutTransaction { db in
            try db.execute(sql: "BEGIN")
            _ = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM hrSample")
        }
        let open = try await WhoopStore(path: live.path)
        try await open.insert(Streams(hr: [HRSample(ts: 1_700_000_100, bpm: 73)]), deviceId: "d")
        let refused = BackupArchive.restore(from: backup, toDatabaseAt: live.path, scratchRoot: dir,
                                            willReplaceDatabase: { XCTFail("nothing is replaced") },
                                            applySettings: { _ in XCTFail("settings applied") })
        guard case .failure(.copyFailedKept) = refused else { return XCTFail("\(refused)") }
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertEqual(names.filter { $0.contains(".incoming") || $0.contains("replaced") }, [])
        try await open.insert(Streams(hr: [HRSample(ts: 1_700_000_200, bpm: 74)]), deviceId: "d")
        let kept = try await bpms(live)
        XCTAssertEqual(kept, [72, 73, 74], "the store still takes writes")

        try await reader.writeWithoutTransaction { try $0.execute(sql: "COMMIT") }
        let retried = BackupArchive.restore(from: backup, toDatabaseAt: live.path, scratchRoot: dir,
                                            applySettings: { _ in })
        guard case .imported(let sidecar) = retried else { return XCTFail("the retry: \(retried)") }
        let new = try await bpms(live), rollback = try await bpms(sidecar)
        XCTAssertEqual(new, [61])
        XCTAssertEqual(rollback, [72, 73, 74])
        withExtendedLifetime(open) {}
    }

    /// From the fold until the caller has been told of the swap nobody can commit to the old store, so nothing lands in
    /// a WAL that is about to go or counts as stored after it. Reading goes on.
    func testNothingCanCommitToTheOldStoreDuringTheSwap() async throws {
        let (dir, backup, live) = try await backupAndLiveStore()
        let writer = try DatabaseQueue(path: live.path)
        var refusals: [ResultCode?] = [], reads: [Int?] = []
        let commit = {
            reads.append(try? writer.read { try Int.fetchOne($0, sql: "SELECT bpm FROM hrSample") })
            do {
                try writer.write { try $0.execute(sql: "DELETE FROM hrSample") }
                refusals.append(nil)
            } catch { refusals.append((error as? DatabaseError)?.resultCode) }
        }
        let result = BackupArchive.restore(from: backup, toDatabaseAt: live.path, scratchRoot: dir,
                                           willReplaceDatabase: commit, didReplaceDatabase: commit,
                                           applySettings: { _ in })
        guard case .imported = result else { return XCTFail("\(result)") }
        // Once the file is replaced, Apple's SQLite may refuse the old connection altogether.
        XCTAssertEqual(refusals.count, 2)
        XCTAssertEqual(refusals.first, .SQLITE_BUSY)
        XCTAssertFalse(refusals.contains(nil), "a commit went through")
        XCTAssertEqual(reads.first, 72)
        let new = try await bpms(live)
        XCTAssertEqual(new, [61])
    }

    /// A commit made while the rollback copy is being written is in that copy or is refused. It used to be stored,
    /// folded into the old store and then replaced with it: in neither the copy nor the restored store.
    func testACommitDuringTheRollbackCopyIsNotLost() async throws {
        let (dir, backup, live) = try await backupAndLiveStore()
        let writer = try DatabaseQueue(path: live.path)
        try await writer.write { db in   // enough pages that copying them takes a moment
            try db.execute(sql: "CREATE TABLE ballast (b BLOB)")
            for _ in 0..<64 { try db.execute(sql: "INSERT INTO ballast VALUES (randomblob(1000000))") }
        }
        let attempt = Task.detached { () -> Bool in
            let deadline = Date().addingTimeInterval(20)
            while Date() < deadline {
                let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
                if names.contains(where: { $0.hasPrefix("whoop-replaced-") }) {
                    return (try? writer.writeWithoutTransaction {
                        try $0.execute(sql: "INSERT INTO hrSample (deviceId, ts, bpm) VALUES ('d', 1700000100, 73)")
                    }) != nil
                }
                usleep(200)
            }
            XCTFail("no rollback copy appeared")
            return false
        }
        let result = BackupArchive.restore(from: backup, toDatabaseAt: live.path, scratchRoot: dir,
                                           applySettings: { _ in })
        let stored = await attempt.value
        guard case .imported(let sidecar) = result else { return XCTFail("\(result)") }
        let kept = try await bpms(sidecar)
        XCTAssertEqual(kept, stored ? [72, 73] : [72], "the writer was told its row was \(stored ? "stored" : "refused")")
    }

    /// A damaged store is what a restore is for: that its WAL cannot be folded must not stop it.
    func testADamagedStoreCanStillBeReplaced() async throws {
        let (dir, backup, live) = try await backupAndLiveStore()
        let file = try FileHandle(forUpdating: live)
        try file.seek(toOffset: 100)
        try file.write(contentsOf: Data(repeating: 0xFF, count: 64))
        try file.close()
        XCTAssertNotNil(DatabaseIntegrity.quickCheckFailure(atPath: live.path), "precondition: the store is damaged")
        let result = BackupArchive.restore(from: backup, toDatabaseAt: live.path, scratchRoot: dir,
                                           applySettings: { _ in })
        guard case .imported = result else { return XCTFail("\(result)") }
        let new = try await bpms(live)
        XCTAssertEqual(new, [61])
    }

    /// A killed restore leaves its staged copy, as large as a database. The next restore removes it, but neither
    /// the picked file, should it be one, nor anything else that merely has a similar name.
    func testTheNextRestoreRemovesOnlyLeftoverStages() async throws {
        let (dir, _, live) = try await backupAndLiveStore()
        let fm = FileManager.default
        func beside(_ suffix: String) -> URL { URL(fileURLWithPath: live.path + ".incoming-" + suffix) }
        let picked = beside("00000000")
        try fm.copyItem(at: dir.appendingPathComponent("source.sqlite"), to: picked)
        let bytes = try Data(contentsOf: picked)
        let leftovers = ["0A1B2C3D", "0A1B2C3D-wal", "0A1B2C3D-shm"].map(beside)
        let others = ["notes.txt", "old", "0A1B2C3D.txt", "0A1B2C3D4", "0a1b2c3e"].map(beside)
        for url in leftovers + others { try Data("half a copy".utf8).write(to: url) }
        let folders = ["notes", "FFFFFFFF"].map(beside)
        for url in folders {
            try fm.createDirectory(at: url, withIntermediateDirectories: false)
            try Data("mine".utf8).write(to: url.appendingPathComponent("file"))
        }
        let link = beside("EEEEEEEE")
        try fm.createSymbolicLink(at: link, withDestinationURL: folders[0])

        let result = BackupArchive.restore(from: picked, toDatabaseAt: live.path, scratchRoot: dir,
                                           applySettings: { _ in })
        guard case .imported = result else { return XCTFail("\(result)") }
        XCTAssertEqual(try Data(contentsOf: picked), bytes)
        for url in leftovers { XCTAssertFalse(fm.fileExists(atPath: url.path), url.lastPathComponent) }
        for url in others + folders.map({ $0.appendingPathComponent("file") }) + [link] {
            XCTAssertTrue(fm.fileExists(atPath: url.path), url.lastPathComponent)
        }
        let restored = try await bpms(live)
        XCTAssertEqual(restored, [61])
    }

    /// While a store is being replaced, a second restore of it is refused; one into another file (a backup check)
    /// is not.
    func testOnlyRestoresOfTheSameStoreExcludeEachOther() async throws {
        let (dir, backup, live) = try await backupAndLiveStore()
        let other = dir.appendingPathComponent("other.sqlite")
        func restore(to url: URL, _ swap: (() -> Void)? = nil) -> BackupArchive.RestoreOutcome {
            BackupArchive.restore(from: backup, toDatabaseAt: url.path, scratchRoot: dir, willReplaceDatabase: swap,
                                  applySettings: { _ in })
        }
        let result = restore(to: live) {
            guard case .failure = restore(to: live) else { return XCTFail("the same store was restored twice at once") }
            guard case .imported = restore(to: other) else { return XCTFail("a check was refused") }
        }
        guard case .imported = result else { return XCTFail("\(result)") }
        _ = try await bpms(live)
        let again = restore(to: live)
        guard case .imported = again else { return XCTFail("the store stayed claimed: \(again)") }
    }

    /// A folder with a backup holding one reading of 61 bpm and a closed store holding one of 72.
    private func backupAndLiveStore() async throws -> (dir: URL, backup: URL, live: URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("restore-swap-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        func make(_ name: String, bpm: Int) async throws -> URL {
            let url = dir.appendingPathComponent(name)
            let store = try await WhoopStore(path: url.path)
            try await store.insert(Streams(hr: [HRSample(ts: 1_700_000_000, bpm: bpm)]), deviceId: "d")
            try await store.checkpointWAL()
            return url
        }
        let source = try await make("source.sqlite", bpm: 61)
        let backup = dir.appendingPathComponent("b.noopbak")
        try BackupArchive.writeZip(dbURL: source, to: backup, settingsJSON: nil,
                                   manifestJSON: BackupArchive.manifestJSON(appVersion: "1", appBuild: "1", platform: "test"),
                                   scratchRoot: dir)
        return (dir, backup, try await make("live.sqlite", bpm: 72))
    }

    private func bpms(_ url: URL) async throws -> [Int] {
        try await WhoopStore(path: url.path).hrSamples(deviceId: "d", from: 0, to: Int.max, limit: 10).map(\.bpm)
    }

    func testAFileThatIsNotABackupLeavesTheStoreAlone() async throws {
        let live = try await store(at: "live.sqlite", day: "2026-09-01")
        let junk = dir.appendingPathComponent("junk.noopbak")
        try Data("not a backup".utf8).write(to: junk)
        let outcome = BackupArchive.restore(from: junk, toDatabaseAt: live.path, scratchRoot: dir,
                                            willReplaceDatabase: { XCTFail("a refused file never swaps the store") },
                                            applySettings: { _ in XCTFail("no settings from a failed restore") })
        guard case .failure(.notSQLite) = outcome else { return XCTFail("expected notSQLite, got \(outcome)") }
    }

    /// A Room store zipped as an Android `.noopbak`: Room's bookkeeping and one heart-rate second.
    private func roomBackup() throws -> URL {
        let room = dir.appendingPathComponent("room.sqlite")
        let queue = try DatabaseQueue(path: room.path)
        try queue.write { db in
            try db.execute(sql: """
                CREATE TABLE room_master_table (id INTEGER PRIMARY KEY, identity_hash TEXT);
                CREATE TABLE hrSample (deviceId TEXT NOT NULL, ts INTEGER NOT NULL, bpm INTEGER NOT NULL,
                    synced INTEGER NOT NULL DEFAULT 0, PRIMARY KEY (deviceId, ts));
                CREATE TABLE dismissedWorkout (deviceId TEXT NOT NULL, startTs INTEGER NOT NULL,
                    endTs INTEGER NOT NULL, PRIMARY KEY (deviceId, startTs));
                INSERT INTO hrSample VALUES ('aa:bb', 1760054400, 61, 0);
                INSERT INTO dismissedWorkout VALUES ('aa:bb-noop', 10, 20);
                """)
        }
        try queue.close()
        let backup = dir.appendingPathComponent("android.noopbak")
        try BackupArchive.writeZip(dbURL: room, to: backup, settingsJSON: nil,
                                   manifestJSON: BackupArchive.manifestJSON(appVersion: "1", appBuild: "1",
                                                                           platform: "android"),
                                   scratchRoot: dir)
        return backup
    }

    func testARoomBackupIsRefusedWithoutAConverterAndRestoresThroughOne() async throws {
        let live = try await store(at: "live.sqlite", day: "2026-09-01")
        let backup = try roomBackup()
        let refused = BackupArchive.restore(from: backup, toDatabaseAt: live.path, scratchRoot: dir,
                                            applySettings: { _ in })
        guard case .failure(.foreignBackup) = refused else { return XCTFail("expected foreignBackup, got \(refused)") }

        var report: RoomStoreAdoption.Report?
        let outcome = BackupArchive.restore(from: backup, toDatabaseAt: live.path, scratchRoot: dir,
                                            adoptRoomStore: { room, destination in
                                                report = try RoomStoreAdoption.convert(roomPath: room.path,
                                                                                       toStoreAt: destination.path)
                                            },
                                            applySettings: { _ in })
        guard case .imported = outcome else { return XCTFail("restore failed: \(outcome)") }
        XCTAssertEqual(report?.copiedRows["hrSample"], 1)
        XCTAssertEqual(report?.dismissedWorkoutTokens, ["10:20"])

        let restored = try await WhoopStore(path: live.path)
        let samples = try await restored.hrSamples(deviceId: "aa:bb", from: 0, to: Int.max, limit: 10)
        XCTAssertEqual(samples.map(\.bpm), [61], "the Room backup's history is the store now")
        let recipe = try await restored.cursor("noopai:analysisRecipeVersion")
        XCTAssertEqual(recipe, 0)
    }

    private func fileBytes(_ url: URL) throws -> Int64 {
        (try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
    }

    private func databaseEntryBytes(in backup: URL) throws -> Int64 {
        let archive = try Archive(url: backup, accessMode: .read)
        let entry = try XCTUnwrap(archive.first { $0.path == BackupArchive.entryName })
        return Int64(entry.uncompressedSize)
    }

    /// The database inside a backup is the compacted store: a store whose rows were mostly deleted keeps
    /// their pages as free pages, and those no longer travel. The archive still verifies against its
    /// fingerprint, restores, opens at this build's newest migration and holds every row the store held.
    func testABackupCarriesTheCompactedStoreAndRestoresEveryRow() async throws {
        let source = try await store(at: "source.sqlite", day: "2026-10-01")
        let live = try await WhoopStore(path: source.path)
        let payload = Data(repeating: 0x5A, count: 4_096)
        try await live.registryWriter.write { db in
            try db.execute(sql: "CREATE TABLE padding (id INTEGER PRIMARY KEY, blob BLOB)")
            for _ in 0..<2_000 { try db.execute(sql: "INSERT INTO padding (blob) VALUES (?)", arguments: [payload]) }
        }
        try await live.registryWriter.write { db in try db.execute(sql: "DELETE FROM padding WHERE id % 4 != 0") }
        _ = try await live.insert(Streams(hr: (0..<600).map { HRSample(ts: 1_760_000_000 + $0, bpm: 55 + $0 % 40) }),
                                  deviceId: "my-whoop")
        try await live.checkpointWAL()
        let liveBytes = try fileBytes(source)
        let liveMigrations = try await live.registryWriter.read { db in
            try String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations ORDER BY 1")
        }
        XCTAssertTrue(liveMigrations.contains("v103-compact-stepSample"), "precondition: the store is at v103")

        let backup = dir.appendingPathComponent("compact.noopbak")
        try BackupArchive.writeVerified(dbURL: source, to: backup, settingsJSON: nil,
                                        manifestJSON: BackupArchive.manifestJSON(appVersion: "1", appBuild: "1",
                                                                                 platform: "test"),
                                        scratchRoot: dir)

        let stored = try databaseEntryBytes(in: backup)
        XCTAssertLessThan(stored, liveBytes / 2,
                          "the backup holds the compacted store (\(stored) bytes), not the live file (\(liveBytes))")
        XCTAssertEqual(BackupArchive.verifyContents(at: backup), .verified,
                       "the fingerprint is the one of the bytes the archive holds")

        let target = dir.appendingPathComponent("restored.sqlite")
        let outcome = BackupArchive.restore(from: backup, toDatabaseAt: target.path, scratchRoot: dir,
                                            applySettings: { _ in })
        guard case .imported = outcome else { return XCTFail("restore failed: \(outcome)") }
        let restored = try await WhoopStore(path: target.path)
        XCTAssertNil(DatabaseIntegrity.quickCheckFailure(atPath: target.path))
        let (padding, migrations) = try await restored.registryWriter.read { db in
            (try Int.fetchAll(db, sql: "SELECT id FROM padding ORDER BY id"),
             try String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations ORDER BY 1"))
        }
        XCTAssertEqual(padding, Array(stride(from: 4, through: 2_000, by: 4)), "the same rows, ids unchanged")
        XCTAssertEqual(migrations, liveMigrations, "the restored store is at the migration it was written at")
        let liveHR = try await live.hrSamples(deviceId: "my-whoop", from: 0, to: Int.max, limit: 1_000)
        let restoredHR = try await restored.hrSamples(deviceId: "my-whoop", from: 0, to: Int.max, limit: 1_000)
        XCTAssertEqual(restoredHR.count, 600)
        XCTAssertEqual(restoredHR.map(\.ts), liveHR.map(\.ts))
        XCTAssertEqual(restoredHR.map(\.bpm), liveHR.map(\.bpm))
        let days = try await restored.dailyMetrics(deviceId: "my-whoop", from: "2026-01-01", to: "2026-12-31")
        XCTAssertEqual(days.map(\.day), ["2026-10-01"])
    }

    /// Whether a restore asks before it extracts depends on the database INSIDE the backup (the decompressed
    /// entry, `maxSQLiteBytes`), and since that copy is compacted it can be well under the live file. The export
    /// that warns "restoring it will ask you to confirm" reads the same figure from the archive it wrote, so
    /// the warning and the restore cannot disagree.
    func testTheRestoreCeilingIsReadFromTheDatabaseTheBackupHolds() async throws {
        let source = try await store(at: "ceiling.sqlite", day: "2026-10-05")
        let live = try await WhoopStore(path: source.path)
        let payload = Data(repeating: 0x5A, count: 4_096)
        try await live.registryWriter.write { db in
            try db.execute(sql: "CREATE TABLE padding (id INTEGER PRIMARY KEY, blob BLOB)")
            for _ in 0..<1_000 { try db.execute(sql: "INSERT INTO padding (blob) VALUES (?)", arguments: [payload]) }
            try db.execute(sql: "DELETE FROM padding")
        }
        try await live.checkpointWAL()
        let backup = dir.appendingPathComponent("ceiling.noopbak")
        try BackupArchive.writeVerified(dbURL: source, to: backup, settingsJSON: nil,
                                        manifestJSON: BackupArchive.manifestJSON(appVersion: "1", appBuild: "1",
                                                                                 platform: "test"),
                                        scratchRoot: dir)

        let measured = try XCTUnwrap(BackupArchive.databaseBytes(inBackupAt: backup))
        XCTAssertEqual(measured, try databaseEntryBytes(in: backup), "the figure is the entry the restore counts")
        XCTAssertLessThan(measured, try fileBytes(source), "the compacted entry, not the live file")

        let junk = dir.appendingPathComponent("junk.noopbak")
        try Data("not a backup".utf8).write(to: junk)
        XCTAssertNil(BackupArchive.databaseBytes(inBackupAt: junk))
        XCTAssertNil(BackupArchive.databaseBytes(inBackupAt: dir.appendingPathComponent("missing.noopbak")))
    }

    /// A backup written before the copy was compacted holds the store page for page, free pages included.
    /// Such a file still verifies against its fingerprint and restores as it always did.
    func testABackupWrittenPageForPageStillVerifiesAndRestores() async throws {
        let source = try await store(at: "older.sqlite", day: "2026-10-03")
        // The copy the backup used to make: SQLite's online backup API, every page of the file.
        let pageForPage = dir.appendingPathComponent("page-for-page.sqlite")
        let from = try DatabaseQueue(path: source.path)
        let into = try DatabaseQueue(path: pageForPage.path)
        try from.backup(to: into)
        try await into.writeWithoutTransaction { db in _ = try db.checkpoint(.truncate) }
        try into.close()
        try from.close()
        let backup = dir.appendingPathComponent("older.noopbak")
        try BackupArchive.writeZip(dbURL: pageForPage, to: backup, settingsJSON: nil,
                                   manifestJSON: BackupArchive.manifestJSON(appVersion: "1", appBuild: "1",
                                                                           platform: "apple"),
                                   scratchRoot: dir)
        XCTAssertEqual(BackupArchive.verifyContents(at: backup), .verified)

        let live = try await store(at: "live.sqlite", day: "2026-09-01")
        let outcome = BackupArchive.restore(from: backup, toDatabaseAt: live.path, scratchRoot: dir,
                                            applySettings: { _ in })
        guard case .imported = outcome else { return XCTFail("an older backup restores as before, got \(outcome)") }
        let restored = try await WhoopStore(path: live.path)
        let days = try await restored.dailyMetrics(deviceId: "my-whoop", from: "2026-01-01", to: "2026-12-31")
        XCTAssertEqual(days.map(\.day), ["2026-10-03"])
    }

    func testTheOriginOfABackupComesFromItsMigratorTable() {
        XCTAssertEqual(BackupArchive.backupOrigin(of: ["grdb_migrations", "device"]), .mac)
        XCTAssertEqual(BackupArchive.backupOrigin(of: ["room_master_table"]), .android)
        XCTAssertEqual(BackupArchive.backupOrigin(of: ["android_metadata", "sqlite_sequence"]), .android)
        XCTAssertEqual(BackupArchive.backupOrigin(of: []), .unknown)
    }

    func testAnOversizedExtraEntryIsSkippedAndTheDatabaseStillRestores() async throws {
        let source = try await store(at: "source-extra-big.sqlite", day: "2026-10-10")
        let live = try await store(at: "live-extra-big.sqlite", day: "2026-09-01")
        let backup = dir.appendingPathComponent("extra-big.noopbak")
        let oversized = Data(repeating: 0x41, count: Int(BackupArchive.maxExtraEntryBytes) + 1)
        let small = Data("{\"v\":1}".utf8)
        try BackupArchive.writeVerified(dbURL: source, to: backup, settingsJSON: nil,
                                        manifestJSON: BackupArchive.manifestJSON(appVersion: "1", appBuild: "1",
                                                                                 platform: "test"),
                                        extraJSON: ["big.json": oversized, "small.json": small],
                                        scratchRoot: dir)

        var applied: [String: Data] = [:]
        let outcome = BackupArchive.restore(from: backup, toDatabaseAt: live.path, scratchRoot: dir,
                                            wantedExtraEntries: ["big.json", "small.json"],
                                            applyExtraEntry: { name, data in applied[name] = data },
                                            applySettings: { _ in })
        guard case .imported = outcome else { return XCTFail("expected imported, got \(outcome)") }
        XCTAssertNil(applied["big.json"], "oversized extra entry must be skipped")
        XCTAssertEqual(applied["small.json"], small, "other extra entries still arrive")
        let restored = try await WhoopStore(path: live.path)
        let days = try await restored.dailyMetrics(deviceId: "my-whoop", from: "2026-01-01", to: "2026-12-31")
        XCTAssertEqual(days.map(\.day), ["2026-10-10"])
    }

    func testADamagedExtraEntryIsSkippedAndTheDatabaseStillRestores() async throws {
        let source = try await store(at: "source-extra-bad.sqlite", day: "2026-10-11")
        let live = try await store(at: "live-extra-bad.sqlite", day: "2026-09-01")
        let backup = dir.appendingPathComponent("extra-bad.noopbak")
        let marker = Data("MARKER_EXTRA_PAYLOAD_FOR_CORRUPTION_TEST".utf8)
        try BackupArchive.writeZip(dbURL: source, to: backup, settingsJSON: nil,
                                   manifestJSON: BackupArchive.manifestJSON(appVersion: "1", appBuild: "1",
                                                                            platform: "test"),
                                   extraJSON: ["bad.json": marker],
                                   scratchRoot: dir)

        // Flip a byte inside bad.json's local entry payload so CRC32 fails on extraction.
        var bytes = try Data(contentsOf: backup)
        let nameData = Data("bad.json".utf8)
        let localSig = Data([0x50, 0x4B, 0x03, 0x04])
        var cursor = bytes.startIndex
        var payloadOffset: Int?
        while let sigRange = bytes.range(of: localSig, in: cursor..<bytes.endIndex) {
            let headerStart = sigRange.lowerBound
            let nameStart = headerStart + 30
            guard nameStart + nameData.count <= bytes.endIndex else { break }
            let extraLen = Int(bytes[headerStart + 28]) | (Int(bytes[headerStart + 29]) << 8)
            let nameLen = Int(bytes[headerStart + 26]) | (Int(bytes[headerStart + 27]) << 8)
            if nameLen == nameData.count, bytes[nameStart..<(nameStart + nameLen)] == nameData {
                payloadOffset = nameStart + nameLen + extraLen
                break
            }
            cursor = sigRange.upperBound
        }
        let offset = try XCTUnwrap(payloadOffset, "bad.json local header not found")
        bytes[offset] ^= 0xFF
        try bytes.write(to: backup)

        var applied: [String: Data] = [:]
        let outcome = BackupArchive.restore(from: backup, toDatabaseAt: live.path, scratchRoot: dir,
                                            wantedExtraEntries: ["bad.json"],
                                            applyExtraEntry: { name, data in applied[name] = data },
                                            applySettings: { _ in })
        guard case .imported = outcome else { return XCTFail("expected imported, got \(outcome)") }
        XCTAssertNil(applied["bad.json"], "damaged extra entry must be skipped")
        let restored = try await WhoopStore(path: live.path)
        let days = try await restored.dailyMetrics(deviceId: "my-whoop", from: "2026-01-01", to: "2026-12-31")
        XCTAssertEqual(days.map(\.day), ["2026-10-11"])
    }
}
