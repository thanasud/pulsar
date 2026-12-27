import XCTest
@testable import StrandImport

/// The intervals.icu calendar events request and its tolerant parser (plan direction 4, read-only).
final class IntervalsICUEventsTests: XCTestCase {

    func testRequestAsksForResolvedWorkoutsOfTheWindow() {
        let r = IntervalsICUEvents.request(athleteID: "i12345", oldest: "2026-12-18", newest: "2026-12-31")
        XCTAssertEqual(r.method, .get)
        XCTAssertEqual(r.path, "/api/v1/athlete/i12345/events.json")
        XCTAssertEqual(r.query, ["oldest": "2026-12-18", "newest": "2026-12-31", "category": "WORKOUT",
                                 "resolve": "true"])
        XCTAssertNil(r.body)
    }

    func testAthleteIDIsEscapedIntoOnePathSegment() {
        let r = IntervalsICUEvents.request(athleteID: "i1/../x y", oldest: "2026-12-18", newest: "2026-12-18")
        XCTAssertEqual(r.path, "/api/v1/athlete/i1%2F%2E%2E%2Fx%20y/events.json")
    }

    func testParseKeepsTheReadFieldsAndTheRawWorkoutDoc() throws {
        let events = try IntervalsICUEvents.parse(Data("""
        [{"id":71234567,"start_date_local":"2026-12-19T00:00:00","category":"WORKOUT","type":"Run",
          "name":"  5x3min  ","description":"Easy start","moving_time":2700,"target":"HR","icu_training_load":55,
          "workout_doc":{"steps":[{"duration":240,"hr":{"value":85,"units":"%hr"},
                                   "_hr":{"value":175.0,"start":172.0,"end":178.0}}],"duration":240}}]
        """.utf8))
        XCTAssertEqual(events.count, 1)
        let e = events[0]
        XCTAssertEqual(e.id, 71234567)
        XCTAssertEqual(e.day, "2026-12-19")
        XCTAssertEqual(e.type, "Run")
        XCTAssertEqual(e.name, "5x3min")
        XCTAssertEqual(e.description, "Easy start")
        XCTAssertEqual(e.movingTime, 2700)
        XCTAssertEqual(e.target, "HR")
        let doc = try XCTUnwrap(e.workoutDoc)
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(doc.utf8)) as? [String: Any])
        let step = try XCTUnwrap((object["steps"] as? [[String: Any]])?.first)
        XCTAssertEqual((step["_hr"] as? [String: Any])?["start"] as? Double, 172)
    }

    func testUnusableElementsAreSkippedNotFatal() throws {
        let events = try IntervalsICUEvents.parse(Data("""
        [42, {"start_date_local":"2026-12-19T00:00:00"}, {"id":"x","start_date_local":"2026-12-19"},
         {"id":1,"start_date_local":"tomorrow"}, {"id":2,"start_date_local":"2026-12-19","category":"NOTE"},
         {"id":3,"start_date_local":"2026-12-20T07:30:00","workout_doc":"- 10m Z2 HR","moving_time":-5},
         {"id":4.5,"start_date_local":"2026-12-20"}]
        """.utf8))
        XCTAssertEqual(events.map(\.id), [3])
        XCTAssertNil(events[0].workoutDoc, "a text workout_doc is not an object")
        XCTAssertNil(events[0].movingTime)
        XCTAssertNil(events[0].category)
    }

    func testABodyThatIsNotAnArrayIsADecodeError() {
        XCTAssertThrowsError(try IntervalsICUEvents.parse(Data(#"{"status":500}"#.utf8))) {
            XCTAssertEqual($0 as? IntervalsICUError, .decode)
        }
        XCTAssertThrowsError(try IntervalsICUEvents.parse(Data("<html>".utf8)))
        XCTAssertEqual(try IntervalsICUEvents.parse(Data("[]".utf8)), [])
    }

    func testEventRoundTripsThroughCodable() throws {
        let e = IntervalsICUEvent(id: 9, startDateLocal: "2026-12-18T00:00:00", category: "WORKOUT", type: "Ride",
                                  name: "Z2", movingTime: 3600, workoutDoc: #"{"steps":[]}"#)
        let back = try JSONDecoder().decode(IntervalsICUEvent.self, from: JSONEncoder().encode(e))
        XCTAssertEqual(back, e)
    }

    func testDayKeyUsesTheGivenCalendar() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        // 23:30 UTC on 18 December is already the 19th in Berlin.
        let date = Date(timeIntervalSince1970: 1_797_636_600)
        XCTAssertEqual(IntervalsICUEvents.dayKey(date, calendar: calendar), "2026-12-19")
    }
}
