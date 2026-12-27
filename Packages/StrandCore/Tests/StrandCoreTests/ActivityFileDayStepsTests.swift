import XCTest
import GRDB
import StrandImport
import WhoopProtocol
import WhoopStore
@testable import StrandCore

/// The day's activity-file step total always equals the sum of that day's imported sessions (#1058), also after a
/// corrected file replaces a session. Synthetic FIT files through the real importer, into an in-memory store.
final class ActivityFileDayStepsTests: XCTestCase {
    /// 10:00 UTC, so sessions 40 minutes apart share one local day in every time zone from UTC-12 to UTC+14.
    private let morning = 1_781_085_600   // 2026-06-10 10:00:00 UTC

    private func store() async throws -> WhoopStore { try await WhoopStore.inMemory() }

    private func dayTotal(_ store: WhoopStore, at ts: Int) async throws -> Int? {
        let day = StoreReader.localDayKey(Date(timeIntervalSince1970: TimeInterval(ts)))
        return try await store.dailyMetrics(deviceId: ActivityFileImporter.sourceId, from: day, to: day)
            .first?.steps
    }

    @discardableResult
    private func importFit(_ store: WhoopStore, start: Int, sport: UInt8 = 1, strides: UInt32?,
                           bpm: [UInt8] = [120, 130, 140],
                           calendar: Calendar = .current) async -> ActivityFileImport.Outcome {
        let data = fit(start: start, sport: sport, strides: strides, bpm: bpm)
        return await ActivityFileImport.importFile(.init(name: "walk.fit", data: data), store: store,
                                                   calendar: calendar)
    }

    private func gregorian(_ zone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar
    }

    private func fileTotal(_ store: WhoopStore, day: String) async throws -> Int? {
        try await store.dailyMetrics(deviceId: ActivityFileImporter.sourceId, from: day, to: day).first?.steps
    }

    func testACorrectedFileWithoutStepsTakesItsStepsOutOfTheDay() async throws {
        let store = try await store()
        await importFit(store, start: morning, strides: 2_000)               // 4,000 steps
        await importFit(store, start: morning + 2_400, strides: 1_000)       // 2,000 steps
        var total = try await dayTotal(store, at: morning)
        XCTAssertEqual(total, 6_000)
        // The first walk again, same start and sport, now without a step count.
        let outcome = await importFit(store, start: morning, strides: nil)
        XCTAssertTrue(outcome.succeeded)
        total = try await dayTotal(store, at: morning)
        XCTAssertEqual(total, 2_000, "the day holds only the steps its sessions still carry")
    }

    func testADayLeftWithoutStepsHasItsTotalCleared() async throws {
        let store = try await store()
        await importFit(store, start: morning, strides: 2_000)
        await importFit(store, start: morning, strides: nil)
        let total = try await dayTotal(store, at: morning)
        XCTAssertNil(total, "no session carries steps, so no file total is shown for the day")
        let shown = StoreReader.mergeActivityFileSteps(
            into: [], try await store.dailyMetrics(deviceId: ActivityFileImporter.sourceId,
                                                   from: "2026-01-01", to: "2026-12-31"))
        XCTAssertTrue(shown.allSatisfy { ($0.steps ?? 0) == 0 }, "and no stale total reaches the merged days")
    }

    /// Imports from before the session's own step column kept the steps on the day alone. A ride added to such a day
    /// brings no steps and replaces none, so the day keeps its total.
    func testARideKeepsATotalNoSessionAccountsFor() async throws {
        let store = try await store()
        let day = StoreReader.localDayKey(Date(timeIntervalSince1970: TimeInterval(morning)))
        await importFit(store, start: morning, strides: 4_000)
        try await store.registryWriter.write { db in
            try db.execute(sql: "UPDATE workout SET steps = NULL WHERE deviceId = ?",
                           arguments: [ActivityFileImporter.sourceId])
        }
        await importFit(store, start: morning + 7_200, sport: 2, strides: nil)
        let total = try await fileTotal(store, day: day)
        XCTAssertEqual(total, 8_000)
    }

    /// On such a day a second walk adds its steps, and importing the old walk again counts it once.
    func testAWalkAddsToATotalNoSessionAccountsFor() async throws {
        let store = try await store()
        let day = StoreReader.localDayKey(Date(timeIntervalSince1970: TimeInterval(morning)))
        await importFit(store, start: morning, strides: 4_000)
        try await store.registryWriter.write { db in
            try db.execute(sql: "UPDATE workout SET steps = NULL WHERE deviceId = ?",
                           arguments: [ActivityFileImporter.sourceId])
        }
        await importFit(store, start: morning + 7_200, strides: 1_000)
        var total = try await fileTotal(store, day: day)
        XCTAssertEqual(total, 10_000)
        await importFit(store, start: morning, strides: 4_000)
        total = try await fileTotal(store, day: day)
        XCTAssertEqual(total, 10_000, "the old walk's steps are in the total already")
    }

    func testACorrectedStepCountReplacesTheOldOne() async throws {
        let store = try await store()
        await importFit(store, start: morning, strides: 2_000)
        await importFit(store, start: morning, strides: 1_500)
        let total = try await dayTotal(store, at: morning)
        XCTAssertEqual(total, 3_000)
    }

    func testImportingTheSameFileAgainKeepsTheTotal() async throws {
        let store = try await store()
        await importFit(store, start: morning, strides: 2_000)
        await importFit(store, start: morning, strides: 2_000)
        let total = try await dayTotal(store, at: morning)
        XCTAssertEqual(total, 4_000)
    }

    func testARideLeavesTheDaysWalkingStepsAlone() async throws {
        let store = try await store()
        await importFit(store, start: morning, strides: 2_000)
        await importFit(store, start: morning + 2_400, sport: 2, strides: 900)   // cycles, not strides
        let total = try await dayTotal(store, at: morning)
        XCTAssertEqual(total, 4_000)
    }

    func testADayThatNeverHadStepsGetsNoRow() async throws {
        let store = try await store()
        await importFit(store, start: morning, sport: 2, strides: nil)
        let rows = try await store.dailyMetrics(deviceId: ActivityFileImporter.sourceId,
                                                from: "2026-01-01", to: "2026-12-31")
        XCTAssertTrue(rows.isEmpty, "a ride alone writes no empty day row")
    }

    /// Only the day's step total is the importer's to write: anything else stored on that day row stays.
    func testTheDayRowsOtherValuesAreKept() async throws {
        let store = try await store()
        let day = StoreReader.localDayKey(Date(timeIntervalSince1970: TimeInterval(morning)))
        _ = try await store.upsertDailyMetrics([DailyMetric(
            day: day, totalSleepMin: nil, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil,
            disturbances: nil, restingHr: 51, avgHrv: nil, recovery: nil, strain: nil, exerciseCount: nil,
            steps: nil, activeKcalEst: 250)], deviceId: ActivityFileImporter.sourceId)
        await importFit(store, start: morning, strides: 2_000)
        var row = try await store.dailyMetrics(deviceId: ActivityFileImporter.sourceId, from: day, to: day).first
        XCTAssertEqual(row?.steps, 4_000)
        XCTAssertEqual(row?.activeKcalEst, 250)
        XCTAssertEqual(row?.restingHr, 51)
        await importFit(store, start: morning, strides: nil)
        row = try await store.dailyMetrics(deviceId: ActivityFileImporter.sourceId, from: day, to: day).first
        XCTAssertNil(row?.steps, "cleared")
        XCTAssertEqual(row?.activeKcalEst, 250, "and the rest kept")
        XCTAssertEqual(row?.restingHr, 51)
    }

    /// The session and its day total land together or not at all: a day write that fails leaves the session as it
    /// was, so they never disagree. The failure is a trigger on a throwaway file store.
    func testAFailedDayWriteLeavesTheSessionAsItWas() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("day-steps-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent("s.sqlite").path
        let store = try await WhoopStore(path: path)
        await importFit(store, start: morning, strides: 2_000)
        let raw = try DatabaseQueue(path: path)
        try await raw.write { db in
            try db.execute(sql: """
                CREATE TRIGGER refuseDailyUpdate BEFORE UPDATE ON dailyMetric BEGIN SELECT RAISE(ABORT, 'full'); END
                """)
        }
        let outcome = await importFit(store, start: morning, strides: 1_000)
        XCTAssertFalse(outcome.succeeded, "the import says it failed")
        let session = try await store.workouts(deviceId: ActivityFileImporter.sourceId, from: morning - 60,
                                               to: morning + 60, limit: 10).first
        XCTAssertEqual(session?.steps, 4_000, "the session was not replaced without its day")
        let total = try await dayTotal(store, at: morning)
        XCTAssertEqual(total, 4_000)
    }

    /// The heart rate belongs to the same transaction: an import that fails there says so and stores nothing, and the
    /// same file again completes it.
    func testAFailedHeartRateWriteStoresNothing() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("day-steps-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent("s.sqlite").path
        let store = try await WhoopStore(path: path)
        let raw = try DatabaseQueue(path: path)
        try await raw.write { db in
            try db.execute(sql: """
                CREATE TRIGGER refuseHr BEFORE INSERT ON hrSample BEGIN SELECT RAISE(ABORT, 'full'); END
                """)
        }
        func heartRate() async throws -> Int? {
            try await raw.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM hrSample") }
        }
        let failed = await importFit(store, start: morning, strides: 2_000)
        XCTAssertFalse(failed.succeeded, "the import says it failed")
        let session = try await store.workouts(deviceId: ActivityFileImporter.sourceId, from: morning - 60,
                                               to: morning + 60, limit: 10).first
        XCTAssertNil(session)
        var total = try await dayTotal(store, at: morning), readings = try await heartRate()
        XCTAssertNil(total)
        XCTAssertEqual(readings, 0)

        try await raw.write { try $0.execute(sql: "DROP TRIGGER refuseHr") }
        let again = await importFit(store, start: morning, strides: 2_000)
        XCTAssertTrue(again.succeeded)
        total = try await dayTotal(store, at: morning)
        readings = try await heartRate()
        XCTAssertEqual(total, 4_000)
        XCTAssertEqual(readings, 3)
    }

    /// The day key and the day it sums come from the caller's calendar, whatever zone the process runs in: noon UTC
    /// is already the next morning at UTC+14.
    func testTheDayKeyFollowsTheSuppliedCalendar() async throws {
        let store = try await store()
        let noonUTC = 1_780_315_200   // 2026-06-01 12:00:00 UTC = 2026-06-02 02:00 in Kiritimati
        let kiritimati = gregorian("Pacific/Kiritimati")
        await importFit(store, start: noonUTC, strides: 2_000, calendar: kiritimati)
        let june2 = try await fileTotal(store, day: "2026-06-02")
        XCTAssertEqual(june2, 4_000)
        let june1 = try await fileTotal(store, day: "2026-06-01")
        XCTAssertNil(june1, "nothing is stored under the process's day")
        // A second walk the same Kiritimati day, an hour earlier (01:00 local, still June 1 in UTC), adds to it.
        await importFit(store, start: noonUTC - 3_600, strides: 500, calendar: kiritimati)
        let summed = try await fileTotal(store, day: "2026-06-02")
        XCTAssertEqual(summed, 5_000)
    }

    /// A day key is Gregorian even when the supplied calendar is not.
    func testTheDayKeyIsGregorianForAnyCalendarSystem() async throws {
        let store = try await store()
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = TimeZone(identifier: "UTC")!
        await importFit(store, start: morning, strides: 2_000, calendar: buddhist)
        let total = try await fileTotal(store, day: "2026-06-10")
        XCTAssertEqual(total, 4_000)
    }

    /// Across a daylight-saving change the day is still one calendar day (23 hours here): a walk at 00:30 and one
    /// at 23:30 on the spring-forward day share its total, and 00:30 the next day does not.
    func testADaylightSavingDayIsOneCalendarDay() async throws {
        let store = try await store()
        let newYork = gregorian("America/New_York")
        let earlyMarch8 = 1_772_947_800   // 2026-03-08 00:30 EST (05:30 UTC)
        let lateMarch8 = 1_773_027_000    // 2026-03-08 23:30 EDT (03:30 UTC on the 9th)
        let earlyMarch9 = 1_773_030_600   // 2026-03-09 00:30 EDT
        await importFit(store, start: earlyMarch8, strides: 1_000, calendar: newYork)
        await importFit(store, start: lateMarch8, strides: 500, calendar: newYork)
        await importFit(store, start: earlyMarch9, strides: 250, calendar: newYork)
        let march8 = try await fileTotal(store, day: "2026-03-08")
        XCTAssertEqual(march8, 3_000)
        let march9 = try await fileTotal(store, day: "2026-03-09")
        XCTAssertEqual(march9, 500)
    }

    /// Santiago's clocks go from 23:59 to 01:00 on 6 September 2026, so that day starts at 01:00 and still ends at
    /// midnight. The next day's walk at 00:30 is imported first, so a range that ran to 01:00 would count it.
    func testADayWithoutAMidnightEndsAtTheNextOne() async throws {
        let store = try await store()
        let cal = gregorian("America/Santiago")
        let noon = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 9, day: 6, hour: 12)))
        let next = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 9, day: 7, hour: 0, minute: 30)))
        await importFit(store, start: Int(next.timeIntervalSince1970), strides: 250, calendar: cal)
        await importFit(store, start: Int(noon.timeIntervalSince1970), strides: 500, calendar: cal)
        let first = try await fileTotal(store, day: "2026-09-06")
        let second = try await fileTotal(store, day: "2026-09-07")
        XCTAssertEqual(first, 1_000)
        XCTAssertEqual(second, 500)
    }

    // MARK: - FIT bytes (little-endian, test-only)

    /// A session (start_time, sport, optional total_cycles) and one record per heart-rate value, ten seconds apart.
    private func fit(start: Int, sport: UInt8, strides: UInt32?, bpm: [UInt8]) -> Data {
        var records: [UInt8] = []
        func u8(_ v: UInt8) { records.append(v) }
        func u32(_ v: UInt32) {
            for shift in stride(from: 0, to: 32, by: 8) { records.append(UInt8((v >> UInt32(shift)) & 0xFF)) }
        }
        func definition(local: UInt8, global: UInt16, fields: [(UInt8, UInt8, UInt8)]) {
            records += [0x40 | local, 0, 0, UInt8(global & 0xFF), UInt8(global >> 8), UInt8(fields.count)]
            for f in fields { records += [f.0, f.1, f.2] }
        }
        let fitStart = UInt32(start - 631_065_600)
        var sessionFields: [(UInt8, UInt8, UInt8)] = [(2, 4, 0x86), (5, 1, 0x00)]
        if strides != nil { sessionFields.append((10, 4, 0x86)) }
        definition(local: 0, global: 18, fields: sessionFields)
        u8(0); u32(fitStart); u8(sport)
        if let strides { u32(strides) }
        definition(local: 1, global: 20, fields: [(253, 4, 0x86), (3, 1, 0x02)])
        for (k, value) in bpm.enumerated() {
            u8(1); u32(fitStart + UInt32(k * 10)); u8(value)
        }
        let size = UInt32(records.count)
        var out: [UInt8] = [12, 0x10, 0, 0]
        out += [UInt8(size & 0xFF), UInt8((size >> 8) & 0xFF), UInt8((size >> 16) & 0xFF), UInt8(size >> 24)]
        out += [UInt8(ascii: "."), UInt8(ascii: "F"), UInt8(ascii: "I"), UInt8(ascii: "T")]
        out += records
        out += [0, 0]
        return Data(out)
    }
}
