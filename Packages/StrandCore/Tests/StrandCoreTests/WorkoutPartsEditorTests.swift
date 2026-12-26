import XCTest
import StrandAnalytics
import WhoopStore
@testable import StrandCore

/// The workout editor without its screen, on the football evening of 24 December:
/// 19:02 to 19:21, 19:38 to 20:00, 20:21 to 20:41.
final class WorkoutPartsEditorTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Bangkok")!
        return c
    }()

    private func at(_ hour: Int, _ minute: Int, day: Int = 24, second: Int = 0) -> Int {
        Int(calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute,
                                               second: second))!.timeIntervalSince1970)
    }
    private var now: Int { at(21, 30) }

    private func row(_ start: Int, _ end: Int, source: String = "detected-confirmed", kcal: Double? = nil,
                     avgHr: Int? = 150, distanceM: Double? = nil, notes: String? = nil) -> WorkoutRow {
        WorkoutRow(startTs: start, endTs: end, sport: "Soccer", source: source, durationS: Double(end - start),
                   energyKcal: kcal, avgHr: avgHr, maxHr: nil, strain: nil, distanceM: distanceM, zonesJSON: nil,
                   notes: notes, steps: nil)
    }
    private var evening: [WorkoutRow] {
        [row(at(19, 2), at(19, 21)), row(at(19, 38), at(20, 0)), row(at(20, 21), at(20, 41))]
    }
    private func editor(stored: Bool = true) -> WorkoutPartsEditor { WorkoutPartsEditor(parts: evening, isStored: stored) }

    private func found(_ start: Int, _ end: Int) -> ActivitySuggestions.Suggestion {
        .init(track: .heartRate, start: start, end: end, avgBpm: 131, load: 100, kinds: [.other],
              ruleVersion: ActivityCandidates.ruleVersion, state: .open, asks: true, dataThrough: nil,
              strapStepsMissing: false)
    }

    func testMovingOneEdgeMovesNothingElse() {
        var e = editor()
        XCTAssertNil(e.openID, "several parts open as a list")
        e.open(1)
        e.move(.end, of: 1, to: at(20, 5), nowTs: now)
        XCTAssertEqual(e.rows[1].endTs, at(20, 5))
        XCTAssertEqual(e.rows[1].startTs, at(19, 38))
        XCTAssertEqual([e.rows[0], e.rows[2]], [evening[0], evening[2]])
        XCTAssertEqual(e.playedMinutes, 66)
        XCTAssertEqual(e.restMinutes(after: 0), 17)
        XCTAssertEqual(e.restMinutes(after: 1), 16)
        XCTAssertNil(e.restMinutes(after: 2))
        XCTAssertTrue(e.hasChanges)
        e.undo()
        XCTAssertEqual(e.rows, evening)
        XCTAssertFalse(e.canUndo)
        XCTAssertFalse(e.hasChanges)
        XCTAssertEqual(e.openID, 1, "undo keeps the part open that was changed")
    }

    func testADragIsOneStepAndAnEdgePushedAgainstItsNeighbourComesBack() {
        var e = editor()
        e.open(1)
        e.beginChange()
        for minute in [5, 15, 40] { e.move(.end, of: 1, to: at(20, minute), nowTs: now) }
        XCTAssertEqual(e.rows[1].endTs, at(20, 21), "stops at match 3")
        XCTAssertEqual(e.rows[2], evening[2])
        e.move(.end, of: 1, to: at(20, 3), nowTs: now)
        XCTAssertEqual(e.rows[1].endTs, at(20, 3))
        e.endChange()
        e.undo()
        XCTAssertEqual(e.rows, evening)
        XCTAssertFalse(e.canUndo)
    }

    func testBackOnItsTimesAPartIsTheSameRowAgain() {
        var paused = evening
        paused[1] = WorkoutRow(startTs: at(19, 38), endTs: at(20, 0), sport: "Soccer", source: "manual", durationS: 1200,
                               energyKcal: 230, avgHr: 150, maxHr: 180, strain: 30, distanceM: nil, zonesJSON: "{}",
                               notes: nil, steps: nil)
        var e = WorkoutPartsEditor(parts: paused, isStored: true)
        e.nudge(.end, of: 1, by: 1, nowTs: now)
        XCTAssertEqual(e.rows[1].durationS, 21 * 60)
        e.nudge(.end, of: 1, by: -1, nowTs: now)
        XCTAssertEqual(e.rows, paused)
        XCTAssertFalse(e.canUndo)
    }

    func testTheButtonsGoToTheNextWholeMinuteAndCountAsOneStep() {
        var e = WorkoutPartsEditor(parts: [row(at(19, 2, second: 40), at(19, 21, second: 10))], isStored: true)
        XCTAssertEqual(e.openID, 0, "a single part is open")
        e.nudge(.start, of: 0, by: 1, nowTs: now)
        XCTAssertEqual(e.rows[0].startTs, at(19, 3))
        e.nudge(.start, of: 0, by: -1, nowTs: now)
        e.nudge(.start, of: 0, by: -1, nowTs: now)
        XCTAssertEqual(e.rows[0].startTs, at(19, 1))
        e.nudge(.end, of: 0, by: -1, nowTs: now)
        XCTAssertEqual(e.rows[0].endTs, at(19, 20))
        e.undo()
        XCTAssertEqual(e.rows[0].endTs, at(19, 21, second: 10))
        e.undo()
        XCTAssertEqual(e.rows[0].startTs, at(19, 2, second: 40))
        XCTAssertFalse(e.canUndo)
    }

    func testTheWheelTurnsHourAndMinuteWithoutLosingItsWay() {
        var e = editor()
        // 19:38 to 20:05 passes 20:38 when the hour is turned first.
        e.beginChange()
        e.setTime(.end, of: 1, hour: 21, minute: 0, nowTs: now, calendar: calendar)
        XCTAssertEqual(e.rows[1].endTs, at(20, 21))
        e.setTime(.end, of: 1, hour: 20, minute: 5, nowTs: now, calendar: calendar)
        XCTAssertEqual(e.rows[1].endTs, at(20, 5))
        e.endChange()
        e.setTime(.start, of: 1, hour: 18, minute: 0, nowTs: now, calendar: calendar)
        XCTAssertEqual(e.rows[1].startTs, at(19, 21), "stops at match 1")
        XCTAssertEqual(e.rows[0], evening[0])
    }

    func testATimeAcrossMidnightTakesTheNeighbouringDay() {
        var late = WorkoutPartsEditor(parts: [row(at(23, 10), at(23, 50))], isStored: true)
        late.setTime(.end, of: 0, hour: 0, minute: 20, nowTs: at(9, 0, day: 25), calendar: calendar)
        XCTAssertEqual(late.endTs, at(0, 20, day: 25))
        late.setTime(.start, of: 0, hour: 0, minute: 5, nowTs: at(9, 0, day: 25), calendar: calendar)
        XCTAssertEqual(late.startTs, at(0, 5, day: 25))
        late.setTime(.start, of: 0, hour: 23, minute: 40, nowTs: at(9, 0, day: 25), calendar: calendar)
        XCTAssertEqual(late.startTs, at(23, 40))
        // A time hours away on the wrong side is not another day.
        var e = WorkoutPartsEditor(parts: [row(at(10, 0), at(11, 0))], isStored: true)
        e.setTime(.end, of: 0, hour: 9, minute: 0, nowTs: now, calendar: calendar)
        XCTAssertEqual(e.endTs, at(10, 1))
    }

    func testRemovingSplittingAndAddingAPart() {
        var e = editor()
        e.open(1)
        e.remove(1)
        XCTAssertEqual(e.rows, [evening[0], evening[2]])
        XCTAssertNil(e.openID)
        e.undo()
        XCTAssertEqual(e.rows, evening)

        e.split(2)
        XCTAssertEqual(e.parts.count, 4)
        XCTAssertEqual(e.rows[2].startTs, at(20, 21))
        XCTAssertEqual(e.rows[2].endTs, at(20, 31))
        XCTAssertEqual(e.rows[3].startTs, at(20, 31))
        XCTAssertEqual(e.rows[3].endTs, at(20, 41))
        XCTAssertNil(e.restMinutes(after: 2))
        XCTAssertEqual(Array(e.rows[0...1]), Array(evening[0...1]))
        e.undo()

        XCTAssertTrue(e.canAddPart(nowTs: now))
        e.addPart(nowTs: now)
        XCTAssertEqual(e.parts.count, 4)
        XCTAssertEqual(e.openIndex, 3)
        XCTAssertEqual(e.rows[3].startTs, at(20, 42))
        XCTAssertFalse(e.canAddPart(nowTs: e.endTs), "nothing after now")

        var single = WorkoutPartsEditor(parts: [evening[0]], isStored: true)
        single.remove(0)
        XCTAssertEqual(single.rows, [evening[0]], "the last part stays")
        single.open(nil)
        XCTAssertEqual(single.openID, 0, "and stays open")
        var pair = WorkoutPartsEditor(parts: Array(evening.prefix(2)), isStored: true)
        pair.remove(0)
        XCTAssertEqual(pair.openIndex, 0)
        XCTAssertFalse(WorkoutPartsEditor(parts: [row(at(19, 0), at(19, 1))], isStored: true).canSplit(0), "too short")
    }

    func testAFoundStretchIsAddedAndNeverReplaces() {
        var e = WorkoutPartsEditor(parts: [evening[0], evening[2]], isStored: true)
        let all = [found(at(19, 2), at(19, 21)), found(at(19, 38), at(20, 0)), found(at(20, 58), at(21, 13))]
        XCTAssertEqual(e.unused(all).map(\.start), [at(19, 38), at(20, 58)], "one inside a rest is offered")
        e.add(row(at(19, 38), at(20, 0)))
        XCTAssertEqual(e.rows, evening)
        e.add(row(at(20, 38), at(21, 13)))
        XCTAssertEqual(e.rows[3].startTs, at(20, 41), "only its free stretch")
        XCTAssertEqual(Array(e.rows.prefix(3)), evening)
        XCTAssertNil(e.problem(nowTs: now))
        XCTAssertEqual(e.unused(all), [])
    }

    func testOneLongFindHeldByThreeMatchesIsNotOfferedAgain() {
        XCTAssertEqual(editor().unused([found(at(19, 0), at(20, 45))]), [])
    }

    func testANewWorkoutTakesTheFirstFindInPlaceOfItsGuess() {
        var e = WorkoutPartsEditor.new(nowTs: now)
        XCTAssertEqual(e.startTs, at(20, 45))
        XCTAssertFalse(e.hasChanges)
        let all = [found(at(19, 2), at(19, 21)), found(at(20, 50), at(21, 20))]
        XCTAssertEqual(e.unused(all).count, 2, "a guess hides nothing")
        e.add(evening[0])
        XCTAssertEqual(e.rows, [evening[0]])
        e.add(evening[1])
        XCTAssertEqual(e.rows, Array(evening.prefix(2)))
        XCTAssertNil(e.openID)
        e.undo()
        e.undo()
        XCTAssertTrue(e.isGuess)
        XCTAssertEqual(e.startTs, at(20, 45))
    }

    func testAddingAPartClearsGuessSoFoundStretchDoesNotReplaceExistingParts() {
        var e = WorkoutPartsEditor.new(nowTs: at(19, 0))
        e.addPart(nowTs: now)
        XCTAssertFalse(e.isGuess)
        XCTAssertEqual(e.rows.count, 2)
        let added = row(at(16, 2), at(16, 21))
        e.add(added)
        XCTAssertEqual(e.rows.count, 3)
        XCTAssertTrue(e.rows.contains { $0.startTs == added.startTs && $0.endTs == added.endTs })
    }

    func testMovingEdgeOfPausedWorkoutPreservesPauseGap() {
        let paused = WorkoutRow(startTs: at(19, 0), endTs: at(20, 0), sport: "soccer", source: "manual",
                                durationS: 45 * 60, energyKcal: 400, avgHr: 150, maxHr: 175, strain: 30,
                                distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        var e = WorkoutPartsEditor(parts: [paused], isStored: true)
        e.move(.end, of: e.parts[0].id, to: at(20, 5), nowTs: now)
        XCTAssertEqual(e.rows[0].durationS, 50 * 60, "adds only the 5 min edge delta, not the 15 min pause")
    }

    func testAMorningRunIsTwoTimesOnTheWheel() {
        var e = WorkoutPartsEditor.new(nowTs: now)
        e.setTime(.start, of: 0, hour: 7, minute: 0, nowTs: now, calendar: calendar)
        XCTAssertEqual([e.startTs, e.endTs], [at(7, 0), at(7, 45)], "the guessed end follows")
        e.setTime(.end, of: 0, hour: 7, minute: 30, nowTs: now, calendar: calendar)
        XCTAssertEqual([e.startTs, e.endTs], [at(7, 0), at(7, 30)])
        // Now the times are the wearer's: one edge moves only itself.
        e.setTime(.start, of: 0, hour: 5, minute: 0, nowTs: now, calendar: calendar)
        XCTAssertEqual(e.endTs, at(7, 30))

        var endFirst = WorkoutPartsEditor.new(nowTs: now)
        endFirst.setTime(.end, of: 0, hour: 7, minute: 30, nowTs: now, calendar: calendar)
        XCTAssertEqual([endFirst.startTs, endFirst.endTs], [at(6, 45), at(7, 30)])
        // Close to the guess only the time that was set moves.
        var close = WorkoutPartsEditor.new(nowTs: now)
        close.setTime(.start, of: 0, hour: 21, minute: 0, nowTs: now, calendar: calendar)
        XCTAssertEqual([close.startTs, close.endTs], [at(21, 0), at(21, 30)])
    }

    func testAnotherDateMovesEveryPart() {
        var e = editor()
        e.moveToDay(of: Date(timeIntervalSince1970: TimeInterval(at(3, 0, day: 22))), calendar: calendar)
        XCTAssertEqual(e.rows.map(\.startTs), [at(19, 2, day: 22), at(19, 38, day: 22), at(20, 21, day: 22)])
        XCTAssertEqual(e.playedMinutes, 61)
        e.undo()
        XCTAssertEqual(e.rows, evening)
        e.moveToDay(of: Date(timeIntervalSince1970: TimeInterval(at(12, 0, day: 25))), calendar: calendar)
        XCTAssertEqual(e.problem(nowTs: now), .inFuture)
        // Across a clock change the time of day stays.
        var berlin = Calendar(identifier: .gregorian)
        berlin.timeZone = TimeZone(identifier: "Europe/Berlin")!
        func b(_ day: Int, _ hour: Int) -> Date {
            berlin.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour))!
        }
        var spring = WorkoutPartsEditor(parts: [row(Int(b(28, 18).timeIntervalSince1970),
                                                    Int(b(28, 19).timeIntervalSince1970))], isStored: true)
        spring.moveToDay(of: b(29, 6), calendar: berlin)
        XCTAssertEqual(spring.startTs, Int(b(29, 18).timeIntervalSince1970))
    }

    func testProblemsAreNamed() {
        XCTAssertNil(editor().problem(nowTs: now))
        XCTAssertEqual(editor().problem(nowTs: at(20, 30)), .inFuture)
        XCTAssertEqual(WorkoutPartsEditor(parts: [row(at(19, 2), at(19, 2) + 30)], isStored: true).problem(nowTs: now),
                       .tooShort)
        XCTAssertEqual(WorkoutPartsEditor(parts: [evening[0], row(at(19, 20), at(19, 40))], isStored: true)
            .problem(nowTs: now), .overlapping)
    }

    func testWhatIsSaved() {
        var e = editor(stored: false)
        e.move(.end, of: 1, to: at(20, 5), nowTs: now)
        let saved = e.rowsToSave(sport: "Futsal")
        XCTAssertEqual(saved.map(\.sport), ["Futsal", "Futsal", "Futsal"])
        XCTAssertEqual(saved.map(\.source), Array(repeating: "detected-confirmed", count: 3))
        XCTAssertEqual(saved.map(\.avgHr), [150, nil, 150], "the average of the old times is not kept")
        XCTAssertEqual(editor().rowsToSave(sport: "Soccer"), evening, "nothing changed, nothing differs")

        let shared = editor().rowsToSave(sport: "Soccer", distanceM: .some(6100))
        XCTAssertEqual(shared.compactMap(\.distanceM), [1900, 2200, 2000])
        XCTAssertEqual(editor().rowsToSave(sport: "Soccer", avgHr: .some(99)).map(\.avgHr), [150, 150, 150])

        var one = WorkoutPartsEditor(parts: [row(at(19, 0), at(19, 45), kcal: 400, distanceM: 4000, notes: "league")],
                                     isStored: true)
        XCTAssertEqual(one.rowsToSave(sport: "Soccer", avgHr: .some(99)).map(\.avgHr), [99])
        XCTAssertEqual(one.rowsToSave(sport: "Soccer", avgHr: .some(nil), clearsKcal: true).map(\.avgHr), [nil])
        XCTAssertEqual(one.rowsToSave(sport: "Soccer", clearsKcal: true).map(\.energyKcal), [nil])
        XCTAssertEqual(one.rowsToSave(sport: "Soccer", notes: .some("cup")).map(\.notes), ["cup"])
        XCTAssertEqual(one.rowsToSave(sport: "Soccer", notes: .some(nil)).map(\.notes), [nil])
        one.split(0)
        XCTAssertEqual(one.rowsToSave(sport: "Soccer").compactMap(\.distanceM), [2000, 2000])
        XCTAssertEqual(one.rowsToSave(sport: "Soccer").map(\.notes), ["league", nil])
        one.remove(0)
        XCTAssertEqual(one.rowsToSave(sport: "Soccer").map(\.notes), ["league"], "the note stays with the workout")
    }
}
