import XCTest
import StrandAnalytics
import StrandCore
import WhoopStore
@testable import NoopCore

/// The cycle as both platforms read it (`CycleReading.swift`): the page's snapshot, the day log and the training
/// pattern, through the operations Android calls.
@MainActor
final class CoreCycleTests: XCTestCase {
    /// The fused index of every night from `from` through `to`: 1.5 on the days `raised` names, else a small
    /// night-to-night swing around zero.
    private func nights(from: String, to: String,
                        raised: (String) -> Bool) -> [CyclePhaseEngine.FusedNight] {
        let count = (CycleSnapshot.days(from: from, to: to) ?? -1) + 1
        return (0..<max(count, 0)).compactMap { i in
            CycleSnapshot.add(i, to: from).map { day in
                CyclePhaseEngine.FusedNight(day: day, value: raised(day) ? 1.5 : (i % 2 == 0 ? 0.1 : -0.1))
            }
        }
    }

    private func result(_ nights: [CyclePhaseEngine.FusedNight],
                        phase: CyclePhaseEngine.Phase = .luteal) -> CyclePhaseEngine.Result {
        CyclePhaseEngine.Result(phase: phase, confidence: .solid, cycleDayLow: nil, cycleDayHigh: nil, cycleLengthDays: 29,
                                nextPeriodWindow: nil, shiftMarkers: [], note: "", nights: nights)
    }

    func testTheLoggedPeriodWinsThenThisCyclesRisePlacesToday() {
        let flat = nights(from: "2026-10-20", to: "2026-11-20") { _ in false }
        let period = CycleSnapshot.make(result: result(flat), starts: ["2026-11-18"], log: [:], days: [], today: "2026-11-20")
        XCTAssertEqual(period.cycleDay, 3)
        XCTAssertEqual(period.phase, .period)
        let risen = nights(from: "2026-10-20", to: "2026-11-20") { $0 >= "2026-11-15" }
        let luteal = CycleSnapshot.make(result: result(risen), starts: ["2026-11-01"], log: [:], days: [], today: "2026-11-20")
        XCTAssertEqual(luteal.cycleDay, 20)
        XCTAssertEqual(luteal.shiftDay, 15)
        XCTAssertEqual(luteal.phase, .luteal)
        XCTAssertEqual(luteal.phase(onDay: 15), .shift)
        XCTAssertEqual(luteal.phase(onDay: 10), .follicular)
    }

    func testOneWarmNightIsNotTheRiseAndADipDoesNotMoveIt() {
        // The shift is "three over six" (`CycleShiftRule`, decision 2026-12-10). The engine's elevation edges it
        // replaced opened on every single warm night, so cycle day 8 here would have been the rise, and a one-night
        // dip inside the plateau would have opened another edge.
        let series = nights(from: "2026-10-20", to: "2026-11-24") { day in
            day == "2026-11-08" || (day >= "2026-11-15" && day != "2026-11-18")
        }
        let snap = CycleSnapshot.make(result: result(series), starts: ["2026-11-01"], log: [:], days: [],
                                      today: "2026-11-24")
        XCTAssertEqual(snap.cycleDay, 24)
        XCTAssertEqual(snap.shiftDay, 15, "the first three nights over their six are the rise")
        XCTAssertEqual(snap.phase, .luteal)
    }

    func testNoRiseYetIsBeforeTheRiseWhateverTheEngineSays() {
        // Two warm nights are not yet a rise: the page says "no rise in temperature yet" and draws the days
        // follicular, so the one phase every reader names must not be the engine's luteal reading.
        let series = nights(from: "2026-10-20", to: "2026-11-20") { $0 >= "2026-11-19" }
        let snap = CycleSnapshot.make(result: result(series, phase: .luteal), starts: ["2026-11-01"], log: [:], days: [],
                                      today: "2026-11-20")
        XCTAssertNil(snap.shiftDay)
        XCTAssertEqual(snap.phase, .follicular)
        XCTAssertEqual(snap.phaseSource, .noRiseYet)
        XCTAssertEqual(snap.phase(onDay: 20), .follicular)
    }

    func testARiseInsideThePeriodIsNotTheShift() {
        // The first nights of a cycle can run warm while the period is still running; that is not the shift, and
        // reading it as one would put the whole cycle in the luteal phase.
        let log = ["2026-11-01": CycleLog.Day(flow: .medium), "2026-11-02": CycleLog.Day(flow: .light)]
        let series = nights(from: "2026-10-20", to: "2026-11-20") { day in
            ("2026-11-02"..."2026-11-04").contains(day) || day >= "2026-11-16"
        }
        let snap = CycleSnapshot.make(result: result(series), starts: ["2026-11-01"], log: log, days: [], today: "2026-11-20")
        XCTAssertEqual(snap.shiftDay, 16, "a rise starting inside the period days is skipped")
    }

    func testPastRisesAndTheTestDayGiveTheFertileWindow() {
        let starts = ["2026-08-08", "2026-09-05", "2026-10-03", "2026-10-31", "2026-11-12"]
        // Each luteal run from its rise to the next start. The short cycle from 10-31 rises on 11-08 (cycle day 9):
        // a rise needs three nights inside its own cycle.
        let luteal = [("2026-08-22", "2026-09-05"), ("2026-09-19", "2026-10-03"), ("2026-10-17", "2026-10-31"),
                      ("2026-11-08", "2026-11-12")]
        let series = nights(from: "2026-08-01", to: "2026-11-20") { day in luteal.contains { day >= $0.0 && day < $0.1 } }
        let log = ["2026-11-19": CycleLog.Day(ovulationTest: true)]
        let snap = CycleSnapshot.make(result: result(series, phase: .follicular), starts: starts, log: log, days: [],
                                      today: "2026-11-20", showFertile: true)
        XCTAssertNil(snap.shiftDay)
        // The positive test on cycle day 8 narrows it to days 8 and 9.
        XCTAssertEqual(snap.fertile?.basis, .ovulationTest)
        XCTAssertEqual(snap.fertile?.firstDay, 8)
        XCTAssertEqual(snap.fertileDays, ["2026-11-19", "2026-11-20"])
        XCTAssertEqual(snap.fertile?.pastRiseDays, [9, 15, 15, 15])
        // The training pattern reads the same rises.
        let cycles = CycleSnapshot.cycles(starts: starts, log: log, result: result(series))
        XCTAssertEqual(cycles.map(\.shift), ["2026-08-22", "2026-09-19", "2026-10-17", "2026-11-08", nil])
        let hidden = CycleSnapshot.make(result: result(series), starts: starts, log: log, days: [], today: "2026-11-20")
        XCTAssertNil(hidden.fertile)
    }

    func testTheCycleLengthComesFromTheLoggedStarts() {
        // Not from the engine's result: the starts 28 days apart give 28 although the result says 29.
        let starts = ["2026-09-06", "2026-10-04", "2026-11-01"]
        let flat = nights(from: "2026-10-20", to: "2026-11-20") { _ in false }
        XCTAssertEqual(CycleSnapshot.make(result: result(flat), starts: starts, log: [:], days: [], today: "2026-11-20").length, 28)
        XCTAssertEqual(CycleSnapshot.make(result: result(flat), starts: ["2026-11-01"], log: [:], days: [],
                                          today: "2026-11-20").length, CyclePhaseEngine.defaultCycleDays)
    }

    func testDayKeysCrossMonthsAndYears() {
        XCTAssertEqual(CycleSnapshot.add(1, to: "2026-12-31"), "2027-01-01")
        XCTAssertEqual(CycleSnapshot.days(from: "2026-02-27", to: "2026-03-01"), 2)
    }

    func testTheLogRoundTripsAndFlowStartsACycle() async throws {
        let store = try await WhoopStore.inMemory()
        let reader = StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: [])
        // The page's today is the logical day (04:00 roll), so the test also passes when it runs after midnight.
        let today = LogicalDay.key(Date())
        let log = CoreCycle.LogDay(flow: 3, symptoms: ["cramps", "bogus"], moods: ["calm"], ovulationTest: false)
        let empty = CoreCycle.LogDay(flow: nil, symptoms: [], moods: [], ovulationTest: false)
        let started = await CoreCycle.save(store: store, day: today, log: log, previous: empty, starts: [])
        XCTAssertTrue(started)
        let out = await CoreCycle.read(reader: reader, showFertile: true, learning: true, dismissedWorkouts: [])
        XCTAssertEqual(out.starts, [today])
        XCTAssertEqual(out.todayLog.flow, 3)
        XCTAssertEqual(out.todayLog.symptoms, ["cramps"])
        XCTAssertEqual(out.snapshot.cycleDay, 1)
        XCTAssertEqual(out.snapshot.phase, "period")
        XCTAssertEqual(Set(out.pattern?.verdicts.keys ?? [:].keys), ["period", "follicular", "luteal"])
        // Clearing the flow deletes its row and logs no second start.
        let again = await CoreCycle.save(store: store, day: today, log: empty, previous: log, starts: out.starts)
        XCTAssertFalse(again)
        let cleared = await CoreCycle.read(reader: reader, showFertile: false, learning: false, dismissedWorkouts: [])
        XCTAssertNil(cleared.todayLog.flow)
        XCTAssertEqual(cleared.starts, [today])
    }

    /// The cycle page's day is the logical day: a period logged at 01:30 on the 21st belongs to the 20th, the day
    /// Today still shows, and the page opened at 04:30 on the 21st is on the 21st (cycle day 2).
    func testTheCyclePageDayRollsAt4AM() async throws {
        let store = try await WhoopStore.inMemory()
        let reader = StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: [])
        let calendar = Calendar.current
        let night = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 21, hour: 1, minute: 30)))
        let morning = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 21, hour: 4, minute: 30)))
        let atNight = await CoreCycle.read(reader: reader, showFertile: false, learning: false, dismissedWorkouts: [],
                                           now: night)
        XCTAssertEqual(atNight.today, "2026-11-20")
        let log = CoreCycle.LogDay(flow: 3, symptoms: [], moods: [], ovulationTest: false)
        let empty = CoreCycle.LogDay(flow: nil, symptoms: [], moods: [], ovulationTest: false)
        _ = await CoreCycle.save(store: store, day: atNight.today, log: log, previous: empty, starts: [])
        let stillNight = await CoreCycle.read(reader: reader, showFertile: false, learning: false, dismissedWorkouts: [],
                                              now: night)
        XCTAssertEqual(stillNight.todayLog.flow, 3)
        XCTAssertEqual(stillNight.snapshot.cycleDay, 1)
        let next = await CoreCycle.read(reader: reader, showFertile: false, learning: false, dismissedWorkouts: [],
                                        now: morning)
        XCTAssertEqual(next.today, "2026-11-21")
        XCTAssertNil(next.todayLog.flow)
        XCTAssertEqual(next.snapshot.cycleDay, 2)
    }

    func testTheIllnessReadingReadsItsOwnCycleContextBehindTheGate() async throws {
        // Both phones ask the same resolver when the illness reading runs, so the iPhone no longer depends on a
        // phase pass having run first (review finding M3).
        let store = try await WhoopStore.inMemory()
        let reader = StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: [])
        let today = StoreReader.localDayKey(Date())
        let log = CoreCycle.LogDay(flow: 3, symptoms: [], moods: [], ovulationTest: false)
        let empty = CoreCycle.LogDay(flow: nil, symptoms: [], moods: [], ovulationTest: false)
        _ = await CoreCycle.save(store: store, day: today, log: log, previous: empty, starts: [])
        let closed = await CycleCurrentPhase.illnessContext(reader: reader, applies: false, today: today)
        XCTAssertNil(closed)
        let open = await CycleCurrentPhase.illnessContext(reader: reader, applies: true, today: today)
        XCTAssertEqual(open?.cycleDay, 1)
        XCTAssertEqual(open?.inSecondHalf, false)
    }

    func testPatternVerdictReadsHarderLuteal() {
        let starts = ["2026-05-01", "2026-05-29", "2026-06-26", "2026-07-24"]
        let shifts = ["2026-05-15", "2026-06-12", "2026-07-10", "2026-08-07"]
        let cycles = zip(starts, shifts).map { CycleTrainingPattern.Cycle(start: $0, shift: $1) }
        var sessions: [CycleTrainingPattern.Session] = []
        for (a, b) in zip(["2026-05-08", "2026-06-05", "2026-07-03", "2026-07-31"], ["2026-05-20", "2026-06-17", "2026-07-15", "2026-08-12"]) {
            sessions.append(.init(day: a, rpe: 6))
            sessions.append(.init(day: b, rpe: 7.2))
        }
        let out = CoreCycle.output(CycleTrainingPattern.analyse(sessions: sessions, cycles: cycles))
        XCTAssertEqual(out.verdicts["luteal"]?.kind, "harder")
        XCTAssertEqual(out.verdicts["luteal"]?.rpeDelta ?? 0, 1.2, accuracy: 1e-9)
    }
}
