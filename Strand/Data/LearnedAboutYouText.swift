import Foundation
import StrandCore
import StrandTraining
import WhoopStore

/// The words of "What Forge learned about you" (plan "lebendig", step 3), one text for both phones: the iPhone and the
/// Mac read it in `LearnedAboutYouView`, Android through the core ops `learned.lines`, `learned.mark` and
/// `learned.commit` (`CoreLearned`). The lines come from `LearnedAboutYou` in the core, plus the two sources that live
/// in the coach's app files both platforms compile: the plan adaptations (`CoachRecommendationAdaptation`, over the
/// coach rows of the plan book) and the coach's memory facts. It describes what the answers taught the app and what
/// follows from it; it never says why.
///
/// "Forget" and "Not true" act at once (the line goes, the mark is stored) with five seconds to undo. A memory fact
/// cannot be put back once removed, so its removal waits for the undo window: `commit` runs it, and `words` runs it
/// first for every mark the window has long passed for.
///
/// Analysis migration required: no. Presentation and wearer marks.
enum LearnedAboutYouText {
    struct Line: Equatable, Encodable {
        let id: String
        /// `LearnedAboutYou.Source` raw value.
        let source: String
        let text: String
        /// A smaller line under it, when there is more to say (the wearer's own reason, where it comes from).
        let note: String?
        /// `LearnedAboutYou.Action` raw values in the order to offer them.
        let actions: [String]
    }

    struct Section: Equatable, Encodable {
        let source: String
        let title: String
        let lines: [Line]
    }

    struct Words: Equatable, Encodable {
        let sections: [Section]
    }

    /// The page's sections, the marked lines left out. `name` names a journal factor in the wearer's language.
    /// `patternsShown` is the owner's patterns switch where the host keeps it itself (Android), else read from the
    /// defaults; `languageTag` words the steps of an amount ("per drink").
    @MainActor
    static func words(reader: StoreReader, name: (String) -> String, now: Date = Date(),
                      dismissedDetectedSpans: [String] = [], patternsShown: Bool? = nil,
                      languageTag: String = JournalLanguage.tag) async -> Words {
        let store = reader.store
        await commit(store: store)
        let marks = await LearnedAboutYou.marks(store: store)
        var lines: [LearnedAboutYou.Source: [Line]] = [:]
        for item in await LearnedAboutYou.read(reader: reader, now: now, dismissedDetectedSpans: dismissedDetectedSpans) {
            lines[item.source, default: []].append(line(item, name: name))
        }
        // A plan line is read with the evidence after its mark (`CoachRecommendationAdaptation.cuts`), so it is never
        // filtered by the mark: new feedback after "Not true" shows the rule again, as the coach then follows it again.
        lines[.plan] = await planLines(store: store, now: now)
        lines[.memory] = memoryLines(now: now).filter { marks[$0.id] == nil }
        // What Forge newly knows, what works per behaviour and what is still missing (Forge rounds wave 2).
        let learned = await ForgeUnlocksText.learnedLines(
            reader: reader, now: now,
            patternsShown: patternsShown ?? UserDefaults.standard.bool(forKey: PatternSuggestionsText.showKey),
            languageTag: languageTag, name: name)
        lines[.unlocks] = learned.unlocks
        lines[.whatWorks] = learned.whatWorks
        lines[.notYet] = learned.notYet
        let order: [LearnedAboutYou.Source] = [.unlocks, .effects, .whatWorks, .plan, .feedback, .activity, .sleep,
                                               .workouts, .patterns, .suggestions, .memory, .notYet]
        return Words(sections: order.compactMap { source in
            guard let rows = lines[source], !rows.isEmpty else { return nil }
            return Section(source: source.rawValue, title: title(source), lines: rows)
        })
    }

    /// Marks a line at once (`nil` takes the mark back, the undo).
    static func mark(id: String, mark: LearnedAboutYou.Mark?, store: WhoopStore) async {
        try? await LearnedAboutYou.setMark(mark, id: id, store: store)
    }

    /// Runs what a mark asks of a source that cannot be undone losslessly, once the undo window has passed: a marked
    /// memory fact leaves the coach's memory. `id` limits it to one line; nil runs every pending one.
    @MainActor
    static func commit(id: String? = nil, store: WhoopStore) async {
        let marks = await LearnedAboutYou.marks(store: store)
        let memory = CoachMemory.shared
        for (lineId, _) in marks where lineId.hasPrefix(memoryPrefix) && (id == nil || id == lineId) {
            guard let uuid = UUID(uuidString: String(lineId.dropFirst(memoryPrefix.count))),
                  memory.facts.contains(where: { $0.id == uuid }) else { continue }
            memory.remove(uuid)
        }
    }

    // MARK: - Titles

    static func title(_ source: LearnedAboutYou.Source) -> String {
        switch source {
        case .plan: return String(localized: "Your plans")
        case .activity: return String(localized: "Detected activities")
        case .sleep: return String(localized: "How you sleep")
        case .workouts: return String(localized: "How workouts feel")
        case .patterns: return String(localized: "Patterns you answered")
        case .suggestions: return String(localized: "Suggestions")
        case .memory: return String(localized: "What you told the coach")
        case .feedback: return String(localized: "What you said about the coach")
        case .effects: return String(localized: "What your answers changed")
        case .unlocks: return String(localized: "What Forge knows now")
        case .whatWorks: return String(localized: "What affects you")
        case .notYet: return String(localized: "Not yet")
        }
    }

    // MARK: - Lines from the core

    static func line(_ item: LearnedAboutYou.Item, name: (String) -> String) -> Line {
        var note: String?
        let text: String
        switch item.fact {
        case .feltSleep(let f):
            text = feltText(f)
            if f.poorMinutes != nil, f.restedMinutes != nil {
                note = String(localized: "From \(f.poorNights) poor and \(f.restedNights) rested nights.")
            }
        case .workoutFeel(let easy, let right, let hard):
            text = String(localized: "You said how \(easy + right + hard) workouts felt: \(easy) easy, \(right) about right, \(hard) hard.")
        case .activityConfirmed(let count, let hints):
            text = hints
                ? String(localized: "You confirmed \(count) detected activities. Similar ones are now offered with the kind you chose before.")
                : String(localized: "You confirmed \(count) detected activities. From \(ActivityLikeBefore.minimumExamples) on, similar ones are offered with the kind you chose before.")
        case .activityNotTraining(let count):
            text = String(localized: "\(count) times you said a detected stretch was everyday movement or housework. Those were not saved as workouts.")
        case .patternReaction(let p, let reaction):
            let sentence = HiddenPatternsText.row(for: p, reaction: nil, name: name).sentence
            text = reaction == .knew
                ? String(localized: "You knew this already: \(sentence)")
                : String(localized: "This was new to you: \(sentence)")
            note = String(localized: "From \(p.pairs) days.")
        case .suggestionDeclined(let e, let until):
            text = String(localized: "You said this does not suit you, so it is not suggested again before \(HiddenPatternsText.dayText(until)): \(PatternSuggestionsText.proposal(e, name: name))")
            note = e.reason.map { String(localized: "Your reason: \($0)") }
        case .suggestionKept(let e):
            text = String(localized: "You kept this as a habit after trying it: \(PatternSuggestionsText.proposal(e, name: name))")
        case .lessOfThis(let less):
            text = String(localized: "Less of this: \(CoachFeedbackText.topicName(less.topic))")
            note = less.notHelpful == 1
                ? String(localized: "From 1 \"Not helpful\". The coach keeps such suggestions rarer and shorter.")
                : String(localized: "From \(less.notHelpful) \"Not helpful\". The coach keeps such suggestions rarer and shorter.")
        case .letterMisfit(let misfit):
            let day = HiddenPatternsText.dayText(misfit.day)
            text = String(localized: "\(CoachFeedbackText.letterName(misfit.topic)) of \(day) did not fit how it was for you.")
            note = String(localized: "The coach reads your nights and days with more care in its letters.")
        case .answerEffect(let effect):
            text = effectText(effect)
        }
        return Line(id: item.id, source: item.source.rawValue, text: text, note: note, actions: item.actions.map(\.rawValue))
    }

    /// What yesterday's answer changed, for the learned page.
    static func effectText(_ e: AnswerEffects.Effect) -> String {
        switch e.place {
        case .trainingLoad:
            return String(localized: "Yesterday you rated a session \(e.answer) of 10. Your training load now counts that rating.")
        case .sleepComparison:
            return String(localized: "Yesterday you said how you slept. That answer now counts when your felt nights are compared with the measured ones.")
        }
    }

    /// The short line a place where the answer acted can show the next day ("with your rating from yesterday"). For
    /// Today, Training and Sleep to adopt beside the figure the answer fed; one resolver (`AnswerEffects.effect(at:)`).
    static func effectNote(_ place: AnswerEffects.Place) -> String {
        switch place {
        case .trainingLoad: return String(localized: "With your rating from yesterday")
        case .sleepComparison: return String(localized: "With your answer from yesterday")
        }
    }

    /// The felt nights against the measured ones: a description of the wearer's own nights, never a cause.
    static func feltText(_ f: LivelyMoments.FeltSleep) -> String {
        guard let poor = f.poorMinutes, let rested = f.restedMinutes else {
            return String(localized: "You rated \(f.answered) nights. Once \(LivelyMoments.minimumPerSide) poor and \(LivelyMoments.minimumPerSide) rested ones are in, you see how they compare with the measured nights.")
        }
        let gap = rested - poor
        if abs(gap) < 15 {
            return String(localized: "On nights you called poor you slept about as long as on rested ones, \(MomentumBuilder.durationText(rested)) on average.")
        }
        let difference = MomentumBuilder.durationText(abs(gap))
        return gap > 0
            ? String(localized: "On nights you called poor you slept \(difference) less on average than on rested ones.")
            : String(localized: "On nights you called poor you slept \(difference) more on average than on rested ones.")
    }

    // MARK: - Plan adaptations

    /// What the plan book's feedback changes about the coach's next suggestions now, one line per sport and rule.
    /// Read through `CoachRecommendationAdaptation` itself, so the page says what the guard does and never a copy of
    /// its thresholds: each rule is asked on its own by choosing the intent and the day only it reacts to.
    static func planLines(store: WhoopStore, now: Date) async -> [Line] {
        let rows = (try? await store.plannedDays(source: .coach)) ?? []
        let history = rows.compactMap(PlanProposal.init(plannedDay:))
        guard !history.isEmpty else { return [] }
        let prefs = (try? await store.conversationPreferences()) ?? [:]
        let marks = LearnedAboutYou.marks(prefs), times = LearnedAboutYou.markTimes(prefs)
        let calendar = Calendar.current
        var weekday = now, weekend = now
        while calendar.isDateInWeekend(weekday) { weekday = calendar.date(byAdding: .day, value: 1, to: weekday) ?? weekday.addingTimeInterval(86_400) }
        while !calendar.isDateInWeekend(weekend) { weekend = calendar.date(byAdding: .day, value: 1, to: weekend) ?? weekend.addingTimeInterval(86_400) }
        let weekdayKey = StoreReader.localDayKey(weekday), weekendKey = StoreReader.localDayKey(weekend)

        // One sport per spelling, named as the newest decided proposal wrote it.
        var sports: [(key: String, name: String)] = []
        for p in history.filter({ $0.status.isDecided }).sorted(by: { ($0.decidedAt ?? $0.createdAt) > ($1.decidedAt ?? $1.createdAt) }) {
            let key = planKey(p.sport)
            if !key.isEmpty, !sports.contains(where: { $0.key == key }) { sports.append((key, p.sport)) }
        }

        var out: [Line] = []
        for sport in sports {
            let cuts = CoachRecommendationAdaptation.cuts(sport: sport.name, marks: marks, times: times)
            func advice(_ intent: PlanProposal.Intent, _ day: String) -> CoachRecommendationAdaptation.Advice {
                CoachRecommendationAdaptation.advice(sport: sport.name, intent: intent, day: day, proposedTime: nil,
                                                     history: history, now: now, cuts: cuts)
            }
            // The cool-down blocks every intent on every day, so an easy weekday session isolates it.
            let easy = advice(.easy, weekdayKey)
            if easy.blockReason != nil {
                out.append(planLine("coolDown", sport.key,
                                    String(localized: "You recently turned down or skipped \(sport.name), or felt worse after it, so the coach waits a few days before suggesting it again."),
                                    count: easy.evidenceCount))
                continue
            }
            // Effect ratings only hold back moderate and hard sessions.
            let moderate = advice(.moderate, weekdayKey)
            if moderate.blockReason != nil {
                out.append(planLine("feltWorse", sport.key,
                                    String(localized: "Most of your recent ratings said you felt worse after \(sport.name), so the coach asks you before planning a harder one."),
                                    count: moderate.evidenceCount))
            }
            // Weekend non-adherence only holds back weekend days.
            let weekend = advice(.easy, weekendKey)
            if weekend.blockReason != nil {
                out.append(planLine("weekend", sport.key,
                                    String(localized: "\(sport.name) on a weekend often did not happen, so the coach asks about timing before planning it for a weekend."),
                                    count: weekend.evidenceCount))
            }
            if let time = easy.preferredTime {
                out.append(planLine("time", sport.key,
                                    String(localized: "\(sport.name) went well for you at about \(AppClock.hourMinute(time)), so a suggestion without a time takes that time."),
                                    count: easy.evidenceCount))
            }
        }
        return out
    }

    static func planKey(_ sport: String) -> String {
        sport.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// The id of a plan line, which `CoachRecommendationAdaptation`'s caller reads to honour a mark: `plan.<rule>.<sport>`.
    static func planId(_ rule: String, _ sportKey: String) -> String { "plan.\(rule).\(sportKey)" }

    private static func planLine(_ rule: String, _ sportKey: String, _ text: String, count: Int?) -> Line {
        Line(id: planId(rule, sportKey), source: LearnedAboutYou.Source.plan.rawValue, text: text,
             note: count.map { $0 == 1 ? String(localized: "From 1 of your decisions.")
                                       : String(localized: "From \($0) of your decisions.") },
             actions: LearnedAboutYou.Action.corrections.map(\.rawValue))
    }

    // MARK: - Coach memory

    static let memoryPrefix = "memory."

    /// The facts the coach keeps and still uses, newest first, in the words they were saved in.
    @MainActor
    static func memoryLines(now: Date) -> [Line] {
        CoachMemory.shared.facts
            .filter { $0.validUntil.map { $0 > now } ?? true }
            .sorted { $0.createdAt > $1.createdAt }
            .map { fact in
                Line(id: memoryPrefix + fact.id.uuidString, source: LearnedAboutYou.Source.memory.rawValue,
                     text: fact.text,
                     note: fact.source == .user ? String(localized: "You told the coach this.")
                         : String(localized: "The coach noted this from a conversation."),
                     actions: LearnedAboutYou.Action.corrections.map(\.rawValue))
            }
    }
}
