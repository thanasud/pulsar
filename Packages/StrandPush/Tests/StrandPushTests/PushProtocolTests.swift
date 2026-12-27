import XCTest
@testable import StrandPush

/// Protocol 1.0's encoder and acknowledgement rules, ported from the Android tests
/// (`PushProtocolTest`, `PushCursorTest`, `PushTransportFailureTest`, until 2026-12-16), plus protocol 1.1.
final class PushProtocolTests: XCTestCase {
    private let window = PushWindow(fromDay: "2026-08-05", toDay: "2026-08-18",
                                    startTsInclusive: 1_754_348_400, endTsExclusive: 1_755_558_000)

    func testAcknowledgementIgnoresUnknownOptionalMembersWithinTheNegotiatedMajor() throws {
        let batch = try PushProtocol.appendBatch(version: .v1_0, stream: PushStreams.hrSample, sourceId: sourceA,
                                                 deviceId: "strap", startCursor: nil, records: [hrRecord(1, ts: 10)])
        let encoded = text(PushAck.from(batch).encode())
        let extended = String(encoded.dropLast()) + ",\"futureOptional\":true}"
        XCTAssertTrue(try PushAck.parse(Data(extended.utf8)).exactlyMatches(batch))
    }

    func testAppendRegistryIsExactlyTheEightDocumentedStreams() {
        XCTAssertEqual(PushStreams.append.map(\.wireName),
                       ["hrSample", "rrInterval", "event", "battery", "spo2Sample", "skinTempSample", "respSample", "gravitySample"])
    }

    func testVersionOneZeroIsExactlyTheTwelveStreamsAndOneOneOnlyAddsFoodAndItsScore() {
        XCTAssertEqual(PushVersion.v1_0.streams.count, 12)
        XCTAssertEqual(PushVersion.v1_1.streams.map(\.wireName),
                       PushVersion.v1_0.streams.map(\.wireName) + ["food", "foodScore"])
        XCTAssertEqual(PushVersion.acceptHeader, "1.1,1.0")
    }

    func testAppendWireShapeIsExactDeterministicAndExcludesScopedAndLocalColumns() throws {
        let rows = [hrRecord(41, ts: 200, bpm: 61), hrRecord(42, ts: 201, bpm: 62)]
        let first = try PushProtocol.appendBatch(version: .v1_0, stream: PushStreams.hrSample, sourceId: sourceA,
                                                 deviceId: "strap-a", startCursor: nil, records: rows)
        let retry = try PushProtocol.appendBatch(version: .v1_0, stream: PushStreams.hrSample, sourceId: sourceA,
                                                 deviceId: "strap-a", startCursor: nil, records: rows)
        XCTAssertEqual(first.body, retry.body)
        XCTAssertEqual(first.batchId, retry.batchId)
        XCTAssertTrue(isUUID(first.batchId))
        XCTAssertEqual(first.endCursor?.rowId, 42)
        let l = lines(first.body)
        XCTAssertEqual(Set(l[0].names), ["type", "protocolVersion", "batchId", "sourceId", "deviceId", "stream",
                                         "delivery", "recordCount", "startCursor", "endCursor"])
        XCTAssertEqual(l[0]["type"], "batch")
        XCTAssertEqual(l[0]["protocolVersion"], "1.0")
        XCTAssertEqual(l[0]["sourceId"], .string(sourceA))
        XCTAssertEqual(l[0]["stream"], "hrSample")
        XCTAssertEqual(l[0]["delivery"], "append")
        XCTAssertEqual(l[0]["startCursor"], .null)
        XCTAssertEqual(l[0]["endCursor"]?.objectValue?["keySha256"]?.stringValue?.count, 64)
        XCTAssertEqual(Set(l[1].names), ["type", "key", "data"])
        XCTAssertEqual(l[1]["key"]?.objectValue?.names, ["ts"])
        XCTAssertEqual(l[1]["data"]?.objectValue?.names, ["bpm"])
        XCTAssertFalse(text(first.body).contains("synced"))
    }

    /// The exact bytes of a first append batch: what a receiver written against protocol 1.0 parses.
    func testAppendBodyBytesAreCanonical() throws {
        let batch = try PushProtocol.appendBatch(version: .v1_0, stream: PushStreams.hrSample, sourceId: sourceA,
                                                 deviceId: "strap", startCursor: nil, records: [hrRecord(1, ts: 10)])
        let l = text(batch.body).split(separator: "\n")
        XCTAssertEqual(String(l[1]), #"{"data":{"bpm":60},"key":{"ts":10},"type":"record"}"#)
        XCTAssertTrue(l[0].hasPrefix(#"{"batchId":""#))
        XCTAssertTrue(l[0].contains(#""delivery":"append","deviceId":"strap","endCursor":{"keySha256":"#))
    }

    func testSourceIdScopesStableBatchIdentity() throws {
        let rows = [hrRecord(1, ts: 100)]
        let a = try PushProtocol.appendBatch(version: .v1_0, stream: PushStreams.hrSample, sourceId: sourceA,
                                             deviceId: "same", startCursor: nil, records: rows)
        let b = try PushProtocol.appendBatch(version: .v1_0, stream: PushStreams.hrSample, sourceId: sourceB,
                                             deviceId: "same", startCursor: nil, records: rows)
        XCTAssertNotEqual(a.batchId, b.batchId)
        XCTAssertNotEqual(a.body, b.body)
    }

    func testAppendBatchCapsRowsAtFiveThousand() throws {
        let rows = (1...5_001).map { hrRecord(Int64($0), ts: Int64($0)) }
        let batch = try PushProtocol.appendBatch(version: .v1_0, stream: PushStreams.hrSample, sourceId: sourceA,
                                                 deviceId: "strap-a", startCursor: nil, records: rows)
        XCTAssertEqual(batch.recordCount, PushProtocol.maxRecords)
        XCTAssertEqual(batch.endCursor?.rowId, 5_000)
        XCTAssertLessThanOrEqual(batch.body.count, PushProtocol.maxBodyBytes)
    }

    func testAppendBatchStopsBeforeFourMiBDecodedNdjsonLimit() throws {
        let big = String(repeating: "x", count: 1_000)
        let rows = (1...5_000).map { i in
            PushAppendRecord(position: Int64(i), key: ["ts": .int(Int64(i)), "kind": "large"], data: ["payloadJSON": .string(big)])
        }
        let batch = try PushProtocol.appendBatch(version: .v1_0, stream: PushStreams.event, sourceId: sourceA,
                                                 deviceId: "strap-a", startCursor: nil, records: rows)
        XCTAssertLessThan(batch.recordCount, PushProtocol.maxRecords)
        XCTAssertLessThanOrEqual(batch.body.count, 4 * 1024 * 1024)
        XCTAssertGreaterThan(batch.body.count, 4 * 1024 * 1024 - 2_000)
    }

    func testASingleOversizedRecordIsRejectedWithoutAdvancing() {
        let row = PushAppendRecord(position: 1, key: ["ts": 1, "kind": "huge"],
                                   data: ["payloadJSON": .string(String(repeating: "x", count: PushProtocol.maxBodyBytes))])
        XCTAssertThrowsError(try PushProtocol.appendBatch(version: .v1_0, stream: PushStreams.event, sourceId: sourceA,
                                                          deviceId: "strap-a", startCursor: nil, records: [row]))
    }

    func testMutableEmptySnapshotIsAuthoritativeAndUsesDocumentedWindow() throws {
        let batch = try XCTUnwrap(PushProtocol.mutableBatches(version: .v1_0, stream: PushStreams.journal, sourceId: sourceA,
                                                              deviceId: "device-a", window: window, records: []).first)
        XCTAssertEqual(batch.recordCount, 0)
        XCTAssertNil(batch.endCursor)
        let header = lines(batch.body)[0]
        XCTAssertEqual(header["delivery"], "replace_window")
        let w = try XCTUnwrap(header["window"]?.objectValue)
        XCTAssertEqual(w["selector"], "day")
        XCTAssertEqual(w["startInclusive"], "2026-08-05")
        XCTAssertEqual(w["endExclusive"], "2026-08-19")
        XCTAssertEqual(w["part"], 1)
        XCTAssertEqual(w["parts"], 1)
    }

    func testMutableSnapshotIsDeterministicallySplitIntoBoundedParts() throws {
        let records = (1...5_001).map { i in
            journalRecord(String(format: "2026-08-%02d", i % 14 + 5), "q\(i)")
        }.sorted { ($0.key["day"]!.stringValue!, $0.key["question"]!.stringValue!) < ($1.key["day"]!.stringValue!, $1.key["question"]!.stringValue!) }
        let first = try PushProtocol.mutableBatches(version: .v1_0, stream: PushStreams.journal, sourceId: sourceA,
                                                    deviceId: "device-a", window: window, records: records)
        let retry = try PushProtocol.mutableBatches(version: .v1_0, stream: PushStreams.journal, sourceId: sourceA,
                                                    deviceId: "device-a", window: window, records: records)
        XCTAssertEqual(first.count, 2)
        XCTAssertTrue(first.allSatisfy { $0.recordCount <= PushProtocol.maxRecords && $0.body.count <= PushProtocol.maxBodyBytes })
        XCTAssertEqual(first.map(\.batchId), retry.map(\.batchId))
        XCTAssertEqual(first.map(\.part), [1, 2])
        XCTAssertEqual(first[0].replacementId, first[1].replacementId)
    }

    func testMutableDayHashIsCanonicalAndDistinguishesChangesFromEmpty() throws {
        func hash(_ r: [PushMutableRecord]) throws -> String {
            try PushProtocol.mutableSnapshotHash(version: .v1_0, stream: PushStreams.journal, records: r)
        }
        let one = journalRecord("2026-08-18", "coffee", notes: "one")
        XCTAssertEqual(try hash([one]), try hash([journalRecord("2026-08-18", "coffee", notes: "one")]))
        XCTAssertNotEqual(try hash([one]), try hash([journalRecord("2026-08-18", "coffee", notes: "two")]))
        XCTAssertNotEqual(try hash([one]), try hash([]))
    }

    func testRrRowsSharingTimestampRemainDistinctByFullPrimaryKeyAndFingerprintIsPinned() throws {
        let a = PushAppendRecord(position: 1, key: ["ts": 100, "rrMs": 900, "seq": 0],
                                 data: ["ord": nil, "srcChannel": nil, "tsSuspect": nil])
        let b = PushAppendRecord(position: 2, key: ["ts": 100, "rrMs": 900, "seq": 1],
                                 data: ["ord": nil, "srcChannel": nil, "tsSuspect": nil])
        XCTAssertNotEqual(try PushProtocol.keyFingerprint(PushStreams.rrInterval, deviceId: "a", key: a.key),
                          try PushProtocol.keyFingerprint(PushStreams.rrInterval, deviceId: "a", key: b.key))
        // The value protocol 1.0's Android sender computed (PushCursorTest), so saved cursors stay valid.
        XCTAssertEqual(try PushProtocol.keyFingerprint(PushStreams.rrInterval, deviceId: "a", key: a.key),
                       "3e8a1018cb24f2dcabd66750250c479fe981222da25785cfc78a20d84f1217bb")
        XCTAssertEqual(try PushProtocol.appendBatch(version: .v1_0, stream: PushStreams.rrInterval, sourceId: sourceA,
                                                    deviceId: "a", startCursor: nil, records: [a, b]).recordCount, 2)
    }

    func testFoodIsRefusedUnderOneZeroAndCarriedByOneOne() throws {
        let entry = PushMutableRecord(key: ["day": "2026-08-18", "id": "e1"], data: [
            "loggedAt": 1, "meal": nil, "name": "Oats", "brand": nil, "foodId": nil, "grams": 50.0,
            "portionLabel": nil, "origin": "search", "recipeId": nil, "portionId": nil,
            "nutrients": .object(["energy_kcal": 190.0]), "per100g": nil, "estimatedNutrients": .array([]),
            "updatedAt": 1,
        ])
        XCTAssertThrowsError(try PushProtocol.mutableBatches(version: .v1_0, stream: PushStreams.food, sourceId: sourceA,
                                                             deviceId: PushStreams.foodDeviceId, window: window, records: [entry]))
        let batch = try PushProtocol.mutableBatches(version: .v1_1, stream: PushStreams.food, sourceId: sourceA,
                                                    deviceId: PushStreams.foodDeviceId, window: window, records: [entry])
        XCTAssertEqual(lines(batch[0].body)[0]["protocolVersion"], "1.1")
    }

    func testRealNumbersAreWrittenAsProtocolOneZeroWroteThem() throws {
        let cases: [(Double, String)] = [(80, "80.0"), (0.8, "0.8"), (61.5, "61.5"), (0.001, "0.001"),
                                         (0.0001, "1.0E-4"), (1e7, "1.0E7"), (12_345_678.9, "1.23456789E7"),
                                         (-2.5, "-2.5"), (0, "0.0"), (1_234_567.25, "1234567.25"), (1e-5, "1.0E-5")]
        for (value, expected) in cases {
            XCTAssertEqual(try PushJSON.formatDouble(value), expected, "\(value)")
        }
        XCTAssertThrowsError(try PushJSON.formatDouble(.nan))
    }

    func testParserRefusesDuplicateMembersAndTrailingMaterial() {
        XCTAssertThrowsError(try PushJSON.parse(Data(#"{"a":1,"a":2}"#.utf8)))
        XCTAssertThrowsError(try PushJSON.parse(Data(#"{"a":1} x"#.utf8)))
        XCTAssertEqual(try PushJSON.parse(Data(#" {"a":"é\n","b":[true,null,2.5,-3]} "#.utf8)),
                       .object(["a": "é\n", "b": .array([true, nil, 2.5, -3])]))
    }

    func testStringsEscapeOnlyWhatJsonRequires() throws {
        XCTAssertEqual(try PushJSON.canonical(.string("a\"b\\c\nd\u{01}é😀")), #""a\"b\\c\nd\u0001é😀""#)
    }

    func testHttpStatusesMapWithoutBodiesAndRetryOnlyTransientClasses() {
        let cases: [(Int, PushFailureCode, Bool)] = [
            (401, .httpAuth, false), (404, .httpNotFound, false), (408, .httpTimeout, true),
            (413, .httpTooLarge, false), (415, .httpMediaType, false), (422, .httpProtocolRejected, false),
            (429, .httpRateLimit, true), (503, .httpServer, true), (405, .httpClient, false),
        ]
        for (status, code, retryable) in cases {
            let failure = PushFailure.http(status)
            XCTAssertEqual(failure.code, code)
            XCTAssertEqual(failure.httpStatus, status)
            XCTAssertEqual(failure.retryable, retryable, "\(status)")
        }
        XCTAssertEqual(PushFailure.http(422, receiverCode: "registry_mismatch").safeCode,
                       "http_protocol_rejected:http_422:receiver_registry_mismatch")
    }

    func testReceiverErrorCodeIsBoundedAndVersioned() {
        let body = Data(#"{"type":"error","protocolVersion":"1.0","code":"registry_mismatch","ignored":true}"#.utf8)
        XCTAssertEqual(PushError.parseCode(body, expectedVersion: .v1_0), "registry_mismatch")
        XCTAssertNil(PushError.parseCode(body, expectedVersion: .v1_1))
        XCTAssertNil(PushError.parseCode(Data(#"{"type":"error","protocolVersion":"1.0","code":"Bad Code"}"#.utf8), expectedVersion: .v1_0))
    }

    // MARK: - Capabilities (from `PushHttpTransportPolicyTest`)

    func testCapabilitiesStrictlyNarrowTheFixedRegistry() throws {
        let body = Data(#"{"type":"capabilities","protocolVersion":"1.0","receiverStateId":"00000000-0000-4000-8000-000000000099","streams":["hrSample","journal"],"futureOptional":true}"#.utf8)
        let caps = try PushCapabilities.parse(body)
        XCTAssertEqual(caps.version, .v1_0)
        XCTAssertEqual(caps.receiverStateId, "00000000-0000-4000-8000-000000000099")
        XCTAssertEqual(caps.wireNames, ["hrSample", "journal"])
    }

    func testMalformedOrExpandingCapabilitiesFailClosed() {
        let bodies = [
            #"{"type":"capabilities","protocolVersion":"1.0","streams":["hrSample"]}"#,
            #"{"type":"capabilities","protocolVersion":"1.0","receiverStateId":"00000000-0000-4000-8000-000000000099","streams":["unknown"]}"#,
            #"{"type":"capabilities","protocolVersion":"1.0","receiverStateId":"00000000-0000-4000-8000-000000000099","streams":["hrSample","hrSample"]}"#,
            #"{"type":"capabilities","protocolVersion":"1.0","receiverStateId":"00000000-0000-4000-8000-000000000099","streams":"hrSample"}"#,
            // A 1.0 receiver cannot name the 1.1 stream.
            #"{"type":"capabilities","protocolVersion":"1.0","receiverStateId":"00000000-0000-4000-8000-000000000099","streams":["food"]}"#,
            #"{"type":"capabilities","protocolVersion":"2.0","receiverStateId":"00000000-0000-4000-8000-000000000099","streams":[]}"#,
            #"{"type":"capabilities","protocolVersion":"1.1","receiverStateId":"00000000-0000-4000-8000-000000000099","streams":[],"url":"https://x"}"#,
        ]
        for body in bodies {
            XCTAssertThrowsError(try PushCapabilities.parse(Data(body.utf8)), body)
        }
    }

    func testOneOneReceiverMayNameFood() throws {
        let caps = try PushCapabilities.parse(Data(#"{"type":"capabilities","protocolVersion":"1.1","receiverStateId":"00000000-0000-4000-8000-000000000099","streams":["food","dailyMetric"]}"#.utf8))
        XCTAssertEqual(caps.version, .v1_1)
        XCTAssertEqual(caps.wireNames, ["dailyMetric", "food"])
    }
}
