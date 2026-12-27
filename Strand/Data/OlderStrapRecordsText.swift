import Foundation
import StrandCore

/// The words for records from before a strap was paired (`OlderStrapRecords`), one text for both phones and the Mac:
/// Apple reads it here, Android through the core op `older.status` (`CoreOlderStrapData`).
///
/// They say when the records were made and what each answer does. Whose they are is not known, so it is not said: it can
/// be the wearer's own strap on a new phone as well as a used one.
///
/// Analysis migration required: no. Presentation only.
enum OlderStrapRecordsText {
    struct Words: Equatable, Encodable {
        let title: String
        let detail: String
        /// Nil where the answer is not offered: nothing to add, or not asked yet.
        let keep: String?
        let delete: String?
    }

    /// What the deletion asks before it happens.
    struct Confirm: Equatable, Encodable {
        let title: String
        let detail: String
        /// The word to type, in the app language.
        let word: String
        let hint: String
        let delete: String
        let cancel: String

        static var current: Confirm {
            let word = String(localized: "DELETE", comment: "Word typed to confirm deleting older strap records")
            return Confirm(title: String(localized: "Delete the older records?"),
                           detail: String(localized: "This removes the records from before you paired the strap for good. It cannot be undone."),
                           word: word, hint: String(localized: "Type \(word) to confirm."),
                           delete: String(localized: "Delete records"), cancel: String(localized: "Cancel"))
        }

        /// Upper and lower case, spaces around it and accents do not matter.
        func matches(_ typed: String) -> Bool {
            typed.trimmingCharacters(in: .whitespacesAndNewlines)
                .compare(word, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }
    }

    static func words(_ status: OlderStrapRecords.Status) -> Words {
        let keep = String(localized: "Keep records"), delete = String(localized: "Delete records")
        switch status.phase {
        case .arriving:
            return Words(title: String(localized: "Older records are arriving"),
                         detail: String(localized: "Your strap is handing over records from before you paired it on \(date(status.pairedAt)). NOOP sets them aside and asks you what to do with them once they are all here."),
                         keep: nil, delete: nil)
        case .ask:
            var lines = [String(localized: "They are from before you paired this strap on \(date(status.pairedAt))."), span(status),
                         String(localized: "NOOP has set them aside. Until you decide they do not count and are in no backup.")]
            if status.occupiedDays == 0 {
                lines.append(String(localized: "Keep adds these days to your history. Delete removes the records for good."))
            } else if status.occupiedDays < status.days {
                lines.append(String(localized: "Keep adds the days where you have no data yet. Delete removes all of these records for good."))
                lines.append(String(localized: "Days where you already have data: \(status.occupiedDays). They stay as they are. Their older records stay set aside."))
            } else {
                lines.append(String(localized: "You already have data for all of these days, so Keep would add nothing. The records would stay set aside."))
            }
            return Words(title: String(localized: "Your strap brought older records"), detail: lines.joined(separator: " "),
                         keep: keep, delete: delete)
        case .keeping:
            return Words(title: String(localized: "Adding the older records"),
                         detail: String(localized: "Days still to add: \(status.days). If you close NOOP, it carries on the next time you open it."),
                         keep: nil, delete: nil)
        case .leftOver:
            return Words(title: String(localized: "Older records set aside"),
                         detail: [span(status), String(localized: "You already had data for these days, so the older records were not added. They do not count anywhere and are in no backup.")]
                             .joined(separator: " "),
                         keep: nil, delete: delete)
        }
    }

    /// What Keep did, once it is through.
    static func kept(_ result: OlderStrapRecords.KeepResult) -> String {
        var lines: [String] = []
        if result.filledDays > 0 { lines.append(String(localized: "Days added: \(result.filledDays).")) }
        if result.skippedDays > 0 {
            lines.append(String(localized: "Days left out because you already had data: \(result.skippedDays). Their older records stay set aside under Devices."))
        }
        return lines.joined(separator: " ")
    }

    static var deleted: String { String(localized: "The older records are deleted.") }
    static var keepFailed: String {
        String(localized: "Not all days could be added. Nothing is lost. NOOP tries again the next time you open it.")
    }
    static var deleteFailed: String { String(localized: "The records could not be deleted. Please try again.") }
    static var restartFirst: String {
        String(localized: "Close and reopen NOOP first. A backup was just restored.")
    }

    private static func span(_ status: OlderStrapRecords.Status) -> String {
        let first = date(status.firstTs), last = date(status.lastTs)
        return first == last ? String(localized: "Days: \(status.days), \(first).")
                             : String(localized: "Days: \(status.days), from \(first) to \(last).")
    }

    private static func date(_ ts: Int) -> String {
        Date(timeIntervalSince1970: TimeInterval(ts)).formatted(date: .abbreviated, time: .omitted)
    }
}
