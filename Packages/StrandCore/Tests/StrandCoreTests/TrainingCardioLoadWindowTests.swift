import XCTest
import WhoopProtocol
import WhoopStore
import StrandAnalytics
import StrandCore

/// One physical bout is priced once. Two components the wearer has not ruled on yet stay separate on
/// purpose — that is the duplicate review — but they describe the same minutes of heart rate, so adding
/// both would double that day's Cardio Load until the review is answered.
final class TrainingCardioLoadWindowTests: XCTestCase {
    private func session(id: String = "canonical", source: String = "whoop",
                         start: Int = 1_000) -> UnifiedTrainingSession {
        let row = WorkoutRow(startTs: start, endTs: start + 3_600, sport: "Running",
                             source: source, durationS: 3_600, energyKcal: nil,
                             avgHr: nil, maxHr: nil, strain: nil, distanceM: nil,
                             zonesJSON: nil, notes: nil, steps: nil)
        return UnifiedTrainingSession(id: id, kind: .endurance, row: row,
                                      components: [TrainingSessionComponent(id: "component", row: row,
                                                                            metadata: nil)],
                                      fusionOrigin: "automatic")
    }

    func testUnresolvedTwinsOfOneBoutAreTheSameMinutes() {
        XCTAssertTrue(CardioLoadPricing.describesSameMinutes((start: 1_000, end: 4_600),
                                                             (start: 1_030, end: 4_570)))
    }

    func testBackToBackSessionsAreTwoBouts() {
        XCTAssertFalse(CardioLoadPricing.describesSameMinutes((start: 1_000, end: 4_600),
                                                              (start: 4_600, end: 8_200)))
    }

    /// A cooldown that runs a few minutes into the next session is not that session: only an overlap of
    /// more than half the shorter window counts, the same rule cross-source dedup applies.
    func testAShortOverlapAtTheSeamIsNotTheSameMinutes() {
        XCTAssertFalse(CardioLoadPricing.describesSameMinutes((start: 0, end: 3_600),
                                                              (start: 3_000, end: 6_600)))
    }

    func testAShortSessionFullyInsideALongOneIsTheSameMinutes() {
        XCTAssertTrue(CardioLoadPricing.describesSameMinutes((start: 0, end: 7_200),
                                                             (start: 1_800, end: 3_600)))
    }

    func testMemoKeyChangesForEveryScientificInput() {
        let base = CardioLoadPricing.cardioLoadMemoKey(session: session(), maxHR: 190, dataRevision: 4)
        XCTAssertNotEqual(base, CardioLoadPricing.cardioLoadMemoKey(session: session(), maxHR: 191,
                                                                    dataRevision: 4))
        XCTAssertNotEqual(base, CardioLoadPricing.cardioLoadMemoKey(session: session(), maxHR: 190,
                                                                    dataRevision: 5))
        XCTAssertNotEqual(base, CardioLoadPricing.cardioLoadMemoKey(session: session(id: "new-canonical"),
                                                                    maxHR: 190, dataRevision: 4))
        XCTAssertNotEqual(base, CardioLoadPricing.cardioLoadMemoKey(session: session(source: "apple-health"),
                                                                    maxHR: 190, dataRevision: 4))
        XCTAssertNotEqual(base, CardioLoadPricing.cardioLoadMemoKey(session: session(), maxHR: 190,
                                                                    dataRevision: 4, recipeVersion: 99))
    }

    /// A walk logged in the rest between two linked matches must not mark the group as a duplicate
    /// in either pricing or zone binning, while a whole-evening copy still does.
    func testRestWalkDoesNotRemoveGroupLoadOrZonesAndWholeEveningCopyStillDuplicates() async throws {
        let store = try await WhoopStore.inMemory()
        let reader = StoreReader(store: store, activeDeviceId: "strap", registeredWhoopIds: ["strap"])
        let base = 1_700_000_000 - (1_700_000_000 % 60)
        // Part 1: 0..19 min, rest/walk: 19..36 min, Part 2: 36..58 min
        let p1 = WorkoutRow(startTs: base, endTs: base + 19 * 60, sport: "soccer", source: "manual",
                            durationS: 19 * 60, energyKcal: 200, avgHr: 155, maxHr: 175, strain: nil,
                            distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        let p2 = WorkoutRow(startTs: base + 36 * 60, endTs: base + 58 * 60, sport: "soccer", source: "manual",
                            durationS: 22 * 60, energyKcal: 240, avgHr: 160, maxHr: 180, strain: nil,
                            distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        let walk = WorkoutRow(startTs: base + 19 * 60, endTs: base + 36 * 60, sport: "Walking", source: "manual",
                              durationS: 17 * 60, energyKcal: 70, avgHr: 100, maxHr: 112, strain: nil,
                              distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        let groupRow = WorkoutRow(startTs: base, endTs: base + 58 * 60, sport: "soccer", source: "manual",
                                  durationS: 41 * 60, energyKcal: 440, avgHr: 158, maxHr: 180, strain: nil,
                                  distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        let watchCopy = WorkoutRow(startTs: base + 10, endTs: base + 58 * 60 - 10, sport: "Soccer",
                                   source: "apple-health", durationS: 58 * 60 - 20, energyKcal: 600,
                                   avgHr: 145, maxHr: 180, strain: nil, distanceM: nil, zonesJSON: nil,
                                   notes: nil, steps: nil)

        try await store.replaceWorkoutParts(
            upserts: [WorkoutPartWrite(deviceId: "strap", row: p1), WorkoutPartWrite(deviceId: "strap", row: p2)],
            groupId: "g-rest",
            groupKeys: [WorkoutKey(deviceId: "strap", startTs: p1.startTs, sport: "soccer"),
                        WorkoutKey(deviceId: "strap", startTs: p2.startTs, sport: "soccer")],
            removeLinkKeys: [], deleteWorkouts: [])

        let hr = stride(from: base, to: base + 58 * 60, by: 2).map { ts -> HRSample in
            let inRest = ts >= walk.startTs && ts < walk.endTs
            return HRSample(ts: ts, bpm: inRest ? 102 : 158)
        }
        try await store.insert(Streams(hr: hr), deviceId: "strap")

        let groupSession = UnifiedTrainingSession(id: "parts|g-rest", kind: .other, row: groupRow,
                                                  components: [TrainingSessionComponent(id: "parts|g-rest",
                                                                                        row: groupRow, metadata: nil)],
                                                  fusionOrigin: "parts")
        let walkSession = UnifiedTrainingSession(id: "walk-rest", kind: .endurance, row: walk,
                                                 components: [TrainingSessionComponent(id: "walk-rest",
                                                                                       row: walk, metadata: nil)],
                                                 fusionOrigin: "automatic")
        let priced = await CardioLoadPricing.price([groupSession, walkSession], reader: reader, maxHR: 190,
                                                   sex: "male", dataRevision: 1, cache: CardioLoadCache(),
                                                   budget: 100, recompute: true)
        XCTAssertTrue(priced.resolution.duplicateSessionIds.isEmpty)
        XCTAssertNotNil(priced.resolution.loads["parts|g-rest"])
        XCTAssertNotNil(priced.resolution.loads["walk-rest"])

        let zoneSet = HRZones.zones(maxHR: 190)
        let zones = await CardioLoadPricing.sessionZoneMinutes(for: [groupSession, walkSession], reader: reader,
                                                               zoneSet: zoneSet)
        XCTAssertEqual(zones?.sessionsRead, 2)

        // Whole-evening Watch copy starts slightly later so it is priced before the group; the group is marked duplicate.
        let copySession = UnifiedTrainingSession(id: "watch-copy", kind: .other, row: watchCopy,
                                                 components: [TrainingSessionComponent(id: "watch-copy",
                                                                                       row: watchCopy, metadata: nil)],
                                                 fusionOrigin: "automatic")
        let withCopy = await CardioLoadPricing.price([groupSession, copySession], reader: reader, maxHR: 190,
                                                     sex: "male", dataRevision: 2, cache: CardioLoadCache(),
                                                     budget: 100, recompute: true)
        XCTAssertTrue(withCopy.resolution.duplicateSessionIds.contains("parts|g-rest"))
    }

    /// Adding a middle part after 7 days keeps the same group id and outer bounds, so the fingerprint
    /// must include every part span to invalidate the old final ledger row.
    func testAddingMiddlePartInvalidatesFinalLedgerRow() async throws {
        let store = try await WhoopStore.inMemory()
        let reader = StoreReader(store: store, activeDeviceId: "strap", registeredWhoopIds: ["strap"])
        let base = 1_700_000_000 - (1_700_000_000 % 60)
        let p1 = WorkoutRow(startTs: base, endTs: base + 15 * 60, sport: "soccer", source: "manual",
                            durationS: 15 * 60, energyKcal: 180, avgHr: 155, maxHr: 175, strain: nil,
                            distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        let p2 = WorkoutRow(startTs: base + 25 * 60, endTs: base + 40 * 60, sport: "soccer", source: "manual",
                            durationS: 15 * 60, energyKcal: 180, avgHr: 160, maxHr: 178, strain: nil,
                            distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        let p3 = WorkoutRow(startTs: base + 50 * 60, endTs: base + 65 * 60, sport: "soccer", source: "manual",
                            durationS: 15 * 60, energyKcal: 180, avgHr: 155, maxHr: 176, strain: nil,
                            distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        let hr = stride(from: base, to: base + 65 * 60, by: 2).map { HRSample(ts: $0, bpm: 158) }
        try await store.insert(Streams(hr: hr), deviceId: "strap")

        let k1 = WorkoutKey(deviceId: "strap", startTs: p1.startTs, sport: "soccer")
        let k2 = WorkoutKey(deviceId: "strap", startTs: p2.startTs, sport: "soccer")
        let k3 = WorkoutKey(deviceId: "strap", startTs: p3.startTs, sport: "soccer")
        try await store.replaceWorkoutParts(upserts: [WorkoutPartWrite(deviceId: "strap", row: p1),
                                                      WorkoutPartWrite(deviceId: "strap", row: p3)],
                                            groupId: "g-mid", groupKeys: [k1, k3],
                                            removeLinkKeys: [], deleteWorkouts: [])

        let outerRow = WorkoutRow(startTs: p1.startTs, endTs: p3.endTs, sport: "soccer", source: "manual",
                                  durationS: 30 * 60, energyKcal: 360, avgHr: 155, maxHr: 176, strain: nil,
                                  distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        let session = UnifiedTrainingSession(id: "parts|g-mid", kind: .other, row: outerRow,
                                             components: [TrainingSessionComponent(id: "parts|g-mid",
                                                                                   row: outerRow, metadata: nil)],
                                             fusionOrigin: "parts")
        let cache = CardioLoadCache()
        let first = await CardioLoadPricing.price([session], reader: reader, maxHR: 190, sex: "male",
                                                  dataRevision: 1, cache: cache, budget: 100, recompute: true)
        let firstLoad = try XCTUnwrap(first.resolution.loads["parts|g-mid"])

        // Now add middle part p2 under the same groupId and same outer start/end.
        try await store.replaceWorkoutParts(upserts: [WorkoutPartWrite(deviceId: "strap", row: p2)],
                                            groupId: "g-mid", groupKeys: [k1, k2, k3],
                                            removeLinkKeys: [], deleteWorkouts: [])
        let second = await CardioLoadPricing.price([session], reader: reader, maxHR: 190, sex: "male",
                                                   dataRevision: 1, cache: cache, budget: 100, recompute: false)
        let secondLoad = try XCTUnwrap(second.resolution.loads["parts|g-mid"])
        XCTAssertGreaterThan(secondLoad.trimp, firstLoad.trimp * 1.3)
        XCTAssertGreaterThan(secondLoad.coveredMinutes, firstLoad.coveredMinutes + 10)
    }

    /// When an unmerged copy covers only part 1, part 2's load and zone minutes are still counted
    /// and the group is not marked as a whole duplicate (nor written partially to the ledger).
    func testPartialOverlapWithOnePartStillPricesOtherParts() async throws {
        let store = try await WhoopStore.inMemory()
        let reader = StoreReader(store: store, activeDeviceId: "strap", registeredWhoopIds: ["strap"])
        let base = 1_700_000_000 - (1_700_000_000 % 60)
        let p1 = WorkoutRow(startTs: base, endTs: base + 19 * 60, sport: "soccer", source: "manual",
                            durationS: 19 * 60, energyKcal: 200, avgHr: 155, maxHr: 175, strain: nil,
                            distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        let p2 = WorkoutRow(startTs: base + 36 * 60, endTs: base + 58 * 60, sport: "soccer", source: "manual",
                            durationS: 22 * 60, energyKcal: 240, avgHr: 160, maxHr: 180, strain: nil,
                            distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        let copyP1 = WorkoutRow(startTs: base + 10, endTs: base + 19 * 60 - 10, sport: "Soccer",
                                source: "apple-health", durationS: 19 * 60 - 20, energyKcal: 200,
                                avgHr: 155, maxHr: 175, strain: nil, distanceM: nil, zonesJSON: nil,
                                notes: nil, steps: nil)
        let hr = stride(from: base, to: base + 58 * 60, by: 2).map { HRSample(ts: $0, bpm: 158) }
        try await store.insert(Streams(hr: hr), deviceId: "strap")

        let k1 = WorkoutKey(deviceId: "strap", startTs: p1.startTs, sport: "soccer")
        let k2 = WorkoutKey(deviceId: "strap", startTs: p2.startTs, sport: "soccer")
        try await store.replaceWorkoutParts(upserts: [WorkoutPartWrite(deviceId: "strap", row: p1),
                                                      WorkoutPartWrite(deviceId: "strap", row: p2)],
                                            groupId: "g-part-dup", groupKeys: [k1, k2],
                                            removeLinkKeys: [], deleteWorkouts: [])

        let outerRow = WorkoutRow(startTs: p1.startTs, endTs: p2.endTs, sport: "soccer", source: "manual",
                                  durationS: 41 * 60, energyKcal: 440, avgHr: 158, maxHr: 180, strain: nil,
                                  distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        let groupSession = UnifiedTrainingSession(id: "parts|g-part-dup", kind: .other, row: outerRow,
                                                  components: [TrainingSessionComponent(id: "parts|g-part-dup",
                                                                                        row: outerRow, metadata: nil)],
                                                  fusionOrigin: "parts")
        let copySession = UnifiedTrainingSession(id: "copy-p1", kind: .other, row: copyP1,
                                                 components: [TrainingSessionComponent(id: "copy-p1",
                                                                                       row: copyP1, metadata: nil)],
                                                 fusionOrigin: "automatic")
        let priced = await CardioLoadPricing.price([groupSession, copySession], reader: reader, maxHR: 190,
                                                   sex: "male", dataRevision: 1, cache: CardioLoadCache(),
                                                   budget: 100, recompute: true)
        XCTAssertTrue(priced.resolution.duplicateSessionIds.isEmpty)
        let groupLoad = try XCTUnwrap(priced.resolution.loads["parts|g-part-dup"])
        XCTAssertEqual(groupLoad.coveredMinutes, 22, accuracy: 2)
        // Partial result must not be written into the permanent ledger.
        let ledger = try await store.trainingSessionLoads(sessionIds: ["parts|g-part-dup"],
                                                          method: CardioLoadPricing.cardioLoadMethod,
                                                          methodVersion: CardioLoadPricing.cardiovascularLoadRecipeVersion)
        XCTAssertNil(ledger["parts|g-part-dup"])

        let zones = await CardioLoadPricing.sessionZoneMinutes(for: [groupSession, copySession], reader: reader,
                                                               zoneSet: HRZones.zones(maxHR: 190))
        XCTAssertEqual(zones?.sessionsRead, 2)
    }

    /// When a copy covers part 1 and part 2 has no heart rate, the group gets no load of its own: the whole
    /// session's trace would count part 1 a second time.
    func testPartialOverlapWithoutHeartRateDoesNotCountTheOtherPartTwice() async throws {
        let store = try await WhoopStore.inMemory()
        let reader = StoreReader(store: store, activeDeviceId: "strap", registeredWhoopIds: ["strap"])
        let base = 1_700_000_000 - (1_700_000_000 % 60)
        let p1 = WorkoutRow(startTs: base, endTs: base + 19 * 60, sport: "soccer", source: "manual",
                            durationS: 19 * 60, energyKcal: 200, avgHr: 155, maxHr: 175, strain: nil,
                            distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        let p2 = WorkoutRow(startTs: base + 36 * 60, endTs: base + 58 * 60, sport: "soccer", source: "manual",
                            durationS: 22 * 60, energyKcal: 240, avgHr: 160, maxHr: 180, strain: nil,
                            distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        let copyP1 = WorkoutRow(startTs: base + 10, endTs: base + 19 * 60 - 10, sport: "Soccer",
                                source: "apple-health", durationS: 19 * 60 - 20, energyKcal: 200,
                                avgHr: 155, maxHr: 175, strain: nil, distanceM: nil, zonesJSON: nil,
                                notes: nil, steps: nil)
        let hr = stride(from: base, to: base + 19 * 60, by: 2).map { HRSample(ts: $0, bpm: 158) }
        try await store.insert(Streams(hr: hr), deviceId: "strap")

        let k1 = WorkoutKey(deviceId: "strap", startTs: p1.startTs, sport: "soccer")
        let k2 = WorkoutKey(deviceId: "strap", startTs: p2.startTs, sport: "soccer")
        try await store.replaceWorkoutParts(upserts: [WorkoutPartWrite(deviceId: "strap", row: p1),
                                                      WorkoutPartWrite(deviceId: "strap", row: p2)],
                                            groupId: "g-part-dup", groupKeys: [k1, k2],
                                            removeLinkKeys: [], deleteWorkouts: [])

        let outerRow = WorkoutRow(startTs: p1.startTs, endTs: p2.endTs, sport: "soccer", source: "manual",
                                  durationS: 41 * 60, energyKcal: 440, avgHr: 158, maxHr: 180, strain: nil,
                                  distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        let groupSession = UnifiedTrainingSession(id: "parts|g-part-dup", kind: .other, row: outerRow,
                                                  components: [TrainingSessionComponent(id: "parts|g-part-dup",
                                                                                        row: outerRow, metadata: nil)],
                                                  fusionOrigin: "parts")
        let copySession = UnifiedTrainingSession(id: "copy-p1", kind: .other, row: copyP1,
                                                 components: [TrainingSessionComponent(id: "copy-p1",
                                                                                       row: copyP1, metadata: nil)],
                                                 fusionOrigin: "automatic")
        let priced = await CardioLoadPricing.price([groupSession, copySession], reader: reader, maxHR: 190,
                                                   sex: "male", dataRevision: 1, cache: CardioLoadCache(),
                                                   budget: 100, recompute: true)
        XCTAssertNotNil(priced.resolution.loads["copy-p1"])
        XCTAssertNil(priced.resolution.loads["parts|g-part-dup"])
        XCTAssertNil(priced.resolution.estimates["parts|g-part-dup"])
    }
}
