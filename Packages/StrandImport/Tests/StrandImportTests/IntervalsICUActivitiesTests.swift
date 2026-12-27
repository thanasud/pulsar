import XCTest
@testable import StrandImport

/// The activity wire of the intervals.icu lane: request paths and queries, the multipart upload byte for byte, the
/// list and upload-response parsing, and the gzip a downloaded original can arrive in.
final class IntervalsICUActivitiesTests: XCTestCase {

    func testTheListAsksForTheWindowAndOnlyTheFieldsItReads() {
        let request = IntervalsICUActivities.listRequest(athleteID: "i12345", oldest: "2026-09-19", newest: "2026-12-18")
        XCTAssertEqual(request.method, .get)
        XCTAssertEqual(request.path, "/api/v1/athlete/i12345/activities")
        XCTAssertEqual(request.query, [
            "oldest": "2026-09-19", "newest": "2026-12-18",
            "fields": "id,start_date_local,type,name,source,external_id,file_type,moving_time,distance,average_heartrate",
        ])
        XCTAssertNil(request.body)
        XCTAssertNil(IntervalsICUActivities.listRequest(athleteID: "i1", oldest: "2026-12-01").query["newest"])
    }

    func testTheFileRequestNamesTheActivityAndEncodesAnOddId() {
        XCTAssertEqual(IntervalsICUActivities.fileRequest(activityID: "i987").path, "/api/v1/activity/i987/file")
        XCTAssertEqual(IntervalsICUActivities.fileRequest(activityID: "a/b c").path, "/api/v1/activity/a%2Fb%20c/file")
    }

    func testTheFileRequestAcceptsAFileAndTheOthersJSON() {
        XCTAssertEqual(IntervalsICUActivities.fileRequest(activityID: "i987").accept, "*/*")
        XCTAssertEqual(IntervalsICUActivities.listRequest(athleteID: "i1", oldest: "2026-12-01", newest: nil).accept,
                       "application/json")
    }

    func testTheUploadIsOneMultipartFilePartWithTheMetadataInTheQuery() {
        let fit = Data([0x0E, 0x20, 0x00, 0xFF, 0x0D, 0x0A])
        let request = IntervalsICUActivities.uploadRequest(
            athleteID: "i12345", fit: fit, filename: "noop-forge-1765000000.fit", name: "Morning run",
            description: nil, externalID: "forge-manual|1765000000|running", boundary: "XyZ")
        XCTAssertEqual(request.method, .post)
        XCTAssertEqual(request.path, "/api/v1/athlete/i12345/activities")
        XCTAssertEqual(request.query, ["name": "Morning run", "device_name": "NOOP Forge",
                                       "external_id": "forge-manual|1765000000|running"])
        XCTAssertEqual(request.contentType, "multipart/form-data; boundary=XyZ")
        var expected = Data((
            "--XyZ\r\n"
            + "Content-Disposition: form-data; name=\"file\"; filename=\"noop-forge-1765000000.fit\"\r\n"
            + "Content-Type: application/octet-stream\r\n"
            + "\r\n").utf8)
        expected.append(fit)
        expected.append(Data("\r\n--XyZ--\r\n".utf8))
        XCTAssertEqual(request.body, expected)
    }

    func testADescriptionRidesInTheQueryAndTheFileNameIsMadeSafe() {
        let request = IntervalsICUActivities.uploadRequest(athleteID: "i1", fit: Data(), filename: "a\"b|c.FIT",
                                                           name: "n", description: "Leg day", externalID: "forge-x",
                                                           boundary: "B")
        XCTAssertEqual(request.query["description"], "Leg day")
        let text = String(decoding: request.body ?? Data(), as: UTF8.self)
        XCTAssertTrue(text.contains("filename=\"a-b-c.fit\""), text)
        XCTAssertEqual(IntervalsICUActivities.fitFilename(""), "workout.fit")
    }

    func testTheListReadsEveryFieldAndToleratesStubs() throws {
        let json = """
        [
          {"id": "i101", "start_date_local": "2026-12-01T07:30:00", "type": "Run", "name": "Easy run",
           "source": "GARMIN_CONNECT", "external_id": "garmin-1", "file_type": "fit", "moving_time": 2710,
           "distance": 8012.5, "average_heartrate": 141},
          {"id": "i102", "source": "STRAVA", "_note": "STRAVA activities are not available via the API"},
          {"id": "i103", "source": "SOMETHING_NEW", "start_date_local": "2026-12-02T18:00:00"},
          {"name": "no id"}
        ]
        """
        let list = try IntervalsICUActivities.parseList(Data(json.utf8))
        XCTAssertEqual(list.count, 3)
        XCTAssertEqual(list[0], IntervalsICUActivities.Activity(
            id: "i101", startDateLocal: "2026-12-01T07:30:00", type: "Run", name: "Easy run", source: .garminConnect,
            externalID: "garmin-1", fileType: "fit", movingTime: 2710, distance: 8012.5, averageHeartrate: 141))
        XCTAssertEqual(list[0].localDay, "2026-12-01")
        XCTAssertEqual(list[1].source, .strava)
        XCTAssertNil(list[1].localDay)
        XCTAssertEqual(list[2].source, .other("SOMETHING_NEW"))
        XCTAssertThrowsError(try IntervalsICUActivities.parseList(Data("{\"error\":1}".utf8)))
    }

    func testTheUploadResponseNamesTheNewActivity() throws {
        let body = #"{"icu_athlete_id":"i12345","id":"up-1","activities":[{"icu_athlete_id":"i12345","id":"i555"}]}"#
        XCTAssertEqual(try IntervalsICUActivities.parseUploadResponse(Data(body.utf8)), "i555")
        XCTAssertEqual(try IntervalsICUActivities.parseUploadResponse(Data(#"{"id":"i9"}"#.utf8)), "i9")
        XCTAssertThrowsError(try IntervalsICUActivities.parseUploadResponse(Data("[]".utf8)))
    }

    /// `printf 'hello intervals' | gzip -n -9`, and the same with the original name kept (FNAME set).
    func testAGzippedOriginalIsUnpackedAndAPlainOnePassesThrough() {
        let plain = Data("hello intervals".utf8)
        let bare: [UInt8] = [0x1f, 0x8b, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00, 0x02, 0x03, 0xcb, 0x48, 0xcd, 0xc9,
                             0xc9, 0x57, 0xc8, 0xcc, 0x2b, 0x49, 0x2d, 0x2a, 0x4b, 0xcc, 0x29, 0x06, 0x00, 0xb7,
                             0x4e, 0xd2, 0x96, 0x0f, 0x00, 0x00, 0x00]
        let named: [UInt8] = [0x1f, 0x8b, 0x08, 0x08, 0x86, 0x15, 0x25, 0x6b, 0x02, 0x03, 0x72, 0x69, 0x64, 0x65,
                              0x2e, 0x66, 0x69, 0x74, 0x00, 0xcb, 0x48, 0xcd, 0xc9, 0xc9, 0x57, 0xc8, 0xcc, 0x2b,
                              0x49, 0x2d, 0x2a, 0x4b, 0xcc, 0x29, 0x06, 0x00, 0xb7, 0x4e, 0xd2, 0x96, 0x0f, 0x00,
                              0x00, 0x00]
        XCTAssertEqual(IntervalsICUActivities.originalFile(Data(bare)), plain)
        XCTAssertEqual(IntervalsICUActivities.originalFile(Data(named)), plain)
        XCTAssertEqual(IntervalsICUActivities.originalFile(plain), plain)

        var corrupt = bare
        corrupt[corrupt.count - 6] ^= 0xFF                      // CRC-32 no longer matches
        XCTAssertNil(IntervalsICUActivities.originalFile(Data(corrupt)))
        XCTAssertNil(IntervalsICUActivities.originalFile(Data(bare), limit: 4)) // would unpack past the limit
    }
}
