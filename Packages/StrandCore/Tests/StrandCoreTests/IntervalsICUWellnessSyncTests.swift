import XCTest
@testable import StrandCore
import StrandImport
import WhoopStore

/// Wellness up to intervals.icu (docs/fork/intervals-icu/PLAN.md): the settings and their defaults, the day
/// convention, the switches, what is never sent (phone SDNN as `hrv`, the strap's step estimate), the one bulk PUT,
/// the ledger that keeps an automatic run from sending an unchanged day twice, and the error mapping.
final class IntervalsICUWellnessSyncTests: XCTestCase {

    /// A transport that answers from a script and records every request.
    final class FakeTransport: IntervalsICUTransport, @unchecked Sendable {
        private let lock = NSLock()
        private var answers: [Result<IntervalsICUResponse, Error>]
        private(set) var requests: [IntervalsICURequest] = []

        init(_ answers: [Result<IntervalsICUResponse, Error>]) { self.answers = answers }

        func send(_ request: IntervalsICURequest) async throws -> IntervalsICUResponse {
            let answer: Result<IntervalsICUResponse, Error> = lock.withLock {
                requests.append(request)
                return answers.isEmpty ? .success(IntervalsICUResponse(status: 200, body: Data())) : answers.removeFirst()
            }
            return try answer.get()
        }

        var count: Int { lock.withLock { requests.count } }
    }

    private let credentials = IntervalsICUCredentials(athleteID: "i12345", apiKey: "key")
    /// Local noon of 2026-12-18, so "today" and "yesterday" are the same keys in every zone.
    private let now = StoreReader.localDay(fromKey: "2026-12-18")!.addingTimeInterval(12 * 3_600)

    private func reader(_ store: WhoopStore) -> StoreReader {
        StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: ["my-whoop"])
    }

    private func daily(_ day: String, hrv: Double? = nil, rhr: Int? = nil, sleepMin: Double? = nil,
                       recovery: Double? = nil, spo2: Double? = nil, resp: Double? = nil, steps: Int? = nil) -> DailyMetric {
        DailyMetric(day: day, totalSleepMin: sleepMin, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil,
                    disturbances: nil, restingHr: rhr, avgHrv: hrv, recovery: recovery, strain: 14.2, exerciseCount: nil,
                    spo2Pct: spo2, respRateBpm: resp, steps: steps)
    }

    /// Two nights, a step count and a weigh-in on the 17th, a meal on the 17th, and data that must never go.
    private func seededStore() async throws -> WhoopStore {
        let store = try await WhoopStore.inMemory()
        _ = try await store.upsertDailyMetrics([
            daily("2026-12-17", hrv: 47.83, rhr: 53, sleepMin: 431.6, recovery: 64.4, spo2: 96.44, resp: 14.26, steps: 9_120),
            daily("2026-12-18", hrv: 51.2, rhr: 50, sleepMin: 455, recovery: 78, spo2: 97, resp: 13.9, steps: 1_200),
        ], deviceId: "my-whoop")
        _ = try await store.upsertMetricSeries([
            .init(day: "2026-12-17", key: "sleep_performance", value: 81.4),
            .init(day: "2026-12-18", key: "sleep_performance", value: 88),
        ], deviceId: "my-whoop")
        // Apple Health's HRV is SDNN: on a day without strap HRV it must not become `hrv`.
        _ = try await store.upsertMetricSeries([.init(day: "2026-12-16", key: "hrv", value: 61)], deviceId: "apple-health")
        // The strap's motion estimate is not a count.
        _ = try await store.upsertMetricSeries([.init(day: "2026-12-16", key: "steps_est", value: 7_000)],
                                               deviceId: "my-whoop-noop")
        _ = try await store.upsertBodyWeights([
            BodyWeightRow(id: "w1", deviceId: WhoopStore.noopWeightSourceId, day: "2026-12-17", takenAt: 1_000,
                          weightKg: 82.4, source: BodyWeightRow.Source.manual.rawValue),
            BodyWeightRow(id: "w2", deviceId: WhoopStore.noopWeightSourceId, day: "2026-12-18", takenAt: 2_000,
                          weightKg: 82.1, source: BodyWeightRow.Source.manual.rawValue),
        ])
        _ = try await store.upsertMetricSeries([.init(day: "2026-12-17", key: NutritionReads.caloriesKey, value: 2_150.4)],
                                               deviceId: WhoopStore.foodLogSourceId)
        return store
    }

    private func makeSync(_ store: WhoopStore, _ transport: FakeTransport, settings: IntervalsICUSettings = .init(),
                      credentials: IntervalsICUCredentials? = nil) -> IntervalsICUSync {
        IntervalsICUSync(transport: transport, credentials: credentials ?? self.credentials, reader: reader(store),
                         settings: settings, stepsSource: .automatic, clock: { [now] in now })
    }

    // MARK: - Settings and status

    func testSettingsDefaultsAndLenientDecoding() throws {
        let fresh = IntervalsICUSettings()
        for direction in IntervalsICUDirection.allCases {
            XCTAssertTrue(fresh.isEnabled(direction))
            XCTAssertEqual(fresh.mode(direction), .onButton)
        }
        XCTAssertEqual(fresh.wellnessFieldsOn, [.hrv, .restingHR, .sleepSecs, .sleepScore, .avgSleepingHR, .spO2,
                                                .respiration, .weight, .steps])
        // An older copy with one switch and an unknown key keeps every other default.
        let old = try XCTUnwrap(IntervalsICUSettings.decode(Data(
            #"{"athleteID":"i7","modes":{"wellness":"automatic","bogus":"x"},"wellnessFields":{"readiness":true}}"#.utf8)))
        XCTAssertEqual(old.mode(.wellness), .automatic)
        XCTAssertEqual(old.mode(.upload), .onButton)
        XCTAssertTrue(old.isOn(.readiness))
        XCTAssertFalse(old.isOn(.kcalConsumed))
        XCTAssertNil(old.normalized.modes["bogus"])
        XCTAssertEqual(IntervalsICUSettings.decode(old.encoded), old.normalized)
    }

    func testStatusKeepsTheStartOfAFailingStretchAndClearsOnSuccess() {
        var status = IntervalsICUStatus()
        status.recordFailure(.wellness, error: .network, now: 100)
        status.recordFailure(.wellness, error: .rateLimited, now: 200)
        XCTAssertEqual(status.wellness.failingSince, 100)
        XCTAssertEqual(status.wellness.lastError, "rateLimited")
        XCTAssertFalse(status.needsInbox(.wellness, now: 100 + 3 * 86_400 - 1))
        XCTAssertTrue(status.needsInbox(.wellness, now: 100 + 3 * 86_400))
        status.recordSuccess(.wellness, count: 2, now: 300)
        XCTAssertEqual(status.wellness, IntervalsICUDirectionStatus(lastSuccessAt: 300, lastSentAt: 300,
                                                                    lastAttemptAt: 300, lastError: nil,
                                                                    failingSince: nil, lastCount: 2))
        XCTAssertEqual(status.upload, IntervalsICUDirectionStatus())
        XCTAssertEqual(IntervalsICUStatus.decode(status.encoded), status)
    }

    // MARK: - The day convention and the switches (pure)

    func testWholeDayTotalsWaitForTheDayToEnd() {
        let values = IntervalsICUWellnessBuilder.DayValues(hrvRMSSD: 48, restingHR: 52, asleepMinutes: 430,
                                                           weighInKg: 82, steps: 9_000, kcalEaten: 2_000)
        let fields = Set(IntervalsICUWellnessField.allCases)
        let today = IntervalsICUWellnessBuilder.record(day: "2026-12-18", today: "2026-12-18", values: values, fields: fields)
        XCTAssertEqual(today.presentFields, [.hrv, .restingHR, .sleepSecs])
        let yesterday = IntervalsICUWellnessBuilder.record(day: "2026-12-17", today: "2026-12-18", values: values, fields: fields)
        XCTAssertEqual(yesterday.presentFields, [.hrv, .restingHR, .sleepSecs, .weight, .steps, .kcalConsumed])
    }

    func testSwitchesRoundingAndImplausibleValues() {
        let values = IntervalsICUWellnessBuilder.DayValues(hrvRMSSD: 47.83, restingHR: 52.6, asleepMinutes: 431.6,
                                                           sleepScore: 81.4, spO2: 101, respiration: 14.26,
                                                           weighInKg: 82.456, recovery: 64.4)
        var settings = IntervalsICUSettings()
        settings.setOn(false, .restingHR)
        let off = IntervalsICUWellnessBuilder.record(day: "2026-12-17", today: "2026-12-18", values: values,
                                                     fields: Set(settings.wellnessFieldsOn))
        XCTAssertEqual(off, IntervalsICUWellness(id: "2026-12-17", hrv: 47.8, sleepSecs: 25_896, sleepScore: 81,
                                                 respiration: 14.3, weight: 82.46))
        settings.setOn(true, .readiness)
        let on = IntervalsICUWellnessBuilder.record(day: "2026-12-17", today: "2026-12-18", values: values,
                                                    fields: Set(settings.wellnessFieldsOn))
        XCTAssertEqual(on.readiness, 64)
    }

    func testRecentDaysEndWithToday() {
        XCTAssertEqual(IntervalsICUWellnessBuilder.recentDays(count: 3, today: "2027-01-01"),
                       ["2026-12-30", "2026-12-31", "2027-01-01"])
        XCTAssertEqual(IntervalsICUWellnessBuilder.recentDays(count: 0, today: "2027-01-01"), [])
    }

    // MARK: - Reading the store

    func testBuilderReadsForgeValuesAndNeverSendsSDNNOrAnEstimate() async throws {
        let store = try await seededStore()
        var settings = IntervalsICUSettings()
        settings.setOn(true, .readiness)
        settings.setOn(true, .kcalConsumed)
        let builder = IntervalsICUWellnessBuilder(reader: reader(store), stepsSource: .automatic)
        let records = await builder.records(days: ["2026-12-16", "2026-12-17", "2026-12-18"], today: "2026-12-18",
                                            settings: settings)
        XCTAssertEqual(records, [
            IntervalsICUWellness(id: "2026-12-17", hrv: 47.8, restingHR: 53, sleepSecs: 25_896, sleepScore: 81,
                                 spO2: 96.4, respiration: 14.3, weight: 82.4, steps: 9_120, readiness: 64,
                                 kcalConsumed: 2_150),
            IntervalsICUWellness(id: "2026-12-18", hrv: 51.2, restingHR: 50, sleepSecs: 27_300, sleepScore: 88,
                                 spO2: 97, respiration: 13.9, readiness: 78),
        ])
    }

    // MARK: - Sending

    func testSendWellnessIsOneBulkPutAndWritesTheLedger() async throws {
        let store = try await seededStore()
        let transport = FakeTransport([])
        let sync = makeSync(store, transport)
        let result = try await sync.sendWellness(days: ["2026-12-16", "2026-12-17", "2026-12-18"])
        XCTAssertEqual(result, .init(sentDays: ["2026-12-17", "2026-12-18"], unchangedDays: [], emptyDays: ["2026-12-16"]))
        XCTAssertEqual(transport.count, 1)
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.method, .put)
        XCTAssertEqual(request.path, "/api/v1/athlete/i12345/wellness-bulk")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.body)) as? [[String: Any]])
        XCTAssertEqual(body.map { $0["id"] as? String }, ["2026-12-17", "2026-12-18"])
        XCTAssertNil(body[0]["readiness"])

        let ledger = await sync.wellnessLedger()
        XCTAssertEqual(ledger.map(\.localKey), ["2026-12-18", "2026-12-17"])
        XCTAssertEqual(ledger.first?.updatedAt, Int(now.timeIntervalSince1970))
        XCTAssertEqual(IntervalsICUWellnessLedger.fields(fromPayloadHash: ledger.first?.payloadHash),
                       [.hrv, .restingHR, .sleepSecs, .sleepScore, .spO2, .respiration])
        let status = await sync.status
        XCTAssertEqual(status.wellness.lastCount, 2)
        XCTAssertNil(status.wellness.lastError)
    }

    func testAutomaticRunSkipsUnchangedDaysAndRunsOnlyWhenChosen() async throws {
        let store = try await seededStore()
        let transport = FakeTransport([])
        // Button mode (the default): the morning run does nothing.
        let none = try await makeSync(store, transport).automaticMorningRun(now: now)
        XCTAssertNil(none)
        XCTAssertEqual(transport.count, 0)

        var automatic = IntervalsICUSettings()
        automatic.setMode(.automatic, .wellness)
        let first = try await makeSync(store, transport, settings: automatic).automaticMorningRun(now: now)
        XCTAssertEqual(first?.sentDays, ["2026-12-17", "2026-12-18"])
        let second = try await makeSync(store, transport, settings: automatic).automaticMorningRun(now: now)
        XCTAssertEqual(second, .init(sentDays: [], unchangedDays: ["2026-12-17", "2026-12-18"], emptyDays: []))
        XCTAssertEqual(transport.count, 1)

        // A changed day goes again, the unchanged one does not.
        _ = try await store.upsertMetricSeries([.init(day: "2026-12-18", key: "sleep_performance", value: 90)],
                                               deviceId: "my-whoop")
        let third = try await makeSync(store, transport, settings: automatic).automaticMorningRun(now: now)
        XCTAssertEqual(third?.sentDays, ["2026-12-18"])
        XCTAssertEqual(third?.unchangedDays, ["2026-12-17"])

        // A button press sends what it previewed even when unchanged.
        let manual = try await makeSync(store, transport).sendWellness(days: ["2026-12-17"])
        XCTAssertEqual(manual.sentDays, ["2026-12-17"])
        XCTAssertEqual(transport.count, 3)

        // Switched off: nothing.
        automatic.setEnabled(false, .wellness)
        let off = try await makeSync(store, transport, settings: automatic).automaticMorningRun(now: now)
        XCTAssertNil(off)
    }

    func testPreviewListsExactlyWhatWouldGo() async throws {
        let store = try await seededStore()
        let preview = await makeSync(store, FakeTransport([])).previewWellness(days: ["2026-12-17"], pounds: false)
        XCTAssertEqual(preview.count, 1)
        XCTAssertEqual(preview[0].items.map(\.key),
                       ["hrv", "restingHR", "sleepSecs", "sleepScore", "spO2", "respiration", "weight", "steps"])
        XCTAssertEqual(preview[0].items.map(\.value),
                       ["47.8 ms", "53 bpm", "7 h 11", "81", "96.4 %", "14.3 /min", "82.4 kg", "9120"])
        XCTAssertEqual(IntervalsICUWellnessPreview.text(.weight, 82.4, pounds: true), "181.7 lb")
    }

    // MARK: - Errors

    func testErrorMappingAndStatusWithoutRetrying() async throws {
        let store = try await seededStore()
        let cases: [(Result<IntervalsICUResponse, Error>, IntervalsICUError)] = [
            (.success(.init(status: 401, body: Data())), .unauthorized),
            (.success(.init(status: 403, body: Data())), .unauthorized),
            (.success(.init(status: 429, body: Data())), .rateLimited),
            (.success(.init(status: 500, body: Data())), .server),
            (.failure(URLError(.notConnectedToInternet)), .network),
        ]
        for (answer, expected) in cases {
            let transport = FakeTransport([answer])
            let sync = makeSync(store, transport)
            do {
                _ = try await sync.sendWellness(days: ["2026-12-17"])
                XCTFail("expected \(expected)")
            } catch let error as IntervalsICUError {
                XCTAssertEqual(error, expected)
            }
            // Sent once: a 429 is not retried in a loop.
            XCTAssertEqual(transport.count, 1)
            let status = await sync.status
            XCTAssertEqual(status.wellness.lastError, expected.rawValue)
            XCTAssertNil(status.wellness.lastSuccessAt)
        }
        // A failed send leaves no ledger row, so the day goes on the next run.
        let ledger = try await store.intervalsICULinks(kind: .wellness)
        XCTAssertEqual(ledger, [])
    }

    func testNoCredentialsMeansNoRequest() async throws {
        let store = try await seededStore()
        let transport = FakeTransport([])
        let sync = IntervalsICUSync(transport: transport, credentials: IntervalsICUCredentials(athleteID: "i1", apiKey: " "),
                                    reader: reader(store), settings: .init(), clock: { [now] in now })
        do {
            _ = try await sync.sendWellness(days: ["2026-12-17"])
            XCTFail("expected notConnected")
        } catch let error as IntervalsICUError {
            XCTAssertEqual(error, .notConnected)
        }
        do {
            _ = try await sync.testConnection()
            XCTFail("expected notConnected")
        } catch let error as IntervalsICUError {
            XCTAssertEqual(error, .notConnected)
        }
        XCTAssertEqual(transport.count, 0)
    }

    func testConnectionNamesTheAthlete() async throws {
        let store = try await WhoopStore.inMemory()
        let profile = Data(#"{"athlete":{"id":"i12345","name":"Sam Rider"}}"#.utf8)
        let transport = FakeTransport([.success(.init(status: 200, body: profile))])
        let athlete = try await makeSync(store, transport).testConnection()
        XCTAssertEqual(athlete.name, "Sam Rider")
        XCTAssertEqual(transport.requests.first?.path, "/api/v1/athlete/i12345/profile")
    }

    func testTransportStaysOnIntervalsICU() {
        let url = IntervalsICUURLSessionTransport.url(for: IntervalsICURequest(
            method: .get, path: "/api/v1/athlete/i1/activities", query: ["oldest": "2026-12-01", "limit": "5"]))
        XCTAssertEqual(url?.absoluteString, "https://intervals.icu/api/v1/athlete/i1/activities?limit=5&oldest=2026-12-01")
        XCTAssertNil(IntervalsICUURLSessionTransport.url(for: IntervalsICURequest(method: .get, path: "//evil.example/x")))
        XCTAssertNil(IntervalsICUURLSessionTransport.url(for: IntervalsICURequest(method: .get, path: "/api/v1/../x")))
    }
}
