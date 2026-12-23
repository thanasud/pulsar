import XCTest
@testable import Strand
import WhoopStore

private final class SleepRefreshStubURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let body = Data(#"{"choices":[{"message":{"content":"ok"}}]}"#.utf8)
        let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

/// The sleep detail the coach could not see (#1817), and the normalisation that stops it reading
/// nonsense. Twin of the Kotlin `AiCoachContextTest` cases; the formatters are pure, so this runs
/// headlessly with no repo reads.
@MainActor
final class AICoachSleepContextTests: XCTestCase {

    private func engine() -> AICoachEngine {
        AICoachEngine(repo: Repository(deviceId: "test-aicoach-sleep"))
    }

    private func day(deep: Double? = nil, rem: Double? = nil,
                     light: Double? = nil, efficiency: Double? = nil) -> DailyMetric {
        DailyMetric(day: "2026-06-01", totalSleepMin: 450, efficiency: efficiency,
                    deepMin: deep, remMin: rem, lightMin: light, disturbances: nil,
                    restingHr: 52, avgHrv: 65, recovery: 67, strain: 12.3, exerciseCount: nil)
    }

    /// `rest 7.5h` used to be every word the coach got about a night.
    func testStagesReachTheContextLine() {
        let line = engine().dayLine(day(deep: 84, rem: 114, light: 252, efficiency: 0.94))
        XCTAssertTrue(line.contains("deep 1.4h"), line)
        XCTAssertTrue(line.contains("REM 1.9h"), line)
        XCTAssertTrue(line.contains("light 4.2h"), line)
        XCTAssertTrue(line.contains("eff 94%"), line)
    }

    /// A night with no staging says so rather than the field vanishing, so the model cannot read a
    /// missing stage as a zero.
    func testUnstagedNightReportsDashesNotSilence() {
        let line = engine().dayLine(day())
        XCTAssertTrue(line.contains("deep —"), line)
        XCTAssertTrue(line.contains("REM —"), line)
        XCTAssertTrue(line.contains("light —"), line)
        XCTAssertTrue(line.contains("eff —"), line)
    }

    /// Efficiency arrives as a PERCENTAGE on some import paths, which `SleepView` and `StagesCard`
    /// each guard against inline. Without the same guard a bare `* 100` sends "eff 9400%".
    func testEfficiencyStoredAsPercentageIsNotMultipliedAgain() {
        let e = engine()
        XCTAssertEqual(e.efficiencyPercentOrDash(0.94), "94%")
        XCTAssertEqual(e.efficiencyPercentOrDash(94.0), "94%")
        XCTAssertEqual(e.efficiencyPercentOrDash(nil), "—")
        XCTAssertEqual(e.efficiencyPercentOrDash(0), "—")
        // Above a fraction but below the percentage split: not a value this can honestly render.
        XCTAssertEqual(e.efficiencyPercentOrDash(1.2), "—")
        XCTAssertEqual(AICoachEngine.formatEfficiencyPercentOrDash(0.96), "96%")
        XCTAssertEqual(AICoachEngine.formatEfficiencyPercentOrDash(96.0), "96%")
    }

    func testSendRefreshesUnloadedRepoOnlyWhenDataConsentIsOn() async throws {
        let defaults = UserDefaults.standard
        let consentKey = "ai.dataConsent"
        let providerKey = "ai.provider"
        let modelKey = "ai.model"
        let savedEnabled = defaults.object(forKey: CoachFeaturePrefs.enabledKey)
        let savedConsent = defaults.object(forKey: consentKey)
        let savedProvider = defaults.object(forKey: providerKey)
        let savedModel = defaults.object(forKey: modelKey)
        let savedBaseURL = defaults.object(forKey: AIProvider.customBaseURLKey)
        defaults.set(true, forKey: CoachFeaturePrefs.enabledKey)
        defer {
            func restore(_ value: Any?, key: String) {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
            restore(savedEnabled, key: CoachFeaturePrefs.enabledKey)
            restore(savedConsent, key: consentKey)
            restore(savedProvider, key: providerKey)
            restore(savedModel, key: modelKey)
            restore(savedBaseURL, key: AIProvider.customBaseURLKey)
        }

        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyy-MM-dd"
        let todayStr = fmt.string(from: Date())

        let store = try await WhoopStore.inMemory()
        _ = try await store.upsertDailyMetrics([
            DailyMetric(day: todayStr, totalSleepMin: 450, efficiency: 0.94, deepMin: 84,
                        remMin: 114, lightMin: 252, disturbances: nil, restingHr: 52,
                        avgHrv: 65, recovery: 67, strain: 12.3, exerciseCount: nil)
        ], deviceId: "my-whoop")

        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [SleepRefreshStubURLProtocol.self]
        let session = URLSession(configuration: cfg)

        let noConsentRepo = Repository(deviceId: "my-whoop")
        noConsentRepo.setStoreForTesting(store)
        let noConsentEngine = AICoachEngine(repo: noConsentRepo, session: session)
        noConsentEngine.provider = .custom
        noConsentEngine.model = "test-model"
        noConsentEngine.customBaseURL = "https://example.invalid/v1"
        noConsentEngine.dataConsent = false
        noConsentEngine.newPrivateConversation() // never saved, so later suites start without this chat
        await noConsentEngine.send("How did I sleep?")
        XCTAssertFalse(noConsentRepo.loaded)
        XCTAssertTrue(noConsentRepo.days.isEmpty)

        let repo = Repository(deviceId: "my-whoop")
        repo.setStoreForTesting(store)
        let engine = AICoachEngine(repo: repo, session: session)
        engine.provider = .custom
        engine.model = "test-model"
        engine.customBaseURL = "https://example.invalid/v1"
        engine.dataConsent = true
        engine.newPrivateConversation()
        await engine.send("How did I sleep?")
        XCTAssertTrue(repo.loaded)
        XCTAssertEqual(repo.days.count, 1)
    }
}
