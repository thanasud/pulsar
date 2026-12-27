import Foundation
import StrandAnalytics
import StrandCore

/// The card "Free days and work days" for Android, after the iPhone's `ForgeFreeDaySleepCard`: the same read
/// (`FreeDaySleepRead`) in the same words (`FreeDaySleepText`). Analysis migration required: no (read on demand,
/// nothing stored).
enum CoreFreeDaySleep {
    struct Bar: Encodable { let label: String; let onsetMin: Int; let wakeMin: Int; let range: String }
    struct Card: Encodable {
        let shown: Bool
        let title: String
        let headline: String?
        let basis: String
        let measured: String
        let waiting: String?
        let bars: [Bar]
        let axisFromMin: Int
        let axisToMin: Int
        let ticks: [Int]
        let editTitle: String
        let editNote: String
        /// 1 Sunday to 7 Saturday, and the string the host keeps under `sleep.freeDays`.
        let weekdays: [Int]
        let stored: String
    }

    /// Where the host puts the two clock times of a bar, which it formats in the reader's own clock.
    static let fromSlot = "\u{1}", toSlot = "\u{2}"

    /// `sleep.freeDays`: `stored` is the host's setting as it stands, `toggle` a weekday just tapped.
    static func run(args: [String: Any], reader: StoreReader, now: Date = Date()) async -> String {
        var stored = args["stored"] as? String
        if let weekday = (args["toggle"] as? NSNumber)?.intValue {
            stored = FreeDaySleep.stored(FreeDaySleep.toggled(weekday, in: FreeDaySleep.weekdays(stored: stored)))
        }
        let nowTs = Int(now.timeIntervalSince1970)
        let sessions = await reader.allSleepSessions(from: nowTs - (FreeDaySleep.spanDays + 2) * 86_400, to: nowTs + 86_400)
        let weekdays = FreeDaySleep.weekdays(stored: stored)
        return CoreRead.json(card(FreeDaySleepRead.summary(sessions: sessions, freeWeekdays: weekdays, now: now),
                                  stored: stored))
    }

    static func card(_ s: FreeDaySleep.Summary, stored: String?) -> Card {
        let weekdays = FreeDaySleep.weekdays(stored: stored)
        func bar(_ label: String, _ u: FreeDaySleep.Usual) -> Bar {
            Bar(label: label, onsetMin: u.onsetMin, wakeMin: u.wakeMin, range: FreeDaySleepText.range(fromSlot, toSlot))
        }
        let c = s.comparison
        return Card(shown: FreeDaySleepText.isShown(s, stored: stored), title: FreeDaySleepText.title,
                    headline: c.map(FreeDaySleepText.headline), basis: FreeDaySleepText.basis(s),
                    measured: FreeDaySleepText.measured, waiting: c == nil ? FreeDaySleepText.waiting(s) : nil,
                    bars: c.map { [bar(FreeDaySleepText.freeDays, $0.free), bar(FreeDaySleepText.workDays, $0.work)] } ?? [],
                    axisFromMin: c?.axisFromMin ?? 0, axisToMin: c?.axisToMin ?? 0, ticks: c?.ticks ?? [],
                    editTitle: FreeDaySleepText.editTitle, editNote: FreeDaySleepText.editNote,
                    weekdays: weekdays.sorted(), stored: FreeDaySleep.stored(weekdays))
    }
}
