import XCTest
@testable import StrandImport

/// The intervals.icu wellness wire model and its requests: field names exactly as the official spec spells them, a
/// nil field never on the wire, the bulk PUT and the profile GET under the wearer's athlete id, and basic auth with
/// the fixed user name `API_KEY`.
final class IntervalsICUWellnessTests: XCTestCase {
    private let credentials = IntervalsICUCredentials(athleteID: "i12345", apiKey: "secret-key")

    private func json(_ data: Data?) throws -> [[String: Any]] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(data)) as? [[String: Any]])
    }

    func testFieldNamesAreTheSpecsWireNames() {
        XCTAssertEqual(IntervalsICUWellnessField.allCases.map(\.rawValue),
                       ["hrv", "restingHR", "sleepSecs", "sleepScore", "avgSleepingHR", "spO2", "respiration",
                        "weight", "steps", "readiness", "kcalConsumed"])
        XCTAssertEqual(IntervalsICUWellnessField.allCases.filter { !$0.isOnByDefault }, [.readiness, .kcalConsumed])
        XCTAssertEqual(IntervalsICUWellnessField.allCases.filter(\.isWholeDayTotal), [.weight, .steps, .kcalConsumed])
    }

    func testBulkRequestOmitsNilsAndUsesTheAthletePath() throws {
        let full = IntervalsICUWellness(id: "2026-12-17", hrv: 48.2, restingHR: 52, sleepSecs: 25_920, sleepScore: 86,
                                        avgSleepingHR: 55, spO2: 96.5, respiration: 14.2, weight: 82.45, steps: 8_412,
                                        readiness: 71, kcalConsumed: 2_150)
        let sparse = IntervalsICUWellness(id: "2026-12-18", hrv: 51, restingHR: 50)
        let request = IntervalsICU.wellnessBulk(credentials: credentials, records: [full, sparse])

        XCTAssertEqual(request.method, .put)
        XCTAssertEqual(request.path, "/api/v1/athlete/i12345/wellness-bulk")
        XCTAssertEqual(request.contentType, "application/json")
        XCTAssertEqual(request.query, [:])
        let body = try json(request.body)
        XCTAssertEqual(body.count, 2)
        XCTAssertEqual(Set(body[0].keys), ["id", "hrv", "restingHR", "sleepSecs", "sleepScore", "avgSleepingHR",
                                           "spO2", "respiration", "weight", "steps", "readiness", "kcalConsumed"])
        XCTAssertEqual(body[0]["sleepSecs"] as? Int, 25_920)
        XCTAssertEqual(body[0]["weight"] as? Double, 82.45)
        // Only what has a value: no key at all for the rest, never a JSON null.
        XCTAssertEqual(Set(body[1].keys), ["id", "hrv", "restingHR"])
        let text = String(decoding: try XCTUnwrap(request.body), as: UTF8.self)
        XCTAssertFalse(text.contains("null"))
    }

    func testNonFiniteValuesAreDroppedNotSent() throws {
        let record = IntervalsICUWellness(id: "2026-12-17", hrv: .nan, restingHR: 50, spO2: .infinity)
        let body = try json(IntervalsICU.wellnessBulk(credentials: credentials, records: [record]).body)
        XCTAssertEqual(Set(body[0].keys), ["id", "restingHR"])
    }

    func testAthleteCheckAndAuthorization() {
        let request = IntervalsICU.athleteCheck(credentials: credentials)
        XCTAssertEqual(request.method, .get)
        XCTAssertEqual(request.path, "/api/v1/athlete/i12345/profile")
        XCTAssertNil(request.body)
        // Basic auth: base64("API_KEY:secret-key").
        XCTAssertEqual(credentials.authorization, "Basic QVBJX0tFWTpzZWNyZXQta2V5")
    }

    func testAthleteIdIsTrimmedAndEscapedAsOneSegment() {
        let odd = IntervalsICUCredentials(athleteID: "  i1/2 ", apiKey: "k")
        XCTAssertEqual(IntervalsICU.athleteCheck(credentials: odd).path, "/api/v1/athlete/i1%2F2/profile")
    }

    func testParsesTheAthleteFromAProfileOrABareAthlete() {
        let profile = Data(#"{"athlete":{"id":"i12345","name":"Sam Rider","city":"x"},"sharedFolders":[]}"#.utf8)
        XCTAssertEqual(IntervalsICU.parseAthlete(profile), IntervalsICUAthlete(id: "i12345", name: "Sam Rider"))
        let bare = Data(#"{"id":"i9","name":"  "}"#.utf8)
        XCTAssertEqual(IntervalsICU.parseAthlete(bare), IntervalsICUAthlete(id: "i9", name: nil))
        XCTAssertNil(IntervalsICU.parseAthlete(Data("[]".utf8)))
    }

    func testCanonicalTextFollowsWhatWouldBeSent() {
        let a = IntervalsICUWellness(id: "2026-12-17", hrv: 48.2, restingHR: 52, steps: 9_000)
        XCTAssertEqual(a.canonicalText, "id=2026-12-17;hrv=48.2;restingHR=52;steps=9000")
        XCTAssertEqual(a.presentFields, [.hrv, .restingHR, .steps])
        XCTAssertEqual(a.removing(.steps).presentFields, [.hrv, .restingHR])
        XCTAssertTrue(IntervalsICUWellness(id: "2026-12-17").isEmpty)
    }
}
