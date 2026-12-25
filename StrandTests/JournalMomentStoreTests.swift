import XCTest
import StrandAnalytics
import StrandCore
import WhoopStore
@testable import Strand

/// What the app adds to the core's rule for the windows by time of day: the memory between launches, what counts as
/// caffeine today and which workout can still be changed.
@MainActor
final class JournalMomentStoreTests: XCTestCase {
    private func isolatedDefaults() -> UserDefaults {
        let name = "JournalMomentStoreTests.\(UUID().uuidString)"
        addTeardownBlock { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
        return UserDefaults(suiteName: name)!
    }

    func testTheOldMorningSwitchIsTakenOverOnce() {
        let defaults = isolatedDefaults()
        defaults.set(false, forKey: "journal.morning.enabled")
        defaults.set("2026-12-25", forKey: "journal.morning.shownOn")
        let store = JournalMomentStore(defaults: defaults, today: "2026-12-25")
        XCTAssertEqual(store.memory.stopped, [.morning])
        XCTAssertEqual(store.memory.shownOn[.morning], "2026-12-25")

        store.update { $0.setStopped(.morning, false) }
        let next = JournalMomentStore(defaults: defaults, today: "2026-12-26")
        XCTAssertEqual(next.memory.stopped, [], "the old switch does not turn it off again")
    }

    func testTheMemoryIsStillThereAfterALaunch() {
        let defaults = isolatedDefaults()
        let store = JournalMomentStore(defaults: defaults, today: "2026-12-25")
        store.update { $0.recordNotYet(id: "caffeine", day: "2026-12-25"); $0.recordSkipWorkout("a") }
        let next = JournalMomentStore(defaults: defaults, today: "2026-12-25")
        XCTAssertEqual(next.memory, store.memory)
        XCTAssertEqual(next.memory.notYet["caffeine"], "2026-12-25")
        XCTAssertEqual(next.memory.skippedWorkouts, ["a"])
    }

    func testCaffeineOfTheEveningBeforeIsNotTodays() throws {
        let midnight = try XCTUnwrap(StoreReader.localDay(fromKey: "2026-12-25"))
        let noon = midnight.addingTimeInterval(12 * 3_600)
        func logged(_ hours: Double) -> Bool {
            JournalMomentStore.logged([CaffeineIntake(at: midnight.addingTimeInterval(hours * 3_600), mg: nil)],
                                      on: "2026-12-25", now: noon)
        }
        XCTAssertTrue(logged(8))
        XCTAssertFalse(logged(1.5), "01:30 belongs to the previous journal evening (04:00 cutoff)")
        XCTAssertFalse(logged(-2))
        XCTAssertFalse(logged(14), "a later drink has not happened yet")
    }

    // MARK: The workout

    private let start = 1_766_600_000
    private func session(_ source: String, kind: TrainingActivityKind = .endurance, trained: Double? = nil) -> UnifiedTrainingSession {
        let row = WorkoutRow(startTs: start, endTs: start + 5_940, sport: "Soccer", source: source, durationS: trained,
                             energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil, distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        return UnifiedTrainingSession(id: "s", kind: kind, row: row,
                                      components: [TrainingSessionComponent(id: "c", row: row, metadata: nil)], fusionOrigin: "automatic")
    }

    private func ask(_ session: UnifiedTrainingSession) -> TrainingGuidanceReader.RatingAsk? {
        TrainingGuidanceReader.ratingToAsk(sessions: [session], ratings: [], today: AnalyticsEngine.dayString(start, offsetSec: 0),
                                           offset: 0, now: start + 6_000)
    }

    func testTheWorkoutAskCarriesTheTimeTrained() {
        XCTAssertEqual(ask(session("manual", trained: 3_660))?.durationS, 3_660)
        XCTAssertEqual(ask(session("manual"))?.durationS, 5_940)
    }

    func testOnlyOwnWorkoutsCanGetNewTimes() {
        XCTAssertEqual(ask(session("manual"))?.editable, true)
        XCTAssertEqual(ask(session(WorkoutSource.confirmedSuggestionSource))?.editable, true)
        XCTAssertEqual(ask(session("apple-health"))?.editable, false, "an import is never rewritten")
        XCTAssertEqual(ask(session("manual", kind: .strength))?.editable, false, "the sets carry the times")
    }
}
