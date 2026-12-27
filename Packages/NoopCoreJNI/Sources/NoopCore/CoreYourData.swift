import Foundation
import StrandCore

// Analysis migration required: no. A page that presents settings; no derived value changes.

/// "Your data" on Android (iOS `YourDataView`): what the strap records, where it is kept, every way anything can
/// leave the device with its current state (`DataExits`, one resolver for both platforms) and what NOOP does not do.
/// Every word comes from the iPhone's catalogue. The host hands in the settings only it knows.
enum CoreYourData {
    struct Row: Encodable {
        let id: String
        let title: String
        let detail: String
        let state: String?
        let stateText: String?
    }
    struct Group: Encodable {
        let title: String
        let note: String?
        let rows: [Row]
    }
    struct Output: Encodable {
        let title: String
        let subtitle: String
        let groups: [Group]
    }

    @MainActor
    static func output(_ args: [String: Any], coach: AICoachEngine) -> Output {
        func flag(_ k: String) -> Bool { args[k] as? Bool ?? false }
        let given = DataExitInputs(
            coachEnabled: flag("coachEnabled"), coachConnected: coach.isConfigured,
            coachRunsOnSchedule: coach.proactiveLevel != .off,
            backupFolderChosen: flag("backupFolderChosen"), autoBackup: flag("autoBackup"),
            hevyConnected: flag("hevyConnected"), hevyAutoSync: flag("hevyAutoSync"),
            projectSharing: flag("projectSharing"), updateCheck: flag("updateCheck"), weather: flag("weather"))
        let records = Group(title: String(localized: "What the strap records"), note: nil, rows: [
            fact("heart", "Heart rate", "For Effort, your heart rate zones and your resting heart rate."),
            fact("beats", "Time between beats", "How much it varies tells how rested you are. Charge and sleep stages rest on it."),
            fact("movement", "Movement", "For sleep and wake times, steps and workouts."),
            fact("temperature", "Skin temperature", "For changes in your temperature at night. Read on 5.0 and MG, only partly on 4.0."),
            fact("oxygen", "Blood oxygen", "Read by the 5.0 and MG at night. It is shown, never used in a score. On a 4.0 it comes only from an import you choose."),
            // The host words this one for its own device.
            fact("ecg", "ECG", "On an MG, a reading you start yourself. It stays on this iPhone."),
            fact("logged", "What you log", "Journal, food, weight, workouts and health records, for your goals and what goes with your scores."),
        ])
        let kept = Group(title: String(localized: "Where it is kept"), note: nil, rows: [
            // The host words this title for its own device.
            Row(id: "device", title: "", detail: String(localized: "Everything is stored in NOOP's own database on this device."),
                state: nil, stateText: nil),
            fact("server", "No NOOP server", "There is none. Nothing is uploaded to NOOP, because there is nowhere to upload it."),
            fact("delete", "Deleting NOOP deletes it", "Keep a backup if you want your history to outlast the app."),
        ])
        let exits = Group(title: String(localized: "Every way data can leave"),
                          note: String(localized: "Each one is a choice you made. Nothing here is on because of an account, because there is none."),
                          rows: DataExits.all(given).map { exitRow($0.exit, $0.state, coach: coach) })
        let not = Group(title: String(localized: "What NOOP does not do"), note: nil, rows: [
            fact("account", "No account", "No sign-in, no email, no profile anywhere but here."),
            fact("others", "No comparison with others", "No rankings and no feeds. Your numbers are measured against your own."),
            fact("diagnosis", "No diagnosis", "NOOP describes your numbers. It does not judge them medically."),
            fact("tracking", "No ads and no tracking", "No analytics and no crash reports that call home."),
        ])
        return Output(title: String(localized: "Your data"),
                      subtitle: String(localized: "What NOOP records, where it is kept and every way it can leave."),
                      groups: [records, kept, exits, not])
    }

    private static func fact(_ id: String, _ title: String, _ detail: String) -> Row {
        Row(id: id, title: title.localizedCatalogValue, detail: detail.localizedCatalogValue, state: nil, stateText: nil)
    }

    @MainActor
    private static func exitRow(_ exit: DataExit, _ state: DataExitState, coach: AICoachEngine) -> Row {
        let title: String, detail: String
        switch exit {
        case .coach:
            title = String(localized: "AI coach")
            if coach.dataConsent {
                let level: String
                switch CoachDataAccessMode.current(for: coach.toolConsent.enabled) {
                case .essentials: level = String(localized: "Essentials")
                case .personal: level = String(localized: "Personal")
                case .deepInsights: level = String(localized: "Deep insights")
                case .expert: level = String(localized: "Expert")
                }
                detail = String(localized: "Only with your own key, and only what you allow. Privacy level: \(level).")
            } else {
                detail = String(localized: "Only with your own key. Health data is not shared; it reads only the question you type.")
            }
        case .backupFolder:
            title = String(localized: "Backup folder")
            detail = String(localized: "A full backup to the folder you chose. If that folder syncs to a cloud, the file goes there too.")
        case .healthWriteBack:
            title = String(localized: "Apple Health")
            detail = String(localized: "Your strap's sleep, heart rate and workouts are written into Health on this device. Health may sync them to your iCloud if you allowed that there.")
        case .shortcutsExport:
            title = String(localized: "Shortcuts export")
            detail = String(localized: "A file a Shortcut reads to bring your strap data into Apple Health.")
        case .hevy:
            title = String(localized: "Hevy")
            detail = String(localized: "Your lifting log is fetched from Hevy with your own key.")
        case .projectSharing:
            title = String(localized: "Taking part in the project")
            detail = String(localized: "Thumbs, wishes, problem reports and motion recordings, each only when you send it.")
        case .updateCheck:
            title = String(localized: "Update check")
            detail = String(localized: "Once a day NOOP reads the newest version number. Nothing about you is sent.")
        case .weather:
            title = String(localized: "Weather")
            detail = String(localized: "A place rounded to about 10 km and dates go to Open-Meteo. Nothing about you is sent.")
        case .manualExport:
            title = String(localized: "Export and CSV")
            detail = String(localized: "A file you save or share yourself, from Data & backup.")
        }
        let stateText: String
        switch state {
        case .off: stateText = String(localized: "Off")
        case .whenYouAct: stateText = String(localized: "When you act")
        case .automatic: stateText = String(localized: "On")
        }
        return Row(id: exit.rawValue, title: title, detail: detail, state: state.rawValue, stateText: stateText)
    }
}
