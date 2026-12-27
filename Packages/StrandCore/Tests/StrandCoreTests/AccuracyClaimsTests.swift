import XCTest
import StrandAnalytics
@testable import StrandCore

/// "How accurate is Forge?": the table both phones show. Its figures are pinned to the measurements written down in
/// the repository (see `AccuracyClaims`), so a changed figure has to change here on purpose, with its source.
final class AccuracyClaimsTests: XCTestCase {
    typealias F = AccuracyClaims.Figures

    func testTheSectionsKeepTheirOrderAndEveryClaimHasOne() {
        XCTAssertEqual(AccuracyClaims.Section.allCases, [.sleep, .heart, .unknowns, .yourData])
        let partitioned = AccuracyClaims.Section.allCases.flatMap(AccuracyClaims.claims(in:))
        XCTAssertEqual(partitioned, AccuracyClaims.Claim.allCases, "every claim in exactly one section, in page order")
        for section in AccuracyClaims.Section.allCases {
            XCTAssertFalse(AccuracyClaims.claims(in: section).isEmpty, "\(section) is empty")
        }
    }

    func testEverySleepFigureNamesTheLabSetItRestsOn() {
        for claim in AccuracyClaims.claims(in: .sleep) {
            XCTAssertFalse(claim.datasets.isEmpty, "\(claim) has a figure but no lab set")
        }
        // A heart figure has no lab check here; it must not borrow one.
        for claim in AccuracyClaims.claims(in: .heart) + AccuracyClaims.claims(in: .yourData) {
            XCTAssertTrue(claim.datasets.isEmpty, "\(claim) names a lab set it was not measured on")
        }
        XCTAssertEqual(AccuracyClaims.Claim.deepSleep.datasets, [.sleepAccel])
        XCTAssertEqual(AccuracyClaims.Claim.remSleep.datasets, [.wearanize])
        XCTAssertEqual(AccuracyClaims.Claim.awakeInNight.datasets, [.wearanize])
        XCTAssertEqual(AccuracyClaims.Claim.sleepStart.datasets, [.sleepAccel, .wearanize])
    }

    func testTheLabSetsKeepTheirWrittenSize() {
        XCTAssertEqual(AccuracyClaims.Dataset.sleepAccel.nights, 31)
        XCTAssertEqual(AccuracyClaims.Dataset.sleepAccel.people, 31)
        XCTAssertEqual(AccuracyClaims.Dataset.wearanize.nights, 88)
        XCTAssertNil(AccuracyClaims.Dataset.wearanize.people, "only nights are written down for Wearanize+")
        XCTAssertTrue(AccuracyClaims.Dataset.wearanize.beatToBeat)
        XCTAssertFalse(AccuracyClaims.Dataset.sleepAccel.beatToBeat)
    }

    /// The figures as `docs/fork/decisions.md` (2026-11-27, 2026-12-17) and `Tools/SleepPSG/README.md` record them.
    func testTheFiguresAreTheWrittenOnes() {
        XCTAssertEqual(F.onsetEarlyMedianMinutes, 9)
        XCTAssertEqual(F.wakeUpMedianMinutesOff, 0)
        XCTAssertEqual(F.sleepOvercountMinutes, [.sleepAccel: 22, .wearanize: 8.2])
        XCTAssertEqual(F.sleepTimeNightErrorMinutes, 25.1)
        XCTAssertEqual(F.awakeShareNightErrorPoints, 5.3)
        XCTAssertEqual(F.deepShareForge, 15.16)
        XCTAssertEqual(F.deepShareLab, 14.76)
        XCTAssertEqual(F.deepShareNightErrorPoints, 7.99)
        XCTAssertEqual(F.remExtraPoints, 6.0)
        XCTAssertEqual(F.restingWindowMinutes, 5)
        XCTAssertEqual(F.beatJumpFraction, HRVAnalyzer.ectopicThreshold)
    }

    /// The deep sleep sentence says "as much as the lab": that holds only while both shares round alike.
    func testDeepSleepReadsAsMuchAsTheLabOnlyWhileTheSharesRoundAlike() {
        XCTAssertEqual(F.deepShareForge.rounded(), F.deepShareLab.rounded())
    }

    func testOnlyTheOpenSourceRowLinksAndItLinksTheProjectHome() {
        XCTAssertEqual(AccuracyClaims.Claim.allCases.filter { $0.link != nil }, [.openSource])
        XCTAssertTrue(Acknowledgements.attributionURL.hasPrefix(AccuracyClaims.sourceURL + "/"),
                      "the source link and the credits name one repository")
    }
}
