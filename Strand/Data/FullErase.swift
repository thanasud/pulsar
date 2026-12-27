import Foundation
#if os(iOS)
import Security
import UserNotifications

// Analysis migration required: no. Removes everything on request; no derived value changes.

/// "Delete everything on this iPhone" (package E, decision 4 of 2026-12-17): every file, setting, key and coach
/// conversation NOOP keeps on the phone, after which the next start shows setup.
///
/// The erase cannot run under the open store, the strap link and the background work, so it runs in two halves:
/// `schedule()` leaves a marker and the app closes; the next launch calls `runPendingIfPresent()` first thing in
/// `StrandiOSApp.init`, before anything opens a file. iOS only: on the Mac the same folders are shared with other
/// apps and a wipe by folder would reach past NOOP.
///
/// Kept on purpose: the `Backups` folder in NOOP's Files folder, which the wearer may want for a new start and can
/// delete in the Files app (the confirmation says so), and what NOOP wrote into Apple Health, which belongs to
/// Health.
enum FullErase {
    static let markerName = "noop-erase-pending"
    /// The folder in Documents that stays (`FolderBackup`'s own folder).
    static let keptFolder = "Backups"

    private static var marker: URL? {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first?.appendingPathComponent(markerName)
    }

    /// Arms the erase for the next launch and holds every strap acknowledgement until then, so the strap keeps
    /// what it has not handed over. True when the marker is written.
    @discardableResult
    static func schedule() -> Bool {
        guard let marker else { return false }
        guard FileManager.default.createFile(atPath: marker.path, contents: Data("1".utf8)) else { return false }
        LiveStoreReplacement.markReplaced()
        return true
    }

    static var isPending: Bool {
        guard let marker else { return false }
        return FileManager.default.fileExists(atPath: marker.path)
    }

    /// Erases everything when the marker is there; does nothing otherwise. Synchronous on purpose: it runs before
    /// the app opens anything.
    static func runPendingIfPresent(appGroup: String? = WidgetSnapshot.suiteName) {
        guard isPending else { return }
        let fm = FileManager.default
        func emptyContents(of directory: URL?, keeping kept: Set<String> = []) {
            guard let directory, let items = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            else { return }
            for item in items where !kept.contains(item.lastPathComponent) { try? fm.removeItem(at: item) }
        }
        let library = fm.urls(for: .libraryDirectory, in: .userDomainMask).first
        emptyContents(of: fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first)
        emptyContents(of: fm.urls(for: .cachesDirectory, in: .userDomainMask).first)
        emptyContents(of: fm.urls(for: .documentDirectory, in: .userDomainMask).first, keeping: [keptFolder])
        emptyContents(of: URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true))
        if let appGroup, let shared = fm.containerURL(forSecurityApplicationGroupIdentifier: appGroup) {
            emptyContents(of: shared)
        }

        // Every setting, in the app's own domain and in the group the widgets and the watch read.
        if let domain = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: domain)
        }
        if let appGroup, let group = UserDefaults(suiteName: appGroup) {
            for key in group.dictionaryRepresentation().keys { group.removeObject(forKey: key) }
        }
        UserDefaults.standard.synchronize()

        // Keys the wearer entered (coach provider, Hevy, Oura): everything in NOOP's own keychain.
        for secClass in [kSecClassGenericPassword, kSecClassInternetPassword, kSecClassKey, kSecClassCertificate,
                         kSecClassIdentity] {
            SecItemDelete([kSecClass as String: secClass] as CFDictionary)
        }

        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()

        // Last, so an erase cut short runs again at the next launch.
        if let library { try? fm.removeItem(at: library.appendingPathComponent(markerName)) }
    }
}
#endif
