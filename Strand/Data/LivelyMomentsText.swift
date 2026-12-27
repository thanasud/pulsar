import Foundation
import StrandAnalytics
import StrandCore
import WhoopStore

/// The words of the lively moments (memory coach plan 2026-12-12, package 7), one text for both phones: the
/// Momentum rows of the morning talk and of an honoured workout. Android reaches them through the core's Momentum
/// feed, which builds the same rows. Each headline comes in two wordings; `LivelyMoments.RepeatGuard` picks the first
/// one not said in the last three weeks and keeps silent when both were.
enum LivelyMomentsText {
    /// The rows for now, read from the store, with the repeat log updated.
    /// `dismissedDetectedSpans` are the detected workouts the wearer deleted; `patternsShown` and `distance` are the
    /// owner's patterns switch and the exercise distance unit where the host keeps them itself (Android), else read
    /// from the defaults.
    /// `inbox` is the message list, so the morning talk can carry today's morning letter (the letter no longer opens
    /// over the page: one voice in the morning, plan "lebendig" 2026-12-17).
    static func messages(reader: StoreReader, now: Date = Date(), defaults: UserDefaults = .standard,
                         dismissedDetectedSpans: [String] = [], patternsShown: Bool? = nil,
                         distance: UnitSystem? = nil, inbox: AppMessageInbox? = nil,
                         ratingPrompt: SessionRatingPrompt? = nil) async -> [MomentumMessage] {
        let facts = await LivelyMoments.read(reader: reader, now: now, dismissedDetectedSpans: dismissedDetectedSpans)
        let today = StoreReader.localDayKey(now)
        let book = ConversationLedger.Book(store: reader.store)
        let nowTs = Int(now.timeIntervalSince1970)
        let unit = distance ?? UnitPrefs.resolveDistance(system: UnitPrefs.currentSystem(),
                                                         override: defaults.string(forKey: UnitPrefs.distanceSystemKey) ?? "")
        var log = LivelyMoments.RepeatGuard.load(defaults)
        var out: [MomentumMessage] = []
        if let morning = facts.morning,
           let headline = LivelyMoments.RepeatGuard.choose(morningHeadlines(morning), kind: MomentumKind.morningTalk.rawValue,
                                                           moment: "night:" + morning.day, log: log, today: today),
           await book.ask(morningCandidate(morning), today: today, now: nowTs).speaks {
            log = LivelyMoments.RepeatGuard.logging(headline, kind: MomentumKind.morningTalk.rawValue,
                                                    moment: "night:" + morning.day, into: log, today: today)
            // The comparison stays unsaid once the wearer marked it "Not true" or "Forget" on the learned page.
            let feltMarked = await LearnedAboutYou.mark(of: "sleep.felt", store: reader.store) != nil
            let felt = morning.answer == nil || feltMarked ? nil : await LivelyMoments.feltSleep(reader: reader, now: now)
            let letter = inbox.flatMap { morningLetterID(in: $0, now: now) } != nil
            let yesterdayOpen = morning.answer == nil ? false : await journalYesterdayOpen(reader: reader, now: now)
            out.append(message(morning, headline: headline, felt: felt, letter: letter, journalOpen: yesterdayOpen))
        }
        if let workout = facts.workout,
           let headline = LivelyMoments.RepeatGuard.choose(workoutHeadlines(workout, distance: unit),
                                                           kind: MomentumKind.workoutMoment.rawValue,
                                                           moment: "session:\(workout.start)", log: log, today: today),
           await book.ask(workoutCandidate(workout), today: today, now: nowTs).speaks {
            log = LivelyMoments.RepeatGuard.logging(headline, kind: MomentumKind.workoutMoment.rawValue,
                                                    moment: "session:\(workout.start)", into: log, today: today)
            // One question after a workout (owner 2026-12-17): the card asks the session rating itself, 1 to 10, the
            // same value the rating reminder and the yesterday check store, unless the wearer switched rating off.
            let prompt = ratingPrompt ?? defaults.string(forKey: ratingPromptKey).flatMap(SessionRatingPrompt.init(rawValue:))
                ?? .whenUseful
            let rated = await sessionRating(store: reader.store, start: workout.start)
            out.append(message(workout, headline: headline, asks: prompt != .off, rated: rated))
        }
        LivelyMoments.RepeatGuard.save(log, defaults)
        // Running experiments (package 8), under the owner's patterns switch like the rest of them.
        let showsPatterns = patternsShown ?? defaults.bool(forKey: PatternSuggestionsText.showKey)
        if showsPatterns {
            out += await experimentReminders(store: reader.store, today: today)
        }
        // The life events (plan "lebendig", step 4): back on your feet, caught up, the first Charge.
        out += await LifeEventsText.messages(reader: reader, now: now, defaults: defaults)
        // Something Forge newly learned, at most one a day (`ForgeUnlocks`, Forge rounds wave 2).
        if let learned = await ForgeUnlocksText.message(reader: reader, now: now, patternsShown: showsPatterns) {
            out.append(learned)
        }
        return out
    }

    // MARK: - A running experiment

    /// One row per experiment that runs today: the day of the two weeks and what to keep to. No answer buttons: the
    /// journal and the strap count whether the day kept to it.
    static func experimentReminders(store: WhoopStore, today: String) async -> [MomentumMessage] {
        let running = ((try? await store.patternExperiments()) ?? []).filter {
            $0.state == PatternSuggestions.State.running.rawValue && ($0.startDay ?? today) <= today
                && today <= ($0.endDay ?? today)
        }
        guard !running.isEmpty else { return [] }
        let settings = Dictionary(((try? await store.journalBehaviourSettings()) ?? []).map { ($0.id, $0) },
                                  uniquingKeysWith: { _, b in b })
        let language = JournalLanguage.tag
        let name: (String) -> String = { JournalAnswers.displayName($0, languageTag: language, settings: settings) }
        let total = PatternExperiment.durationDays
        return running.map { e in
            let day = PatternSuggestions.day(of: e, on: today) ?? 1
            let headline = String(localized: "Experiment, day \(day) of \(total)")
            return MomentumMessage(kind: .experimentReminder, tone: .neutral, headline: headline,
                                   detail: PatternSuggestionsText.proposal(e, name: name),
                                   progress: MomentumProgress(fraction: Double(day) / Double(total), label: headline))
        }
    }

    // MARK: - The morning talk

    static func morningHeadlines(_ m: LivelyMoments.Morning) -> [String] {
        let slept = MomentumBuilder.durationText(m.asleepMinutes)
        guard let delta = m.usualDelta else {
            return [String(localized: "You slept \(slept) last night."),
                    String(localized: "Last night brought \(slept) of sleep.")]
        }
        let difference = MomentumBuilder.durationText(abs(delta))
        return delta > 0
            ? [String(localized: "You slept \(slept), \(difference) longer than usual."),
               String(localized: "Last night: \(slept) of sleep, \(difference) above your usual.")]
            : [String(localized: "You slept \(slept), \(difference) less than usual."),
               String(localized: "Last night: \(slept) of sleep, \(difference) under your usual.")]
    }

    static func morningDetail(_ m: LivelyMoments.Morning, felt: LivelyMoments.FeltSleep? = nil) -> String {
        if m.answer != nil { return feltLine(felt) }
        switch m.yesterdayAnswer {
        case 1: return String(localized: "Yesterday you said you slept poorly. How was this night?")
        case 3: return String(localized: "Yesterday you woke up rested. And this night?")
        default: return String(localized: "How did you sleep?")
        }
    }

    static func message(_ m: LivelyMoments.Morning, headline: String, felt: LivelyMoments.FeltSleep? = nil,
                        letter: Bool = false, journalOpen: Bool = false) -> MomentumMessage {
        MomentumMessage(kind: .morningTalk, tone: .neutral, headline: headline, detail: morningDetail(m, felt: felt),
                        action: morningAction(answered: m.answer != nil, letter: letter, journalOpen: journalOpen),
                        answers: [MomentumAnswer(value: 1, title: String(localized: "Poorly")),
                                  MomentumAnswer(value: 2, title: String(localized: "Okay")),
                                  MomentumAnswer(value: 3, title: String(localized: "Rested"))],
                        answerKey: m.day, answered: m.answer)
    }

    /// The one way on from the morning talk: today's letter while the question waits (the letter is the coach's
    /// morning, carried by this card instead of opening over the page), yesterday's open journal once answered.
    static func morningAction(answered: Bool, letter: Bool, journalOpen: Bool) -> MomentumAction? {
        if answered && journalOpen {
            return MomentumAction(title: String(localized: "Add to yesterday"), destination: .journalYesterday)
        }
        if letter { return MomentumAction(title: String(localized: "Read today's letter"), destination: .morningLetter) }
        return nil
    }

    /// What the answer leads to, said where "Noted" stood: how far the comparison of felt and measured nights is, or
    /// the comparison itself once each side has enough nights. A description of the wearer's own nights, never a cause.
    static func feltLine(_ f: LivelyMoments.FeltSleep?) -> String {
        guard let f else {
            return String(localized: "Noted in your journal. Over the weeks you see whether how you feel matches the measured night.")
        }
        guard let poor = f.poorMinutes, let rested = f.restedMinutes else {
            return String(localized: "Noted. Once you have answered on \(LivelyMoments.minimumPerSide) poor and \(LivelyMoments.minimumPerSide) rested mornings, you see how you felt next to the measured nights.")
        }
        let gap = rested - poor
        if abs(gap) < 15 {
            return String(localized: "Noted. Your poor and your rested nights were about equally long: how you wake is about more than the hours.")
        }
        let difference = MomentumBuilder.durationText(abs(gap))
        return gap > 0
            ? String(localized: "Noted. The nights you called poor were \(difference) shorter on average than the ones you woke rested from.")
            : String(localized: "Noted. The nights you called poor were \(difference) longer on average than the ones you woke rested from: the hours alone do not explain it.")
    }

    /// The ledger's view of the morning talk: the in-app morning voice, about the night.
    static func morningCandidate(_ m: LivelyMoments.Morning) -> ConversationLedger.Candidate {
        ConversationLedger.Candidate(id: "morningTalk.\(m.day)", kind: MomentumKind.morningTalk.rawValue, topic: "night",
                                     moment: .morning, channel: .card, priority: .progress, sort: .task)
    }

    static func workoutCandidate(_ w: LivelyMoments.Workout) -> ConversationLedger.Candidate {
        ConversationLedger.Candidate(id: "workoutMoment.\(w.start)", kind: MomentumKind.workoutMoment.rawValue,
                                     topic: "workout", moment: .afterWorkout, momentKey: String(w.start), channel: .card,
                                     priority: .progress, sort: .task)
    }

    /// Today's morning letter at `now`, the one lookup the morning talk's offer and the "Read today's letter" action
    /// both make. A letter is keyed by its LOGICAL day (`CoachDailyLetters`, 04:00 rollover), so the day is that too:
    /// with the calendar day the offer went missing between 00:00 and 04:00 (review 2026-12-18).
    static func morningLetterID(in inbox: AppMessageInbox, now: Date) -> String? {
        morningLetterID(in: inbox, today: LogicalDay.key(now))
    }

    /// Today's morning letter in the list, if the coach wrote one and the wearer did not dismiss it.
    static func morningLetterID(in inbox: AppMessageInbox, today: String) -> String? {
        inbox.messages.first { $0.kind == .morningLetter && $0.dismissedAt == nil && $0.id.hasSuffix(today) }?.id
    }

    /// Whether yesterday's journal page still has rows to answer, for a wearer who keeps a journal: the morning sheet's
    /// own rule (`JournalBook.morningDue`), shown as a way on from the morning talk instead of a sheet over the rings.
    static func journalYesterdayOpen(reader: StoreReader, now: Date) async -> Bool {
        let today = StoreReader.localDayKey(now)
        let yesterday = ConversationLedger.day(today, minus: 1)
        let recent = await JournalObservations.read(reader: reader, from: ConversationLedger.day(today, minus: 30), to: today)
        guard recent.contains(where: { $0.provenance == .wearer }) else { return false }
        let language = JournalLanguage.tag
        let page = await JournalBook.dayPage(reader: reader, day: yesterday, today: today, languageTag: language)
        return JournalBook.morningDue(yesterday: page, today: today, shownOn: nil, hour: 8, hasHistory: true)
    }

    // MARK: - Honouring a workout

    static func workoutHeadlines(_ w: LivelyMoments.Workout, distance unit: UnitSystem = .metric) -> [String] {
        let sport = WorkoutSource.localizedDisplaySport(w.sport)
        let length = MomentumBuilder.durationText(w.minutes)
        switch w.highlight {
        case .farthest(_, let km):
            // In the wearer's exercise distance unit, as every other distance.
            let distance = UnitFormatter.distanceFromKilometers(km, system: unit)
            return [String(localized: "\(sport): your farthest in three months, \(distance)."),
                    String(localized: "\(sport), \(distance): farther than any in the last three months.")]
        case .longest:
            return [String(localized: "\(sport): your longest session in three months, \(length)."),
                    String(localized: "\(sport) for \(length): none of the last three months lasted this long.")]
        case .hardest:
            return [String(localized: "Your hardest session this month: \(sport), \(length)."),
                    String(localized: "No session of the last 30 days asked more of you: \(sport), \(length).")]
        case .calmer(let bpm, _):
            return [String(localized: "\(sport): your heart worked less than in similar sessions."),
                    String(localized: "\(sport), \(length): your pulse stayed \(bpm) beats a minute lower than in sessions like it.")]
        case .daysInRow(let days):
            return [String(localized: "Training days in a row: \(days). Today: \(sport)."),
                    String(localized: "\(sport) today keeps the run going: training days in a row, \(days).")]
        }
    }

    static func workoutDetail(_ w: LivelyMoments.Workout, asks: Bool = true, rated: Int? = nil) -> String {
        if rated != nil { return ratedLine }
        let calmer: String?
        if case .calmer(let bpm, _) = w.highlight {
            calmer = String(localized: "On average \(bpm) beats a minute lower than in your similar sessions.")
        } else {
            calmer = nil
        }
        guard asks else { return calmer ?? "" }
        let question = String(localized: "How hard was it? 1 is very easy, 10 is all you had.")
        return calmer.map { "\($0) \(question)" } ?? question
    }

    /// What an answered rating leads to, said where the question stood.
    static var ratedLine: String { String(localized: "Noted. It counts toward your training load.") }

    /// The app's key for the session rating switch (`TrainingPreferences.sessionRatingPromptKey`, Android
    /// `CoreTrainingReminders.PREFERENCE`).
    static let ratingPromptKey = "training.sessionRatingPrompt"

    static func message(_ w: LivelyMoments.Workout, headline: String, asks: Bool = true, rated: Int? = nil) -> MomentumMessage {
        MomentumMessage(kind: .workoutMoment, tone: .positive, headline: headline,
                        detail: workoutDetail(w, asks: asks, rated: rated),
                        answers: asks ? (1...10).map { MomentumAnswer(value: $0, title: "\($0)") } : [],
                        answerKey: "\(w.start):\(w.sport)", answered: rated)
    }

    /// The session's own rating, rounded, once given anywhere (the card, the reminder, the yesterday check).
    static func sessionRating(store: WhoopStore, start: Int) async -> Int? {
        let rows = (try? await store.trainingSessionRatings(from: start, to: start)) ?? []
        return rows.filter { $0.workoutStartTs == start }.max { ($0.ratedAtTs ?? 0) < ($1.ratedAtTs ?? 0) }.map { Int($0.rpe.rounded()) }
    }

    // MARK: - Answering

    /// The row once answered: the answer marked and the line that says what happens with it.
    static func answering(_ m: MomentumMessage, value: Int) -> MomentumMessage {
        let detail: String
        switch m.kind {
        case .morningTalk:
            detail = feltLine(nil)
        case .workoutMoment:
            detail = ratedLine
        default:
            detail = LifeEventsText.answeredDetail(m, value: value) ?? m.detail
        }
        return MomentumMessage(kind: m.kind, tone: m.tone, headline: m.headline, detail: detail, actionLine: m.actionLine,
                               progress: m.progress, deltaText: m.deltaText, action: m.action, answers: m.answers,
                               answerKey: m.answerKey, answered: value)
    }

    /// Stores a tapped answer: the morning talk's under its day, a workout's under its start.
    static func answer(store: WhoopStore, kind: MomentumKind, key: String, value: Int) async {
        let book = ConversationLedger.Book(store: store)
        switch kind {
        case .morningTalk:
            try? await LivelyMoments.answerMorning(store: store, day: key, answer: value)
            await book.answered("morningTalk.\(key)", answer: String(value))
        case .workoutMoment:
            // The key is "<start>:<sport>". The answer is the session rating (1 to 10); the coarse feel the learned page
            // counts follows from it.
            let parts = key.split(separator: ":", maxSplits: 1).map(String.init)
            guard let start = parts.first.flatMap(Int.init), (1...10).contains(value) else { return }
            _ = await SessionRPEEntry.record(store: store, rpe: Double(value), startTs: start,
                                             sport: parts.count > 1 ? parts[1] : "", sessionId: nil,
                                             ratedAtTs: Int(Date().timeIntervalSince1970))
            try? await LivelyMoments.answerWorkout(store: store, start: start, feel: value <= 3 ? 1 : value <= 6 ? 2 : 3)
            await book.answered("workoutMoment.\(start)", answer: String(value))
        default:
            await LifeEventsText.answer(store: store, kind: kind, key: key, value: value)
        }
    }

    /// The ledger id a lively moment row speaks under, for marking it seen or put away.
    static func ledgerID(kind: MomentumKind, key: String?) -> String? {
        if let id = LifeEventsText.ledgerID(kind: kind, key: key, today: StoreReader.localDayKey(Date())) { return id }
        guard let key else { return nil }
        switch kind {
        case .morningTalk: return "morningTalk.\(key)"
        case .workoutMoment: return "workoutMoment.\(key.split(separator: ":").first.map(String.init) ?? key)"
        default: return nil
        }
    }
}
