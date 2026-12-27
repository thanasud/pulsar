import Foundation
import StrandCore
import WhoopStore

/// The `.noopbak` export and import of the core's store for the Android More screen (Android plan E-3e), through
/// the same `BackupArchive` the Apple apps use, so a backup from either platform has one format and one set of
/// checks. Goal settings use the existing Apple `goals.bundle` wire format; other host preferences are
/// not yet included.
public enum CoreBackup {
    /// How an export or import ended, as one word plus a detail for the screen to translate.
    public enum Result: Equatable, Sendable {
        case done
        /// The import needs the app restarted before the restored store is read.
        case imported
        case tooLarge(String)
        case failed(String)

        public var line: String {
            switch self {
            case .done: return "done"
            case .imported: return "imported"
            case .tooLarge(let name): return "tooLarge:\(name)"
            case .failed(let why): return "failed:\(why)"
            }
        }
    }

    /// Writes a consistent SQLite snapshot and derives goal settings from that same snapshot before
    /// archiving and verifying it. Concurrent collection cannot make the two goal readouts disagree.
    /// `hostSettings` is the Android app's own `settings.json` (`BackupSettingsBridge.snapshotJson`, the whitelist
    /// the Apple apps write); the goal bundle from the snapshot is added to it.
    public static func export(store: WhoopStore, dbPath: String, to dest: String, scratch: String,
                              appVersion: String, appBuild: String, hostSettings: Data? = nil) async -> Result {
        let fm = FileManager.default
        let destURL = URL(fileURLWithPath: dest)
        try? fm.removeItem(at: destURL)
        // #91: a run Android killed never reached its `defer`, and each left two copies of the database here.
        clearStaleStaging(scratch: scratch)
        let snapshotDirectory = URL(fileURLWithPath: scratch, isDirectory: true)
            .appendingPathComponent("export-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: snapshotDirectory) }
        do {
            try fm.createDirectory(at: snapshotDirectory, withIntermediateDirectories: true)
            let snapshot = snapshotDirectory.appendingPathComponent(BackupArchive.entryName)
            let goalImage = try await store.writeBackupSnapshot(to: snapshot.path)
            let preferences = try GoalPreferenceImage(serialized: goalImage)
            var values = hostSettings.map(BackupSettings.decode) ?? [:]
            if let goals = GoalBackupBundle.encode(from: preferences) { values[GoalBackupBundle.settingsKey] = goals }
            for key in CorePrefs.strengthKeys {
                if let text = UserDefaults.standard.string(forKey: key) { values[key] = text }
            }
            let settings = values.isEmpty ? nil : BackupSettings.encode(values)
            try BackupArchive.writeVerified(
                dbURL: snapshot, to: destURL, settingsJSON: settings,
                manifestJSON: BackupArchive.manifestJSON(appVersion: appVersion, appBuild: appBuild,
                                                         platform: "android"),
                scratchRoot: snapshotDirectory)
            return .done
        } catch {
            return .failed(BackupProblemText.code(writing: error))
        }
    }

    /// The prefixes of what a backup stages in `scratch`: an export's own folder (which since #91 holds the
    /// snapshot and the archive's temporary entries), the loose files older builds wrote beside it, and the
    /// folders a restore extracts and prepares in (`BackupArchive.restore`).
    static let stagingPrefixes = ["export-", "backup-snapshot-", "settings-", "extra-", "manifest-",
                                  "import-", "adopt-", "prepare-"]

    /// Removes everything an earlier export or restore left in `scratch` (#91). Android ends a backup in the
    /// background without warning, and then the cleanup in `defer` never runs; every retry used to add two full
    /// copies of the database, 9.5 GB in one night on one phone. Only staging goes: a staged import
    /// (`import.noopbak`) and the restored settings stay. The caller runs one export or import at a time
    /// (`CoreBackup.kt` holds a lock), so nothing removed here belongs to a run still in progress.
    public static func clearStaleStaging(scratch: String) {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: scratch, isDirectory: true)
        guard let names = try? fm.contentsOfDirectory(atPath: root.path) else { return }
        for name in names where stagingPrefixes.contains(where: { name.hasPrefix($0) }) {
            try? fm.removeItem(at: root.appendingPathComponent(name))
        }
    }

    /// Restores `source` over the store at `dbPath` (`BackupArchive.restore`: archive and SQLite checks, the
    /// previous store kept beside it, rollback on failure). The caller restarts the app afterwards, since the open
    /// store still reads the file it had before. `didReplaceDatabase` runs once the store file is replaced
    /// (`BackupArchive.restore`); the bridge latches `ShadowSession.storeReplaced` there so no offload ack follows.
    public static func restore(from source: String, toDatabaseAt dbPath: String, scratch: String,
                               allowOversize: Bool = false, didReplaceDatabase: (() -> Void)? = nil) -> Result {
        // An Android Room backup (ryanbr's app, or Forge before the core owned the store) is converted into a
        // core store first (`RoomStoreAdoption`); its two tombstone tables become the shared defaults lists.
        var adopted: RoomStoreAdoption.Report?
        // #91: a restore Android killed left its extracted copy here; the same lock guards this as the export.
        clearStaleStaging(scratch: scratch)
        // Read before the swap: afterwards this file holds the backup's registry, not this phone's.
        let followedStrap = WhoopStore.followedStrap(inStoreAt: dbPath)
        let outcome = BackupArchive.restore(
            from: URL(fileURLWithPath: source), toDatabaseAt: dbPath,
            scratchRoot: URL(fileURLWithPath: scratch, isDirectory: true), allowOversize: allowOversize,
            adoptRoomStore: { room, destination in
                adopted = try RoomStoreAdoption.convert(roomPath: room.path, toStoreAt: destination.path)
            },
            prepareStagedDatabase: { database, settings in
                // Only whitelisted goal values enter the staged source image. A backup without
                // settings keeps its database state, including older plain-SQLite exports.
                let bundle = settings.flatMap { BackupSettings.decode($0)[GoalBackupBundle.settingsKey] as? String }
                try WhoopStore.prepareRestoredGoalPreferenceState(at: database.path, sealAndroidInputs: true) { previous in
                    guard let bundle else { return previous }
                    let image = try GoalPreferenceImage(serialized: previous)
                    guard GoalBackupBundle.apply(bundle, to: image) > 0 else { return previous }
                    return try image.serialized()
                }
                try WhoopStore.keepFollowedStrap(followedStrap, inRestoredStoreAt: database.path)
            },
            didReplaceDatabase: didReplaceDatabase,
            applySettings: { settings in
                // The host's own settings go back to the Android app, which applies them after the restart
                // prompt (`CoreBackup.kt`); the goal bundle was already applied to the staged store.
                try? settings.write(to: restoredSettingsURL(scratch: scratch), options: .atomic)
                // The strength settings live in the core's own UserDefaults, so they go back there.
                let values = BackupSettings.decode(settings)
                for key in CorePrefs.strengthKeys {
                    if let text = values[key] as? String { UserDefaults.standard.set(text, forKey: key) }
                }
            })
        switch outcome {
        case .imported:
            if let adopted { applyTombstones(adopted, replacing: true) }
            return .imported
        case .tooLarge(let name):
            return .tooLarge(name)
        case .failure(let failure):
            return .failed(BackupProblemText.code(failure))
        }
    }

    /// Where a restore leaves the backup's `settings.json` for the Android app to apply.
    public static func restoredSettingsURL(scratch: String) -> URL {
        URL(fileURLWithPath: scratch, isDirectory: true).appendingPathComponent("restored-settings.json")
    }

    /// Room's tombstone tables as the defaults lists the shared code reads (`Repository.dismissedSleepDefaultsKey`,
    /// its hidden-from-list twin and `WorkoutSource.dismissedDefaultsKey`). A restore replaces the lists; adopting
    /// a live install merges into what the core already holds.
    static func applyTombstones(_ report: RoomStoreAdoption.Report, replacing: Bool) {
        let defaults = UserDefaults.standard
        func store(_ tokens: [String], _ key: String) {
            let kept = replacing ? [] : (defaults.stringArray(forKey: key) ?? [])
            var merged = kept
            for token in tokens where !merged.contains(token) { merged.append(token) }
            if merged.isEmpty { defaults.removeObject(forKey: key) } else { defaults.set(merged, forKey: key) }
        }
        store(report.dismissedSleepTokens, "sleep.dismissedSessions")
        store(report.hiddenDismissedSleepTokens, "sleep.dismissedSessions.hiddenFromList")
        store(report.dismissedWorkoutTokens, WorkoutSource.dismissedDefaultsKey)
    }
}
