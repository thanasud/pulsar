import Foundation
import StrandAnalytics
import WhoopStore

/// The illness hint on Today as an observation (Forge round 2026-12-17, item 10). The banner used to read "Your body
/// is fighting something", which is a diagnosis the numbers cannot make. It now names which night values moved away
/// from the wearer's usual and offers "Doesn't fit": the wearer's answer puts the hint away for the day and is kept in
/// the conversation ledger, so the hint's own voice learns from it like every other voice.
///
/// Pure over plain values: which signals moved comes from the same `IllnessSignalReading.prepare` and the same
/// threshold the engine fires on, so the list cannot name a signal the engine did not count. The words live beside the
/// screens (`IllnessHintText`, shared with Android through `NoopCoreJNI`). Analysis migration required: no.
public enum TodayIllnessHint {
    /// One night value that moved away from the wearer's usual, in the engine's fixed order.
    public enum Signal: String, CaseIterable, Equatable, Sendable, Codable {
        case skinTemperature, restingHeartRate, heartRateVariability, respiratoryRate
    }

    /// The signals of the newest day in `days` (oldest first) that cross the engine's bar, in a fixed order.
    public static func movedSignals(days: [DailyMetric]) -> [Signal] {
        guard let prepared = IllnessSignalReading.prepare(days) else { return [] }
        func fired(_ r: IllnessSignalEngine.SignalReading?) -> Bool {
            guard let r, r.present else { return false }
            return r.zIllnessward > IllnessSignalEngine.signalZThreshold
        }
        let inputs = prepared.inputs
        var out: [Signal] = []
        if fired(inputs.skinTemp) { out.append(.skinTemperature) }
        if fired(inputs.restingHR) { out.append(.restingHeartRate) }
        if fired(inputs.hrv) { out.append(.heartRateVariability) }
        if fired(inputs.respiration) { out.append(.respiratoryRate) }
        return out
    }

    // MARK: - "Doesn't fit"

    /// Where the day the hint was put away is kept (a day key; the hint comes back the next day).
    public static let dismissedDayKey = "today.illnessHint.dismissedDay"

    /// Whether the hint was put away for `today`.
    public static func isDismissed(storedDay: String?, today: String) -> Bool { storedDay == today }

    /// The ledger kind of the illness voice (`ConversationVoices.catalogue`).
    public static let ledgerKind = "illness"
    /// The answer "Doesn't fit" is kept under.
    public static let doesntFitAnswer = "doesntFit"

    /// The hint as the ledger records it: the illness voice, shown as a card on Today, urgent (it always passes).
    public static func candidate(day: String) -> ConversationLedger.Candidate {
        ConversationLedger.Candidate(id: "illness.today.\(day)", kind: ledgerKind, topic: ledgerKind, moment: .event,
                                     channel: .card, priority: .urgent, sort: .glance)
    }

    /// Records "Doesn't fit" for `day`: the card as said (urgent, so the ledger always lets it through), the
    /// wearer's answer, and the card put away.
    public static func recordDoesntFit(book: ConversationLedger.Book, day: String,
                                       now: Int = Int(Date().timeIntervalSince1970)) async {
        let c = candidate(day: day)
        _ = await book.ask(c, today: day, now: now)
        await book.answered(c.id, answer: doesntFitAnswer, now: now)
        await book.putAway(c.id, now: now)
    }
}
