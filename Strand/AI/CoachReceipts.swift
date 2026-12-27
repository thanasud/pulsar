import Foundation
import StrandCore
import WhoopStore

/// What the coach wrote into the wearer's data, shown under its reply with a way to take it back (forge rounds
/// 2026-12-17, package D item 1). Before, only a remembered fact got such a receipt; a weigh-in, a journal answer, a
/// coffee or a lab value went in silently. Each receipt names exactly one entry and its undo removes exactly that
/// entry (and, for a journal answer, puts back what it replaced).
///
/// A second kind tells the wearer in the moment when the coach held a suggestion back because of their own feedback
/// ("Not suggested: running"), with "Not true" to lift the rule (`CoachRecommendationAdaptation`, item 4).
///
/// Kept on the message (`ChatMessage.receipts`), so scrolling back shows what a conversation changed. Shared with
/// Android through `NoopCoreJNI` (`Shared/`). Analysis migration required: no.
struct CoachWriteReceipt: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable {
        case weight, journal, caffeine, lab
        /// A suggestion the coach held back because of the wearer's feedback.
        case heldBack
    }

    let id: UUID
    let kind: Kind
    /// When the entry counts (the weigh-in's instant, the coffee's time, noon of a journal or lab day); for a held
    /// back suggestion, when the hold ends.
    let at: Date
    /// The entry's day (journal, lab, weight).
    let day: String?
    /// Kilograms for a weigh-in, milligrams for caffeine, the value of a lab marker or a numeric journal answer.
    let value: Double?
    /// The journal behaviour, the lab marker, the sport held back.
    let name: String?
    let unit: String?
    /// A yes or no journal answer.
    let yes: Bool?
    /// What undo removes: the weigh-in's or the lab row's id, the caffeine intake's UUID, the learned line id of a
    /// held back suggestion.
    let ref: String
    /// For a journal answer: what the write added and replaced.
    let journal: JournalBook.WriteChange?
    /// How many decisions a held back suggestion rests on.
    let count: Int?
    /// Set once the wearer took it back.
    var undoneAt: Date?
    /// Set when undo found the entry changed since (the wearer answered the journal again): taking it back would
    /// overwrite their newer answer, so it can no longer be undone.
    var outdatedAt: Date?

    init(id: UUID = UUID(), kind: Kind, at: Date, day: String? = nil, value: Double? = nil, name: String? = nil,
         unit: String? = nil, yes: Bool? = nil, ref: String, journal: JournalBook.WriteChange? = nil,
         count: Int? = nil, undoneAt: Date? = nil, outdatedAt: Date? = nil) {
        self.id = id; self.kind = kind; self.at = at; self.day = day; self.value = value; self.name = name
        self.unit = unit; self.yes = yes; self.ref = ref; self.journal = journal; self.count = count
        self.undoneAt = undoneAt; self.outdatedAt = outdatedAt
    }

    /// No control any more: taken back, or changed since so that it can no longer be taken back.
    var isClosed: Bool { undoneAt != nil || outdatedAt != nil }
}

/// The receipt's words, one source for the iPhone, the Mac and Android.
enum CoachReceiptText {
    /// "Logged: weight 82.4 kg, today 8:10".
    static func line(_ r: CoachWriteReceipt, now: Date = Date()) -> String {
        // Only a coffee carries its own time; a weigh-in, a journal answer and a lab value are kept for their day.
        let when = whenText(r.at, now: now, timed: r.kind == .caffeine)
        switch r.kind {
        case .weight:
            let weight = UnitFormatter.massText(r.value ?? 0, system: UnitPrefs.currentSystem())
            return String(localized: "Logged: weight \(weight), \(when)")
        case .caffeine:
            if let mg = r.value {
                let amount = Int(mg.rounded())
                return String(localized: "Logged: caffeine \(amount) mg, \(when)")
            }
            return String(localized: "Logged: caffeine, \(when)")
        case .journal:
            let name = r.name ?? ""
            if let value = r.value {
                let shown = value.formatted(.number.precision(.fractionLength(0...2)).locale(AppLanguage.activeLocale))
                return String(localized: "Logged in your journal: \(name) \(shown), \(when)")
            }
            return r.yes == false
                ? String(localized: "Logged in your journal: \(name), no, \(when)")
                : String(localized: "Logged in your journal: \(name), yes, \(when)")
        case .lab:
            let shown = (r.value ?? 0).formatted(.number.precision(.fractionLength(0...3)).locale(AppLanguage.activeLocale))
            let unit = (r.unit ?? "").isEmpty ? "" : " " + (r.unit ?? "")
            return String(localized: "Logged in your Lab Book: \(r.name ?? "") \(shown)\(unit), \(when)")
        case .heldBack:
            let sport = r.name ?? ""
            let until = weekday(r.at)
            if let count = r.count, count > 1 {
                return String(localized: "Not suggested: \(sport). You turned it down, skipped it or felt worse after it \(count) times lately, so the coach waits until \(until).")
            }
            return String(localized: "Not suggested: \(sport). After your recent feedback the coach waits until \(until).")
        }
    }

    /// The line once taken back, or once it can no longer be.
    static func undoneLine(_ r: CoachWriteReceipt) -> String {
        if r.undoneAt == nil, r.outdatedAt != nil {
            return String(localized: "Changed since, so this can no longer be undone.")
        }
        switch r.kind {
        case .heldBack:
            return String(localized: "Marked as not true. The coach may suggest \(r.name ?? "") again.")
        default:
            return String(localized: "Taken back. Nothing of it was kept.")
        }
    }

    /// The control under a receipt.
    static func actionTitle(_ r: CoachWriteReceipt) -> String {
        r.kind == .heldBack ? String(localized: "Not true") : String(localized: "Undo")
    }

    /// "today 8:10", "yesterday", "16 Dec".
    static func whenText(_ date: Date, now: Date, timed: Bool) -> String {
        let calendar = Calendar.current
        let time = AppClock.hourMinute(date)
        if calendar.isDate(date, inSameDayAs: now) {
            return timed ? String(localized: "today \(time)") : String(localized: "today")
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return timed ? String(localized: "yesterday \(time)") : String(localized: "yesterday")
        }
        let f = DateFormatter()
        f.locale = AppLanguage.activeLocale
        f.setLocalizedDateFormatFromTemplate("dMMM")
        return f.string(from: date)
    }

    private static func weekday(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = AppLanguage.activeLocale
        f.setLocalizedDateFormatFromTemplate("EEEE")
        return f.string(from: date)
    }
}

/// What leaves the device, said at the moment it leaves (forge rounds 2026-12-17, package D item 7): a photo in the
/// chat and a voice message go to the wearer's provider; dictation stays on the device. Shown as visible lines in the
/// composer, not only as VoiceOver hints. Shared with Android through `NoopCoreJNI` (`Shared/`).
enum CoachSendingText {
    /// The provider as it reads inside a sentence; the settings label of a custom endpoint is not a name.
    static func providerName(_ provider: AIProvider) -> String {
        provider == .custom ? String(localized: "your own server") : provider.displayName
    }

    static func photo(_ provider: AIProvider) -> String {
        String(localized: "The photo goes to \(providerName(provider)) with your message.")
    }

    static func voiceMessage(_ provider: AIProvider) -> String {
        String(localized: "The recording goes to \(providerName(provider)), which writes down what you said.")
    }

    static var dictation: String {
        String(localized: "Written down on this device. The audio stays here.")
    }
}

extension AICoachEngine {
    /// Hand the receipts of the turn in flight to the message being built, as `takeMemoryWrites` does for facts.
    func takeReceipts() -> [CoachWriteReceipt] {
        let drained = pendingReceipts
        pendingReceipts = []
        return drained
    }

    /// Acts on a receipt under a message: undo removes exactly the entry it names; on a held back suggestion "Not
    /// true" lifts the rule from now on (`LearnedAboutYou`, the same mark as on the learned page). Returns whether it
    /// acted.
    @discardableResult
    func actOnReceipt(_ receiptID: UUID, in messageID: UUID) async -> Bool {
        guard let mIdx = messages.firstIndex(where: { $0.id == messageID }),
              let receipt = messages[mIdx].receipts.first(where: { $0.id == receiptID }), !receipt.isClosed,
              let store = await repo.storeHandle() else { return false }
        var done = false
        // A journal answer the wearer changed since cannot be taken back (`JournalBook.mayUndo`): the receipt says so.
        var outdated = false
        switch receipt.kind {
        case .weight:
            done = await repo.deleteWeight(id: receipt.ref)
        case .caffeine:
            if let uuid = UUID(uuidString: receipt.ref) {
                CaffeineLogStore.shared.remove(uuid)
                done = true
            }
        case .lab:
            done = (try? await store.deleteLabMarker(id: receipt.ref)) ?? false
            if done { await repo.refresh() }
        case .journal:
            if let change = receipt.journal, let undone = try? await JournalBook.undo(change, store: store) {
                done = undone
                outdated = !undone
                if done { await repo.refresh() }
            }
        case .heldBack:
            done = (try? await LearnedAboutYou.setMark(.notTrue, id: receipt.ref, store: store)) != nil
        }
        guard done || outdated else { return false }
        // The message may have moved while the store was written; find it again.
        guard let idx = messages.firstIndex(where: { $0.id == messageID }) else { return done }
        var msgs = messages
        msgs[idx] = msgs[idx].withReceipts(msgs[idx].receipts.map { r in
            guard r.id == receiptID else { return r }
            var closed = r
            if done { closed.undoneAt = Date() } else { closed.outdatedAt = Date() }
            return closed
        })
        messages = msgs
        return done
    }

    /// The question before a weigh-in far from the trend (`CoachWeightCheck`), as the tool's answer to the model; nil
    /// when the value may be written as given.
    func weightAskBack(kg: Double) async -> String? {
        let history = await repo.weightSeries(days: CoachWeightCheck.recentDays + 1)
        let system = UnitPrefs.currentSystem()
        let factor = system == .imperial ? UnitFormatter.poundsPerKilogram : 1
        // One point per day as the weight series keeps it, placed at noon of its day.
        let dated = history.compactMap { p in
            StoreReader.localDay(fromKey: p.day).map { (date: $0.addingTimeInterval(12 * 3_600), value: p.value) }
        }
        guard let q = CoachWeightCheck.question(kg: kg, history: dated, now: Date(), unitFactor: factor) else { return nil }
        let given = UnitFormatter.massText(kg, system: system)
        let trend = UnitFormatter.massText(q.trendKg, system: system)
        let other = q.alternativeKg.map { " or \(UnitFormatter.massText($0, system: system))" } ?? ""
        return "NOT logged yet: \(given) is far from the user's recent trend (about \(trend)). Ask them once, plainly: "
            + "\"Did you mean \(given)\(other)?\" Then call log_weight again with the value they confirm and "
            + "confirmed set to true. Do not log anything before they answer."
    }
}
