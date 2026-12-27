import XCTest
@testable import StrandPush

/// The run's cursor, window and acknowledgement rules, ported from Android's `PushCoordinatorTest` and
/// `PushKeysetCursorTest` (until 2026-12-16).
final class PushRunTests: XCTestCase {
    private let validAckSha = String(repeating: "a", count: 64)

    // MARK: - Acknowledgements

    func testExactAckIsRequiredBeforeCursorAdvances() async throws {
        let source = FakePushSource()
        source.setAppend(PushStreams.hrSample, "a", [hrRow(1), hrRow(2)])
        let progress = memoryProgress()
        let transport = AckingTransport()
        let result = try await pushOne(PushStreams.hrSample, "a", source: source, transport: transport, progress: progress)
        guard case .accepted(_, let count, _, _) = result else { return XCTFail("\(result)") }
        XCTAssertEqual(count, 2)
        XCTAssertEqual(progress.cursor(PushStreams.hrSample, deviceId: "a")?.rowId, 2)
        XCTAssertEqual(progress.cursor(PushStreams.hrSample, deviceId: "a"), transport.batches.last?.endCursor)
    }

    func testAcceptedStatusAndFullCursorFingerprintMustMatch() async throws {
        for rewrite in [
            { (ack: inout PushAck) in ack.status = "duplicate" },
            { (ack: inout PushAck) in ack.endCursor = PushCursor(rowId: ack.endCursor!.rowId, keySha256: String(repeating: "a", count: 64)) },
            { (ack: inout PushAck) in ack.acceptedRows += 1 },
            { (ack: inout PushAck) in ack.batchId = "00000000-0000-5000-8000-000000000000" },
        ] {
            let source = FakePushSource()
            source.setAppend(PushStreams.hrSample, "a", [hrRow(1)])
            let progress = memoryProgress()
            let transport = AckingTransport { batch in var ack = PushAck.from(batch); rewrite(&ack); return ack }
            let result = try await pushOne(PushStreams.hrSample, "a", source: source, transport: transport, progress: progress)
            XCTAssertEqual(result.failure?.code, .ackInvalid)
            XCTAssertNil(progress.cursor(PushStreams.hrSample, deviceId: "a"))
        }
    }

    func testMalformedAckLeavesProgressAndRetryBytesUnchanged() async throws {
        let source = FakePushSource()
        source.setAppend(PushStreams.hrSample, "a", [hrRow(1)])
        let progress = memoryProgress()
        let bad = FixedTransport { _ in .response(status: 200, body: Data("{not json".utf8)) }
        _ = try await pushOne(PushStreams.hrSample, "a", source: source, transport: bad, progress: progress)
        XCTAssertNil(progress.cursor(PushStreams.hrSample, deviceId: "a"))
        let good = AckingTransport()
        _ = try await pushOne(PushStreams.hrSample, "a", source: source, transport: good, progress: progress)
        XCTAssertEqual(bad.batches[0].body, good.batches[0].body)
        XCTAssertEqual(bad.batches[0].batchId, good.batches[0].batchId)
    }

    func testOversizedAckIsRejectedBeforeParsing() async throws {
        let source = FakePushSource()
        source.setAppend(PushStreams.hrSample, "a", [hrRow(1)])
        let progress = memoryProgress()
        let transport = FixedTransport { batch in
            var body = PushAck.from(batch).encode()
            body.append(Data(repeating: 0x20, count: PushProtocol.maxAckBytes))
            return .response(status: 200, body: body)
        }
        let result = try await pushOne(PushStreams.hrSample, "a", source: source, transport: transport, progress: progress)
        XCTAssertEqual(result.failure?.code, .ackInvalid)
        XCTAssertNil(progress.cursor(PushStreams.hrSample, deviceId: "a"))
    }

    func testAckWithUndocumentedCommandIsRejectedWithoutAdvancing() async throws {
        let source = FakePushSource()
        source.setAppend(PushStreams.hrSample, "a", [hrRow(1)])
        let progress = memoryProgress()
        let transport = FixedTransport { batch in
            let text = String(decoding: PushAck.from(batch).encode(), as: UTF8.self)
            return .response(status: 200, body: Data((String(text.dropLast()) + ",\"command\":\"delete\"}").utf8))
        }
        let result = try await pushOne(PushStreams.hrSample, "a", source: source, transport: transport, progress: progress)
        XCTAssertEqual(result.failure?.code, .ackInvalid)
        XCTAssertNil(progress.cursor(PushStreams.hrSample, deviceId: "a"))
    }

    func testHttpAndTransportFailuresNeverAdvanceAndRetryOnlyTransientClasses() async throws {
        let cases: [(PushDeliveryOutcome, Bool)] = [
            (.response(status: 401, body: Data()), false), (.response(status: 408, body: Data()), true),
            (.response(status: 429, body: Data()), true), (.response(status: 500, body: Data()), true),
            (.failed(PushFailure(.connectionReset)), true), (.failed(PushFailure(.tlsCertificate)), false),
        ]
        for (outcome, retryable) in cases {
            let source = FakePushSource()
            source.setAppend(PushStreams.hrSample, "a", [hrRow(1)])
            let progress = memoryProgress()
            let result = try await pushOne(PushStreams.hrSample, "a", source: source,
                                           transport: FixedTransport { _ in outcome }, progress: progress)
            XCTAssertEqual(result.failure?.retryable, retryable, "\(outcome)")
            XCTAssertNil(progress.cursor(PushStreams.hrSample, deviceId: "a"))
        }
    }

    func testStructuredFailureAndBoundedReceiverCodeSurviveAggregation() async throws {
        let source = FakePushSource()
        source.setAppend(PushStreams.hrSample, "a", [hrRow(1)])
        let hrOnly = PushCapabilities(version: .v1_0, streams: [PushStreams.hrSample])
        let run = PushRun(source: source, progress: memoryProgress(), sourceId: sourceA,
                          capabilities: hrOnly, today: "2026-08-18", timeZone: utc)
        let error = Data(#"{"type":"error","protocolVersion":"1.0","code":"registry_mismatch"}"#.utf8)
        let result = try await PushRunner.drive(run, transport: FixedTransport { _ in .response(status: 422, body: error) })
        XCTAssertEqual(result.failure, PushFailure(.httpProtocolRejected, httpStatus: 422, receiverCode: "registry_mismatch"))
        XCTAssertEqual(result.rejectedBatches, 1)
        XCTAssertFalse(result.hasRetryableFailure)

        let dns = PushRun(source: source, progress: memoryProgress(), sourceId: sourceA,
                          capabilities: hrOnly, today: "2026-08-18", timeZone: utc)
        let dnsResult = try await PushRunner.drive(dns, transport: FixedTransport { _ in .failed(PushFailure(.dnsLookup)) })
        XCTAssertEqual(dnsResult.failure?.code, .dnsLookup)
        XCTAssertTrue(dnsResult.hasRetryableFailure)
    }

    func testEndpointChangeFencesRemainingPosts() async throws {
        let source = FakePushSource()
        source.setAppend(PushStreams.hrSample, "a", [hrRow(1)])
        source.setAppend(PushStreams.battery, "a", [(["ts": 1], ["soc": 50.0, "mv": nil, "charging": nil])])
        let transport = AckingTransport()
        let run = PushRun(source: source, progress: memoryProgress(), sourceId: sourceA,
                          capabilities: .all(.v1_0), today: "2026-08-18", timeZone: utc)
        let current = Box(true)
        do {
            _ = try await PushRunner.drive(run, transport: transport) {
                defer { current.value = false }
                return current.value
            }
            XCTFail("expected cancellation")
        } catch is CancellationError {}
        XCTAssertEqual(transport.batches.count, 1)
    }

    // MARK: - Replace windows

    func testEmptyMutableWindowPropagatesDeletionAndAdvancesOnlyOnExactAck() async throws {
        let source = FakePushSource()
        let progress = memoryProgress()
        let transport = AckingTransport()
        let result = try await pushOne(PushStreams.journal, "a", source: source, transport: transport, progress: progress)
        guard case .accepted(_, 0, _, 1) = result else { return XCTFail("\(result)") }
        XCTAssertEqual(transport.batches.count, 1)
        XCTAssertEqual(transport.batches[0].recordCount, 0)
        XCTAssertEqual(transport.batches[0].window?.fromDay, "2026-08-05")
        XCTAssertEqual(progress.window(PushStreams.journal, deviceId: "a")?.dayHashes.count, 14)
    }

    func testUnchangedMutableDaysSkipEveryHttpBatch() async throws {
        let source = FakePushSource()
        source.setMutable(PushStreams.journal, "a", [journalRecord("2026-08-10", "coffee")])
        let progress = memoryProgress()
        _ = try await pushOne(PushStreams.journal, "a", source: source, transport: AckingTransport(), progress: progress)
        let again = AckingTransport()
        let result = try await pushOne(PushStreams.journal, "a", source: source, transport: again, progress: progress)
        XCTAssertEqual(result, .noData)
        XCTAssertTrue(again.batches.isEmpty)
    }

    func testOneChangedDaySendsOnlyThatAuthoritativeDay() async throws {
        let source = FakePushSource()
        source.setMutable(PushStreams.journal, "a", [journalRecord("2026-08-10", "coffee"), journalRecord("2026-08-12", "tea")])
        let progress = memoryProgress()
        _ = try await pushOne(PushStreams.journal, "a", source: source, transport: AckingTransport(), progress: progress)
        source.setMutable(PushStreams.journal, "a", [journalRecord("2026-08-10", "coffee"), journalRecord("2026-08-12", "tea", notes: "green")])
        let transport = AckingTransport()
        _ = try await pushOne(PushStreams.journal, "a", source: source, transport: transport, progress: progress)
        XCTAssertEqual(transport.batches.count, 1)
        XCTAssertEqual(transport.batches[0].window?.fromDay, "2026-08-12")
        XCTAssertEqual(transport.batches[0].window?.toDay, "2026-08-12")
        XCTAssertEqual(transport.batches[0].recordCount, 1)
    }

    func testLegacyWindowProgressWithoutDailyHashesForcesOneFullBaseline() async throws {
        let source = FakePushSource()
        source.setMutable(PushStreams.journal, "a", [journalRecord("2026-08-10", "coffee")])
        let progress = memoryProgress()
        try progress.saveWindow(PushStreams.journal, deviceId: "a", PushWindowProgress(
            window: PushWindow(fromDay: "2026-08-04", toDay: "2026-08-17", startTsInclusive: 0, endTsExclusive: 1),
            batchId: "00000000-0000-5000-8000-000000000000"))
        let transport = AckingTransport()
        _ = try await pushOne(PushStreams.journal, "a", source: source, transport: transport, progress: progress)
        XCTAssertEqual(transport.batches[0].window?.fromDay, "2026-08-05")
        XCTAssertEqual(transport.batches[0].window?.toDay, "2026-08-18")
    }

    func testTimestampSelectedStreamUsesLocalMidnightForChangedDay() async throws {
        let source = FakePushSource()
        // 2026-08-12 23:30 in Berlin (UTC+2) is 21:30 UTC.
        let start = PushDay.startOfDay("2026-08-12", timeZone: berlin)! + 23 * 3600 + 1800
        source.setMutable(PushStreams.sleepSession, "a", [sleepRecord(startTs: start, efficiency: 0.9)])
        let progress = memoryProgress()
        _ = try await pushOne(PushStreams.sleepSession, "a", source: source, transport: AckingTransport(),
                              progress: progress, timeZone: berlin)
        source.setMutable(PushStreams.sleepSession, "a", [sleepRecord(startTs: start, efficiency: 0.8)])
        let transport = AckingTransport()
        _ = try await pushOne(PushStreams.sleepSession, "a", source: source, transport: transport, progress: progress,
                              timeZone: berlin)
        let window = try XCTUnwrap(transport.batches.first?.window)
        XCTAssertEqual(window.fromDay, "2026-08-12")
        XCTAssertEqual(window.startTsInclusive, PushDay.startOfDay("2026-08-12", timeZone: berlin))
        XCTAssertEqual(window.endTsExclusive, PushDay.startOfDay("2026-08-13", timeZone: berlin))
        let header = lines(transport.batches[0].body)[0]["window"]?.objectValue
        XCTAssertEqual(header?["selector"], "startTs")
        XCTAssertEqual(header?["startInclusive"], .int(window.startTsInclusive))
    }

    func testDeletingLastRowSendsOneEmptyDayAndFailedAckKeepsOldHash() async throws {
        let source = FakePushSource()
        source.setMutable(PushStreams.journal, "a", [journalRecord("2026-08-10", "coffee")])
        let progress = memoryProgress()
        _ = try await pushOne(PushStreams.journal, "a", source: source, transport: AckingTransport(), progress: progress)
        let before = progress.window(PushStreams.journal, deviceId: "a")?.dayHashes
        source.setMutable(PushStreams.journal, "a", [])
        let failing = FixedTransport { _ in .response(status: 503, body: Data()) }
        _ = try await pushOne(PushStreams.journal, "a", source: source, transport: failing, progress: progress)
        XCTAssertEqual(failing.batches.count, 1)
        XCTAssertEqual(failing.batches[0].recordCount, 0)
        XCTAssertEqual(failing.batches[0].window?.fromDay, "2026-08-10")
        XCTAssertEqual(failing.batches[0].window?.toDay, "2026-08-10")
        XCTAssertEqual(progress.window(PushStreams.journal, deviceId: "a")?.dayHashes, before)
    }

    func testOversizedMutableWindowFailsBeforeHttp() async throws {
        let source = FakePushSource()
        source.setMutable(PushStreams.journal, "a", (0...PushProtocol.maxMutableSnapshotRecords).map {
            journalRecord("2026-08-10", "q\($0)")
        })
        let transport = AckingTransport()
        let result = try await pushOne(PushStreams.journal, "a", source: source, transport: transport, progress: memoryProgress())
        XCTAssertEqual(result.failure?.code, .localData)
        XCTAssertFalse(result.failure!.retryable)
        XCTAssertTrue(transport.batches.isEmpty)
    }

    /// Review 2026-12-16: pot portions split into ingredients reach a thousand food entries in two weeks; a
    /// heavy logger's food must still be pushed, in bounded batches.
    func testAHeavyFoodLogOfFourteenDaysIsPushedWhole() async throws {
        let source = FakePushSource()
        let days = PushDay.range("2026-08-05", "2026-08-18")
        let rows = (0..<1_500).map { i in foodRecord(days[i % days.count], "e\(i)") }
        source.setMutable(PushStreams.food, PushStreams.foodDeviceId, rows)
        let transport = AckingTransport()
        let result = try await pushOne(PushStreams.food, PushStreams.foodDeviceId, source: source, transport: transport,
                                       progress: memoryProgress(), version: .v1_1)
        guard case .accepted(_, let records, _, _) = result else { return XCTFail("\(result)") }
        XCTAssertEqual(records, 1_500)
        XCTAssertEqual(transport.batches.reduce(0) { $0 + $1.recordCount }, 1_500)
    }

    func testASingleDayBeyondTheFoodDayLimitFailsWithItsOwnReason() async throws {
        let source = FakePushSource()
        let rows = (0...PushStreams.food.snapshotLimits.recordsPerDay!).map { foodRecord("2026-08-18", "e\($0)") }
        source.setMutable(PushStreams.food, PushStreams.foodDeviceId, rows)
        let transport = AckingTransport()
        let result = try await pushOne(PushStreams.food, PushStreams.foodDeviceId, source: source, transport: transport,
                                       progress: memoryProgress(), version: .v1_1)
        XCTAssertEqual(result.failure?.code, .localDayTooLarge)
        XCTAssertFalse(result.failure!.retryable)
        XCTAssertTrue(transport.batches.isEmpty)
    }

    func testTheFoodScoreGoesOnlyWithTheFoodLogScope() async throws {
        let source = FakePushSource()
        source.setMutable(PushStreams.foodScore, PushStreams.foodDeviceId, [
            PushMutableRecord(key: ["day": "2026-08-18"], data: ["score": 7.4, "provisional": true, "uncertain": false,
                                                                 "placedShare": 0.92, "processedShare": .null]),
        ])
        source.setMutable(PushStreams.journal, "strap", [journalRecord("2026-08-18", "q")])
        let transport = AckingTransport()
        let run = PushRun(source: source, progress: memoryProgress(), sourceId: sourceA,
                          capabilities: PushCapabilities(version: .v1_1, streams: [PushStreams.foodScore, PushStreams.journal]),
                          today: "2026-08-18", timeZone: utc)
        _ = try await PushRunner.drive(run, transport: transport)
        XCTAssertEqual(Set(transport.batches.map { "\($0.stream.wireName)@\($0.deviceId)" }),
                       ["foodScore@food-log", "journal@strap"])
    }

    func testSourceProtocolRejectionIsPermanentAndDatabaseErrorRetryable() async throws {
        let source = FakePushSource()
        source.setAppend(PushStreams.hrSample, "a", [hrRow(1)])
        source.appendFailure = PushProtocolError("too large")
        let transport = AckingTransport()
        var result = try await pushOne(PushStreams.hrSample, "a", source: source, transport: transport, progress: memoryProgress())
        XCTAssertEqual(result.failure?.code, .localData)
        source.mutableFailure = PushProtocolError("too large")
        result = try await pushOne(PushStreams.journal, "a", source: source, transport: transport, progress: memoryProgress())
        XCTAssertEqual(result.failure?.code, .localData)
        source.appendFailure = NSError(domain: "sqlite", code: 5)
        result = try await pushOne(PushStreams.hrSample, "a", source: source, transport: transport, progress: memoryProgress())
        XCTAssertEqual(result.failure?.code, .localDatabase)
        XCTAssertTrue(result.failure!.retryable)
        XCTAssertTrue(transport.batches.isEmpty)
    }

    // MARK: - Devices and capabilities

    func testBoundedDeviceRotationGuaranteesLaterDeviceProgress() async throws {
        let source = FakePushSource()
        for device in ["a", "b", "c"] { source.setAppend(PushStreams.hrSample, device, [hrRow(1)]) }
        let progress = memoryProgress()
        var index = 0
        var seen: [String] = []
        for _ in 0..<3 {
            let transport = AckingTransport()
            let run = PushRun(source: source, progress: progress, sourceId: sourceA,
                              capabilities: PushCapabilities(version: .v1_0, streams: [PushStreams.hrSample]),
                              today: "2026-08-18", timeZone: utc, startDeviceIndex: index, maxDevices: 1)
            let result = try await PushRunner.drive(run, transport: transport)
            seen += transport.batches.map(\.deviceId)
            index = result.nextDeviceIndex
        }
        XCTAssertEqual(seen, ["a", "b", "c"])
        XCTAssertEqual(index, 0)
    }

    func testRememberedDeviceSendsEmptyReplacementAfterItsLastMutableRowIsDeleted() async throws {
        let source = FakePushSource()
        source.setMutable(PushStreams.journal, "gone", [journalRecord("2026-08-10", "coffee")])
        let progress = memoryProgress()
        let caps = PushCapabilities(version: .v1_0, streams: [PushStreams.journal])
        _ = try await PushRunner.drive(PushRun(source: source, progress: progress, sourceId: sourceA, capabilities: caps,
                                               today: "2026-08-18", timeZone: utc), transport: AckingTransport())
        source.mutable = [:]
        let transport = AckingTransport()
        _ = try await PushRunner.drive(PushRun(source: source, progress: progress, sourceId: sourceA, capabilities: caps,
                                               today: "2026-08-18", timeZone: utc), transport: transport)
        XCTAssertEqual(transport.batches.map(\.deviceId), ["gone"])
        XCTAssertEqual(transport.batches.first?.recordCount, 0)
    }

    func testCapabilitiesPreventEveryUnsupportedStreamSnapshotAndPost() async throws {
        let source = FakePushSource()
        source.setAppend(PushStreams.hrSample, "a", [hrRow(1)])
        source.setAppend(PushStreams.battery, "a", [(["ts": 1], ["soc": 50.0, "mv": nil, "charging": nil])])
        source.setMutable(PushStreams.journal, "a", [journalRecord("2026-08-10", "coffee")])
        let transport = AckingTransport()
        let run = PushRun(source: source, progress: memoryProgress(), sourceId: sourceA,
                          capabilities: PushCapabilities(version: .v1_0, streams: [PushStreams.hrSample]),
                          today: "2026-08-18", timeZone: utc)
        _ = try await PushRunner.drive(run, transport: transport)
        XCTAssertEqual(source.appendStreamsRead, ["hrSample"])
        XCTAssertEqual(source.mutableStreamsRead, [])
        XCTAssertEqual(source.discoveryStreams, [PushStreams.hrSample])
        XCTAssertEqual(transport.batches.map(\.stream.wireName), ["hrSample"])
    }

    func testEmptyCapabilitiesAvoidEvenDeviceDiscovery() async throws {
        let source = FakePushSource()
        source.setAppend(PushStreams.hrSample, "a", [hrRow(1)])
        let run = PushRun(source: source, progress: memoryProgress(), sourceId: sourceA,
                          capabilities: PushCapabilities(version: .v1_0, streams: []), today: "2026-08-18", timeZone: utc)
        let result = try await PushRunner.drive(run, transport: AckingTransport())
        XCTAssertNil(source.discoveryStreams)
        XCTAssertEqual(result, PushRunResult())
    }

    func testOneRejectedTableNeverStopsTheOthers() async throws {
        let source = FakePushSource()
        source.setAppend(PushStreams.hrSample, "a", [hrRow(1)])
        source.setMutable(PushStreams.journal, "a", [journalRecord("2026-08-10", "coffee")])
        let transport = FixedTransport { batch in
            batch.stream == PushStreams.hrSample ? .response(status: 422, body: Data())
                : .response(status: 200, body: PushAck.from(batch).encode())
        }
        let run = PushRun(source: source, progress: memoryProgress(), sourceId: sourceA,
                          capabilities: PushCapabilities(version: .v1_0, streams: [PushStreams.hrSample, PushStreams.journal]),
                          today: "2026-08-18", timeZone: utc)
        let result = try await PushRunner.drive(run, transport: transport)
        XCTAssertEqual(result.acceptedBatches, 1)
        XCTAssertEqual(result.rejectedBatches, 1)
    }

    // MARK: - Keyset cursor (from `PushKeysetCursorTest`)

    func testPositionsContinueFromTheSavedCursorAndTheSweepIsSavedWithTheAck() async throws {
        let source = FakePushSource()
        source.setAppend(PushStreams.hrSample, "a", (1...5).map { hrRow(Int64($0) * 100) })
        let progress = memoryProgress()
        try progress.saveProgress(PushStreams.hrSample, deviceId: "a", cursor: PushCursor(rowId: 41, keySha256: validAckSha),
                                  sweep: PushSweep(doneSeq: 0, targetSeq: 5, lastKey: ["ts": 200]))
        let transport = AckingTransport()
        _ = try await pushOne(PushStreams.hrSample, "a", source: source, transport: transport, progress: progress)
        XCTAssertEqual(transport.batches[0].startCursor?.rowId, 41)
        XCTAssertEqual(transport.batches[0].endCursor?.rowId, 44)
        XCTAssertEqual(transport.batches[0].recordCount, 3)
        XCTAssertEqual(progress.cursor(PushStreams.hrSample, deviceId: "a")?.rowId, 44)
        XCTAssertEqual(progress.sweep(PushStreams.hrSample, deviceId: "a"), PushSweep(doneSeq: 0, targetSeq: 5, lastKey: ["ts": 500]))
    }

    func testARejectedBatchKeepsCursorAndSweep() async throws {
        let source = FakePushSource()
        source.setAppend(PushStreams.hrSample, "a", (1...5).map { hrRow(Int64($0) * 100) })
        let progress = memoryProgress()
        let saved = PushSweep(doneSeq: 7, targetSeq: 9, lastKey: ["ts": 300])
        try progress.saveProgress(PushStreams.hrSample, deviceId: "a", cursor: PushCursor(rowId: 41, keySha256: validAckSha), sweep: saved)
        _ = try await pushOne(PushStreams.hrSample, "a", source: source,
                              transport: FixedTransport { _ in .response(status: 500, body: Data()) }, progress: progress)
        XCTAssertEqual(progress.cursor(PushStreams.hrSample, deviceId: "a")?.rowId, 41)
        XCTAssertEqual(progress.sweep(PushStreams.hrSample, deviceId: "a"), saved)
    }

    func testAnEmptyPageSavesTheCompletedSweepAndSendsNothing() async throws {
        let source = FakePushSource()
        source.setAppend(PushStreams.hrSample, "a", (1...3).map { hrRow(Int64($0) * 100) })
        let progress = memoryProgress()
        try progress.saveProgress(PushStreams.hrSample, deviceId: "a", cursor: PushCursor(rowId: 3, keySha256: validAckSha),
                                  sweep: PushSweep(doneSeq: 0, targetSeq: 3, lastKey: ["ts": 300]))
        let transport = AckingTransport()
        let result = try await pushOne(PushStreams.hrSample, "a", source: source, transport: transport, progress: progress)
        XCTAssertEqual(result, .noData)
        XCTAssertTrue(transport.batches.isEmpty)
        XCTAssertEqual(progress.sweep(PushStreams.hrSample, deviceId: "a"), PushSweep(doneSeq: 3, targetSeq: nil, lastKey: nil))
        XCTAssertEqual(progress.cursor(PushStreams.hrSample, deviceId: "a")?.rowId, 3)
    }

    func testASweepTheStoreNoLongerMatchesStartsOver() async throws {
        let source = FakePushSource()
        source.setAppend(PushStreams.hrSample, "a", [hrRow(100)])
        source.sweepValid = false
        let progress = memoryProgress()
        try progress.saveProgress(PushStreams.hrSample, deviceId: "a", cursor: PushCursor(rowId: 41, keySha256: validAckSha),
                                  sweep: PushSweep(doneSeq: 9, targetSeq: nil, lastKey: nil))
        let transport = AckingTransport()
        _ = try await pushOne(PushStreams.hrSample, "a", source: source, transport: transport, progress: progress)
        XCTAssertEqual(source.sweepsAsked.last, .start)
        XCTAssertNil(transport.batches[0].startCursor)
        let expected = try PushProtocol.keyFingerprint(PushStreams.hrSample, deviceId: "a", key: ["ts": 100])
        XCTAssertEqual(progress.cursor(PushStreams.hrSample, deviceId: "a"), PushCursor(rowId: 1, keySha256: expected))
    }

    func testFirstPageIsCappedAndReportsMore() async throws {
        let source = FakePushSource()
        source.setAppend(PushStreams.hrSample, "a", (1...5_001).map { hrRow(Int64($0)) })
        let progress = memoryProgress()
        let run = PushRun(source: source, progress: progress, sourceId: sourceA,
                          capabilities: PushCapabilities(version: .v1_0, streams: [PushStreams.hrSample]),
                          today: "2026-08-18", timeZone: utc)
        let result = try await PushRunner.drive(run, transport: AckingTransport())
        XCTAssertTrue(result.hasMoreAppendRows)
        XCTAssertEqual(result.acceptedRecords, 5_000)
    }
}

final class Box<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}
