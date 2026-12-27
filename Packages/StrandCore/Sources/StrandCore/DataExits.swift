import Foundation

/// Every way data can leave the device, for the "Your data" page. NOOP has no server and no account,
/// so this list is short and each entry is one the wearer opened themselves (or, for the update check,
/// one that sends nothing about them). The page states each one's current state; this type decides that
/// state from the stored settings, so both platforms resolve it once and the same way.
public enum DataExit: String, CaseIterable, Sendable {
    /// The AI coach, with the wearer's own key, to the provider they chose.
    case coach
    /// Full backups written to a folder the wearer chose (which may be a cloud-synced folder).
    case backupFolder
    /// NOOP's strap data written into the phone's health store (Apple Health).
    case healthWriteBack
    /// The drop file a Shortcut reads to bring strap data into Apple Health without the entitlement.
    case shortcutsExport
    /// The lifting log fetched from Hevy with the wearer's own key.
    case hevy
    /// Thumbs, wishes, problem reports and raw-motion recordings, each sent by a tap on the Project pages.
    case projectSharing
    /// The daily read of the newest public version number. Sends nothing about the wearer.
    case updateCheck
    /// A rounded place and dates, asked at Open-Meteo for races and outdoor training. Sends nothing about the wearer.
    case weather
    /// Backup files and CSV exports saved by hand through the share sheet.
    case manualExport
}

/// Whether, and how, a `DataExit` lets anything out right now.
public enum DataExitState: String, Sendable, Equatable {
    /// Closed: nothing leaves this way.
    case off
    /// Open, but only when the wearer does something (asks, sends, taps Export or Back up now).
    case whenYouAct
    /// Open and running on its own (a daily backup, a scheduled brief, a background write-back).
    case automatic
}

/// The stored settings the states are read from. Platform code fills it from its own preferences.
/// An optional is `nil` where the platform has no such route (no Apple Health on macOS or Android).
public struct DataExitInputs: Sendable, Equatable {
    public var coachEnabled: Bool
    public var coachConnected: Bool
    /// A daily brief or a check-in that asks the provider on a schedule.
    public var coachRunsOnSchedule: Bool
    public var backupFolderChosen: Bool
    public var autoBackup: Bool
    public var healthWriteBack: Bool?
    public var shortcutsExport: Bool?
    public var hevyConnected: Bool
    public var hevyAutoSync: Bool
    public var projectSharing: Bool
    public var updateCheck: Bool
    public var weather: Bool

    public init(coachEnabled: Bool = false, coachConnected: Bool = false, coachRunsOnSchedule: Bool = false,
                backupFolderChosen: Bool = false, autoBackup: Bool = false,
                healthWriteBack: Bool? = nil, shortcutsExport: Bool? = nil,
                hevyConnected: Bool = false, hevyAutoSync: Bool = false,
                projectSharing: Bool = false, updateCheck: Bool = false, weather: Bool = false) {
        self.coachEnabled = coachEnabled; self.coachConnected = coachConnected
        self.coachRunsOnSchedule = coachRunsOnSchedule
        self.backupFolderChosen = backupFolderChosen; self.autoBackup = autoBackup
        self.healthWriteBack = healthWriteBack; self.shortcutsExport = shortcutsExport
        self.hevyConnected = hevyConnected; self.hevyAutoSync = hevyAutoSync
        self.projectSharing = projectSharing; self.updateCheck = updateCheck
        self.weather = weather
    }
}

public enum DataExits {
    /// The state of one route, or `nil` when this platform has no such route (the page leaves it out).
    public static func state(_ exit: DataExit, _ given: DataExitInputs) -> DataExitState? {
        switch exit {
        case .coach:
            // A coach that is switched off, or has no provider, sends nothing whatever else is set.
            guard given.coachEnabled, given.coachConnected else { return .off }
            return given.coachRunsOnSchedule ? .automatic : .whenYouAct
        case .backupFolder:
            guard given.backupFolderChosen else { return .off }
            return given.autoBackup ? .automatic : .whenYouAct
        case .healthWriteBack:
            return given.healthWriteBack.map { $0 ? .automatic : .off }
        case .shortcutsExport:
            return given.shortcutsExport.map { $0 ? .automatic : .off }
        case .hevy:
            guard given.hevyConnected else { return .off }
            return given.hevyAutoSync ? .automatic : .whenYouAct
        case .projectSharing:
            return given.projectSharing ? .whenYouAct : .off
        case .updateCheck:
            return given.updateCheck ? .automatic : .off
        case .weather:
            return given.weather ? .automatic : .off
        case .manualExport:
            return .whenYouAct
        }
    }

    /// Every route this platform has, in the page's order, with its state.
    public static func all(_ given: DataExitInputs) -> [(exit: DataExit, state: DataExitState)] {
        DataExit.allCases.compactMap { exit in state(exit, given).map { (exit, $0) } }
    }
}
