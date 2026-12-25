import XCTest
import WhoopStore
@testable import Strand

@MainActor
final class CoachLocalQueryRouterTests: XCTestCase {
    func testRecognisesExplicitMultiYearWeightQuestion() {
        XCTAssertEqual(CoachLocalQueryRouter.metricHistoryRequest(for: "How has my weight changed over 3 years?"),
                       .init(metric: "weight", days: 1_095))
        XCTAssertEqual(CoachLocalQueryRouter.metricHistoryRequest(for: "Wie hat sich mein Gewicht letztes Jahr entwickelt?"),
                       .init(metric: "weight", days: 365))
        XCTAssertEqual(CoachLocalQueryRouter.metricHistoryRequest(for: "Wie war mein Gewicht über die letzten drei Jahre?"),
                       .init(metric: "weight", days: 1_095))
    }

    func testThaiRoutingMatchesFourScopesWithoutDiacriticFolding() {
        XCTAssertEqual(
            CoachLocalQueryRouter.metricHistoryRequest(for: "น้ำหนักของฉันเปลี่ยนแปลงอย่างไรในช่วง 2 ปีย้อนหลัง"),
            .init(metric: "weight", days: 730)
        )
        XCTAssertTrue(CoachLocalQueryRouter.requestsWorkoutHistory(
            for: "ช่วงปีที่ผ่านมาฉันออกกำลังกายกี่ครั้ง"
        ))
        XCTAssertTrue(CoachLocalQueryRouter.requestsDataCatalog(
            for: "ตอนนี้แอปมีข้อมูลอะไรบ้าง"
        ))
        XCTAssertTrue(CoachLocalQueryRouter.requestsPersonalLogs(
            for: "เมื่อวานฉันบันทึกเรื่องกาแฟไว้ไหม"
        ))
        XCTAssertNil(CoachLocalQueryRouter.explicitHistoryDays(for: "วันนี้ควรซ้อมยังไงดี"))
        XCTAssertFalse(CoachLocalQueryRouter.requestsWorkoutHistory(for: "วันนี้ควรซ้อมยังไงดี"))
        XCTAssertFalse(CoachLocalQueryRouter.requestsDataCatalog(for: "วันนี้ควรซ้อมยังไงดี"))
        XCTAssertFalse(CoachLocalQueryRouter.requestsPersonalLogs(for: "เมื่อคืนนอนเป็นยังไงบ้าง"))
    }

    func testCommonThaiWordsDoNotTurnAQuestionAboutTodayIntoHistory() {
        XCTAssertNil(CoachLocalQueryRouter.explicitHistoryDays(for: "วันนี้ควรเปลี่ยนแปลงตารางซ้อมยังไงดี"))
        XCTAssertNil(CoachLocalQueryRouter.explicitHistoryDays(for: "วันนี้มีแนวโน้มจะป่วยไหม"))
        XCTAssertNil(CoachLocalQueryRouter.explicitHistoryDays(for: "ควรเปลี่ยนแปลงตารางซ้อมยังไงดี"))
        XCTAssertNil(CoachLocalQueryRouter.explicitHistoryDays(for: "มีแนวโน้มจะป่วยไหม"))
        XCTAssertEqual(CoachLocalQueryRouter.metricHistoryRequest(for: "แนวโน้มน้ำหนักของฉันเป็นยังไง"),
                       .init(metric: "weight", days: 365))
    }

    func testThaiJournalQuestionsReachTheLogs() {
        XCTAssertTrue(CoachLocalQueryRouter.requestsPersonalLogs(for: "เมื่อวานฉันดื่มเหล้าไหม"))
        XCTAssertTrue(CoachLocalQueryRouter.requestsPersonalLogs(for: "เมื่อวานฉันทำสมาธิหรือเปล่า",
                                                                 knownQuestions: ["meditation", "ทำสมาธิ"]))
        XCTAssertFalse(CoachLocalQueryRouter.requestsPersonalLogs(for: "เมื่อวานฉันทำสมาธิหรือเปล่า",
                                                                  knownQuestions: ["meditation", "ยา"]))
    }

    func testRecognisesGermanLongTermFerritinQuestion() {
        XCTAssertEqual(CoachLocalQueryRouter.metricHistoryRequest(for: "Wie war mein Ferritin Verlauf über die letzten 2 Jahre?"),
                       .init(metric: "ferritin", days: 730))
    }

    func testDoesNotFetchDeepHistoryForAnOrdinaryTrainingQuestion() {
        XCTAssertNil(CoachLocalQueryRouter.metricHistoryRequest(for: "Should I run today?"))
    }

    func testBoundsRequestedHistoryToTenYears() {
        XCTAssertEqual(CoachLocalQueryRouter.metricHistoryRequest(for: "Show my HRV trend over 99 years"),
                       .init(metric: "hrv", days: 3_650))
    }

    func testRecognisesLongHistoryEvenWhenTheMetricNeedsLocalCatalogMatching() {
        XCTAssertEqual(CoachLocalQueryRouter.explicitHistoryDays(for: "How has my vitamin D changed over 2 years?"), 730)
        XCTAssertNil(CoachLocalQueryRouter.metricHistoryRequest(for: "How has my vitamin D changed over 2 years?"))
    }

    func testCatalogAndPersonalLogsRequireExplicitQuestionWording() {
        XCTAssertFalse(CoachLocalQueryRouter.requestsDataCatalog(for: "Should I run today?"))
        XCTAssertTrue(CoachLocalQueryRouter.requestsDataCatalog(for: "Welche Daten habe ich lokal?"))
        XCTAssertTrue(CoachLocalQueryRouter.requestsDataCatalog(for: "How has my vitamin D changed over 2 years?"))

        XCTAssertFalse(CoachLocalQueryRouter.requestsPersonalLogs(for: "Should I run today?"))
        XCTAssertTrue(CoachLocalQueryRouter.requestsPersonalLogs(for: "Was habe ich in meinem Tagebuch notiert?"))
    }

    func testAUserDefinedJournalFieldIsRecognisedOnlyForAnExplicitRecallQuestion() {
        let fields = ["Did you take fish oil?", "CBD oil (mg)"]
        XCTAssertTrue(CoachLocalQueryRouter.requestsPersonalLogs(for: "Did I take fish oil last week?",
                                                                   knownQuestions: fields))
        XCTAssertFalse(CoachLocalQueryRouter.requestsPersonalLogs(for: "Is fish oil useful for recovery?",
                                                                    knownQuestions: fields))
        XCTAssertFalse(CoachLocalQueryRouter.requestsPersonalLogs(for: "Did I run last week?",
                                                                    knownQuestions: fields),
                       "question grammar must never match the 'Did you …' prefix of a journal field")
    }

    func testSensitiveJournalPolicyRecognisesOnlyTheNarrowLocalTerms() {
        XCTAssertTrue(CoachSensitiveJournalPolicy.isSensitive(label: "CBD oil (mg)"))
        XCTAssertTrue(CoachSensitiveJournalPolicy.isSensitive(label: "Did you feel sick or ill?"))
        XCTAssertTrue(CoachSensitiveJournalPolicy.isSensitive(label: "Masturbation"))
        XCTAssertTrue(CoachSensitiveJournalPolicy.isSensitive(label: "Hast du dich in deiner Beziehung belastet gefühlt?"))
        XCTAssertTrue(CoachSensitiveJournalPolicy.isSensitive(label: "Intime Gesundheit"))
        XCTAssertFalse(CoachSensitiveJournalPolicy.isSensitive(label: "Fish oil (mg)"))
        XCTAssertFalse(CoachSensitiveJournalPolicy.isSensitive(label: "Did you take magnesium?"))
    }

    func testLocalPolicyDoesNotOfferLogsForAnOrdinaryQuestionWhileOfferingGrantedCatalogTools() {
        let engine = AICoachEngine(repo: Repository(deviceId: "test-local-policy-\(UUID().uuidString)"))
        engine.toolConsent = ToolConsent(enabled: Set(CoachPurpose.allCases))

        let ordinary = engine.coachTools(for: "Should I run today?")
        XCTAssertTrue(ordinary.contains(.dataCatalog))
        XCTAssertTrue(ordinary.contains(.metricHistory))
        XCTAssertFalse(ordinary.contains(.dataOverview))
        XCTAssertFalse(ordinary.contains(.myLogs))

        let trend = engine.coachTools(for: "How has my weight changed over 3 years?")
        XCTAssertTrue(trend.contains(.dataCatalog))
        XCTAssertTrue(trend.contains(.metricHistory))
        XCTAssertTrue(trend.contains(.sleepDetail))
        XCTAssertTrue(trend.contains(.biometricSummary))
        XCTAssertTrue(trend.contains(.rangeReport))
        XCTAssertFalse(trend.contains(.myLogs))
        XCTAssertFalse(trend.contains(.personalPatterns),
                       "a metric-history question must not be diverted into Lab Book patterns")

        let journal = engine.coachTools(for: "Was habe ich in meinem Tagebuch notiert?")
        XCTAssertTrue(journal.contains(.myLogs))
        XCTAssertTrue(journal.contains(.dataCatalog))
        XCTAssertTrue(journal.contains(.metricHistory))
    }

    func testLongWorkoutQuestionUsesWorkoutStoreInsteadOfLabsOrMetricCatalog() {
        let engine = AICoachEngine(repo: Repository(deviceId: "test-workout-history-\(UUID().uuidString)"))
        engine.toolConsent = ToolConsent(enabled: Set(CoachPurpose.allCases))

        XCTAssertTrue(CoachLocalQueryRouter.requestsWorkoutHistory(
            for: "Welche Trainings habe ich über die letzten drei Jahre gemacht?"
        ))
        let tools = engine.coachTools(for: "Welche Trainings habe ich über die letzten drei Jahre gemacht?")
        XCTAssertEqual(tools, [.recentWorkouts])
        XCTAssertFalse(tools.contains(.myLogs))
        XCTAssertFalse(tools.contains(.personalPatterns))
    }

    func testStrengthProgressUsesDetailedStrengthHistory() {
        let engine = AICoachEngine(repo: Repository(deviceId: "test-strength-history-\(UUID().uuidString)"))
        engine.toolConsent = ToolConsent(enabled: Set(CoachPurpose.allCases))

        let tools = engine.coachTools(for: "Wie entwickelt sich meine Stärke beim Bankdrücken?")
        XCTAssertTrue(tools.contains(.strengthHistory))
        XCTAssertFalse(tools.contains(.recentWorkouts),
                       "exercise-level strength questions need sets, load and reps rather than generic workouts")
    }

    func testSensitiveJournalQuestionGetsOnlyTheDedicatedReader() {
        let engine = AICoachEngine(repo: Repository(deviceId: "test-sensitive-journal-policy-\(UUID().uuidString)"))
        engine.toolConsent = ToolConsent(enabled: Set(CoachPurpose.allCases))

        let sensitive = engine.coachTools(
            for: "Habe ich diese Woche CBD verwendet?",
            journalQuestions: ["CBD oil (mg)", "Did you take fish oil?"]
        )
        XCTAssertTrue(sensitive.contains(.sensitiveLogs))
        XCTAssertFalse(sensitive.contains(.myLogs))

        let ordinary = engine.coachTools(
            for: "Did I take fish oil this week?",
            journalQuestions: ["CBD oil (mg)", "Did you take fish oil?"]
        )
        XCTAssertTrue(ordinary.contains(.myLogs))
        XCTAssertFalse(ordinary.contains(.sensitiveLogs))
    }

    // MARK: - get_data_overview

    /// "What do you know about me?" opens the overview in the smallest preset, while the metric catalog stays
    /// with the long-history grant and an ordinary or topic question opens neither.
    func testWhatDoYouKnowAboutMeOpensTheOverviewInEssentials() {
        let engine = AICoachEngine(repo: Repository(deviceId: "test-overview-policy-\(UUID().uuidString)"))
        engine.toolConsent = ToolConsent(enabled: CoachDataAccessMode.essentials.purposes!)

        let asked = engine.coachTools(for: "What do you know about me?")
        XCTAssertTrue(asked.contains(.dataOverview))
        XCTAssertFalse(asked.contains(.dataCatalog), "the catalog still needs the long-history grant")
        XCTAssertTrue(engine.coachTools(for: "Was weißt du über mich?").contains(.dataOverview))
        XCTAssertFalse(engine.coachTools(for: "Should I run today?").contains(.dataOverview))
        XCTAssertFalse(engine.coachTools(for: "What do you know about HRV?").contains(.dataOverview))
        XCTAssertEqual(CoachTool.dataOverview.purpose, .coreBiometrics)
    }

    func testHistoryWindowToolsAtEssentialsAndDeepInsightsKeepSleepDetail() throws {
        let engine = AICoachEngine(repo: Repository(deviceId: "test-history-sleep-\(UUID().uuidString)"))
        let essentials = try XCTUnwrap(CoachDataAccessMode.essentials.purposes)
        let deepInsights = try XCTUnwrap(CoachDataAccessMode.deepInsights.purposes)

        for days in [7, 14, 90] {
            let routing = CoachQuestionRouting(
                historyDays: days,
                wantsWorkoutHistory: false,
                wantsDataCatalog: false,
                wantsPersonalLogs: false
            )

            engine.toolConsent = ToolConsent(enabled: essentials)
            let essentialTools = engine.coachTools(for: "How was my sleep over \(days) days?", routing: routing)
            XCTAssertFalse(essentialTools.isEmpty, "Essentials \(days)d must not be empty")
            XCTAssertTrue(essentialTools.contains(.sleepDetail), "Essentials \(days)d must keep sleepDetail")
            XCTAssertFalse(essentialTools.contains(.dataCatalog))
            XCTAssertFalse(essentialTools.contains(.metricHistory))

            engine.toolConsent = ToolConsent(enabled: deepInsights)
            let deepTools = engine.coachTools(for: "How was my sleep over \(days) days?", routing: routing)
            XCTAssertFalse(deepTools.isEmpty, "Deep insights \(days)d must not be empty")
            XCTAssertTrue(deepTools.contains(.sleepDetail), "Deep insights \(days)d must keep sleepDetail")
            XCTAssertTrue(deepTools.contains(.dataCatalog))
            XCTAssertTrue(deepTools.contains(.metricHistory))

            if days > 14 {
                XCTAssertEqual(Set(essentialTools), [.biometricSummary, .sleepDetail, .rangeReport])
                XCTAssertEqual(Set(deepTools), [.dataCatalog, .metricHistory, .sleepDetail, .biometricSummary, .rangeReport])
            } else {
                XCTAssertTrue(essentialTools.contains(.recentWorkouts))
                XCTAssertTrue(deepTools.contains(.recentWorkouts))
            }
        }

        let workoutRouting = CoachQuestionRouting(
            historyDays: 90,
            wantsWorkoutHistory: true,
            wantsDataCatalog: false,
            wantsPersonalLogs: false
        )
        engine.toolConsent = ToolConsent(enabled: deepInsights)
        XCTAssertEqual(
            engine.coachTools(for: "Show my workouts over the last 90 days", routing: workoutRouting),
            [.recentWorkouts]
        )
    }

    /// The overview names a purpose that is off without counting anything in it, and carries memory text only
    /// with the memory grant.
    func testOverviewNamesWithheldPurposesAndKeepsMemoryBehindItsGrant() async throws {
        let store = try await WhoopStore.inMemory()
        let repo = Repository(deviceId: "test-overview-run-\(UUID().uuidString)")
        repo.setStoreForTesting(store)
        let engine = AICoachEngine(repo: repo)
        engine.dataConsent = true
        engine.toolConsent = ToolConsent(enabled: [.coreBiometrics])

        let result = await engine.runCoachTool(CoachTool.dataOverview.rawValue, input: [:])
        XCTAssertTrue(result.hasPrefix("WHAT I KNOW ABOUT THE USER"))
        XCTAssertTrue(result.contains("  • Sleep: nothing stored yet"))
        XCTAssertTrue(result.contains("NOT SHARED WITH ME"))
        XCTAssertTrue(result.contains("  • Memory tools (facts the coach saved about the user, past chats)"))
        XCTAssertTrue(result.contains("  • Food (the food log)"))
        XCTAssertFalse(result.contains("MY SAVED MEMORY"))
        XCTAssertFalse(result.contains("Food log:"), "a purpose that is off is named, never counted")
    }
}
