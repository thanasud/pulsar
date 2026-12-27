import Foundation
import StrandCore
import WhoopStore

// Analysis migration required: no. Writes and restores a backup file; no stored or derived value changes.

/// The safety copy before every restore and "Undo restore" from it, on the Apple apps (package E, decision 4 of
/// 2026-12-17). The copy is an ordinary `.noopbak` written by the same `DataBackup.writeBackup` as every other
/// backup, kept beside the database; `RestoreSafetyNet` (core) records it and decides when the undo shows.
enum RestoreSafetyCopy {
    enum Outcome: Equatable {
        /// The copy is written and recorded.
        case written
        /// The store holds nothing of the wearer's yet (a new install, `RestoreSafetyNet.nothingToKeep`): nothing
        /// to protect, and the restore runs without a copy.
        case nothingToKeep
        /// The copy could not be written; the restore should not run without asking again.
        case failed(String)
    }

    static func url() -> URL? {
        guard let dbPath = try? StorePaths.defaultDatabasePath() else { return nil }
        return URL(fileURLWithPath: dbPath).deletingLastPathComponent().appendingPathComponent(RestoreSafetyNet.fileName)
    }

    /// Writes the copy of everything NOOP holds now. Runs before a restore, after the wearer chose what to restore.
    static func write(checkpoint: @escaping () async -> Bool, now: Date = Date()) async -> Outcome {
        guard let dbPath = try? StorePaths.defaultDatabasePath(), let dest = url() else {
            return .failed(BackupProblemText.say("noSession", restoring: false))
        }
        guard !RestoreSafetyNet.nothingToKeep(databaseAt: dbPath) else {
            dropUnused()
            return .nothingToKeep
        }
        switch await DataBackup.writeBackup(checkpoint: checkpoint, to: dest) {
        case .exported, .exportedOversize:
            RestoreSafetyNet.recordCopy(path: dest.path, at: now)
            return .written
        case .failure(let message):
            return .failed(message)
        case .cancelled, .imported, .restoreTooLarge:
            return .failed(String(localized: "Couldn't save a safety copy."))
        }
    }

    /// Why a restore did not run: the safety copy could not be written. The text is kept so the page that started
    /// the import can tell this stop from a damaged file and offer the restore without a copy.
    @MainActor
    static func stoppedText(_ why: String) -> String {
        let text = String(localized: "NOOP couldn't save a copy of your current data first, so nothing was restored. \(why)")
        lastStop = text
        return text
    }

    @MainActor static var lastStop: String?

    /// A restore into the live store landed (`DataBackup.restore` calls this): the undo shows from here, or an older
    /// copy that no longer undoes it is removed.
    static func restoreLanded(now: Date = Date()) {
        if let stale = RestoreSafetyNet.restoreLanded(at: now) { try? FileManager.default.removeItem(atPath: stale) }
    }

    /// A restore failed, or one runs without a copy of its own: a copy still waiting for its restore goes with its
    /// record, so no later restore can offer an undo back to it (`RestoreSafetyNet.dropUnused`).
    static func dropUnused() {
        if let unused = RestoreSafetyNet.dropUnused() { try? FileManager.default.removeItem(atPath: unused) }
    }

    /// The copy to offer "Undo restore" from, or nil.
    static func offer(now: Date = Date()) -> RestoreSafetyNet.Record? {
        RestoreSafetyNet.offer(RestoreSafetyNet.record(), now: now,
                               fileExists: { FileManager.default.fileExists(atPath: $0) })
    }

    /// Puts the copy back. No new safety copy is written: what the restore brought is still in its own backup file.
    /// The copy is kept after an undo that failed, so it can be tried again.
    static func undo() -> DataBackup.BackupResult {
        guard let record = RestoreSafetyNet.record() else {
            return .failure(String(localized: "The safety copy is no longer there."))
        }
        // The restore's own bookkeeping (`restoreLanded`) removes the copy once it is back in place.
        return DataBackup.restore(from: URL(fileURLWithPath: record.path), allowOversize: true)
    }

    /// The wearer keeps the restored data, or the undo ran: the copy goes.
    static func discard() {
        if let path = RestoreSafetyNet.record()?.path { try? FileManager.default.removeItem(atPath: path) }
        RestoreSafetyNet.clear()
    }
}
