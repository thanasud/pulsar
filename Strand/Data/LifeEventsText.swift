import Foundation
import StrandAnalytics
import StrandCore
import WhoopStore

/// The day the wearer answered "Back on your feet?" with yes (plan "lebendig", step 4). The lanes read it
/// (`TrainingLoadLanes.history`) so `TrainingComeback` starts the light week on that day, however short the illness
/// was. Kept in the defaults beside the status itself (`ActivityStatusStore`), which both phones keep in the core.
enum IllnessComeback {
    static let key = "training.comeback.illnessEndedOn"

    static func endedOn(_ defaults: UserDefaults = .standard) -> String? { defaults.string(forKey: key) }

    static func mark(_ day: String, _ defaults: UserDefaults = .standard) { defaults.set(day, forKey: key) }
}

/// The words of the life events (`LifeEvents`, plan "lebendig" step 4), one text for both phones: the Momentum rows
/// "Back on your feet?", "Caught up: N nights saved." and the first Charge. They ride on the lively moments
/// (`LivelyMomentsText.messages`), which the iPhone's Today and Android's Momentum feed both read, and each speaks only
/// when the conversation ledger lets it.
enum LifeEventsText {
    static let catchUpWatermarkKey = "life.caughtUp.watermark"
    static let catchUpLastKey = "life.caughtUp.last"
    static let firstChargeSettledKey = "life.firstCharge.settled"

    /// The rows for now, read from the store.
    static func messages(reader: StoreReader, now: Date = Date(), defaults: UserDefaults = .standard) async
        -> [MomentumMessage] {
        let book = ConversationLedger.Book(store: reader.store)
        let today = StoreReader.localDayKey(now)
        let nowTs = Int(now.timeIntervalSince1970)
        var out: [MomentumMessage] = []
        if let row = await backOnFeet(book: book, today: today, now: now, defaults: defaults) { out.append(row) }
        if let row = await firstCharge(reader: reader, book: book, today: today, now: now, defaults: defaults) {
            out.append(row)
        }
        if let row = await caughtUp(reader: reader, book: book, today: today, nowTs: nowTs, defaults: defaults) {
            out.append(row)
        }
        return out
    }

    // MARK: - Back on your feet?

    static func backOnFeet(book: ConversationLedger.Book, today: String, now: Date, defaults: UserDefaults) async
        -> MomentumMessage? {
        let status = ActivityStatusStore.load(from: defaults, now: now)
        let id = LifeEvents.backOnFeetID(day: today)
        let entry = await book.recent(days: 1, today: today).first { $0.id == id }
        let answered = entry?.answer.flatMap(Int.init)
        if status.state == .sick,
           LifeEvents.asksBackOnFeet(status: status.state.rawValue, setDay: StoreReader.localDayKey(status.setAt),
                                     today: today) {
            guard await book.ask(LifeEvents.backOnFeetCandidate(day: today), today: today,
                                 now: Int(now.timeIntervalSince1970)).speaks else { return nil }
            return backOnFeetMessage(day: today, answered: answered)
        }
        // Answered yes today: the status has ended, the row stays for the day with what happens next.
        if answered == LifeEvents.BackOnFeetAnswer.yes.rawValue, entry?.dismissedAt == nil {
            return backOnFeetMessage(day: today, answered: answered)
        }
        return nil
    }

    static func backOnFeetMessage(day: String, answered: Int?) -> MomentumMessage {
        MomentumMessage(kind: .backOnFeet, tone: .neutral, headline: String(localized: "Back on your feet?"),
                        detail: backOnFeetDetail(answered),
                        answers: [MomentumAnswer(value: LifeEvents.BackOnFeetAnswer.yes.rawValue,
                                                 title: String(localized: "Yes")),
                                  MomentumAnswer(value: LifeEvents.BackOnFeetAnswer.notYet.rawValue,
                                                 title: String(localized: "Not yet"))],
                        answerKey: day, answered: answered)
    }

    static func backOnFeetDetail(_ answered: Int?) -> String {
        switch answered {
        case LifeEvents.BackOnFeetAnswer.yes.rawValue?:
            return String(localized: "Glad you're better. Your training stays light for the next seven days.")
        case LifeEvents.BackOnFeetAnswer.notYet.rawValue?:
            return String(localized: "Rest well. Forge asks again tomorrow morning.")
        default:
            return String(localized: "Say yes once fever and symptoms are gone. The first week back stays light.")
        }
    }

    // MARK: - Caught up

    static func caughtUp(reader: StoreReader, book: ConversationLedger.Book, today: String, nowTs: Int,
                         defaults: UserDefaults) async -> MomentumMessage? {
        // A catch-up noticed earlier today keeps its row for the rest of the day.
        let last = defaults.data(forKey: catchUpLastKey).flatMap { try? JSONDecoder().decode(LifeEvents.CatchUp.self, from: $0) }
        var current = last?.day == today ? last : nil
        let sessions = await reader.allSleepSessions(from: nowTs - MissingNightRule.lookback, to: nowTs + 3_600)
        let ends = sessions.filter { $0.endTs - $0.effectiveStartTs >= MissingNightRule.mainNightSeconds }.map(\.endTs)
        let watermark = defaults.data(forKey: catchUpWatermarkKey)
            .flatMap { try? JSONDecoder().decode(LifeEvents.Watermark.self, from: $0) }
        // Away by the state line's own log and clock: a wearer it welcomes back hears the arrival there.
        let logical = LogicalDay.key(Date(timeIntervalSince1970: TimeInterval(nowTs)))
        let away = (TodayStateLine.OpenLog.load(defaults).awayDays(today: logical) ?? 0) >= TodayStateLine.awayDays
        let result = LifeEvents.catchUp(nightEnds: ends, watermark: watermark, away: away, nowTs: nowTs, today: today)
        if let next = result.watermark, next != watermark {
            defaults.set(try? JSONEncoder().encode(next), forKey: catchUpWatermarkKey)
        }
        if let fresh = result.catchUp {
            current = fresh
            defaults.set(try? JSONEncoder().encode(fresh), forKey: catchUpLastKey)
        }
        guard let current, await book.ask(LifeEvents.caughtUpCandidate(current), today: today, now: nowTs).speaks else {
            return nil
        }
        return MomentumMessage(kind: .caughtUp, tone: .positive,
                               headline: String(localized: "Caught up: \(current.nights) nights saved."),
                               detail: String(localized: "Your strap handed over the nights it was still holding."))
    }

    // MARK: - The first Charge

    static func firstCharge(reader: StoreReader, book: ConversationLedger.Book, today: String, now: Date,
                            defaults: UserDefaults) async -> MomentumMessage? {
        let floor = TodaySnapshot.storedRecalibrationFloor()
        let mark = floor ?? "all"
        // Settled once a day passed with an earlier scored night: there is no first Charge left to say for this
        // baseline, and the whole history need not be read again.
        guard defaults.string(forKey: firstChargeSettledKey) != mark else { return nil }
        let logical = LogicalDay.key(now)
        let local = StoreReader.localDayKey(now)
        let soon = StoreReader.localDayKey(now.addingTimeInterval(86_400))
        let recent = StoreReader.mergeDaily(
            imported: await reader.unionDailyMetrics(from: StoreReader.localDayKey(now.addingTimeInterval(-2 * 86_400)), to: soon),
            computed: await reader.unionComputedDailyMetrics(from: StoreReader.localDayKey(now.addingTimeInterval(-2 * 86_400)), to: soon))
        guard TodaySnapshot.resolveTodayRow(days: recent, logicalKey: logical, localKey: local)?.recovery != nil else {
            return nil
        }
        let from = floor.map { ConversationLedger.day($0, minus: 400) } ?? "2000-01-01"
        let days = StoreReader.mergeDaily(imported: await reader.unionDailyMetrics(from: from, to: soon),
                                          computed: await reader.unionComputedDailyMetrics(from: from, to: soon))
        guard let first = LifeEvents.firstCharge(days: days,
                                                 todayRow: TodaySnapshot.resolveTodayRow(days: days, logicalKey: logical,
                                                                                         localKey: local),
                                                 floor: floor, hrvEpoch: nil) else {
            defaults.set(mark, forKey: firstChargeSettledKey)
            return nil
        }
        guard await book.ask(LifeEvents.firstChargeCandidate(first), today: today,
                             now: Int(now.timeIntervalSince1970)).speaks else { return nil }
        let pct = Int(first.pct.rounded())
        return MomentumMessage(kind: .firstCharge, tone: .positive,
                               headline: String(localized: "Your first Charge: \(pct)."),
                               detail: String(localized: "It compares last night with \(first.baselineNights) of your own nights before it. Each new night joins that comparison."),
                               progress: MomentumProgress(fraction: first.pct / 100, label: "\(pct) / 100",
                                                          chipText: "Charge \(pct)"),
                               action: MomentumAction(title: String(localized: "See what shaped it"),
                                                      destination: .chargeBreakdown))
    }

    // MARK: - Answering

    /// The detail of a life event row once answered, or nil for a row that is not one.
    static func answeredDetail(_ m: MomentumMessage, value: Int) -> String? {
        m.kind == .backOnFeet ? backOnFeetDetail(value) : nil
    }

    /// Stores a tapped answer. Yes to "Back on your feet?" ends the sick status (only that status: an injury or a
    /// break set since stays) and starts the light week; Not yet keeps it and the question returns tomorrow.
    /// Returns false for a kind that is not a life event.
    @discardableResult
    static func answer(store: WhoopStore, kind: MomentumKind, key: String, value: Int, now: Date = Date(),
                       defaults: UserDefaults = .standard) async -> Bool {
        guard kind == .backOnFeet, let choice = LifeEvents.BackOnFeetAnswer(rawValue: value) else { return false }
        if choice == .yes {
            if ActivityStatusStore.load(from: defaults, now: now).state == .sick {
                ActivityStatusStore.save(ActivityStatus(state: .active, validUntil: nil, setAt: now), to: defaults)
            }
            IllnessComeback.mark(StoreReader.localDayKey(now), defaults)
        }
        await ConversationLedger.Book(store: store).answered(LifeEvents.backOnFeetID(day: key), answer: String(value))
        return true
    }

    /// The ledger id a life event row speaks under, for marking it seen or put away.
    static func ledgerID(kind: MomentumKind, key: String?, today: String) -> String? {
        switch kind {
        case .backOnFeet: return key.map { LifeEvents.backOnFeetID(day: $0) }
        case .caughtUp: return "caughtUp.\(today)"
        case .firstCharge:
            return TodaySnapshot.storedRecalibrationFloor().map { "firstCharge.\($0)" } ?? "firstCharge"
        default: return nil
        }
    }
}
