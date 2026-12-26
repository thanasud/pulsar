import XCTest
import WhoopStore
import StrandAnalytics
@testable import StrandCore

final class WorkoutPartsTests: XCTestCase {
    private func part(_ start: Int, _ end: Int, sport: String = "soccer", source: String = "detected-confirmed",
                      kcal: Double? = nil, avgHr: Int? = nil, maxHr: Int? = nil, strain: Double? = nil,
                      distanceM: Double? = nil, steps: Int? = nil, zonesJSON: String? = "{\"z1\":10}",
                      notes: String? = nil) -> WorkoutRow {
        WorkoutRow(startTs: start, endTs: end, sport: sport, source: source,
                   durationS: Double(end - start), energyKcal: kcal,
                   avgHr: avgHr, maxHr: maxHr, strain: strain, distanceM: distanceM,
                   zonesJSON: zonesJSON, notes: notes, steps: steps)
    }

    func testFoldedFootballEveningMatchesSpec() {
        // 19:02-19:21 (19 min = 1140 s), 19:38-20:00 (22 min = 1320 s), 20:21-20:41 (20 min = 1200 s)
        let p1 = part(0, 1140, kcal: 200, avgHr: 150, maxHr: 175, strain: 30, distanceM: 2100, steps: 2400, notes: "league")
        let p2 = part(2160, 3480, kcal: 250, avgHr: 160, maxHr: 184, strain: 35, distanceM: 2500, steps: 2800, notes: "ignored")
        let p3 = part(4740, 5940, kcal: 210, avgHr: 155, maxHr: 180, strain: 32, distanceM: 2200, steps: 2500)

        let folded = WorkoutParts.folded([p3, p1, p2])
        XCTAssertEqual(folded.startTs, 0)
        XCTAssertEqual(folded.endTs, 5940)
        XCTAssertEqual(folded.sport, "soccer")
        XCTAssertEqual(folded.source, "detected-confirmed")
        XCTAssertEqual(folded.durationS, 61 * 60)
        XCTAssertEqual(folded.energyKcal, 660)
        let weightedHr = 150.0 * 1140.0 + 160.0 * 1320.0 + 155.0 * 1200.0
        let totalSeconds = 1140.0 + 1320.0 + 1200.0
        let expectedAvg = Int((weightedHr / totalSeconds).rounded())
        XCTAssertEqual(folded.avgHr, expectedAvg)
        XCTAssertEqual(folded.maxHr, 184)
        let expectedLoad = [30.0, 35.0, 32.0].reduce(0.0) { $0 + StrainScorer.effortLoad(forEffortValue: $1) }
        XCTAssertEqual(folded.strain, StrainScorer.effortValue(load: expectedLoad))
        XCTAssertEqual(folded.distanceM, 6800)
        XCTAssertEqual(folded.steps, 7700)
        XCTAssertNil(folded.zonesJSON)
        XCTAssertEqual(folded.notes, "league")
    }

    func testFoldedR10PartialStrainAndCaloriesSumNonNil() {
        // Short middle part has no effort or calories: R10 says nil only when NO part has one.
        let p1 = part(0, 1200, kcal: 220, avgHr: 150, maxHr: 170, strain: 28)
        let p2 = part(1800, 2040, kcal: nil, avgHr: 130, maxHr: 145, strain: nil)
        let folded = WorkoutParts.folded([p1, p2])
        XCTAssertEqual(folded.energyKcal, 220)
        XCTAssertEqual(folded.strain, StrainScorer.effortValue(load: StrainScorer.effortLoad(forEffortValue: 28)))

        let bothNil = WorkoutParts.folded([
            part(0, 600, kcal: nil, strain: nil),
            part(1200, 1800, kcal: nil, strain: nil),
        ])
        XCTAssertNil(bothNil.energyKcal)
        XCTAssertNil(bothNil.strain)
    }

    func testFoldReplacesGroupAndKeepsUnlinkedNewestFirst() {
        let p1 = part(1000, 2140, kcal: 200)
        let p2 = part(3160, 4480, kcal: 250)
        let other = part(5000, 6800, sport: "running", kcal: 300)
        let links: [WorkoutKey: String] = [
            WorkoutKey(deviceId: "my-whoop", startTs: 1000, sport: "soccer"): "g1",
            WorkoutKey(deviceId: "my-whoop", startTs: 3160, sport: "soccer"): "g1",
        ]
        let folded = WorkoutParts.fold(rows: [p1, other, p2], links: links)
        XCTAssertEqual(folded.count, 2)
        XCTAssertEqual(folded[0], other)
        XCTAssertEqual(folded[1].startTs, 1000)
        XCTAssertEqual(folded[1].endTs, 4480)
        XCTAssertEqual(folded[1].durationS, 2460)
        XCTAssertEqual(folded[1].energyKcal, 450)
    }

    func testFoldSingleRemainingMemberReturnsItUnchanged() {
        let p1 = part(1000, 2000, zonesJSON: "{\"z2\":5}")
        let links: [WorkoutKey: String] = [
            WorkoutKey(deviceId: "my-whoop", startTs: 1000, sport: "soccer"): "g1",
        ]
        let folded = WorkoutParts.fold(rows: [p1], links: links)
        XCTAssertEqual(folded, [p1])
    }

    func testRestsAndEditingHelpers() {
        let p1 = part(0, 1140)
        let p2 = part(2160, 3480)
        let p3 = part(4740, 5940)
        let rests = WorkoutParts.rests([p1, p2, p3])
        XCTAssertEqual(rests, [
            WorkoutParts.Rest(startTs: 1140, endTs: 2160),
            WorkoutParts.Rest(startTs: 3480, endTs: 4740),
        ])
        XCTAssertEqual(rests.map(\.durationS), [1020, 1260])

        // Moving start clamps against neighbour end and keeps >= 60 s.
        let movedStart = WorkoutParts.moving(edge: .start, of: 1, in: [p1, p2], to: 500, nowTs: 10_000)
        XCTAssertEqual(movedStart[1].startTs, 1140)
        XCTAssertEqual(movedStart[1].endTs, 3480)
        XCTAssertEqual(movedStart[0], p1)

        // Moving end clamps to nowTs and >= 60 s.
        let movedEnd = WorkoutParts.moving(edge: .end, of: 1, in: [p1, p2], to: 9999, nowTs: 4000)
        XCTAssertEqual(movedEnd[1].endTs, 4000)
        let clampedShort = WorkoutParts.moving(edge: .end, of: 1, in: [p1, p2], to: 2165, nowTs: 10_000)
        XCTAssertEqual(clampedShort[1].endTs, 2220)

        // Splitting needs 2 * minPartSeconds and keeps both halves touching with no rest removed.
        let tooShort = WorkoutParts.splitting([part(0, 119)], at: 0)
        XCTAssertEqual(tooShort.count, 1)
        let split = WorkoutParts.splitting([part(0, 600, notes: "keep")], at: 0)
        XCTAssertEqual(split.count, 2)
        XCTAssertEqual(split[0].startTs, 0)
        XCTAssertEqual(split[0].endTs, 300)
        XCTAssertEqual(split[0].durationS, 300)
        XCTAssertEqual(split[0].notes, "keep")
        XCTAssertEqual(split[1].startTs, 300)
        XCTAssertEqual(split[1].endTs, 600)
        XCTAssertEqual(split[1].durationS, 300)
        XCTAssertNil(split[1].notes)

        // Odd-second span loses no played second and keeps the halves touching.
        let oddSplit = WorkoutParts.splitting([part(10, 131)], at: 0)
        XCTAssertEqual(oddSplit.count, 2)
        XCTAssertEqual(oddSplit[0].startTs, 10)
        XCTAssertEqual(oddSplit[0].endTs, 70)
        XCTAssertEqual(oddSplit[0].durationS, 60)
        XCTAssertEqual(oddSplit[1].startTs, 70)
        XCTAssertEqual(oddSplit[1].endTs, 131)
        XCTAssertEqual(oddSplit[1].durationS, 61)
        XCTAssertEqual((oddSplit[0].durationS ?? 0) + (oddSplit[1].durationS ?? 0), 121)

        // Adding appends after last, clamped to now.
        let added = WorkoutParts.adding(to: [p1], nowTs: 1500)
        XCTAssertEqual(added.count, 2)
        XCTAssertEqual(added[1].startTs, 1200)
        XCTAssertEqual(added[1].endTs, 1500)

        // Removing never removes the last part.
        XCTAssertEqual(WorkoutParts.removing(at: 0, from: [p1, p2]).count, 1)
        XCTAssertEqual(WorkoutParts.removing(at: 0, from: [p1]).count, 1)
    }


    func testAppleCopyOnTheSameSecondIsNotFoldedAsAPart() {
        let links: [WorkoutKey: String] = [
            WorkoutKey(deviceId: "my-whoop", startTs: 1000, sport: "soccer"): "g1",
            WorkoutKey(deviceId: "my-whoop", startTs: 3160, sport: "soccer"): "g1",
        ]
        let copy = part(1000, 4480, source: "apple-health", kcal: 900)
        let folded = WorkoutParts.fold(rows: [part(1000, 2140, kcal: 200), part(3160, 4480, kcal: 250), copy], links: links)
        XCTAssertEqual(folded.count, 2)
        XCTAssertEqual(folded.first { $0.source != "apple-health" }?.energyKcal, 450)
    }

    func testTwinIsJudgedAgainstPartsNotRests() {
        let first = part(0, 1140), second = part(2400, 3600)
        XCTAssertTrue(WorkoutParts.isTwin(part(0, 3600, source: "apple-health"), of: first))
        XCTAssertTrue(WorkoutParts.isTwin(part(2410, 3590, source: "apple-health"), of: second))
        let inRest = part(1300, 2300, source: "manual")
        XCTAssertFalse(WorkoutParts.isTwin(inRest, of: first) || WorkoutParts.isTwin(inRest, of: second))
    }

    func testContinuedNeverUsesAnOldPartTwice() {
        let old = [part(0, 1000), part(2000, 3000), part(4000, 5000)]
        // The first part was removed and another added at the end: the kept ones stay themselves.
        XCTAssertEqual(WorkoutParts.continued([old[1], old[2], part(6000, 6600)], from: old), [1, 2, nil])
        // A moved edge and a moved start continue the part they overlap, also when a part is added.
        XCTAssertEqual(WorkoutParts.continued([part(0, 900), part(2100, 3000), part(4000, 5000), part(6000, 6600)], from: old),
                       [0, 1, 2, nil])
        // Another sport or another day for every part.
        XCTAssertEqual(WorkoutParts.continued(old.map { part($0.startTs, $0.endTs, sport: "running") }, from: old), [0, 1, 2])
        XCTAssertEqual(WorkoutParts.continued(old.map { part($0.startTs + 86_400, $0.endTs + 86_400) }, from: old), [0, 1, 2])
    }

    // MARK: - How a part is written

    private func write(_ part: WorkoutRow, from old: WorkoutRow?, typedKcal: Double? = nil, keepsKcal: Bool = false,
                       source: WorkoutEnergySource? = nil, canMeasure: Bool = true) -> WorkoutPartWrite? {
        WorkoutParts.write(part, continuing: old, typedKcal: typedKcal, keepsKcal: keepsKcal, energySource: source,
                           canMeasure: canMeasure, deviceId: "strap", nowTs: 99)
    }

    func testANewSuggestedPartKeepsItsSourceAndItsEstimateIsNotTyped() {
        let found = part(0, 1140, kcal: 210, avgHr: 150)
        let saved = write(found, from: nil)
        XCTAssertEqual(saved?.row.source, WorkoutSource.confirmedSuggestionSource)
        XCTAssertEqual(saved?.row.energyKcal, 210)
        XCTAssertEqual(saved?.energyAction, .set(kind: "computed", updatedAtTs: 99))
        let typed = write(found, from: nil, typedKcal: 300)
        XCTAssertEqual(typed?.row.energyKcal, 300)
        XCTAssertEqual(typed?.energyAction, .set(kind: "entered", updatedAtTs: 99))
        // Half of a split workout whose calories nobody typed: measured again, not taken over.
        let half = write(part(0, 1140, source: "manual", kcal: 210), from: nil)
        XCTAssertNil(half?.row.energyKcal)
        XCTAssertEqual(half?.energyAction, .clear)
        XCTAssertEqual(write(part(0, 1140, source: "manual", kcal: 210), from: nil, keepsKcal: true)?.energyAction,
                       .set(kind: "entered", updatedAtTs: 99))
    }

    func testAnUntouchedPartIsNotWrittenAgain() {
        let old = part(0, 1140, kcal: 210, avgHr: 150, maxHr: 170, strain: 30)
        XCTAssertNil(write(old, from: old, source: .computed))
        XCTAssertNil(write(old, from: old, typedKcal: 210, source: .entered))
        XCTAssertNotNil(write(old, from: old, typedKcal: 210, source: .computed), "typing the estimate makes it typed")
        let legacy = part(0, 1140, source: "my-whoop-noop")
        XCTAssertEqual(write(legacy, from: legacy)?.row.source, "manual")
    }

    func testOtherTimesAreMeasuredAgainAndTypedValuesStay() {
        let old = part(0, 1140, source: "manual", kcal: 210, avgHr: 150, maxHr: 170, strain: 30, steps: 900)
        let moved = part(0, 1500, source: "manual", kcal: 210, avgHr: 150, maxHr: 170, strain: 30, steps: 900)
        let measured = write(moved, from: old, source: .computed)
        XCTAssertNil(measured?.row.energyKcal)
        XCTAssertNil(measured?.row.avgHr)
        XCTAssertNil(measured?.row.strain)
        XCTAssertNil(measured?.row.zonesJSON)
        XCTAssertEqual(measured?.clearHeartRateFill, true)
        XCTAssertEqual(measured?.energyAction, .clear)
        // Calories typed earlier stay, and stay typed.
        let entered = write(moved, from: old, source: .entered)
        XCTAssertEqual(entered?.row.energyKcal, 210)
        XCTAssertEqual(entered?.energyAction, .set(kind: "entered", updatedAtTs: 99))
        // An average typed now, or one that always stood alone, stays.
        let typedNow = write(part(0, 1500, source: "manual", avgHr: 141), from: old)
        XCTAssertEqual(typedNow?.row.avgHr, 141)
        let alone = part(0, 1140, source: "manual", avgHr: 150, zonesJSON: nil)
        XCTAssertEqual(write(part(0, 1500, source: "manual", avgHr: 150), from: alone)?.row.avgHr, 150)
        // Without heart rate over the new times nothing can be measured again, so nothing is lost.
        let kept = write(moved, from: old, source: .computed, canMeasure: false)
        XCTAssertEqual(kept?.row, moved)
        XCTAssertEqual(kept?.energyAction, .set(kind: "computed", updatedAtTs: 99))
    }

    func testAnotherSportKeepsMeasuredValuesAndWhereTheCaloriesCameFrom() {
        let old = part(0, 1140, kcal: 210, avgHr: 150, maxHr: 170, strain: 30)
        let renamed = part(0, 1140, sport: "futsal", kcal: 210, avgHr: 150, maxHr: 170, strain: 30)
        let saved = write(renamed, from: old, source: .computed)
        XCTAssertEqual(saved?.row, renamed)
        XCTAssertEqual(saved?.energyAction, .set(kind: "computed", updatedAtTs: 99))
        XCTAssertEqual(saved?.clearHeartRateFill, false)
    }
    // MARK: - An edit of the one shown row

    func testAnEditOfTheShownRowGoesOntoTheParts() {
        let parts = [part(0, 1140, kcal: 200), part(2160, 3480, kcal: 250), part(4740, 5940, kcal: 210, notes: "third")]
        let shown = WorkoutParts.folded(parts)
        func edited(start: Int = 0, end: Int = 5940, sport: String = "soccer", kcal: Double? = 660,
                    distanceM: Double? = nil, notes: String? = nil) -> WorkoutRow {
            part(start, end, sport: sport, source: "manual", kcal: kcal, distanceM: distanceM, notes: notes)
        }
        XCTAssertEqual(WorkoutParts.applying(edited(), over: shown, to: parts), parts)
        let ends = WorkoutParts.applying(edited(start: 300, end: 6000, sport: "futsal", notes: "league"), over: shown, to: parts)
        XCTAssertEqual(ends?.map(\.startTs), [300, 2160, 4740])
        XCTAssertEqual(ends?.map(\.endTs), [1140, 3480, 6000])
        XCTAssertEqual(ends?.map(\.durationS), [840, 1320, 1260])
        XCTAssertEqual(ends?.map(\.sport), ["futsal", "futsal", "futsal"])
        XCTAssertEqual(ends?.map(\.notes), ["league", nil, "third"])
        // The whole evening an hour later.
        XCTAssertEqual(WorkoutParts.applying(edited(start: 3600, end: 9540), over: shown, to: parts)?.map(\.startTs),
                       [3600, 5760, 8340])
        XCTAssertNil(WorkoutParts.applying(edited(start: 1100), over: shown, to: parts), "under a minute is left")
        XCTAssertEqual(WorkoutParts.applying(edited(kcal: nil), over: shown, to: parts)?.compactMap(\.energyKcal), [])
        XCTAssertEqual(WorkoutParts.applying(edited(distanceM: 6100), over: shown, to: parts)?.compactMap(\.distanceM),
                       [1900, 2200, 2000])
    }

    func testAStrengthSessionLoggedInTheAppIsNeverALinkedPart() {
        let links = [WorkoutKey(deviceId: "my-whoop", startTs: 0, sport: "Strength Training"): "g"]
        XCTAssertEqual(WorkoutParts.groupId(for: part(0, 60, sport: "Strength Training", source: "manual"), in: links), "g")
        XCTAssertNil(WorkoutParts.groupId(for: part(0, 60, sport: "Strength Training", source: "native-training:1"), in: links))
    }

    func testShownMinutesAddUpToTheWhole() {
        // 19:02:40 to 19:21:10, 19:38:20 to 20:00:50: 19 and 22 minutes with 17 between, as the clock times say.
        let a = part(160, 1270), b = part(2300, 3650)
        XCTAssertEqual(WorkoutParts.shownMinutes(a), 19)
        XCTAssertEqual(WorkoutParts.shownMinutes(b), 22)
        XCTAssertEqual(WorkoutParts.shownMinutes(from: a.endTs, to: b.startTs), 17)
        let paused = WorkoutRow(startTs: 0, endTs: 3600, sport: "soccer", source: "manual", durationS: 2700, energyKcal: nil,
                                avgHr: nil, maxHr: nil, strain: nil, distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        XCTAssertEqual(WorkoutParts.shownMinutes(paused), 45)
    }

    func testMatchSports() {
        XCTAssertTrue(WorkoutParts.playsMatches("Soccer"))
        XCTAssertFalse(WorkoutParts.playsMatches("Running"))
    }
}
