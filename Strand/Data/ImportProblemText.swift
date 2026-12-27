import Foundation
import StrandImport

/// What a screen says about an import, one text for both phones: the iPhone and the Mac read it here, Android through
/// `import.file` and `import.problemText` (`CoreImport`). A failure names what is wrong with the chosen file and the
/// next step; the technical text goes to the log (`ImportFailure.technical`).
///
/// Analysis migration required: no. Presentation only.
enum ImportProblemText {
    /// Which import was asked for, since "the wrong file" means another right one for each.
    enum Source: String, CaseIterable {
        case whoop, appleHealth, xiaomi, wearable, nutrition, lifting, activity, markers, healthShortcut
    }

    static func message(_ problem: ImportProblem, _ source: Source) -> String {
        switch problem {
        case .fileMissing:
            return String(localized: "NOOP can't open this file any more. Choose it again.")
        case .wrongFile:
            return wrongFile(source)
        case .unfinished:
            return String(localized: "This file is incomplete. Download it again, wait until it has finished, then import it.")
        case .passwordProtected:
            return String(localized: "This file is locked with a password. Make a copy without a password, then import that.")
        case .damaged:
            return String(localized: "This file is damaged and can't be read. Export it again, then import the new file.")
        case .tooLarge:
            return String(localized: "This file is too large to import. Check that it is the right one.")
        case .noSpace:
            return String(localized: "There isn't enough free space for this import. Free some space, then try again.")
        case .nothingUsable:
            return nothingUsable(source)
        case .heartRateLogOnly:
            return String(localized: "This file holds only Oura's single heart rate readings. Import the whole Oura export, or its file with one line per day.")
        case .storeUnavailable:
            return String(localized: "NOOP can't open its data right now. Close NOOP, open it again and repeat the import.")
        case .unknown:
            return String(localized: "The import didn't work. Try again. If it keeps failing, report the problem in Settings.")
        }
    }

    /// A finished import: how much came in and from when to when.
    static func done(_ summary: ImportSummary) -> String {
        let count = String(localized: "Entries imported: \(summary.recordCount)")
        guard let from = summary.earliest.map(month), let to = summary.latest.map(month) else { return count }
        return count + " · " + (from == to ? from : String(localized: "\(from) to \(to)"))
    }

    private static func wrongFile(_ source: Source) -> String {
        switch source {
        case .whoop:
            return String(localized: "This isn't a WHOOP export. Choose the .zip you got from app.whoop.com under Data Management.")
        case .appleHealth:
            return String(localized: "This isn't an Apple Health export. In the Health app tap your picture, then Export All Health Data, and choose that file here.")
        case .xiaomi:
            return String(localized: "This isn't a Mi Fitness export. Compress the whole Mi Fitness folder and choose that .zip.")
        case .wearable:
            return String(localized: "This isn't an Oura, Fitbit or Garmin export. Choose the file as you downloaded it there.")
        case .healthShortcut:
            return String(localized: "The Shortcut sent nothing NOOP can read. Run the Shortcut again.")
        case .nutrition, .lifting, .activity, .markers:
            return nothingUsable(source)
        }
    }

    private static func nothingUsable(_ source: Source) -> String {
        switch source {
        case .nutrition:
            return String(localized: "No usable rows found. Check the file has a date column (yyyy-MM-dd) and daily totals.")
        case .markers:
            return String(localized: "No usable rows found. Check the file has date, marker and value columns.")
        case .activity:
            return String(localized: "No usable activity found. Point at a .gpx, .tcx or .fit workout file.")
        case .lifting:
            return String(localized: "No workouts found. Point at a Hevy CSV export or a Liftosaur JSON export.")
        case .whoop, .appleHealth, .xiaomi, .wearable, .healthShortcut:
            return String(localized: "This export holds nothing NOOP can use. Make a new export that covers the days you want.")
        }
    }

    private static func month(_ date: Date) -> String {
        let format = DateFormatter()
        format.locale = AppLanguage.activeLocale
        format.setLocalizedDateFormatFromTemplate("MMMyyyy")
        return format.string(from: date)
    }
}
