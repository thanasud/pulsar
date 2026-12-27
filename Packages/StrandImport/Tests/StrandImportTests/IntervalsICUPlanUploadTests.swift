import XCTest
@testable import StrandImport

/// Planned sessions out to intervals.icu: the requests, the answers and the key that must never show.
final class IntervalsICUPlanUploadTests: XCTestCase {
    private func session(_ n: Int = 1, file: Data? = Data([1, 2, 3])) -> IntervalsICUPlannedSession {
        IntervalsICUPlannedSession(uid: IntervalsICUPlanUpload.uid(planID: "p", week: 2, sessionID: "s\(n)"), day: "2026-12-24",
                                   startMinute: 6 * 60 + 5, type: "Ride", name: "4 × 4", seconds: 2_700,
                                   file: file.map { .init(name: "a.fit", data: $0) })
    }

    func testTheRequest() throws {
        let r = try XCTUnwrap(IntervalsICUPlanUpload.requests(athleteID: "i1/2", sessions: [session()]).first)
        XCTAssertEqual(r.method, .post)
        XCTAssertEqual(r.path, "/api/v1/athlete/i1%2F2/events/bulk")
        XCTAssertEqual(r.query, ["upsertOnUid": "true", "updatePlanApplied": "false"])
        XCTAssertEqual(String(decoding: try XCTUnwrap(r.body), as: UTF8.self), """
        [{"category":"WORKOUT","external_id":"forge-plan-p-2-s1","file_contents_base64":"AQID","filename":"a.fit",\
        "moving_time":2700,"name":"4 × 4","start_date_local":"2026-12-24T06:05:00","type":"Ride","uid":"forge-plan-p-2-s1"}]
        """)
    }

    func testAnUntimedSessionWithoutAFile() throws {
        var s = session(file: nil)
        s.startMinute = nil
        let body = try XCTUnwrap(IntervalsICUPlanUpload.requests(athleteID: "i1", sessions: [s]).first?.body)
        let row = try XCTUnwrap((JSONSerialization.jsonObject(with: body) as? [[String: Any]])?.first)
        XCTAssertEqual(row["start_date_local"] as? String, "2026-12-24T00:00:00")
        XCTAssertNil(row["filename"])
        XCTAssertNil(row["file_contents_base64"])
    }

    func testBatches() {
        XCTAssertEqual(IntervalsICUPlanUpload.requests(athleteID: "i1", sessions: []), [])
        XCTAssertEqual(IntervalsICUPlanUpload.requests(athleteID: "i1", sessions: (0..<51).map { session($0) }).count, 2)
    }

    func testTheDeleteRequest() {
        let r = IntervalsICUPlanUpload.deleteRequests(athleteID: "i1", eventIDs: [7, 9])
        XCTAssertEqual(r.map(\.method), [.put])
        XCTAssertEqual(r.first?.path, "/api/v1/athlete/i1/events/bulk-delete")
        XCTAssertEqual(r.first?.body.map { String(decoding: $0, as: UTF8.self) }, #"[{"id":7},{"id":9}]"#)
    }

    func testTheAnswerNamesOnlyForgesEntries() throws {
        let body = #"[{"id":7,"uid":"forge-plan-p-2-s1"},{"id":8,"uid":"someone"},{"id":9,"uid":null,"external_id":"forge-plan-p-2-s2"},{"uid":"forge-plan-x"},3]"#
        XCTAssertEqual(try IntervalsICUPlanUpload.parse(Data(body.utf8)), ["forge-plan-p-2-s1": 7, "forge-plan-p-2-s2": 9])
        XCTAssertThrowsError(try IntervalsICUPlanUpload.parse(Data(#"{"error":"x"}"#.utf8)))
    }

    /// What Forge put on the calendar does not come back as a second plan.
    func testOwnEntriesAreNotReadDown() throws {
        let body = #"[{"id":7,"uid":"forge-plan-p-2-s1","start_date_local":"2026-12-24T00:00:00","category":"WORKOUT"},{"id":8,"uid":"other","start_date_local":"2026-12-24T00:00:00","category":"WORKOUT"}]"#
        XCTAssertEqual(try IntervalsICUEvents.parse(Data(body.utf8)).map(\.id), [8])
    }

    func testTheKeyNeverShows() {
        let c = IntervalsICUCredentials(athleteID: "i1", apiKey: "s3cret-key")
        var dumped = ""
        dump(c, to: &dumped)
        dump([c], to: &dumped)
        for text in ["\(c)", String(describing: c), String(reflecting: c), "\([c])", "\(Optional(c) as Any)", dumped] {
            XCTAssertFalse(text.contains("s3cret-key"), text)
        }
        XCTAssertTrue(c.authorization.hasPrefix("Basic "), "the host still gets it")
        for r in IntervalsICUPlanUpload.requests(athleteID: c.athleteID, sessions: [session()]) {
            XCTAssertFalse("\(r)\(String(decoding: r.body ?? Data(), as: UTF8.self))".contains("s3cret-key"))
        }
    }

    // MARK: The workout reader refuses what is none

    func testOnlyWorkoutFilesAreRead() {
        XCTAssertNil(FitWorkoutFile.read(Data()))
        XCTAssertNil(FitWorkoutFile.read(Data("not a fit file at all".utf8)))
        let activity = RouteExporter.buildFit(route: [], startTs: 1_798_000_000, endTs: 1_798_000_600, sport: "Running",
                                              distanceM: nil, energyKcal: nil, avgHr: nil, maxHr: nil)
        XCTAssertNil(FitWorkoutFile.read(activity), "a recorded activity is not a workout file")
    }
}
