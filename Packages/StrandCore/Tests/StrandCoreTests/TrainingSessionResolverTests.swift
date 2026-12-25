import XCTest
import WhoopStore
import StrandAnalytics
import StrandCore

final class TrainingSessionResolverTests: XCTestCase {
    private func row(_ start: Int, _ end: Int, sport: String, source: String,
                     distance: Double? = nil) -> WorkoutRow {
        WorkoutRow(startTs: start, endTs: end, sport: sport, source: source,
                   durationS: Double(end - start), energyKcal: nil, avgHr: nil, maxHr: nil,
                   strain: nil, distanceM: distance, zonesJSON: nil, notes: nil, steps: nil)
    }

    func testHighConfidenceHealthAndHevyTwinsFuseAndKeepComplementaryFields() {
        let hevy = row(1_000, 4_600, sport: "Strength Training", source: "hevy")
        let health = row(1_030, 4_570, sport: "Strength Training", source: "apple-health", distance: 500)
        let result = TrainingSessionResolver.resolve(rows: [hevy, health], metadata: [], links: [], preferences: [])
        XCTAssertEqual(result.sessions.count, 1)
        XCTAssertEqual(result.sessions[0].components.count, 2)
        XCTAssertEqual(result.sessions[0].kind, .strength)
        XCTAssertEqual(result.sessions[0].row.source, "hevy")
        XCTAssertEqual(result.sessions[0].row.distanceM, 500)
        XCTAssertEqual(result.generatedLinks.count, 2)
    }

    /// Goals count `countableRows`. A pair started seven minutes apart waits for the wearer and counts
    /// twice until then; once merged it counts once, as it shows once in Training. Kept separate, twice.
    func testCountableRowsFollowTheWearersPairDecision() {
        let health = row(1_000, 4_600, sport: "Cycling", source: "apple-health")
        let file = row(1_420, 4_900, sport: "Cycling", source: "activity-file")
        let open = TrainingSessionResolver.resolve(rows: [health, file], metadata: [], links: [], preferences: [])
        XCTAssertEqual(open.ambiguous.count, 1, "seven minutes apart is the wearer's call")
        XCTAssertEqual(open.countableRows.count, 2)

        let keys = ["apple-health|1000|\(WorkoutSource.sportKey("Cycling"))",
                    "activity-file|1420|\(WorkoutSource.sportKey("Cycling"))"]
        let merge = TrainingSessionPairDecisionRow(leftKey: keys[0], rightKey: keys[1], decision: "merge", updatedAtTs: 0)
        let merged = TrainingSessionResolver.resolve(rows: [health, file], metadata: [], links: [],
                                                     decisions: [merge], preferences: [])
        XCTAssertEqual(merged.countableRows.count, 1)

        let apart = TrainingSessionPairDecisionRow(leftKey: keys[0], rightKey: keys[1], decision: "separate", updatedAtTs: 0)
        let separate = TrainingSessionResolver.resolve(rows: [health, file], metadata: [], links: [],
                                                       decisions: [apart], preferences: [])
        XCTAssertEqual(separate.countableRows.count, 2)
    }

    func testAmbiguousCandidatesAreNotAutomaticallyMerged() {
        let health = row(1_000, 4_600, sport: "Running", source: "apple-health")
        let first = row(1_100, 4_500, sport: "Running", source: "whoop")
        let second = row(1_200, 4_400, sport: "Running", source: "manual")
        let result = TrainingSessionResolver.resolve(rows: [health, first, second], metadata: [], links: [], preferences: [])
        XCTAssertEqual(result.sessions.count, 3)
        XCTAssertFalse(result.ambiguous.isEmpty)
    }

    /// The early Apple Health rows were stored as `apple_health`. A component read back under that
    /// spelling has to fuse exactly like a current one, or every workout imported back then would be
    /// offered as a duplicate of itself forever.
    func testTheLegacyAppleHealthSpellingFusesLikeTheCurrentOne() {
        let hevy = row(1_000, 4_600, sport: "Strength Training", source: "hevy")
        let legacy = row(1_030, 4_570, sport: "Strength Training", source: "apple_health")
        let result = TrainingSessionResolver.resolve(rows: [hevy, legacy], metadata: [], links: [],
                                                     preferences: [])
        XCTAssertEqual(result.sessions.count, 1)
        XCTAssertEqual(result.sessions[0].components.count, 2)
    }

    /// Two sessions can overlap heavily and still be two sessions — a treadmill hour started twelve
    /// minutes after a strap bout is not the same bout. The pairing sweep stops at ten minutes, and
    /// this pins that boundary rather than the sweep's implementation.
    func testSessionsStartedMoreThanTenMinutesApartAreNeverPaired() {
        let health = row(1_000, 5_000, sport: "Running", source: "apple-health")
        let strap = row(1_700, 5_600, sport: "Running", source: "whoop")
        let result = TrainingSessionResolver.resolve(rows: [health, strap], metadata: [], links: [],
                                                     preferences: [])
        XCTAssertEqual(result.sessions.count, 2)
        XCTAssertTrue(result.ambiguous.isEmpty)
    }

    /// An ambiguous group is offered ONCE, with every candidate in it. Reported per member, the wearer
    /// would be asked the same question three times and could answer it inconsistently.
    func testAnAmbiguousGroupIsReportedOnceAndNamesEveryCandidate() {
        let health = row(1_000, 4_600, sport: "Running", source: "apple-health")
        let strap = row(1_100, 4_500, sport: "Running", source: "whoop")
        let manual = row(1_200, 4_400, sport: "Running", source: "manual")
        let result = TrainingSessionResolver.resolve(rows: [health, strap, manual], metadata: [],
                                                     links: [], preferences: [])
        XCTAssertEqual(result.sessions.count, 3)
        XCTAssertEqual(result.ambiguous.count, 1)
        XCTAssertEqual(Set(result.ambiguous[0].map(\.id)).count, 3)
    }

    /// A session that already has an id keeps it when another component joins, and the new component is
    /// linked to that id. A renamed session would orphan the wearer's session-RPE, which names it.
    func testAnExistingSessionIdIsReusedRatherThanRenamed() {
        let hevy = row(1_000, 4_600, sport: "Strength Training", source: "hevy")
        let health = row(1_030, 4_570, sport: "Strength Training", source: "apple-health")
        let link = TrainingSessionLinkRow(componentKey: "apple-health|1030|strengthtraining",
                                          sessionId: "session|chosen-earlier", origin: "user",
                                          updatedAtTs: 1)
        let result = TrainingSessionResolver.resolve(rows: [hevy, health], metadata: [], links: [link],
                                                     preferences: [])
        XCTAssertEqual(result.sessions.count, 1)
        XCTAssertEqual(result.sessions[0].id, "session|chosen-earlier")
        XCTAssertEqual(result.generatedLinks.map(\.componentKey), ["hevy|1000|strengthtraining"])
        XCTAssertEqual(result.generatedLinks.first?.sessionId, "session|chosen-earlier")
    }

    /// The backfill is idempotent: fed its own links, a second pass writes nothing and reaches the same
    /// sessions. Opening a longer history therefore enriches old sessions without rewriting them.
    func testRunningAgainWithItsOwnLinksWritesNothingNew() {
        let rows = [row(1_000, 4_600, sport: "Strength Training", source: "hevy"),
                    row(1_030, 4_570, sport: "Strength Training", source: "apple-health")]
        let first = TrainingSessionResolver.resolve(rows: rows, metadata: [], links: [], preferences: [])
        let second = TrainingSessionResolver.resolve(rows: rows, metadata: [],
                                                     links: first.generatedLinks, preferences: [])
        XCTAssertEqual(second.sessions.map(\.id), first.sessions.map(\.id))
        XCTAssertTrue(second.generatedLinks.isEmpty)
    }

    func testExplicitSeparateDecisionPreventsAutomaticFusion() {
        let a = row(1_000, 4_600, sport: "Running", source: "apple-health")
        let b = row(1_030, 4_570, sport: "Running", source: "whoop")
        let decision = TrainingSessionPairDecisionRow(leftKey: "apple-health|1000|running",
            rightKey: "whoop|1030|running", decision: "separate", updatedAtTs: 1)
        let result = TrainingSessionResolver.resolve(rows: [a, b], metadata: [], links: [],
                                                     decisions: [decision], preferences: [])
        XCTAssertEqual(result.sessions.count, 2)
    }

    /// R2: A whole-evening Apple Watch twin over a 3-part football group merges INTO the group.
    /// The parts keep time, minutes, calories, heart rate and effort; the twin only fills missing fields.
    func testWholeEveningWatchTwinMergesIntoPartsGroup() {
        let p1 = WorkoutRow(startTs: 0, endTs: 1140, sport: "soccer", source: "detected-confirmed",
                            durationS: 1140, energyKcal: 200, avgHr: 150, maxHr: 175, strain: 30,
                            distanceM: nil, zonesJSON: nil, notes: "league", steps: nil)
        let p2 = WorkoutRow(startTs: 2160, endTs: 3480, sport: "soccer", source: "detected-confirmed",
                            durationS: 1320, energyKcal: 250, avgHr: 160, maxHr: 184, strain: 35,
                            distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        let p3 = WorkoutRow(startTs: 4740, endTs: 5940, sport: "soccer", source: "detected-confirmed",
                            durationS: 1200, energyKcal: 210, avgHr: 155, maxHr: 180, strain: 32,
                            distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        let watch = WorkoutRow(startTs: 10, endTs: 5930, sport: "Soccer", source: "apple-health",
                               durationS: 5920, energyKcal: 900, avgHr: 140, maxHr: 190, strain: 50,
                               distanceM: 6800, zonesJSON: nil, notes: "watch", steps: 7700)
        let links: [WorkoutKey: String] = [
            WorkoutKey(deviceId: "my-whoop", startTs: 0, sport: "soccer"): "evening-1",
            WorkoutKey(deviceId: "my-whoop", startTs: 2160, sport: "soccer"): "evening-1",
            WorkoutKey(deviceId: "my-whoop", startTs: 4740, sport: "soccer"): "evening-1",
        ]

        let result = TrainingSessionResolver.resolve(rows: [p1, p2, p3, watch], metadata: [], links: [],
                                                     preferences: [], partLinks: links)
        XCTAssertEqual(result.sessions.count, 1)
        let session = result.sessions[0]
        XCTAssertEqual(session.id, "parts|evening-1")
        XCTAssertEqual(session.fusionOrigin, "parts")
        XCTAssertEqual(session.row.startTs, 0)
        XCTAssertEqual(session.row.endTs, 5940)
        XCTAssertEqual(session.row.durationS, 61 * 60)
        XCTAssertEqual(session.row.energyKcal, 660)
        XCTAssertEqual(session.row.maxHr, 184)
        XCTAssertEqual(session.row.notes, "league")
        XCTAssertEqual(session.row.distanceM, 6800)
        XCTAssertEqual(session.row.steps, 7700)
        XCTAssertTrue(result.generatedLinks.isEmpty)
    }

    /// R2: An Apple Watch twin covering ONLY part 2 (starting 36 min after part 1) still merges INTO
    /// the parts group, keeping the group's totals and adding only what is missing.
    func testSinglePartWatchTwinMergesIntoPartsGroup() {
        let p1 = WorkoutRow(startTs: 0, endTs: 1140, sport: "soccer", source: "manual",
                            durationS: 1140, energyKcal: 200, avgHr: 150, maxHr: 175, strain: 30,
                            distanceM: nil, zonesJSON: nil, notes: "evening", steps: nil)
        let p2 = WorkoutRow(startTs: 2160, endTs: 3480, sport: "soccer", source: "manual",
                            durationS: 1320, energyKcal: 250, avgHr: 160, maxHr: 184, strain: 35,
                            distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        let p3 = WorkoutRow(startTs: 4740, endTs: 5940, sport: "soccer", source: "manual",
                            durationS: 1200, energyKcal: 210, avgHr: 155, maxHr: 180, strain: 32,
                            distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        let watchPart2 = WorkoutRow(startTs: 2170, endTs: 3470, sport: "Soccer", source: "apple-health",
                                    durationS: 1300, energyKcal: 310, avgHr: 162, maxHr: 188, strain: 40,
                                    distanceM: 2500, zonesJSON: nil, notes: nil, steps: 2800)
        let links: [WorkoutKey: String] = [
            WorkoutKey(deviceId: "my-whoop", startTs: 0, sport: "soccer"): "evening-2",
            WorkoutKey(deviceId: "my-whoop", startTs: 2160, sport: "soccer"): "evening-2",
            WorkoutKey(deviceId: "my-whoop", startTs: 4740, sport: "soccer"): "evening-2",
        ]

        let result = TrainingSessionResolver.resolve(rows: [p1, p2, p3, watchPart2], metadata: [], links: [],
                                                     preferences: [], partLinks: links)
        XCTAssertEqual(result.sessions.count, 1)
        let session = result.sessions[0]
        XCTAssertEqual(session.id, "parts|evening-2")
        XCTAssertEqual(session.row.startTs, 0)
        XCTAssertEqual(session.row.endTs, 5940)
        XCTAssertEqual(session.row.durationS, 61 * 60)
        XCTAssertEqual(session.row.energyKcal, 660)
        XCTAssertEqual(session.row.maxHr, 184)
        XCTAssertEqual(session.row.distanceM, 2500)
        XCTAssertEqual(session.row.steps, 2800)
        XCTAssertTrue(result.generatedLinks.isEmpty)
    }

    /// R2: Without any `workoutPart` links, resolver output is unchanged.
    func testNoPartLinksPreservesExistingBehavior() {
        let p1 = row(0, 1140, sport: "soccer", source: "manual")
        let p2 = row(2160, 3480, sport: "soccer", source: "manual")
        let result = TrainingSessionResolver.resolve(rows: [p1, p2], metadata: [], links: [],
                                                     preferences: [], partLinks: [:])
        XCTAssertEqual(result.sessions.count, 2)
        XCTAssertFalse(result.sessions.contains { $0.id.hasPrefix("parts|") })
    }


    /// A workout of another source inside a rest is its own session, not a copy of the group around it.
    func testWorkoutInsideARestStaysItsOwnSession() {
        let links: [WorkoutKey: String] = [
            WorkoutKey(deviceId: "my-whoop", startTs: 0, sport: "soccer"): "g",
            WorkoutKey(deviceId: "my-whoop", startTs: 2400, sport: "soccer"): "g",
        ]
        let rows = [row(0, 600, sport: "soccer", source: "detected-confirmed"),
                    row(2400, 3600, sport: "soccer", source: "detected-confirmed"),
                    row(700, 2300, sport: "soccer", source: "manual")]
        let result = TrainingSessionResolver.resolve(rows: rows, metadata: [], links: [], preferences: [], partLinks: links)
        XCTAssertEqual(result.sessions.count, 2)
        XCTAssertTrue(result.ambiguous.isEmpty)
    }

    /// Three linked parts with separate Apple Health copies on parts 1 and 2 fuse into one session
    /// of 61 minutes with no ambiguous candidates.
    func testPartsGroupWithSeparateCopiesOnTwoPartsResolvesToOneSession() {
        let p1 = WorkoutRow(startTs: 0, endTs: 1140, sport: "soccer", source: "manual",
                            durationS: 1140, energyKcal: 200, avgHr: 150, maxHr: 175, strain: 30,
                            distanceM: nil, zonesJSON: nil, notes: "evening", steps: nil)
        let p2 = WorkoutRow(startTs: 2160, endTs: 3480, sport: "soccer", source: "manual",
                            durationS: 1320, energyKcal: 250, avgHr: 160, maxHr: 184, strain: 35,
                            distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        let p3 = WorkoutRow(startTs: 4740, endTs: 5940, sport: "soccer", source: "manual",
                            durationS: 1200, energyKcal: 210, avgHr: 155, maxHr: 180, strain: 32,
                            distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        let copy1 = WorkoutRow(startTs: 10, endTs: 1130, sport: "Soccer", source: "apple-health",
                               durationS: 1120, energyKcal: 220, avgHr: 151, maxHr: 176, strain: nil,
                               distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        let copy2 = WorkoutRow(startTs: 2170, endTs: 3470, sport: "Soccer", source: "apple-health",
                               durationS: 1300, energyKcal: 260, avgHr: 161, maxHr: 185, strain: nil,
                               distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        let links: [WorkoutKey: String] = [
            WorkoutKey(deviceId: "my-whoop", startTs: 0, sport: "soccer"): "evening-3",
            WorkoutKey(deviceId: "my-whoop", startTs: 2160, sport: "soccer"): "evening-3",
            WorkoutKey(deviceId: "my-whoop", startTs: 4740, sport: "soccer"): "evening-3",
        ]

        let result = TrainingSessionResolver.resolve(rows: [p1, p2, p3, copy1, copy2], metadata: [], links: [],
                                                     preferences: [], partLinks: links)
        XCTAssertEqual(result.sessions.count, 1)
        XCTAssertEqual(result.sessions[0].id, "parts|evening-3")
        XCTAssertEqual(result.sessions[0].row.durationS, 61 * 60)
        XCTAssertTrue(result.ambiguous.isEmpty)
    }

    /// Two external copies that overlap the same part by more than half stay ambiguous.
    func testPartsGroupWithTwoOverlappingCopiesOnSamePartStaysAmbiguous() {
        let p1 = WorkoutRow(startTs: 0, endTs: 1140, sport: "soccer", source: "manual",
                            durationS: 1140, energyKcal: 200, avgHr: 150, maxHr: 175, strain: 30,
                            distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        let p2 = WorkoutRow(startTs: 2160, endTs: 3480, sport: "soccer", source: "manual",
                            durationS: 1320, energyKcal: 250, avgHr: 160, maxHr: 184, strain: 35,
                            distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        let copyA = WorkoutRow(startTs: 10, endTs: 1130, sport: "Soccer", source: "apple-health",
                               durationS: 1120, energyKcal: 220, avgHr: 151, maxHr: 176, strain: nil,
                               distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        let copyB = WorkoutRow(startTs: 20, endTs: 1140, sport: "Soccer", source: "oura-api",
                               durationS: 1120, energyKcal: 230, avgHr: 152, maxHr: 177, strain: nil,
                               distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        let links: [WorkoutKey: String] = [
            WorkoutKey(deviceId: "my-whoop", startTs: 0, sport: "soccer"): "evening-amb",
            WorkoutKey(deviceId: "my-whoop", startTs: 2160, sport: "soccer"): "evening-amb",
        ]

        let result = TrainingSessionResolver.resolve(rows: [p1, p2, copyA, copyB], metadata: [], links: [],
                                                     preferences: [], partLinks: links)
        XCTAssertEqual(result.sessions.count, 3)
        XCTAssertEqual(result.ambiguous.count, 1)
    }

    /// A low-confidence third row overlapping an already-joined copy must not put that joined copy into `ambiguous`.
    func testAmbiguousClusterExcludesAlreadyJoinedCopy() {
        let p1 = row(0, 1140, sport: "soccer", source: "manual")
        let p2 = row(2160, 3480, sport: "soccer", source: "manual")
        let apple = WorkoutRow(startTs: 10, endTs: 1130, sport: "Soccer", source: "apple-health",
                               durationS: 1120, energyKcal: 200, avgHr: 150, maxHr: 175, strain: nil,
                               distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        // Starts > 5 min after p1 (not high-confidence) but within candidateStartWindow (600 s) and overlaps > 50%.
        let oura = WorkoutRow(startTs: 400, endTs: 1140, sport: "Soccer", source: "oura-api",
                              durationS: 740, energyKcal: 150, avgHr: 148, maxHr: 172, strain: nil,
                              distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        let links: [WorkoutKey: String] = [
            WorkoutKey(deviceId: "my-whoop", startTs: 0, sport: "soccer"): "evening-excl",
            WorkoutKey(deviceId: "my-whoop", startTs: 2160, sport: "soccer"): "evening-excl",
        ]

        let result = TrainingSessionResolver.resolve(rows: [p1, p2, apple, oura], metadata: [], links: [],
                                                     preferences: [], partLinks: links)
        XCTAssertEqual(result.sessions.count, 2)
        for cluster in result.ambiguous {
            XCTAssertFalse(cluster.contains { $0.row.source == "apple-health" },
                           "already-joined apple-health copy must not appear in ambiguous cluster")
        }
    }
}
