import XCTest
@testable import StrandCore
import StrandAnalytics
import StrandImport

/// Fetching the intervals.icu plan, its order, the window it asks for, the errors and the offline copy.
final class IntervalsICUPlanTests: XCTestCase {

    private final class FakeTransport: IntervalsICUTransport, @unchecked Sendable {
        let response: Result<IntervalsICUResponse, Error>
        private(set) var requests: [IntervalsICURequest] = []
        init(_ response: Result<IntervalsICUResponse, Error>) { self.response = response }
        func send(_ request: IntervalsICURequest) async throws -> IntervalsICUResponse {
            requests.append(request)
            return try response.get()
        }
    }

    private let credentials = IntervalsICUCredentials(athleteID: "i42", apiKey: "test-key")
    private let zones = HRZones.zones(maxHR: 200)

    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return c
    }

    /// 2026-12-18 09:00 in Berlin.
    private let today = Date(timeIntervalSince1970: 1_797_580_800)

    private let body = """
    [{"id":30,"start_date_local":"2026-12-20T00:00:00","category":"WORKOUT","type":"Run","name":"Long run",
      "moving_time":5400,"workout_doc":{"steps":[{"duration":5400,"_hr":{"start":128,"end":136}}]}},
     {"id":12,"start_date_local":"2026-12-18T17:30:00","category":"WORKOUT","type":"Ride","name":"Sweet spot",
      "workout_doc":{"steps":[{"duration":1200,"power":{"value":90,"units":"%ftp"}}]}},
     {"id":11,"start_date_local":"2026-12-18T07:00:00","category":"WORKOUT","type":"Run","name":"5x3",
      "workout_doc":{"steps":[{"duration":600,"warmup":true,"_hr":{"start":110,"end":118}},
        {"reps":5,"steps":[{"duration":180,"_hr":{"start":165,"end":175}},{"duration":120,"_hr":{"start":120,"end":130}}]},
        {"duration":300,"cooldown":true}]}},
     {"id":10,"start_date_local":"2026-12-18T07:00:00","category":"WORKOUT","type":"Run","name":"Strides",
      "workout_doc":{"steps":[{"reps":6,"steps":[{"duration":20},{"duration":60}]}]}},
     {"id":5,"start_date_local":"2026-12-17T07:00:00","category":"WORKOUT","type":"Run","name":"Yesterday",
      "workout_doc":{"steps":[{"duration":600}]}}]
    """

    private func ok(_ s: String) -> FakeTransport {
        FakeTransport(.success(IntervalsICUResponse(status: 200, body: Data(s.utf8))))
    }

    func testRequestCoversFourteenDaysFromToday() async throws {
        let transport = ok("[]")
        _ = try await IntervalsICUPlan.fetchPlan(transport: transport, credentials: credentials, today: today,
                                                 zones: zones, calendar: calendar)
        XCTAssertEqual(transport.requests.count, 1)
        let r = transport.requests[0]
        XCTAssertEqual(r.method, .get)
        XCTAssertEqual(r.path, "/api/v1/athlete/i42/events.json")
        XCTAssertEqual(r.query, ["oldest": "2026-12-18", "newest": "2026-12-31", "category": "WORKOUT",
                                 "resolve": "true"])
    }

    func testWindowHoldsItsLimitsAndCrossesDaylightSaving() {
        XCTAssertEqual(IntervalsICUPlan.window(today: today, days: 1, calendar: calendar).1, "2026-12-18")
        XCTAssertEqual(IntervalsICUPlan.window(today: today, days: 0, calendar: calendar).1, "2026-12-18")
        XCTAssertEqual(IntervalsICUPlan.window(today: today, days: 500, calendar: calendar).1, "2027-01-28")
        // 2027-03-25 09:00 Berlin; clocks go forward on the 28th.
        let march = Date(timeIntervalSince1970: 1_805_961_600)
        XCTAssertEqual(IntervalsICUPlan.window(today: march, days: 14, calendar: calendar).0, "2027-03-25")
        XCTAssertEqual(IntervalsICUPlan.window(today: march, days: 14, calendar: calendar).1, "2027-04-07")
    }

    func testItemsAreTodayFirstByStartThenIDAndThePastIsLeftOut() async throws {
        let items = try await IntervalsICUPlan.fetchPlan(transport: ok(body), credentials: credentials, today: today,
                                                         zones: zones, calendar: calendar)
        XCTAssertEqual(items.map(\.eventID), [10, 11, 12, 30])
        XCTAssertEqual(items.map(\.day), ["2026-12-18", "2026-12-18", "2026-12-18", "2026-12-20"])
        XCTAssertNotNil(items[0].template)
        XCTAssertEqual(items[1].template?.blocks.first?.repeats, 5)
        XCTAssertEqual(items[2].notGuidedReason, .powerTargets)
        XCTAssertEqual(items[3].template?.blocks.first?.work.targetZone, 2)
    }

    func testTemplatesForADayAreTheGuidedOnesOfThatDay() async throws {
        let items = try await IntervalsICUPlan.fetchPlan(transport: ok(body), credentials: credentials, today: today,
                                                         zones: zones, calendar: calendar)
        XCTAssertEqual(IntervalsICUPlan.templates(for: today, in: items, calendar: calendar).map(\.id),
                       ["icu.10", "icu.11"])
        let sunday = today.addingTimeInterval(2 * 86_400)
        XCTAssertEqual(IntervalsICUPlan.templates(for: sunday, in: items, calendar: calendar).map(\.name),
                       ["Long run"])
        XCTAssertEqual(IntervalsICUPlan.templates(for: today.addingTimeInterval(86_400), in: items,
                                                  calendar: calendar), [])
    }

    func testThePlanIsKeptOnDiskForOfflineUse() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = IntervalsICUPlanCache(directory: dir)
        _ = try await IntervalsICUPlan.fetchPlan(transport: ok(body), credentials: credentials, today: today,
                                                 zones: zones, cache: cache, calendar: calendar)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("intervals-icu-plan.json").path))

        // A fresh cache on the same folder (the next launch, offline) reads the same plan.
        let reopened = IntervalsICUPlanCache(directory: dir)
        let snapshot = await reopened.snapshot()
        XCTAssertEqual(snapshot?.oldest, "2026-12-18")
        XCTAssertEqual(snapshot?.newest, "2026-12-31")
        XCTAssertEqual(snapshot?.events.count, 5)
        let offline = await IntervalsICUPlan.cachedPlan(cache: reopened, today: today, zones: zones, calendar: calendar)
        XCTAssertEqual(offline.map(\.eventID), [10, 11, 12, 30])
        let templates = await IntervalsICUPlan.templates(for: today, cache: reopened, zones: zones, calendar: calendar)
        XCTAssertEqual(templates.map(\.id), ["icu.10", "icu.11"])

        // Two days on, the kept plan starts at that day.
        let later = await IntervalsICUPlan.cachedPlan(cache: reopened, today: today.addingTimeInterval(2 * 86_400),
                                                      zones: zones, calendar: calendar)
        XCTAssertEqual(later.map(\.eventID), [30])

        // A template by id, converted against the zones of the moment.
        let byID = await IntervalsICUPlan.template(id: "icu.30", cache: reopened, zones: HRZones.zones(maxHR: 170))
        XCTAssertEqual(byID?.blocks.first?.work.targetZone, 3, "132 bpm is zone 3 at a max of 170")
        let missing = await IntervalsICUPlan.template(id: "icu.12", cache: reopened, zones: zones)
        XCTAssertNil(missing, "listed only, no template")
        let foreign = await IntervalsICUPlan.template(id: "builtin.tabata", cache: reopened, zones: zones)
        XCTAssertNil(foreign)

        await reopened.clear()
        let cleared = await reopened.snapshot()
        XCTAssertNil(cleared)
        let afterClear = await IntervalsICUPlanCache(directory: dir).snapshot()
        XCTAssertNil(afterClear)
    }

    func testAFailedFetchLeavesTheKeptPlanAlone() async throws {
        let cache = IntervalsICUPlanCache()
        _ = try await IntervalsICUPlan.fetchPlan(transport: ok(body), credentials: credentials, today: today,
                                                 zones: zones, cache: cache, calendar: calendar)
        let failing = FakeTransport(.success(IntervalsICUResponse(status: 503, body: Data())))
        do {
            _ = try await IntervalsICUPlan.fetchPlan(transport: failing, credentials: credentials, today: today,
                                                     zones: zones, cache: cache, calendar: calendar)
            XCTFail("a 503 throws")
        } catch {
            XCTAssertEqual(error as? IntervalsICUError, .server)
        }
        let kept = await IntervalsICUPlan.cachedPlan(cache: cache, today: today, zones: zones, calendar: calendar)
        XCTAssertEqual(kept.count, 4)
    }

    func testErrorsMapToTheLaneErrors() async {
        func error(_ transport: FakeTransport, _ creds: IntervalsICUCredentials? = nil) async -> IntervalsICUError? {
            do {
                _ = try await IntervalsICUPlan.fetchPlan(transport: transport, credentials: creds ?? credentials,
                                                         today: today, zones: zones, calendar: calendar)
                return nil
            } catch { return error as? IntervalsICUError }
        }
        let status = { (s: Int) in FakeTransport(.success(IntervalsICUResponse(status: s, body: Data("[]".utf8)))) }
        let r401 = await error(status(401))
        let r403 = await error(status(403))
        let r429 = await error(status(429))
        let r500 = await error(status(500))
        let offline = await error(FakeTransport(.failure(URLError(.notConnectedToInternet))))
        let garbage = await error(ok("<html>busy</html>"))
        let empty = await error(ok("[]"), IntervalsICUCredentials(athleteID: "", apiKey: "k"))
        XCTAssertEqual(r401, .unauthorized)
        XCTAssertEqual(r403, .unauthorized)
        XCTAssertEqual(r429, .rateLimited)
        XCTAssertEqual(r500, .server)
        XCTAssertEqual(offline, .network)
        XCTAssertEqual(garbage, .decode)
        XCTAssertEqual(empty, .notConnected)
    }
}
