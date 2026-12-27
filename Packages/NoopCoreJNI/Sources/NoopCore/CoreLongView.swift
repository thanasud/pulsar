import Foundation
import StrandAnalytics
import StrandCore
import WhoopStore

/// The long view for Android (wave 2, package W2-4), over the readers the iPhone asks:
///
/// - `longview.yearLetter`: the year letter as a message to post (`YearReviewRead`). `mode` "annual" is the letter
///   offered by itself (first two weeks of January, a year with enough days, the conversation ledger asked);
///   "onDemand" the one a wearer asked for. Answers `{kind, id, numbers}`, `kind` null when there is none. Kotlin
///   posts it with `messages.post`, which writes the words from the figures (`YearLetterText`).
/// - `longview.hrrHistory`: heart-rate recovery after the last year's sessions (`HeartRateRecoveryHistoryRead`) for
///   `maxHR`. Answers the summary: `sessions` newest first, `recentDrop`, `recentCount`, `earlierDrop`, `earlierCount`.
///
/// `dismissedWorkouts` are the detected sessions the wearer put away, as everywhere else. Analysis migration required: no.
enum CoreLongView {
    static func run(_ op: String, args: [String: Any], store: WhoopStore, reader: StoreReader) async -> String? {
        let dismissed = args["dismissedWorkouts"] as? [String] ?? []
        switch op {
        case "longview.yearLetter":
            struct Wire: Encodable { let kind: String?; let id: String?; let numbers: [String: Double] }
            let goals = await CoreGoalHost.with(store) { CoachGoalStore.shared.goals }
            let year = Calendar.current.component(.year, from: Date())
            let table = [year: YearLetterText.goals(goals, year: year),
                         year - 1: YearLetterText.goals(goals, year: year - 1)]
            let letter: YearReview.Letter?
            if args["mode"] as? String == "annual" {
                letter = await YearReviewRead.annual(reader: reader, goals: { table[$0] }, dismissedDetectedSpans: dismissed)
            } else {
                letter = await YearReviewRead.onDemand(reader: reader, today: StoreReader.localDayKey(Date()),
                                                       goals: { table[$0] }, dismissedDetectedSpans: dismissed)
            }
            guard let letter else { return CoreRead.json(Wire(kind: nil, id: nil, numbers: [:])) }
            return CoreRead.json(Wire(kind: AppMessageKind.yearLetter.rawValue, id: letter.id, numbers: letter.numbers))
        case "longview.hrrHistory":
            let maxHR = (args["maxHR"] as? NSNumber)?.doubleValue ?? 0
            return CoreRead.json(await HeartRateRecoveryHistoryRead.read(reader: reader, maxHR: maxHR,
                                                                         dismissedDetectedSpans: dismissed))
        default:
            return nil
        }
    }
}
