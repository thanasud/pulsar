import Foundation
import StrandCore

/// The Backup page's list of checked backups for Android (decision 2026-12-08), through the same `BackupChecks` the
/// iPhone uses, so a backup reads "Checked" or "Damaged" by one rule on both. The folder is a SAF tree Kotlin lists
/// and reads; a file the core has to read is copied to a path first. The page's words come from here as well, out of
/// the Apple String Catalog, so both phones say the same thing in every language.
enum CoreBackupChecks {

    static func run(_ op: String, _ args: [String: Any]) -> String? {
        switch op {
        case "backup.checks.list": return list(args)
        case "backup.checks.verify": return verify(args)
        case "backup.checks.noteRun": return noteRun(args)
        case "backup.checks.failing": return CoreRead.json(["failing": BackupChecks.isFailing()])
        case "backup.databaseBytes": return databaseBytes(args)
        case "backup.problemText":
            // The iPhone's words for the same code (`BackupProblemText`).
            return CoreRead.json(["message": BackupProblemText.message(code: args["code"] as? String ?? "",
                                                                       restoring: args["restoring"] as? Bool ?? false)])
        case "backup.texts": return CoreRead.json(texts(args))
        case "backup.partials": return partials(args)
        case "backup.safetyNet.recordCopy", "backup.safetyNet.landed", "backup.safetyNet.offer",
             "backup.safetyNet.clear", "backup.safetyNet.dropUnused":
            return safetyNet(op, args)
        case "backup.safetyNet.nothingToKeep":
            // The session's store, by the rule the Apple apps use. No session: nothing opened, nothing to keep.
            let path = ShadowSession.storeAndPath?.path
            return CoreRead.json(["nothingToKeep": path.map { RestoreSafetyNet.nothingToKeep(databaseAt: $0) } ?? true])
        default: return nil
        }
    }

    /// The safety copy before every restore and "Undo restore" (`RestoreSafetyNet`, package E). Kotlin writes and
    /// deletes the file; the core keeps the record and decides when the undo shows. `landed` and `clear` answer the
    /// path of a copy that should go, for Kotlin to delete, and so does `dropUnused` (a restore that failed, or one
    /// about to run without a copy of its own).
    static func safetyNet(_ op: String, _ args: [String: Any], now: Date = Date(),
                          defaults: UserDefaults = .standard) -> String {
        struct Offer: Encodable { let path: String?; let madeAt: Double? }
        struct Gone: Encodable { let remove: String? }
        switch op {
        case "backup.safetyNet.recordCopy":
            guard let path = args["path"] as? String, path.hasPrefix("/") else { return #"{"error":"invalid"}"# }
            RestoreSafetyNet.recordCopy(path: path, at: now, defaults: defaults)
            return #"{"ok":true}"#
        case "backup.safetyNet.landed":
            return CoreRead.json(Gone(remove: RestoreSafetyNet.restoreLanded(at: now, defaults: defaults)))
        case "backup.safetyNet.dropUnused":
            return CoreRead.json(Gone(remove: RestoreSafetyNet.dropUnused(defaults: defaults)))
        case "backup.safetyNet.clear":
            let path = RestoreSafetyNet.record(defaults: defaults)?.path
            RestoreSafetyNet.clear(defaults: defaults)
            return CoreRead.json(Gone(remove: path))
        default:
            let offer = RestoreSafetyNet.offer(RestoreSafetyNet.record(defaults: defaults), now: now,
                                               fileExists: { FileManager.default.fileExists(atPath: $0) })
            return CoreRead.json(Offer(path: offer?.path, madeAt: offer.map { $0.madeAt.timeIntervalSince1970 }))
        }
    }

    /// `thorough` restores into a throwaway store and opens it, which waits on the store's own queue.
    static func runAsync(_ op: String, _ args: [String: Any]) async -> String? {
        guard op == "backup.checks.thorough" else { return nil }
        return await thorough(args)
    }

    private static func file(_ args: [String: Any]) -> BackupChecks.File {
        BackupChecks.File(name: args["name"] as? String ?? "",
                          size: (args["size"] as? NSNumber)?.int64Value ?? 0,
                          onDevice: args["onDevice"] as? Bool ?? true)
    }

    private static func nowMs(_ args: [String: Any]) -> Int64 {
        (args["nowMs"] as? NSNumber)?.int64Value ?? Int64(Date().timeIntervalSince1970 * 1000)
    }

    /// `files`: the folder's backups newest first. Answers each file's state, the one due for its weekly check, the
    /// newest usable one and whether backups keep failing. With `prune`, first drops the records of files that left the
    /// folder; only after a backup run, as on the iPhone, so a listing that failed cannot empty the list.
    private static func list(_ args: [String: Any]) -> String {
        let files = ((args["files"] as? [[String: Any]]) ?? []).map(file)
        if args["prune"] as? Bool == true { BackupChecks.keepOnly(files) }
        struct Wire: Encodable { let states: [String]; let due: String?; let usable: String?; let failing: Bool }
        return CoreRead.json(Wire(states: files.map { BackupChecks.state(of: $0).rawValue },
                                  due: BackupChecks.dueForRecheck(files, nowMs: nowMs(args))?.name,
                                  usable: BackupChecks.newestUsable(files)?.name,
                                  failing: BackupChecks.isFailing()))
    }

    /// Reads the copy at `path` back against its fingerprint and records it under `name` and `size`.
    private static func verify(_ args: [String: Any]) -> String {
        guard let path = args["path"] as? String, path.hasPrefix("/") else { return #"{"error":"invalid"}"# }
        let target = file(args)
        BackupChecks.record(BackupArchive.verifyContents(at: URL(fileURLWithPath: path)), for: target, nowMs: nowMs(args))
        return CoreRead.json(["state": BackupChecks.state(of: target).rawValue])
    }

    /// The size of the database the archive at `path` holds (`BackupArchive.databaseBytes`): the figure the restore
    /// ceiling is checked against, which the export's warning reads too. `{}` when the file is no archive.
    private static func databaseBytes(_ args: [String: Any]) -> String {
        guard let path = args["path"] as? String, path.hasPrefix("/") else { return #"{"error":"invalid"}"# }
        guard let bytes = BackupArchive.databaseBytes(inBackupAt: URL(fileURLWithPath: path)) else { return "{}" }
        return CoreRead.json(["bytes": bytes])
    }

    /// `names`: every file in the backup folder. Answers the suffix a backup carries while it is written
    /// (`BackupArchive.partialSuffix`) and which of the names are unfinished backups a stopped run left behind, so the
    /// folder backup writes and cleans up by the same rule as on the iPhone.
    private static func partials(_ args: [String: Any]) -> String {
        let names = (args["names"] as? [String]) ?? []
        struct Wire: Encodable { let suffix: String; let leftovers: [String] }
        return CoreRead.json(Wire(suffix: BackupArchive.partialSuffix,
                                  leftovers: names.filter(BackupArchive.isLeftoverPartial)))
    }

    /// `outcome`: `succeeded`, `writeFailed` or `folderUnavailable`. Answers whether the bell should speak now.
    private static func noteRun(_ args: [String: Any]) -> String {
        let outcome = BackupChecks.RunOutcome(rawValue: args["outcome"] as? String ?? "") ?? .writeFailed
        return CoreRead.json(["ring": BackupChecks.noteRun(outcome)])
    }

    /// Restores the copy at `path` into a throwaway store under `scratch` (`BackupChecks.thoroughCheck`), records the
    /// result for `name` and `size`, and answers it with its words. `available`: free bytes where `scratch` lives.
    private static func thorough(_ args: [String: Any]) async -> String {
        guard let path = args["path"] as? String, path.hasPrefix("/"),
              let scratch = args["scratch"] as? String, scratch.hasPrefix("/") else { return #"{"error":"invalid"}"# }
        let target = file(args)
        let available = (args["available"] as? NSNumber)?.int64Value ?? 0
        let result = await BackupChecks.thoroughCheck(at: URL(fileURLWithPath: path),
                                                      scratchRoot: URL(fileURLWithPath: scratch, isDirectory: true),
                                                      availableBytes: available)
        BackupChecks.recordThorough(result, for: target, nowMs: nowMs(args))
        struct Wire: Encodable { let result: String; let needed: Int64?; let state: String }
        let word: String, needed: Int64?
        switch result {
        case .passed: word = "passed"; needed = nil
        case .damaged: word = "damaged"; needed = nil
        case .needsSpace(let bytes): word = "needsSpace"; needed = bytes
        case .couldNotCheck: word = "couldNotCheck"; needed = nil
        }
        return CoreRead.json(Wire(result: word, needed: needed, state: BackupChecks.state(of: target).rawValue))
    }

    /// The Backup page's words, the same catalogue strings the iPhone page uses. Sizes and dates arrive formatted
    /// (`neededText`, `freeText`, `when`) for the sentences that carry them; absent, those sentences are left out.
    private static func texts(_ args: [String: Any]) -> [String: String] {
        var out: [String: String] = [
            "title": String(localized: "Backup"),
            "subtitle": String(localized: "Every backup is one full file with everything NOOP holds. NOOP reads each one back after writing it."),
            "backingUp": String(localized: "Backing up"),
            "backingUpNote": String(localized: "The daily backup and Back up now write the same full file: strap history, sleeps, workouts, journal and settings."),
            "listTitle": String(localized: "Your backups"),
            "listFooter": String(localized: "Checked: read back in full after it was written, and again once a week while it is on this phone. Thoroughly checked: restored once into a throwaway copy that opened without a fault. Not yet checked: made before NOOP checked backups, or not read back yet. Damaged: its contents are no longer what was saved, so it cannot be restored."),
            "listEmpty": String(localized: "No backups in this folder yet."),
            "checked": String(localized: "Checked"),
            "thoroughlyChecked": String(localized: "Thoroughly checked"),
            "notChecked": String(localized: "Not yet checked"),
            "damaged": String(localized: "Damaged"),
            "checkThoroughly": String(localized: "Check thoroughly"),
            "restoreThis": String(localized: "Restore this backup"),
            "actionsNote": String(localized: "Check thoroughly restores the backup into a throwaway copy and opens it. Your data is not touched."),
            "failing": String(localized: "The last backups failed. Check that the backup folder is still there, then tap Back up now."),
            "damagedInList": String(localized: "A backup in your list is damaged. The others are not affected by it."),
            "otherFiles": String(localized: "Other files"),
            "otherFilesNote": String(localized: "Import replaces everything on this phone. The file is not encrypted."),
            "passedTitle": String(localized: "Backup checked thoroughly"),
            "passedText": String(localized: "This backup restored into a throwaway copy without a fault. Your data was not touched."),
            "damagedTitle": String(localized: "This backup is damaged"),
            "damagedText": String(localized: "It cannot be restored. Your current data was not touched."),
            "spaceTitle": String(localized: "Not enough free space"),
            "couldNotTitle": String(localized: "Couldn't check this backup"),
            "couldNotText": String(localized: "NOOP couldn't read the file. Check that the backup folder is still there, then try again."),
            "savedChecked": String(localized: "Saved a backup to your folder and read it back in full: it is whole."),
            "bellTitle": String(localized: "Backups are failing"),
            "bellText": String(localized: "NOOP could not save a working backup to your folder. Open Backup to see what is wrong."),
            "settingsDetail": String(localized: "Folder, daily backup, checks, export and import"),
            "settingsFailing": String(localized: "The last backups failed"),
        ]
        if let needed = args["neededText"] as? String, let free = args["freeText"] as? String {
            out["spaceText"] = String(localized: "Checking this backup thoroughly needs \(needed) free for a moment. \(free) is free now. Nothing was checked.")
        }
        if let when = args["when"] as? String {
            out["suggestion"] = String(localized: "Your newest checked backup is from \(when).")
        }
        return out
    }
}
