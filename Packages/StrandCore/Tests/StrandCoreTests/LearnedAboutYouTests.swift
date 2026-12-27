import XCTest
import WhoopStore
@testable import StrandCore

/// "What Forge learned about you" (plan "lebendig", step 3): which lines exist, which actions they allow, and that a
/// mark hides its line, survives a read and can be taken back, restoring a source that has an undo of its own.
final class LearnedAboutYouTests: XCTestCase {
    typealias L = LearnedAboutYou
    let today = "2026-12-17"

    func answer(_ a: ActivitySuggestionAnswer.Answer, start: Int, sport: String? = nil) -> ActivitySuggestionAnswer {
        ActivitySuggestionAnswer(track: .heartRate, candidateStartTs: start, candidateEndTs: start + 1_800, answer: a,
                                 sport: sport, origin: .today, shownKind: nil, shownScore: nil, modelVersion: "m",
                                 startWeightVersion: "w", shownAtTs: nil, answeredAtTs: start + 3_600, workout: nil)
    }

    func pattern(_ id: String, standardized: Double = 0.5) -> HiddenPatternRow {
        HiddenPatternRow(id: id, feature: "day.late_bedtime", outcome: "hrv", lag: 1, condition: nil, effect: -4,
                         standardized: standardized, pairs: 20, p: 0.01, foundDay: "2026-11-01", forward: "[1,1]",
                         state: "confirmed", suggestable: true, computedDay: "2026-12-01")
    }

    func experiment(_ id: String, state: PatternSuggestions.State, decided: String? = nil) -> PatternExperimentRow {
        PatternExperimentRow(id: id, feature: "day.late_bedtime", outcome: "hrv", lag: 1, condition: nil, intended: false,
                             state: state.rawValue, offeredDay: "2026-11-01", decidedDay: decided)
    }

    func testNothingAnsweredMeansNoLines() {
        XCTAssertEqual(L.items(L.Inputs(today: today)), [])
        // A felt sleep read without a single answer is not a line either.
        let none = LivelyMoments.FeltSleep(answered: 0, poorNights: 0, restedNights: 0, poorMinutes: nil, restedMinutes: nil)
        XCTAssertEqual(L.items(L.Inputs(feltSleep: none, today: today)), [])
    }

    func testTheFeltSleepLineCanOnlyBeJudgedOnceItStands() {
        let early = LivelyMoments.FeltSleep(answered: 4, poorNights: 2, restedNights: 2, poorMinutes: nil, restedMinutes: nil)
        let pending = L.items(L.Inputs(feltSleep: early, today: today))
        XCTAssertEqual(pending.map(\.id), ["sleep.felt"])
        XCTAssertEqual(pending.first?.actions, [])
        let stands = LivelyMoments.FeltSleep(answered: 12, poorNights: 5, restedNights: 6, poorMinutes: 380, restedMinutes: 450)
        let line = L.items(L.Inputs(feltSleep: stands, today: today)).first
        XCTAssertEqual(line?.actions, [.notTrue, .forget])
        XCTAssertEqual(line?.fact, .feltSleep(stands))
    }

    func testWorkoutFeelsAreCounted() {
        let items = L.items(L.Inputs(feels: [1, 3, 3, 2, 3], today: today))
        XCTAssertEqual(items.map(\.fact), [.workoutFeel(easy: 1, right: 1, hard: 3)])
    }

    func testActivityAnswersSplitIntoConfirmedAndNotTraining() {
        let few = [answer(.sport, start: 100, sport: "cycling"), answer(.walk, start: 200),
                   answer(.everyday, start: 300), answer(.housework, start: 400)]
        XCTAssertEqual(L.items(L.Inputs(activityAnswers: few, today: today)).map(\.fact),
                       [.activityConfirmed(count: 2, hints: false), .activityNotTraining(count: 2)])
        // From the "like before" minimum on, the line says similar ones are offered with the chosen kind.
        let many = (0..<ActivityLikeBefore.minimumExamples).map { answer(.sport, start: 1_000 * $0, sport: "run") }
        XCTAssertEqual(L.items(L.Inputs(activityAnswers: many, today: today)).map(\.fact),
                       [.activityConfirmed(count: ActivityLikeBefore.minimumExamples, hints: true)])
    }

    func testOnlyAnsweredPatternsAreListedStrongestFirst() {
        let weak = pattern("a", standardized: 0.3), strong = pattern("b", standardized: -0.9), quiet = pattern("c")
        let items = L.items(L.Inputs(patterns: [weak, strong, quiet], reactions: ["a": .new, "b": .knew], today: today))
        XCTAssertEqual(items.map(\.id), ["patterns.b.knew", "patterns.a.new"])
    }

    func testSuggestionsRestingOrKept() {
        let resting = experiment("r", state: .notForMe, decided: "2026-12-01")
        let rested = experiment("o", state: .notForMe, decided: "2026-08-01")
        let kept = experiment("k", state: .kept, decided: "2026-12-10")
        let running = experiment("x", state: .running)
        let items = L.items(L.Inputs(experiments: [resting, rested, kept, running], today: today))
        XCTAssertEqual(items.map(\.id), ["suggestions.r.notForMe", "suggestions.k.kept"])
        // 90 days after the answer.
        XCTAssertEqual(items.first?.fact, .suggestionDeclined(resting, until: "2027-03-01"))
    }

    func testPatternIdsRoundTrip() {
        XCTAssertEqual(L.patternReaction(fromId: L.patternId("x.y|z", .knew))?.0, "x.y|z")
        XCTAssertEqual(L.patternReaction(fromId: "patterns.abc.new")?.1, .new)
        XCTAssertNil(L.patternReaction(fromId: "patterns.abc.maybe"))
        XCTAssertNil(L.patternReaction(fromId: "sleep.felt"))
        XCTAssertNil(L.patternReaction(fromId: "patterns..knew"))
    }

    func testMarksAreReadFromThePreferencesOnly() {
        let marks = L.marks(["learned.sleep.felt": "notTrue", "learned.plan.x": "forgotten", "learned.y": "maybe",
                             "level": "quiet", "voice.off.morningTalk": "1"])
        XCTAssertEqual(marks, ["sleep.felt": .notTrue, "plan.x": .forgotten])
        let items = [L.Item(id: "sleep.felt", source: .sleep, fact: .workoutFeel(easy: 0, right: 1, hard: 0)),
                     L.Item(id: "workouts.feel", source: .workouts, fact: .workoutFeel(easy: 1, right: 0, hard: 0))]
        XCTAssertEqual(L.visible(items, marks: marks).map(\.id), ["workouts.feel"])
    }

    // MARK: Store

    func testAMarkHidesItsLineAndUndoBringsItBack() async throws {
        let store = try await WhoopStore.inMemory()
        let reader = StoreReader(store: store, activeDeviceId: "strap", registeredWhoopIds: [])
        let now = Date(timeIntervalSince1970: 1_765_000_000)
        let ts = Int(now.timeIntervalSince1970)
        try await store.recordActivitySuggestionAnswer(answer(.everyday, start: ts - 86_400))
        var lines = await L.read(reader: reader, now: now)
        XCTAssertEqual(lines.map(\.id), ["activity.notTraining"])

        try await L.setMark(.forgotten, id: "activity.notTraining", store: store)
        lines = await L.read(reader: reader, now: now)
        XCTAssertEqual(lines, [])
        let forgotten = await L.mark(of: "activity.notTraining", store: store)
        XCTAssertEqual(forgotten, .forgotten)
        let stored = try await store.conversationPreferences()
        XCTAssertEqual(stored["learned.activity.notTraining"], "forgotten")
        // The answer itself is the wearer's record and stays.
        let answers = try await store.activitySuggestionAnswers(from: 0, to: ts + 86_400)
        XCTAssertEqual(answers.count, 1)

        try await L.setMark(nil, id: "activity.notTraining", store: store)
        lines = await L.read(reader: reader, now: now)
        XCTAssertEqual(lines.map(\.id), ["activity.notTraining"])
    }

    func testForgettingAPatternAnswerClearsItAndUndoSetsItBack() async throws {
        let store = try await WhoopStore.inMemory()
        let reader = StoreReader(store: store, activeDeviceId: "strap", registeredWhoopIds: [])
        try await store.replaceHiddenPatterns([pattern("p1")])
        await HiddenPatternsPass.setReaction(.knew, id: "p1", store: store)
        var lines = await L.read(reader: reader)
        XCTAssertEqual(lines.map(\.id), ["patterns.p1.knew"])

        try await L.setMark(.forgotten, id: "patterns.p1.knew", store: store)
        var reactions = await HiddenPatternsPass.reactions(store: store, ids: ["p1"])
        XCTAssertEqual(reactions, [:])
        lines = await L.read(reader: reader)
        XCTAssertEqual(lines, [])

        try await L.setMark(nil, id: "patterns.p1.knew", store: store)
        reactions = await HiddenPatternsPass.reactions(store: store, ids: ["p1"])
        XCTAssertEqual(reactions, ["p1": .knew])
        lines = await L.read(reader: reader)
        XCTAssertEqual(lines.map(\.id), ["patterns.p1.knew"])

        // "Not true" is about the find, not the answer: the answer stays, the line goes.
        try await L.setMark(.notTrue, id: "patterns.p1.knew", store: store)
        reactions = await HiddenPatternsPass.reactions(store: store, ids: ["p1"])
        XCTAssertEqual(reactions, ["p1": .knew])
        lines = await L.read(reader: reader)
        XCTAssertEqual(lines, [])
    }

    func testStoredFeelsAndSuggestionsAreRead() async throws {
        let store = try await WhoopStore.inMemory()
        let reader = StoreReader(store: store, activeDeviceId: "strap", registeredWhoopIds: [])
        try await store.upsertPatternExperiment(experiment("k", state: .kept, decided: "2026-12-10"))
        let inputs = await L.inputs(reader: reader, now: Date(timeIntervalSince1970: 1_765_000_000))
        XCTAssertEqual(inputs.experiments.map(\.id), ["k"])
        XCTAssertEqual(inputs.feels, [])
        XCTAssertEqual(L.items(inputs).map(\.id), ["suggestions.k.kept"])
    }
}
