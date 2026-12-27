import Foundation
import GRDB

/// A consistent, compacted copy of a database that is still being written to.
///
/// Backups used to stream the LIVE `whoop.sqlite` straight into the archive while the app's pool stayed
/// open. The ZIP came out complete and the container check passed, but a WAL checkpoint landing during
/// that read rewrites pages in the main file under the reader, so the database INSIDE the archive could
/// hold a mix of old and new pages and fail `PRAGMA quick_check` at restore — which is the one moment
/// nobody wants to discover it (#2885, two daily backups lost in a row).
///
/// The copy is SQLite's `VACUUM INTO`, run on a reader connection: it reads the source inside one read
/// transaction, so the result is a whole database as of one point in time whatever writers commit
/// meanwhile, and it writes only the pages that hold data. SQLite's online backup API, used before, is
/// as consistent but copies the free pages too; on a store that has deleted or rewritten rows (the
/// WITHOUT ROWID migrations v100 to v103 free close to a gigabyte on a year of history) about a fifth of
/// every backup was empty pages. The alternative — holding a write transaction for the length of the
/// copy, as Android once did (#1014) — is equally correct but blocks every strap write until the archive
/// is written, which on a large store is minutes. The live file is never written to.
public enum LiveDatabaseCopy {

    /// Copy the database at `sourcePath` to `destinationPath`, compacted and with no sidecars left beside
    /// it, while writers carry on.
    ///
    /// The destination and any `-wal` / `-shm` / `-journal` left by an earlier copy are removed first:
    /// `VACUUM INTO` refuses a destination that holds anything, and a fresh main file beside a stale WAL
    /// is its own kind of torn database.
    ///
    /// Note for callers: this needs free space of about the size of the data in the live database (its
    /// size less its free pages), and it fails rather than producing a short file when there is not
    /// enough. A backup that cannot be made correctly must say so instead of quietly writing one that
    /// will not restore.
    public static func copy(fromPath sourcePath: String, toPath destinationPath: String) throws {
        guard FileManager.default.fileExists(atPath: sourcePath) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: sourcePath])
        }
        // Read-only on the source: a backup must never be the thing that writes to the live store.
        var sourceConfig = Configuration()
        sourceConfig.readonly = true
        // The app's own connections can hold a lock for a moment; a busy store is not a failed copy.
        sourceConfig.busyMode = .timeout(5)
        let source = try DatabaseQueue(path: sourcePath, configuration: sourceConfig)
        defer { try? source.close() }
        try copy(from: source, toPath: destinationPath)
    }

    /// Copy the database `reader` reads to `destinationPath`, compacted (`VACUUM INTO`), from a reader
    /// connection so writers are not held up: on a `DatabasePool` that is one of its readers, on a
    /// `DatabaseQueue` its single connection. Same destination rules as `copy(fromPath:toPath:)`.
    public static func copy(from reader: any DatabaseReader, toPath destinationPath: String) throws {
        let files = FileManager.default
        for suffix in ["", "-wal", "-shm", "-journal"] where files.fileExists(atPath: destinationPath + suffix) {
            try files.removeItem(atPath: destinationPath + suffix)
        }
        do {
            // Outside any transaction: `VACUUM INTO` opens its own read transaction on the source and
            // cannot run inside one. `unsafeRead` is GRDB's read with no transaction around it.
            try reader.unsafeRead { db in
                try ReusedPages.clear(db)   // the copy takes this setting over from its source
                try db.execute(sql: "VACUUM INTO ?", arguments: [destinationPath])
            }
            // Records from before a strap was paired may be somebody else's: they stay on the phone.
            try StrapPairingBackup.strip(copyAt: destinationPath)
        } catch {
            // A copy that stopped part way (most often a full disk) is not a database to hand on.
            for suffix in ["", "-wal", "-shm", "-journal"] { try? files.removeItem(atPath: destinationPath + suffix) }
            throw error
        }
    }
}

/// SQLite builds a new page in memory it used before and writes the unused part of it as it is, so a page of one
/// table can carry bytes of another into the file, where deleting that other table's rows never reaches them.
/// Apple's SQLite clears such pages by default. The build Android and Linux use does not, so every connection that
/// writes a store or a copy of one asks for it. `FAST` clears without any extra writes to the file.
enum ReusedPages {
    static func clear(_ db: Database) throws { try db.execute(sql: "PRAGMA secure_delete = FAST") }
}
