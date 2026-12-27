import Foundation
import StrandCore
import StrandImport

/// What a screen says when a backup, a restore or another export did not work, one text for both phones: the iPhone and
/// the Mac read it here, Android through `backup.problemText`. The causes travel as short codes (`CoreBackup`), which
/// go to the diagnostics; the person reads what happened to their data and what to do next.
///
/// Analysis migration required: no. Presentation only.
enum BackupProblemText {
    enum Problem: String, CaseIterable {
        // Saving
        case noData, stillWriting, dataDamaged, incomplete, unverified, entriesUnread, notSaved
        // Restoring
        case notBackup, unreadable, damaged, notWritten, rolledBack, removed, notRestored
        // Either way
        case fileMissing, noSpace, storeUnavailable
    }

    static func message(_ problem: Problem) -> String {
        switch problem {
        case .noData:
            return String(localized: "There's no NOOP data to export yet.")
        case .stillWriting:
            return String(localized: "NOOP could not finish saving its newest data first, so nothing was written. Wait a moment, then try again.")
        case .dataDamaged:
            return String(localized: "NOOP's stored data is damaged, so a backup of it could not be restored later. Use the CSV export to save what can still be read.")
        case .incomplete:
            return String(localized: "The backup could not be finished. Free some space or choose another place, then try again.")
        case .unverified:
            return String(localized: "The backup was written, but NOOP could not check it. Save another one in a different place to be sure.")
        case .entriesUnread:
            return String(localized: "Your entries could not all be read, so no backup was saved. Try again.")
        case .notSaved:
            return String(localized: "The file could not be saved. Check the free space and the place you chose, then try again.")
        case .notBackup:
            return String(localized: "This isn't a NOOP backup, so nothing was changed. Choose a file whose name ends in .noopbak.")
        case .unreadable:
            return String(localized: "This backup can't be opened, so nothing was changed. If you copied or downloaded it, do that again and wait until it has finished.")
        case .damaged:
            return String(localized: "This backup is damaged, so nothing was changed. Try an earlier backup.")
        case .notWritten:
            return String(localized: "The backup could not be written to this device. Your data is as it was. Check the free space, then try again.")
        case .rolledBack:
            return String(localized: "The restored data turned out to be damaged, so NOOP went back to your data from before. Try an earlier backup.")
        case .removed:
            return String(localized: "The restored data turned out to be damaged and was removed. Try an earlier backup.")
        case .notRestored:
            return String(localized: "The backup could not be restored. Close NOOP, open it again and try once more.")
        case .fileMissing:
            return String(localized: "NOOP can't open this file any more. Choose it again.")
        case .noSpace:
            return String(localized: "There isn't enough free space. A backup needs about as much room as your data. Free some space, then try again.")
        case .storeUnavailable:
            return String(localized: "NOOP can't open its data right now. Close NOOP, open it again and try once more.")
        }
    }

    /// A code as `code(_:)` below and the Android side write it: a word, and behind a colon the technical cause.
    static func problem(code: String, restoring: Bool) -> Problem {
        let parts = code.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        if parts.contains(noSpaceCode) { return .noSpace }
        switch parts.first ?? "" {
        case "noData": return .noData
        case "checkpoint": return .stillWriting
        case "noCore", "noSession": return .storeUnavailable
        case "openInput", "noStagedFile", "noSafetyCopy": return .fileMissing
        case "inputMigration": return .entriesUnread
        case "integrity": return .dataDamaged
        case "incomplete": return .incomplete
        case "unverified": return .unverified
        case "notSQLite", "noDatabaseEntry", "foreignBackup": return .notBackup
        case "archiveUnreadable": return .unreadable
        case "damaged", "contentDamaged": return .damaged
        case "copyFailedKept": return .notWritten
        case "postRestoreRolledBack": return .rolledBack
        case "postRestoreRemoved": return .removed
        default: return restoring ? .notRestored : .notSaved
        }
    }

    static func message(code: String, restoring: Bool) -> String { message(problem(code: code, restoring: restoring)) }

    static let noSpaceCode = BackupArchive.noSpaceCause

    /// The code of a failed restore. A cause behind it carries no path (`BackupArchive.cause`).
    static func code(_ failure: BackupArchive.RestoreFailure) -> String {
        switch failure {
        case .archiveUnreadable(let detail): return joined("archiveUnreadable", detail)
        case .noDatabaseEntry: return "noDatabaseEntry"
        case .notSQLite: return "notSQLite"
        case .foreignBackup: return "foreignBackup"
        case .damaged: return "damaged"
        case .contentDamaged: return "contentDamaged"
        case .copyFailedKept(let detail): return joined("copyFailedKept", detail)
        case .postRestoreRolledBack: return "postRestoreRolledBack"
        case .postRestoreRemoved: return "postRestoreRemoved"
        // The cause travels with the code, as an export failure's does ("write:…"): a tester's screenshot of
        // a bare "importFailed" left nothing to diagnose (tester report, 2026-11-25).
        case .importFailed(let detail): return joined("importFailed", detail)
        }
    }

    /// The code of a failed export.
    static func code(writing error: Error) -> String {
        guard let error = error as? BackupArchive.WriteError else { return "write:" + BackupArchive.cause(error) }
        switch error {
        case .integrity(let complaint): return joined("integrity", complaint)
        case .incomplete: return "incomplete"
        case .unverified: return "unverified"
        case .snapshot(let complaint): return joined("write", complaint)
        }
    }

    private static func joined(_ word: String, _ detail: String) -> String {
        let detail = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        return detail.isEmpty ? word : "\(word):\(detail)"
    }

    // MARK: - The last problem, for the diagnostics of a report

    static let lastCodeKey = "backup.lastProblem"
    static let lastCodeAtKey = "backup.lastProblemAt"

    /// The words for a failure, and its code kept for the next report.
    static func say(_ code: String, restoring: Bool, defaults: UserDefaults = .standard) -> String {
        defaults.set(code, forKey: lastCodeKey)
        defaults.set(Date().timeIntervalSince1970, forKey: lastCodeAtKey)
        return message(code: code, restoring: restoring)
    }
}
