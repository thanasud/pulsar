import Foundation
import XCTest
import StrandCore
import StrandTraining
import WhoopStore
@testable import NoopCore

/// What the shared coach may read and what Android hands it: series the app writes from the wearer's own logs
/// follow the Logs grant on every path, the non-tool context opens the inventory only for a question about the
/// coach's knowledge, joint-pain reports reach the coach, and the host settings survive a fresh-data turn.
@MainActor
final class CoachGrantsAndHostTests: XCTestCase {
    private let settings = CoreGoals.Settings(profileSex: "male", lastSync: nil, agelessEnabled: false,
                                              dismissedWorkoutSpans: [])

    private func engine(now: Date, logSeries: Bool) async throws -> (AICoachEngine, StoreReader) {
        CoreCoach.resetForTesting()
        let store = try await WhoopStore.inMemory()
        let reader = StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: [])
        if logSeries {
            let days = (0..<5).map { StoreReader.localDayKey(now.addingTimeInterval(-Double($0) * 86_400)) }
            for day in days {
                // The mood check-in as the journal mirrors it, and the hydration log, both into metricSeries.
                _ = try await store.upsertMetricSeries([MetricPoint(day: day, key: JournalAdoption.moodKey, value: 4)],
                                                       deviceId: JournalAdoption.moodSource)
                _ = try await store.upsertMetricSeries([MetricPoint(day: day, key: HydrationRead.manualKey, value: 2_000)],
                                                       deviceId: HydrationRead.sourceId)
            }
        }
        return (await CoreCoach.engineForTesting(reader: reader, settings: settings, op: "coach.send", now: now), reader)
    }

    // MARK: - App-written log series follow the Logs grant

    func testLogSeriesAreNotCountedOrReadWithoutTheLogsGrant() async throws {
        let now = Date()
        let (engine, _) = try await engine(now: now, logSeries: true)
        let previous = (engine.dataConsent, engine.toolConsent)
        defer { engine.dataConsent = previous.0; engine.toolConsent = previous.1; CoreCoach.resetForTesting() }
        engine.dataConsent = true
        engine.toolConsent = ToolConsent(enabled: [.coreBiometrics, .longHistory])

        let overview = await engine.dataOverviewTool(now: now)
        XCTAssertTrue(overview.contains("  • Logging (journal, caffeine, hydration, mood and Lab Book)"), overview)
        XCTAssertFalse(overview.contains("Stored measurement series"), "mood and hydration are logs, not imports: \(overview)")
        XCTAssertFalse(overview.contains("Another local import"), overview)

        let catalog = await engine.dataCatalogTool()
        XCTAssertFalse(catalog.contains("• mood:"), catalog)
        XCTAssertFalse(catalog.contains("• \(HydrationRead.manualKey):"), catalog)

        let history = await engine.metricHistoryTool(metric: "mood", days: 30, source: nil)
        XCTAssertFalse(history.hasPrefix("LOCAL METRIC HISTORY"), history)
    }

    func testLogSeriesAreNamedAsTheWearersOwnLogsWithTheLogsGrant() async throws {
        let now = Date()
        let (engine, _) = try await engine(now: now, logSeries: true)
        let previous = (engine.dataConsent, engine.toolConsent)
        defer { engine.dataConsent = previous.0; engine.toolConsent = previous.1; CoreCoach.resetForTesting() }
        engine.dataConsent = true
        engine.toolConsent = ToolConsent(enabled: [.coreBiometrics, .longHistory, .logs])

        let overview = await engine.dataOverviewTool(now: now)
        XCTAssertFalse(overview.contains("Another local import"), overview)
        XCTAssertTrue(overview.contains("Stored measurement series from Mood check-ins logged in Pulsar"), overview)
        let catalog = await engine.dataCatalogTool()
        XCTAssertTrue(catalog.contains("• mood:"), catalog)
    }

    func testOneResolverMapsEverySourceToItsPurpose() {
        let off = CoachLocalSourceAccess(includesLogs: false, includesFood: false)
        let on = CoachLocalSourceAccess(includesLogs: true, includesFood: true)
        for source in [WhoopStore.labBookSourceId, JournalAdoption.moodSource, JournalAdoption.doseSource,
                       HydrationRead.sourceId, WhoopStore.foodLogSourceId, NutritionReads.manualIntakeSource,
                       NutritionReads.csvIntakeSource] {
            XCTAssertFalse(off.permits(source), source)
            XCTAssertTrue(on.permits(source), source)
        }
        XCTAssertTrue(off.permits(MetricResolver.appleHealthSource))
        XCTAssertTrue(off.permits("oura-import"))
        let logsOnly = CoachLocalSourceAccess(ToolConsent(enabled: [.logs]))
        XCTAssertTrue(logsOnly.permits(JournalAdoption.moodSource))
        XCTAssertFalse(logsOnly.permits(WhoopStore.foodLogSourceId))
    }

    // MARK: - The non-tool context's inventory

    func testOnlyAQuestionAboutTheCoachsKnowledgeOpensTheInventory() {
        for question in ["Which metrics should I watch?", "What data matters most for recovery?",
                         "Welche Werte sind wichtig?", "What do you know about melatonin?"] {
            XCTAssertFalse(CoachLocalQueryRouter.injectsDataOverview(for: question), question)
        }
        for question in ["What do you know about me?", "Welche Daten hast du?", "Was weißt du über mich?"] {
            XCTAssertTrue(CoachLocalQueryRouter.injectsDataOverview(for: question), question)
        }
    }

    // MARK: - Joint pain reaches the coach on Android

    func testAJointPainReportIsKeptWhereTheSharedCoachReadsIt() async throws {
        let defaults = UserDefaults.standard
        let previous = defaults.string(forKey: ExerciseSwap.settingsKey)
        defer { defaults.set(previous, forKey: ExerciseSwap.settingsKey) }
        defaults.removeObject(forKey: ExerciseSwap.settingsKey)
        let store = try await WhoopStore.inMemory()

        let first = await CoreJointPain.report(store: store, exerciseId: "bench_press", reports: nil, equipment: [],
                                               today: "2026-12-08")
        XCTAssertEqual(ExerciseSwap.decode(defaults.string(forKey: ExerciseSwap.settingsKey)).map(\.exerciseId),
                       ["bench_press"])
        // Android's own copy is the one it passes: the core adopts it, then adds the new report.
        let androidCopy = ExerciseSwap.encode([.init(exerciseId: "back_squat", day: "2026-12-01")])
        _ = await CoreJointPain.report(store: store, exerciseId: "deadlift", reports: androidCopy, equipment: [],
                                       today: "2026-12-08")
        XCTAssertEqual(ExerciseSwap.decode(defaults.string(forKey: ExerciseSwap.settingsKey)).map(\.exerciseId),
                       ["back_squat", "deadlift"])
        XCTAssertEqual(ExerciseSwap.decode(first.reports).map(\.exerciseId), ["bench_press"])
    }

    func testStoredAndroidReportsReachTheCoachWhenItIsConfigured() async throws {
        let defaults = UserDefaults.standard
        let previous = defaults.string(forKey: ExerciseSwap.settingsKey)
        defer { defaults.set(previous, forKey: ExerciseSwap.settingsKey); CoreCoach.resetForTesting() }
        defaults.removeObject(forKey: ExerciseSwap.settingsKey)
        CoreCoach.resetForTesting()
        let store = try await WhoopStore.inMemory()
        let reader = StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: [])
        let stored = ExerciseSwap.encode([.init(exerciseId: "back_squat", day: "2026-12-01")])

        _ = await CoreCoach.run("coach.configure", args: ["jointPainReports": stored], reader: reader)
        XCTAssertEqual(ExerciseSwap.decode(defaults.string(forKey: ExerciseSwap.settingsKey)).map(\.exerciseId),
                       ["back_squat"])
    }

    // MARK: - Host settings survive a fresh-data turn

    func testHostSettingsFromConfigureSurviveAFreshDataTurn() async throws {
        defer { CoreCoach.resetForTesting() }
        CoreCoach.resetForTesting()
        let store = try await WhoopStore.inMemory()
        let reader = StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: [])

        _ = await CoreCoach.run("coach.configure", args: ["stressPersonalBaseline": true, "sex": "female",
                                                          "hydrationEnabled": true], reader: reader)
        // Kotlin sends a turn with only its text; an empty one starts nothing but reads the days again first.
        _ = await CoreCoach.run("coach.send", args: ["text": ""], reader: reader)
        var held = try XCTUnwrap(CoreCoach.engineSettingsForTesting)
        XCTAssertTrue(held.stressPersonalBaseline, "the wearer's stress lens is kept across the reload")
        XCTAssertEqual(held.profileSex, "female")
        XCTAssertTrue(held.hydrationEnabled)

        // A later configure that switches the lens off wins at the next fresh turn.
        _ = await CoreCoach.run("coach.configure", args: ["stressPersonalBaseline": false], reader: reader)
        _ = await CoreCoach.run("coach.send", args: ["text": ""], reader: reader)
        held = try XCTUnwrap(CoreCoach.engineSettingsForTesting)
        XCTAssertFalse(held.stressPersonalBaseline)
        XCTAssertEqual(held.profileSex, "female", "a configure that does not name a setting keeps it")
    }
}
