import Crypto
import Foundation
import GRDB   // re-exports the SQLite C API on every platform (Apple's SQLite3 module, CSQLite elsewhere)
import StrandImport
import WhoopStore
import ZIPFoundation
#if canImport(Android)
import Android   // errno
#endif

/// The `.noopbak` file format (moved from the app's `DataBackup`, Android plan B3 step 6): a deflate ZIP with the
/// SQLite store under `noop-backup.sqlite`, an optional `settings.json` and a provenance manifest; the write-time
/// verification; and the hardened restore with its snapshot and rollback. The app keeps the file pickers, the
/// settings it adds and re-applies, and the translated messages.
public enum BackupArchive {
    /// The database paths a restore is replacing right now. Two restores of one store would swap over each other's
    /// files; restores of different stores (a backup check unpacks into its own folder) may overlap.
    private static var replacing: Set<String> = []
    private static let replacingLock = NSLock()

    /// The cause a failure carries when the disk is full, whatever the layer below called it.
    public static let noSpaceCause = "noSpace"

    /// The technical cause of a failure for the log and the diagnostics, without a path or a file name.
    public static func cause(_ error: Error) -> String {
        ImportProblem.isOutOfSpace(error) ? noSpaceCause : ImportFailure(error).technical
    }

    /// Canonical entry name for the SQLite inside a `.noopbak` ZIP. Matches the Android exporter so
    /// a backup produced on either platform restores on the other.
    public static let entryName = "noop-backup.sqlite"
    /// The largest database a restore extracts without the wearer's go-ahead: 5 GiB, since a year of raw
    /// strap history passes 2 GiB (fork, 2026-11-01).
    public static let maxSQLiteBytes: Int64 = 5_368_709_120
    static let maxSettingsBytes: Int64 = 1_048_576
    /// Ceiling for one of the FURTHER optional JSON entries a caller may add (`extraJSON`), measured on
    /// the decompressed stream like every cap here. Larger than `settings.json`, which is a short
    /// whitelist, because such an entry carries a feature's own state (the coach's remembered facts,
    /// goals and plans); small enough that a zip bomb dressed as one cannot expand into anything.
    public static let maxExtraEntryBytes: Int64 = 8_388_608

    /// The smallest a real database entry can be: SQLite's own file header is exactly this long, so
    /// anything shorter cannot be a database whatever else it looks like.
    public static let minimumEntryBytes: UInt32 = 100

    /// Whether the `.noopbak` at `url` is a COMPLETE archive carrying a plausible database entry.
    ///
    /// #1014 (write-side): the SOURCE is verified before archiving, but the PRODUCED file can still be
    /// torn by a full disk, a dying filesystem, or a cloud client that drops the tail mid-write, and such
    /// a truncated `.noopbak` otherwise "restores" into an empty store, caught only by the import-side
    /// quick_check much later, when the original may be long gone.
    ///
    /// Opening an `Archive` for reading parses the CENTRAL DIRECTORY, which lives at the end of a ZIP, so
    /// a file cut short does not open at all. That is cheap (an index read, no extraction) and is what
    /// makes this catch truncation rather than merely mis-content.
    ///
    /// Extracted from `writeVerifiedBackupZip` so it can be driven against hand-built archives: this
    /// guard has protected every export since #1014 and, until now, had no test of its own. The Android
    /// twin is `DataBackup.hasEndOfCentralDirectory` plus `backupStreamIsIntact`, which has to find the
    /// end record itself because `ZipInputStream` never looks for one.
    /// What a post-write check concluded about the file just produced.
    ///
    /// `unverifiable` exists so that failing to READ a backup is never mistaken for evidence against it.
    /// The caller DELETES a `torn` file, and deleting on "we could not look" would let a transient read
    /// failure destroy a backup that was perfectly good. Twin of the Android `BackupWriteVerdict`.
    public enum WriteVerdict: Equatable { case intact, torn, unverifiable }

    /// Re-read the `.noopbak` just written to `url` and say what it looks like.
    ///
    /// Unreadable is its own answer rather than a bad one: it says nothing about the CONTENT, and the
    /// caller's response to `torn` is destructive. Past that gate a file that will not open as an
    /// archive really is torn, because opening one only reads the central directory a complete ZIP has.
    public static func verifyWritten(at url: URL) -> WriteVerdict {
        guard FileManager.default.isReadableFile(atPath: url.path) else { return .unverifiable }
        guard let written = try? Archive(url: url, accessMode: .read, pathEncoding: nil),
              let dbEntry = written.first(where: { ($0.path as NSString).lastPathComponent == entryName }),
              dbEntry.uncompressedSize >= minimumEntryBytes else { return .torn }
        return .intact
    }

    /// The size of the database a `.noopbak` holds, decompressed, read from its central directory; nil when the
    /// file does not open as an archive or holds no database entry. This is the figure a restore counts against
    /// `maxSQLiteBytes`, and since the copy inside a backup is compacted it can be well under the live store's
    /// file, so an export that warns about the ceiling reads it here rather than from the store.
    public static func databaseBytes(inBackupAt url: URL) -> Int64? {
        guard let archive = try? Archive(url: url, accessMode: .read, pathEncoding: nil),
              let entry = archive.first(where: { ($0.path as NSString).lastPathComponent == entryName })
        else { return nil }
        return Int64(clamping: entry.uncompressedSize)
    }

    /// The manifest field that carries the SHA-256 of the database entry, as 64 lowercase hex digits. It is
    /// computed from the snapshot that passed `quick_check`, so a file whose database still hashes to it
    /// holds exactly that checked database. Readers that do not know the field skip it, which keeps a
    /// `.noopbak` moving between this fork and upstream in both directions.
    public static let fingerprintKey = "databaseSha256"

    /// What reading a whole `.noopbak` back concluded about its contents.
    ///
    /// `unreadable` exists for the same reason as `WriteVerdict.unverifiable`: a caller deletes a `damaged`
    /// file, and failing to look is no evidence against it.
    public enum ContentVerdict: Equatable {
        /// The database entry decompressed cleanly and hashes to the fingerprint in its manifest.
        case verified
        /// The database entry decompressed cleanly, but the file predates fingerprints, so nothing says it
        /// is the database that was checked when it was written.
        case noFingerprint
        /// The file is cut short, an entry fails its ZIP checksum or does not decompress, or the database
        /// does not hash to its fingerprint: its bytes are not the ones that were written.
        case damaged
        /// The file could not be read at all.
        case unreadable
    }

    /// Read the whole `.noopbak` at `url` back and say whether its database is the one it was written from.
    ///
    /// This is the check `verifyWritten` cannot make. That one only opens the central directory, so a
    /// changed byte inside the compressed database passed it and surfaced months later as a restore that
    /// failed. Here every byte of the database entry is decompressed (which checks the entry's CRC-32) and
    /// hashed, without writing anything to disk, and the hash is compared with the manifest's fingerprint.
    public static func verifyContents(at url: URL) -> ContentVerdict {
        guard FileManager.default.isReadableFile(atPath: url.path) else { return .unreadable }
        guard let archive = try? Archive(url: url, accessMode: .read, pathEncoding: nil),
              let dbEntry = archive.first(where: { ($0.path as NSString).lastPathComponent == entryName }),
              dbEntry.uncompressedSize >= minimumEntryBytes else { return .damaged }
        var hasher = SHA256()
        let expected: String?
        do {
            expected = try recordedFingerprint(in: archive)
            _ = try archive.extract(dbEntry, skipCRC32: false) { hasher.update(data: $0) }
        } catch {
            return isContentDamage(error, readingFileAt: url) ? .damaged : .unreadable
        }
        guard let expected else { return .noFingerprint }
        return hex(hasher.finalize()) == expected ? .verified : .damaged
    }

    /// Run `write`, read the result back with `verify`, and write once more if the first file is damaged.
    ///
    /// A single damaged write is usually passing (a cloud client touching the file mid-write, a moment of
    /// full disk), so it is discarded and written again from the same checked snapshot before anyone hears of
    /// it. Two in a row fail as `.incomplete` and leave no file behind. A file that cannot be read back is
    /// neither retried nor removed: that is no evidence against it. A file of ours without a fingerprint
    /// counts as damaged, because every write through here records one.
    public static func writeWithOneRetry(write: () throws -> Void, verify: () -> ContentVerdict,
                                         discard: () -> Void) throws {
        for attempt in 1...2 {
            try write()
            switch verify() {
            case .verified:
                return
            case .unreadable:
                throw WriteError.unverified
            case .damaged, .noFingerprint:
                discard()
                if attempt == 2 { throw WriteError.incomplete }
            }
        }
    }

    /// Why a verified write failed.
    public enum WriteError: Error, Equatable {
        /// The live database failed its integrity check, so a backup of it would not restore.
        case integrity(complaint: String)
        /// The written file is torn (its database entry is missing or truncated); it was deleted.
        case incomplete
        /// The written file could not be read back to check it; it was left in place.
        case unverified
        /// The consistent snapshot of the live store could not be taken (#2885) — most often no room for
        /// it. Nothing was written: a backup that cannot be made correctly fails instead of producing a
        /// file that will not restore.
        case snapshot(complaint: String)
    }

    /// The production export path: verify the source, archive it, then read the archive back (#1014). Archiving
    /// an already-corrupt database writes a `.noopbak` that only fails the import-side gate months later; a torn
    /// write is deleted rather than left masquerading as a good snapshot; a write that cannot be read back is left
    /// in place, since failing to look is no evidence against it.
    ///
    /// #2885: the LIVE file is never the one that goes into the archive. Streaming it while the app's pool
    /// stayed open let a WAL checkpoint rewrite pages under the reader, so the ZIP came out complete — the
    /// container check happily passed — around a database that failed `quick_check` at restore. Two daily
    /// backups were lost that way before anyone noticed, because nothing looked at the database INSIDE the
    /// archive. A snapshot is taken first (`LiveDatabaseCopy`: `VACUUM INTO` on a read-only connection, one read
    /// transaction that writers do not disturb), that snapshot is checked, and the snapshot is what is archived
    /// and fingerprinted. The snapshot is compacted, so the free pages of the live file stay behind; it needs
    /// free space of about the size of the data in the store, and when there is not enough it fails here
    /// rather than writing a backup that will not restore.
    public static func writeVerified(dbURL: URL, to dest: URL, settingsJSON: Data?, manifestJSON: Data,
                                     extraJSON: [String: Data] = [:],
                                     scratchRoot: URL) throws {
        if let complaint = DatabaseIntegrity.quickCheckFailure(atPath: dbURL.path) {
            throw WriteError.integrity(complaint: complaint)
        }
        let snapshot = scratchRoot.appendingPathComponent("backup-snapshot-\(UUID().uuidString).sqlite")
        defer {
            for suffix in ["", "-wal", "-shm"] {
                try? FileManager.default.removeItem(atPath: snapshot.path + suffix)
            }
        }
        do {
            try LiveDatabaseCopy.copy(fromPath: dbURL.path, toPath: snapshot.path)
        } catch {
            throw WriteError.snapshot(complaint: cause(error))
        }
        // The snapshot is checked on its own, not the live file again: the live file was whole a moment ago
        // and this is the one that will be restored from. Before #2885 nothing asked this question at all.
        if let complaint = DatabaseIntegrity.quickCheckFailure(atPath: snapshot.path) {
            throw WriteError.integrity(complaint: complaint)
        }
        // The whole file is read back against the snapshot's fingerprint, not only its directory: a changed
        // byte inside the compressed database otherwise passed as a good backup.
        //
        // The archive is written under a partial name and takes its real name only once it has been read back.
        // Writing a large store takes minutes, and an app that is stopped in that time (iOS suspending or ending
        // it in the background, a phone that runs flat) used to leave a torn file under the final name, which a
        // cloud client then uploaded as one more backup. Two such files reached a wearer's backup folder in
        // November 2026 and were found damaged only by the weekly check. A partial file is never listed as a
        // backup and is removed by `removeLeftoverPartials` on the next run.
        let fm = FileManager.default
        let partial = partialURL(for: dest)
        do {
            try writeWithOneRetry(
                write: {
                    if fm.fileExists(atPath: partial.path) { try fm.removeItem(at: partial) }
                    try writeZip(dbURL: snapshot, to: partial, settingsJSON: settingsJSON, manifestJSON: manifestJSON,
                                 extraJSON: extraJSON, scratchRoot: scratchRoot)
                },
                verify: { verifyContents(at: partial) },
                discard: { try? fm.removeItem(at: partial) })
        } catch WriteError.unverified {
            // Not readable back is no evidence against the file: it keeps its real name, as before.
            try? promote(partial, to: dest)
            throw WriteError.unverified
        }
        try promote(partial, to: dest)
    }

    /// The free space a backup of the database at `path` takes while it runs: the compacted copy (`LiveDatabaseCopy`),
    /// the archive written beside it (deflate leaves a tenth to a fifth of a store, and the pages counted here are
    /// not all full, so an eighth on top covers both) and a fixed margin. Nil when the database does not open.
    public static func spaceNeeded(toBackUpDatabaseAt path: String) -> Int64? {
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        var config = Configuration()
        config.readonly = true
        config.busyMode = .timeout(5)
        guard let database = try? DatabaseQueue(path: path, configuration: config) else { return nil }
        defer { try? database.close() }
        let pages = try? database.read { db -> Int64 in
            let count = try Int64.fetchOne(db, sql: "PRAGMA page_count") ?? 0
            let free = try Int64.fetchOne(db, sql: "PRAGMA freelist_count") ?? 0
            let size = try Int64.fetchOne(db, sql: "PRAGMA page_size") ?? 0
            return max(0, count - free) * size
        }
        guard let data = pages else { return nil }
        return data + data / 8 + 64 * 1024 * 1024
    }

    /// The suffix a backup carries while it is being written. Never listed as a backup (`.noopbak` is not its
    /// ending), so a file a stopped app left behind cannot be offered for a restore.
    public static let partialSuffix = ".partial"

    /// Where the archive for `dest` is written before it is checked.
    public static func partialURL(for dest: URL) -> URL {
        dest.deletingLastPathComponent().appendingPathComponent(dest.lastPathComponent + partialSuffix)
    }

    /// True for a file a backup run left unfinished: a `.noopbak` still under its partial name.
    public static func isLeftoverPartial(_ name: String) -> Bool {
        name.lowercased().hasSuffix(".noopbak" + partialSuffix)
    }

    /// Removes every unfinished backup in `folder` (`isLeftoverPartial`) and returns how many went. Call it when
    /// no backup is being written into that folder: a run in progress writes the same kind of file.
    @discardableResult
    public static func removeLeftoverPartials(in folder: URL) -> Int {
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
        var removed = 0
        for name in names where isLeftoverPartial(name) {
            if (try? fm.removeItem(at: folder.appendingPathComponent(name))) != nil { removed += 1 }
        }
        return removed
    }

    /// Gives the checked archive its real name, replacing an older file of that name.
    private static func promote(_ partial: URL, to dest: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
        try fm.moveItem(at: partial, to: dest)
    }

    /// `extraJSON` carries FURTHER optional entries, by entry name, for state that belongs to one
    /// platform's own feature rather than to the cross-platform whitelist. The core stays out of what
    /// they mean: it writes the bytes it is handed, after `settings.json` and before the manifest, and
    /// a reader that does not know an entry skips it. That is what keeps a `.noopbak` moving between
    /// this fork and upstream in both directions, which adding keys to `settings.json` would not.
    public static func writeZip(dbURL: URL, to dest: URL, settingsJSON: Data?, manifestJSON: Data,
                                extraJSON: [String: Data] = [:],
                                scratchRoot: URL) throws {
        let archive = try Archive(url: dest, accessMode: .create)
        try archive.addEntry(with: entryName, fileURL: dbURL, compressionMethod: .deflate)
        let fm = FileManager.default
        // Stage each JSON through a temp file so it uses the exact same file-URL addEntry idiom as the DB
        // entry (one container code path, no provider-API variant to drift).
        if let settingsJSON {
            let tmpJSON = scratchRoot.appendingPathComponent("settings-\(UUID().uuidString).json")
            try settingsJSON.write(to: tmpJSON)
            defer { try? fm.removeItem(at: tmpJSON) }
            try archive.addEntry(with: BackupSettings.entryName, fileURL: tmpJSON, compressionMethod: .deflate)
        }
        // Sorted, so one state produces one archive whatever order the dictionary came in.
        for name in extraJSON.keys.sorted() {
            guard let json = extraJSON[name], !json.isEmpty else { continue }
            let tmpExtra = scratchRoot.appendingPathComponent("extra-\(UUID().uuidString).json")
            try json.write(to: tmpExtra)
            defer { try? fm.removeItem(at: tmpExtra) }
            try archive.addEntry(with: name, fileURL: tmpExtra, compressionMethod: .deflate)
        }
        // #1410: manifest LAST (after the DB + optional settings) and ALWAYS written — even a legacy
        // nil-settings backup states which build produced it.
        let tmpManifest = scratchRoot.appendingPathComponent("manifest-\(UUID().uuidString).json")
        try manifest(manifestJSON, withFingerprint: try sha256Hex(ofFileAt: dbURL)).write(to: tmpManifest)
        defer { try? fm.removeItem(at: tmpManifest) }
        try archive.addEntry(with: BackupManifest.entryName, fileURL: tmpManifest, compressionMethod: .deflate)
    }

    /// #1410: the provenance manifest (app version and build, platform, GRDB schema, export time) as JSON.
    public static func manifestJSON(appVersion: String, appBuild: String, platform: String) -> Data {
        let json = BackupManifest.json(appVersion: appVersion, appBuild: appBuild, platform: platform,
                                       schemaVersion: WhoopStoreInfo.schemaVersion,
                                       exportedAtMs: Int64(Date().timeIntervalSince1970 * 1000))
        return Data(json.utf8)
    }

    /// How a restore ended.
    public enum RestoreOutcome {
        /// The backup replaced the live database; `sidecar` holds the previous one (or is the database path on a
        /// fresh install, where there was nothing to keep).
        case imported(sidecar: URL)
        /// An entry exceeds the restore limit; the caller may ask the wearer and retry with `allowOversize`.
        case tooLarge(name: String)
        case failure(RestoreFailure)
    }

    /// Why a restore failed. Every case leaves the live database as it was, except where its name says otherwise.
    public enum RestoreFailure: Equatable {
        case archiveUnreadable(String)
        case noDatabaseEntry
        case notSQLite
        /// Not a backup of this platform's store (an Android Room backup or another app's database).
        case foreignBackup
        case damaged(complaint: String)
        /// The file's bytes are not the ones that were written: an entry fails its ZIP checksum or does not
        /// decompress, or the database does not hash to the fingerprint in the manifest. Found while
        /// extracting, before anything touches the live database.
        case contentDamaged
        /// Copying the backup in failed; the previous data was put back.
        case copyFailedKept(String)
        /// The landed file failed its integrity check and the previous data was rolled back.
        case postRestoreRolledBack(complaint: String)
        /// The landed file failed its integrity check on a fresh install and was removed.
        case postRestoreRemoved(complaint: String)
        case importFailed(String)
    }

    /// The hardened restore core, with the destination database path injected so it is unit-testable
    /// against a throwaway DB (real file I/O, never the user's live store). `applySettings` receives a
    /// `settings.json` entry (#1000) only after the swap landed, so a failed or rolled-back restore never
    /// touches settings; legacy backups without one restore exactly as before. The optional preparation
    /// hook receives a disposable database copy and the settings entry before the swap. It must checkpoint
    /// and close its writes before returning; a thrown error leaves both the picked and live files intact.
    /// `willReplaceDatabase` runs when all that is left is the swap, which can still fail; nothing has moved yet.
    /// `didReplaceDatabase` runs as soon as a caller that holds the file at `dbPath` open must stop trusting its
    /// writes: once the new store is in place, and before anyone can commit to the old one again. A restore that
    /// fails with the store as it was never calls it.
    /// `adoptRoomStore`, when given, turns an Android Room backup into a store of this platform instead of
    /// refusing it: it receives the Room file and the path to write the converted store to
    /// (`RoomStoreAdoption.convert`). Without it a Room backup stays a foreign backup.
    public static func restore(from pickedSource: URL, toDatabaseAt dbPath: String, scratchRoot: URL,
                               allowOversize: Bool = false,
                               adoptRoomStore: ((_ roomFile: URL, _ destination: URL) throws -> Void)? = nil,
                               prepareStagedDatabase: ((URL, Data?) throws -> Void)? = nil,
                               willReplaceDatabase: (() -> Void)? = nil,
                               didReplaceDatabase: (() -> Void)? = nil,
                               wantedExtraEntries: Set<String> = [],
                               applyExtraEntry: ((String, Data) -> Void)? = nil,
                               applySettings: (Data) -> Void) -> RestoreOutcome {
        guard replacingLock.withLock({ replacing.insert(dbPath).inserted }) else {
            return .failure(.importFailed(String(cString: strerror(EBUSY))))
        }
        defer { _ = replacingLock.withLock { replacing.remove(dbPath) } }
        // If the picked file is a .noopbak ZIP, extract the SQLite entry to a temp dir first.
        // Legacy plain-SQLite files fall straight through. The extracted dir is cleaned up below.
        let fm = FileManager.default
        var source: URL
        let extractedDir: URL?

        if isZipFile(at: pickedSource) {
            let tmpExtract = scratchRoot.appendingPathComponent("import-\(UUID().uuidString)", isDirectory: true)
            do {
                if fm.fileExists(atPath: tmpExtract.path) { try fm.removeItem(at: tmpExtract) }
                try fm.createDirectory(at: tmpExtract, withIntermediateDirectories: true)
                try extractBackupZip(at: pickedSource, into: tmpExtract, allowOversize: allowOversize,
                                     wantedExtraEntries: wantedExtraEntries)
            } catch let err as BackupArchiveError {
                try? fm.removeItem(at: tmpExtract)
                // Reported as its own case, not a generic failure: this one is RECOVERABLE, and the caller
                // is the only layer that can ask the user whether to go ahead. (#1807)
                switch err {
                case .entryTooLarge(let name):
                    return .tooLarge(name: name)
                case .contentDamaged:
                    return .failure(.contentDamaged)
                }
            } catch {
                try? fm.removeItem(at: tmpExtract)
                if isContentDamage(error, readingFileAt: pickedSource) { return .failure(.contentDamaged) }
                return .failure(.archiveUnreadable(cause(error)))
            }
            guard let sqliteEntry = (try? fm.contentsOfDirectory(
                at: tmpExtract, includingPropertiesForKeys: nil))?
                .first(where: { $0.pathExtension == "sqlite" }) else {
                try? fm.removeItem(at: tmpExtract)
                return .failure(.noDatabaseEntry)
            }
            source = sqliteEntry
            extractedDir = tmpExtract
        } else {
            source = pickedSource
            extractedDir = nil
        }
        defer { if let d = extractedDir { try? fm.removeItem(at: d) } }

        // Validate: must be a real SQLite database (magic header "SQLite format 3\0").
        guard isSQLiteFile(at: source) else {
            return .failure(.notSQLite)
        }

        // Reject any backup that isn't a clean GRDB (this-app) backup. The magic check passes for ANY
        // SQLite file, so an Android (Room) backup — or any other SQLite file that happens to carry our
        // table names without our `grdb_migrations` bookkeeping — would otherwise replace the live DB
        // and leave the migrator re-running v1 forever (`table "device" already exists`, #222). A valid
        // NOOP-Mac/iOS backup always carries `grdb_migrations`; reject everything else that holds data.
        let backupTables = sqliteTableNames(at: source)
        let origin = backupOrigin(of: backupTables)
        let holdsData = backupTables.contains("device") || backupTables.contains("hrSample")
        var adoptedDirectory: URL?
        defer { if let adoptedDirectory { try? fm.removeItem(at: adoptedDirectory) } }
        if origin == .android, let adoptRoomStore {
            // The Room file is checked before it is read, then the converted store is checked like any backup.
            if let complaint = DatabaseIntegrity.quickCheckFailure(atPath: source.path) {
                return .failure(.damaged(complaint: complaint))
            }
            let directory = scratchRoot.appendingPathComponent("adopt-\(UUID().uuidString)", isDirectory: true)
            adoptedDirectory = directory
            do {
                try fm.createDirectory(at: directory, withIntermediateDirectories: true)
                let converted = directory.appendingPathComponent(entryName)
                try adoptRoomStore(source, converted)
                source = converted
            } catch { return .failure(.importFailed(cause(error))) }
        } else if origin == .android || (origin == .unknown && holdsData) {
            return .failure(.foreignBackup)
        }
        // A file this restore wrote itself (extracted or converted) may be prepared in place.
        let ownsSource = extractedDir != nil || adoptedDirectory != nil

        // #1014 defence-in-depth: both gates above read only the FIRST pages of the file — the
        // 16-byte magic and sqlite_master both survive a backup that was truncated mid-upload or
        // torn by a flaky drive/cloud sync, and such a file then "restores" into a store that
        // silently shows no data (the #1014 report; the #1000 settings code was exonerated, the
        // family needed armour). Run SQLite's own `PRAGMA quick_check` over the STAGED file,
        // read-only, BEFORE anything touches the live database, and refuse the swap honestly.
        // One carve-out: a legacy plain-SQLite file still travelling with its -wal/-shm siblings
        // (an uncheckpointed manual copy) skips THIS gate — a read-only probe can't recover someone
        // else's WAL (shm rebuild needs write access) and would refuse spuriously. Those rare files
        // are still verified by the check of the copy below, with their WAL folded in,
        // before the live store is touched.
        let legacySidecarsPresent = !ownsSource
            && (fm.fileExists(atPath: source.path + "-wal") || fm.fileExists(atPath: source.path + "-shm"))
        if !legacySidecarsPresent,
           let complaint = DatabaseIntegrity.quickCheckFailure(atPath: source.path) {
            return .failure(.damaged(complaint: complaint))
        }

        // Hosts with database-backed settings must apply them before the live swap. A legacy
        // SQLite source is copied first: the hook must never mutate the picked file or the live DB.
        var preparedDirectory: URL?
        defer { if let preparedDirectory { try? fm.removeItem(at: preparedDirectory) } }
        var replacementSource = source
        if let prepareStagedDatabase {
            do {
                if !ownsSource {
                    let directory = scratchRoot.appendingPathComponent("prepare-\(UUID().uuidString)", isDirectory: true)
                    preparedDirectory = directory
                    try fm.createDirectory(at: directory, withIntermediateDirectories: true)
                    replacementSource = directory.appendingPathComponent(entryName)
                    try fm.copyItem(at: source, to: replacementSource)
                    for suffix in ["-wal", "-shm"] where fm.fileExists(atPath: source.path + suffix) {
                        try fm.copyItem(atPath: source.path + suffix, toPath: replacementSource.path + suffix)
                    }
                }
                let settings = extractedDir.flatMap {
                    try? Data(contentsOf: $0.appendingPathComponent(BackupSettings.entryName))
                }
                try prepareStagedDatabase(replacementSource, settings)
                if let complaint = DatabaseIntegrity.quickCheckFailure(atPath: replacementSource.path) {
                    return .failure(.damaged(complaint: complaint))
                }
            } catch { return .failure(.importFailed(cause(error))) }
        }

        let dbURL = URL(fileURLWithPath: dbPath)

        do {
            // The new store is laid beside the live one first, and checked there (#1014: the copy itself can tear,
            // on a full disk or a dying filesystem). Everything that can fail or take long is then done before the
            // live store is touched: a restore that fails here, or an app killed here, leaves it as it was. A file
            // this restore wrote itself is moved, which needs no second copy's worth of space.
            let hadStore = fm.fileExists(atPath: dbURL.path)
            let attempt = String(UUID().uuidString.prefix(8))
            removeLeftoverStages(ofDatabaseAt: dbPath, keeping: source)
            let incoming = URL(fileURLWithPath: dbPath + stageMark + attempt)
            defer { for suffix in ["", "-wal", "-shm"] { removeIfPresent(URL(fileURLWithPath: incoming.path + suffix)) } }
            do {
                if ownsSource || preparedDirectory != nil {
                    try fm.moveItem(at: replacementSource, to: incoming)
                } else {
                    try fm.copyItem(at: replacementSource, to: incoming)
                    // A manual copy that still travels with its WAL: its last commits are only in there.
                    let wal = source.path + "-wal"
                    if fm.fileExists(atPath: wal) {
                        try fm.copyItem(atPath: wal, toPath: incoming.path + "-wal")
                        guard let folded = try lockWithEmptyWAL(incoming.path) else {
                            return .failure(.damaged(complaint: String(cString: sqlite3_errstr(SQLITE_CORRUPT))))
                        }
                        sqlite3_close(folded)
                    }
                }
                // On disk before the rename makes it the live store, or a power cut could leave a torn one.
                let file = try FileHandle(forUpdating: incoming)
                defer { try? file.close() }
                try file.synchronize()
            } catch {
                return .failure(.copyFailedKept(cause(error)))
            }
            if let complaint = DatabaseIntegrity.quickCheckFailure(atPath: incoming.path) {
                return .failure(.damaged(complaint: complaint))
            }

            // From here until the swap is over nobody can commit to the old store. Its WAL is folded into its file
            // first, so an app killed at any point below keeps every commit. If that cannot be had, nothing is
            // replaced.
            var writeLock: OpaquePointer?
            defer { sqlite3_close(writeLock) }
            if hadStore {
                do { writeLock = try lockWithEmptyWAL(dbPath) } catch {
                    return .failure(.copyFailedKept(cause(error)))
                }
            }

            // The current store goes to a timestamped side file so the user can roll back. Under the lock: a commit
            // made between the copy and the swap would be in neither the copy nor the restored store. A fresh
            // install has nothing to keep; the store's own path is reported so the message reads sensibly.
            var sidecar = dbURL
            if hadStore {
                sidecar = dbURL.deletingLastPathComponent()
                    .appendingPathComponent("whoop-replaced-\(timestamp())-\(attempt).sqlite")
                // SQLite's online backup copies page by page, which other writers would wait for. With the WAL
                // folded in the file alone is the whole store, so a file system that can clone it does so at once.
                if writeLock == nil || !cloneFile(dbPath, to: sidecar.path) {
                    try snapshotLiveDatabase(from: dbURL, to: sidecar)
                }
            }

            // Records set aside from before a strap was paired are in no backup, and the strap was already told they
            // are safe here. They move along into the restored store, under the lock: a chunk acknowledged after this
            // copy would be in neither. A store too damaged to read must stay replaceable, so only that is passed over.
            if hadStore {
                do {
                    try StrapPairingBackup.carryOver(fromLive: dbPath, into: incoming.path)
                    // One place only: a later Delete could not reach a second copy in the file kept for a rollback.
                    try StrapPairingBackup.strip(copyAt: sidecar.path)
                    // Empty by now; Apple's SQLite leaves them beside the file.
                    for suffix in ["-wal", "-shm"] { removeIfPresent(URL(fileURLWithPath: sidecar.path + suffix)) }
                } catch {
                    let code = (error as? DatabaseError)?.resultCode
                    guard code == .SQLITE_CORRUPT || code == .SQLITE_NOTADB else {
                        removeIfPresent(sidecar)   // nothing is replaced, so there is nothing to roll back to
                        return .failure(.copyFailedKept(cause(error)))
                    }
                }
            }

            // The swap: one rename, which replaces the live file in a single step, so there is a whole store at
            // the live path at every moment. The old `-wal` must be gone before it, because SQLite would replay
            // it into the new file. It is set aside rather than deleted, and goes back if the rename fails.
            willReplaceDatabase?()
            let wal = dbPath + "-wal", walAside = dbPath + "-wal.replaced-" + attempt
            let movedWAL = rename(wal, walAside) == 0
            guard movedWAL || errno == ENOENT, rename(incoming.path, dbPath) == 0 else {
                let why = errno == ENOSPC ? noSpaceCause : String(cString: strerror(errno))
                if movedWAL, rename(walAside, wal) != 0 {
                    didReplaceDatabase?()   // open connections would go on writing to the WAL that was set aside
                    return .failure(.importFailed(why))
                }
                return .failure(.copyFailedKept(why))
            }
            didReplaceDatabase?()
            sqlite3_close(writeLock)
            writeLock = nil
            removeIfPresent(URL(fileURLWithPath: walAside))
            removeIfPresent(URL(fileURLWithPath: dbPath + "-shm"))

            // #1000: re-apply the backup's whitelisted profile/display settings (weight, height, age,
            // sex, HR-max override, unit prefs) — but only NOW, after the DB swap landed. A failed or
            // rolled-back restore returns above and never touches settings. Legacy single-entry ZIPs
            // and plain-SQLite backups have no `settings.json` (extractedDir nil / entry absent) and
            // restore exactly as before — no settings, no error. A malformed settings entry degrades
            // to "fewer keys applied" inside BackupSettings.decode; it can never fail the restore.
            if let extractedDir {
                let settingsURL = extractedDir.appendingPathComponent(BackupSettings.entryName)
                if let data = try? Data(contentsOf: settingsURL) { applySettings(data) }
                // The further entries the caller asked for, on the same terms and at the same moment:
                // only after the swap landed, in a fixed order, and absent ones simply do not arrive.
                // A backup written by upstream, or by a build from before such an entry existed, has
                // none, and the caller is told nothing rather than told to clear anything.
                if let applyExtraEntry {
                    for name in wantedExtraEntries.sorted() {
                        let url = extractedDir.appendingPathComponent(name)
                        if let data = try? Data(contentsOf: url) { applyExtraEntry(name, data) }
                    }
                }
            }
            return .imported(sidecar: sidecar)
        } catch {
            return .failure(.importFailed(cause(error)))
        }
    }

    // MARK: - Helpers

    private enum BackupArchiveError: LocalizedError {
        case entryTooLarge(String)
        case contentDamaged

        var errorDescription: String? {
            switch self {
            case .entryTooLarge(let name):
                return "\(name) is too large to restore safely."
            case .contentDamaged:
                // i18n: ignore a log fallback; both apps word this case themselves (DataBackup, ForgeBackup)
                return "The backup's database is not the one it was written with."
            }
        }
    }

    /// The fingerprint a `.noopbak`'s manifest records, or nil when it has none (no manifest, a manifest
    /// that is not a JSON object, or no well-formed field). Throws only when reading the manifest entry fails.
    private static func recordedFingerprint(in archive: Archive) throws -> String? {
        guard let entry = archive.first(where: { ($0.path as NSString).lastPathComponent == BackupManifest.entryName }),
              entry.uncompressedSize <= maxSettingsBytes else { return nil }
        var data = Data()
        _ = try archive.extract(entry, skipCRC32: false) { data.append($0) }
        guard let fields = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let value = fields[fingerprintKey] as? String,
              value.count == 64, value.allSatisfy({ $0.isHexDigit && !$0.isUppercase }) else { return nil }
        return value
    }

    /// `manifest` with the fingerprint field set. A manifest that is not a JSON object is written as given,
    /// and the file then reads back as having no fingerprint, which the write treats as damaged.
    private static func manifest(_ manifest: Data, withFingerprint fingerprint: String) -> Data {
        guard var fields = (try? JSONSerialization.jsonObject(with: manifest)) as? [String: Any] else { return manifest }
        fields[fingerprintKey] = fingerprint
        return (try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys])) ?? manifest
    }

    /// SHA-256 of the file at `url` as 64 lowercase hex digits, read in 1 MiB pieces so a multi-gigabyte
    /// database never sits in memory.
    private static func sha256Hex(ofFileAt url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hex(hasher.finalize())
    }

    private static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Whether an error thrown while reading a `.noopbak` says its BYTES are wrong rather than that they could
    /// not be read. ZIPFoundation reports a checksum mismatch as `invalidCRC32`, a broken deflate stream as its
    /// internal `CompressionError`, and entry data it cannot follow (a damaged local header, a size that does
    /// not fit) as other `ArchiveError` cases. An archive error only counts as damage while the file itself
    /// is still readable, so a file that vanished or went offline mid-read stays "could not look".
    private static func isContentDamage(_ error: Error, readingFileAt url: URL) -> Bool {
        if case BackupArchiveError.contentDamaged = error { return true }
        if String(describing: type(of: error)) == "CompressionError" { return true }
        guard let archiveError = error as? Archive.ArchiveError else { return false }
        if case .cancelledOperation = archiveError { return false }
        return FileManager.default.isReadableFile(atPath: url.path)
    }

    private static func timestamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd-HHmmss"
        return f.string(from: Date())
    }

    /// Which platform produced a NOOP backup, judged by its migrator's bookkeeping table.
    public enum BackupOrigin: Equatable { case mac, android, unknown }

    /// Pure classification over a backup's `sqlite_master` table names: GRDB (this app) writes
    /// `grdb_migrations`, Room (the Android app) writes `room_master_table`. `.unknown` (neither —
    /// an empty or pre-migration file) falls through to the normal import path, where the
    /// open-time migrator decides. Mirrors the Android `DataBackup.backupOriginOf`.
    public static func backupOrigin(of tableNames: Set<String>) -> BackupOrigin {
        // This platform's marker wins on the (degenerate) both-present case: restoring here is the
        // less destructive read.
        if tableNames.contains("grdb_migrations") { return .mac }
        if tableNames.contains("room_master_table") { return .android }
        // Older Room layouts didn't carry `room_master_table`; treat the Room/AndroidX duo of
        // `android_metadata` + an internal `sqlite_sequence` as an Android backup too.
        if tableNames.contains("android_metadata") && tableNames.contains("sqlite_sequence") {
            return .android
        }
        return .unknown
    }

    private static let stageMark = ".incoming-"

    /// Removes the staged copies a killed restore left beside the store, each as large as a whole database. Only
    /// files named exactly as `restore` names them (eight hex digits, or that file's own WAL and index) are touched,
    /// and the picked file is kept, should it be one of them.
    private static func removeLeftoverStages(ofDatabaseAt dbPath: String, keeping picked: URL) {
        let fm = FileManager.default
        let store = URL(fileURLWithPath: dbPath), folder = store.deletingLastPathComponent()
        let kept = picked.resolvingSymlinksInPath().path
        let mark = store.lastPathComponent + stageMark
        for name in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasPrefix(mark) {
            let leftover = folder.appendingPathComponent(name)
            guard name.dropFirst(mark.count).range(of: "^[0-9A-F]{8}(-wal|-shm)?$", options: .regularExpression) != nil,
                  (try? fm.attributesOfItem(atPath: leftover.path))?[.type] as? FileAttributeType == .typeRegular,
                  !leftover.resolvingSymlinksInPath().path.hasPrefix(kept) else { continue }
            removeIfPresent(leftover)
        }
    }

    /// Writes the commits that are still only in a database's WAL into the database file, empties the WAL, and
    /// returns a connection that holds the write lock: until it is closed nobody can commit, so the file alone is
    /// the whole database. Throws, with nothing lost, when that cannot be had (another connection keeps reading or
    /// writing, a full disk). Nil for a damaged database, which must stay replaceable by a backup.
    private static func lockWithEmptyWAL(_ path: String) throws -> OpaquePointer? {
        var db: OpaquePointer?
        var code = sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE, nil)
        // Long enough for a read of the running analysis to finish; the data is untouched if it does not.
        sqlite3_busy_timeout(db, 15_000)
        for _ in 0..<5 where code == SQLITE_OK {
            // A connection that has read nothing yet does not know of the WAL: the checkpoint would do nothing and
            // still report success.
            code = sqlite3_exec(db, "SELECT COUNT(*) FROM sqlite_master", nil, nil, nil)
            if code == SQLITE_OK { code = sqlite3_wal_checkpoint_v2(db, nil, SQLITE_CHECKPOINT_TRUNCATE, nil, nil) }
            if code == SQLITE_OK { code = sqlite3_exec(db, "BEGIN IMMEDIATE", nil, nil, nil) }
            guard code == SQLITE_OK else { break }
            let wal = try? FileManager.default.attributesOfItem(atPath: path + "-wal")
            if (wal?[.size] as? Int ?? 0) == 0 { return db }
            code = sqlite3_exec(db, "ROLLBACK", nil, nil, nil)   // someone committed between the two; once more
        }
        sqlite3_close(db)
        if code == SQLITE_CORRUPT || code == SQLITE_NOTADB { return nil }
        let why = String(cString: sqlite3_errstr(code == SQLITE_OK ? SQLITE_BUSY : code))
        throw NSError(domain: "BackupArchive", code: 5, userInfo: [NSLocalizedDescriptionKey: why])
    }

    /// Clones a file without copying its bytes; false where the file system or the platform cannot. It never opens the
    /// file: closing a second handle on an open SQLite database drops this process's locks on it.
    private static func cloneFile(_ path: String, to destination: String) -> Bool {
        #if canImport(Darwin)
        return clonefile(path, destination, 0) == 0
        #else
        return false
        #endif
    }

    /// A transactionally consistent, self-contained copy of a live SQLite database through SQLite's online
    /// backup API, which reads through the WAL, so committed pages not yet checkpointed into the main file are
    /// included. Adopted from Billytheking954/noop-whoop- (8b7b0deb8).
    static func snapshotLiveDatabase(from source: URL, to destination: URL) throws {
        func failure(_ code: Int, _ text: String) -> NSError {
            NSError(domain: "BackupArchive", code: code, userInfo: [NSLocalizedDescriptionKey: text])
        }
        var sourceDB: OpaquePointer?
        guard sqlite3_open_v2(source.path, &sourceDB, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let sourceDB else {
            sqlite3_close(sourceDB)
            throw failure(1, "Couldn't open the current database for the rollback copy.")
        }
        defer { sqlite3_close(sourceDB) }
        var destinationDB: OpaquePointer?
        guard sqlite3_open_v2(destination.path, &destinationDB, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE,
                              nil) == SQLITE_OK, let destinationDB else {
            sqlite3_close(destinationDB)
            throw failure(2, "Couldn't create the rollback copy.")
        }
        defer { sqlite3_close(destinationDB) }
        guard let backup = sqlite3_backup_init(destinationDB, "main", sourceDB, "main") else {
            throw failure(3, "Couldn't start the rollback copy: \(String(cString: sqlite3_errmsg(destinationDB))).")
        }
        let step = sqlite3_backup_step(backup, -1)
        let finish = sqlite3_backup_finish(backup)
        guard step == SQLITE_DONE, finish == SQLITE_OK else {
            throw failure(4, "Couldn't finish the rollback copy: \(String(cString: sqlite3_errmsg(destinationDB))).")
        }
    }

    /// Every table name in a SQLite file, opened READ-ONLY through the system SQLite so the probed
    /// file is never mutated. Returns an empty set on any failure — the caller treats that as
    /// `.unknown` and falls through to the existing behaviour.
    private static func sqliteTableNames(at url: URL) -> Set<String> {
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            sqlite3_close(db)
            return []
        }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        let sql = "SELECT name FROM sqlite_master WHERE type = 'table'"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        var names: Set<String> = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let c = sqlite3_column_text(stmt, 0) {
                names.insert(String(cString: c))
            }
        }
        return names
    }

    /// Read the first 4 bytes and check for the ZIP PK magic (`PK\x03\x04`).
    private static func isZipFile(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 4), head.count >= 4 else { return false }
        return head[0] == 0x50 && head[1] == 0x4B && head[2] == 0x03 && head[3] == 0x04
    }

    /// Extract only the canonical entries from a `.noopbak` ZIP at `zipURL` into `destDir`.
    /// Unknown files are ignored, and each accepted entry is streamed through an uncompressed-size cap
    /// before it lands on disk.
    private static func extractBackupZip(at zipURL: URL, into destDir: URL,
                                         allowOversize: Bool = false,
                                         wantedExtraEntries: Set<String> = []) throws {
        let archive = try Archive(url: zipURL, accessMode: .read)
        let expectedFingerprint = try recordedFingerprint(in: archive)
        var hasher = SHA256()
        var hashedDatabase = false
        for entry in archive where entry.type == .file {
            let name = (entry.path as NSString).lastPathComponent
            let limit: Int64
            let isExtraEntry: Bool
            switch name {
            case entryName:
                limit = allowOversize ? Int64.max : maxSQLiteBytes
                isExtraEntry = false
            case BackupSettings.entryName:
                limit = maxSettingsBytes
                isExtraEntry = false
            case let name where wantedExtraEntries.contains(name):
                limit = maxExtraEntryBytes
                isExtraEntry = true
            default:
                continue
            }
            let out = destDir.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: out.path) { try FileManager.default.removeItem(at: out) }
            FileManager.default.createFile(atPath: out.path, contents: nil)
            let handle = try FileHandle(forWritingTo: out)
            defer { try? handle.close() }
            var written: Int64 = 0
            do {
                _ = try archive.extract(entry) { data in
                    let next = written + Int64(data.count)
                    guard next <= limit else {
                        try? handle.close()
                        try? FileManager.default.removeItem(at: out)
                        throw BackupArchiveError.entryTooLarge(name)
                    }
                    try handle.write(contentsOf: data)
                    if name == entryName { hasher.update(data: data) }
                    written = next
                }
            } catch {
                try? handle.close()
                try? FileManager.default.removeItem(at: out)
                if isExtraEntry { continue }
                throw error
            }
            if name == entryName { hashedDatabase = true }
        }
        // A backup from before fingerprints restores exactly as it always did; the staged-file quick_check
        // after this is its only content check.
        if let expectedFingerprint, hashedDatabase, hex(hasher.finalize()) != expectedFingerprint {
            throw BackupArchiveError.contentDamaged
        }
    }

    /// Read the first 16 bytes and check for the SQLite magic header.
    private static func isSQLiteFile(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 16), head.count >= 16 else { return false }
        // "SQLite format 3" + NUL terminator.
        let magic: [UInt8] = Array("SQLite format 3".utf8) + [0x00]
        return Array(head) == magic
    }

    private static func removeIfPresent(_ url: URL) {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) { try? fm.removeItem(at: url) }
    }
}
