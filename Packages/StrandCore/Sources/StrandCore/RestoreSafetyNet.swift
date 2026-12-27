import Foundation
import GRDB

// Analysis migration required: no. Bookkeeping of one backup file; no stored or derived value changes.

/// The safety copy written before every restore (package E, decision 4 of 2026-12-17), and whether "Undo restore"
/// is offered from it. Both apps write the copy themselves (a `.noopbak` beside the database, through their own
/// backup writer) and record it here, so the rule for when the undo shows and when it goes is one rule.
///
/// The record lives in the app's own defaults, which a restore does not touch (it is not a backup setting), so it
/// survives the restore it protects against. One copy at a time: the next restore replaces it.
public enum RestoreSafetyNet {
    /// The safety copy's file name, beside the database.
    public static let fileName = "before-restore.noopbak"
    /// How long the undo stays offered. Past it the restored data is the wearer's data, and the copy only takes room.
    public static let offerDays = 30

    static let pathKey = "backup.safetyNet.path"
    static let madeAtKey = "backup.safetyNet.madeAt"
    static let restoredAtKey = "backup.safetyNet.restoredAt"

    public struct Record: Equatable, Sendable {
        public let path: String
        /// When the copy was written, just before the restore.
        public let madeAt: Date
        /// When the restore it protects against landed; nil while it has not (a restore that failed leaves the copy
        /// unused, and no undo is offered for a restore that did not happen).
        public let restoredAt: Date?
    }

    /// The copy was written; the restore runs next.
    public static func recordCopy(path: String, at date: Date, defaults: UserDefaults = .standard) {
        defaults.set(path, forKey: pathKey)
        defaults.set(date.timeIntervalSince1970, forKey: madeAtKey)
        defaults.removeObject(forKey: restoredAtKey)
    }

    /// A restore landed. A copy written for it is marked restored, and the undo shows from here. A copy that an
    /// earlier restore already used no longer undoes this one (it would skip a restore), so its record goes and its
    /// path is answered for the caller to delete. The undo's own restore takes this second branch, which removes
    /// the copy it was made from.
    @discardableResult
    public static func restoreLanded(at date: Date, defaults: UserDefaults = .standard) -> String? {
        guard let current = record(defaults: defaults) else { return nil }
        if current.restoredAt == nil {
            defaults.set(date.timeIntervalSince1970, forKey: restoredAtKey)
            return nil
        }
        clear(defaults: defaults)
        return current.path
    }

    /// A restore that did not land, or one about to run without a copy of its own: a copy still waiting for its
    /// restore belongs to no restore any more. Left in place, the next restore that lands would mark it and offer
    /// an undo back to the data from before an earlier attempt. Its record goes and its path is answered for the
    /// caller to delete. A copy whose restore landed stays: its undo is still true (an undo that failed keeps it
    /// for another try, and a restore that lands without a copy removes it through `restoreLanded`).
    @discardableResult
    public static func dropUnused(defaults: UserDefaults = .standard) -> String? {
        guard let current = record(defaults: defaults), current.restoredAt == nil else { return nil }
        clear(defaults: defaults)
        return current.path
    }

    /// Tables NOOP fills by itself on a new install, before the wearer has any data: migration, stream and analysis
    /// bookkeeping and the strap registry. Rows only here are nothing a safety copy would keep.
    static let machineryTables: Set<String> = [
        "grdb_migrations", "cursors", "rawStreamCounter", "device", "pairedDevice", "analysisInputRevision",
        "analysisDeviceRevision", "dayScanFingerprint", "hostInputOwnership", "dayOwnership",
        // Records from before a strap was paired: no copy holds them, and a restore carries them over by itself.
        "strapPairing", "olderStrapRecord",
    ]

    /// The one unnamed, empty training plan a migration seeds in every store (v90-training-program): it counts as the
    /// wearer's only once there is another plan or this one was named or given notes, targets or a block.
    static let seededPlanIsAllSQL = """
        SELECT COUNT(*) <= 1 AND NOT EXISTS (
          SELECT 1 FROM trainingProgram
          WHERE title != '' OR notes IS NOT NULL OR targetsJSON != '{}' OR blockJSON IS NOT NULL)
        FROM trainingProgram
        """

    /// Whether the store at `path` holds nothing a safety copy would keep (a new install): no file, or no row in
    /// any table but `machineryTables`. Then no copy is written and no undo offered, on both platforms (Android
    /// opens an empty store at first launch, so the file alone does not tell). Anything unreadable counts as
    /// data, so a doubt always writes the copy.
    public static func nothingToKeep(databaseAt path: String) -> Bool {
        guard FileManager.default.fileExists(atPath: path) else { return true }
        var configuration = Configuration()
        configuration.readonly = true
        do {
            let queue = try DatabaseQueue(path: path, configuration: configuration)
            return try queue.read { try nothingToKeep(in: $0) }
        } catch {
            return false
        }
    }

    static func nothingToKeep(in db: Database) throws -> Bool {
        let tables = try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table'")
        for table in tables where !table.hasPrefix("sqlite_") && !machineryTables.contains(table) {
            if table == "trainingProgram" {
                if try Bool.fetchOne(db, sql: seededPlanIsAllSQL) != true { return false }
                continue
            }
            let sql = "SELECT EXISTS (SELECT 1 FROM \(table.quotedDatabaseIdentifier))"
            if try Bool.fetchOne(db, sql: sql) == true { return false }
        }
        return true
    }

    public static func record(defaults: UserDefaults = .standard) -> Record? {
        guard let path = defaults.string(forKey: pathKey), defaults.object(forKey: madeAtKey) != nil else { return nil }
        let restored = defaults.object(forKey: restoredAtKey) != nil
            ? Date(timeIntervalSince1970: defaults.double(forKey: restoredAtKey)) : nil
        return Record(path: path, madeAt: Date(timeIntervalSince1970: defaults.double(forKey: madeAtKey)),
                      restoredAt: restored)
    }

    /// The copy to offer "Undo restore" from, or nil: only after a restore that landed, while the file is there and
    /// for `offerDays` after the restore.
    public static func offer(_ record: Record?, now: Date, fileExists: (String) -> Bool) -> Record? {
        guard let record, let restored = record.restoredAt, fileExists(record.path) else { return nil }
        let age = now.timeIntervalSince(restored)
        guard age >= 0, age < Double(offerDays) * 86_400 else { return nil }
        return record
    }

    /// The undo ran, or the wearer kept the restored data: the record goes. The caller removes the file.
    public static func clear(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: pathKey)
        defaults.removeObject(forKey: madeAtKey)
        defaults.removeObject(forKey: restoredAtKey)
    }
}
