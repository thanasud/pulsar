import XCTest
@testable import StrandAnalytics

/// #1706. The values here are the ones from the field log that produced the issue: an arm sent
/// 2026-08-26 06:30 against a readback claiming 2045-06-10, on a phone with a 4.0 and a 5.0 registered.
/// Twin of Kotlin `AlarmReadbackTest`.
final class AlarmReadbackTests: XCTestCase {

    private let sent = 1_787_682_600      // 2026-08-26 06:30 +12:00
    private let reported = 2_380_672_980  // 2045-06-10 14:03 +12:00, what the strap reported back

    func testSameStrapAndAgreeing() {
        XCTAssertEqual(AlarmReadback.verdict(sentEpoch: sent, reportedEpoch: sent + 5,
                                             sentDeviceId: "whoop-a", reportedDeviceId: "whoop-a"), .matches)
    }

    func testSameStrapAtTheToleranceBoundary() {
        XCTAssertEqual(AlarmReadback.verdict(sentEpoch: sent, reportedEpoch: sent + 120,
                                             sentDeviceId: "whoop-a", reportedDeviceId: "whoop-a"), .matches)
        XCTAssertEqual(AlarmReadback.verdict(sentEpoch: sent, reportedEpoch: sent + 121,
                                             sentDeviceId: "whoop-a", reportedDeviceId: "whoop-a"), .mismatch)
    }

    func testSameStrapAndDisagreeingIsTheOnlyRealRefusal() {
        let v = AlarmReadback.verdict(sentEpoch: sent, reportedEpoch: reported,
                                      sentDeviceId: "whoop-a", reportedDeviceId: "whoop-a")
        XCTAssertEqual(v, .mismatch)
        XCTAssertTrue(AlarmReadback.countsAsRejection(v))
    }

    /// The field case: the readback can only come from the 4.0, the arm went to the active 5.0.
    func testCrossStrapIsNotJudged() {
        let v = AlarmReadback.verdict(sentEpoch: sent, reportedEpoch: reported,
                                      sentDeviceId: "whoop-5mg", reportedDeviceId: "my-whoop")
        XCTAssertEqual(v, .differentStrap)
        XCTAssertFalse(AlarmReadback.countsAsRejection(v), "a strap that was never asked must not be blamed")
        XCTAssertFalse(AlarmReadback.clearsRejectionStreak(v), "nor may it clear a real refusal")
    }

    /// Data written before attribution existed. Unknown is not the same as innocent.
    func testMissingAttributionIsNotJudged() {
        let pairs: [(String?, String?)] = [(nil, "whoop-a"), ("whoop-a", nil), (nil, nil), ("", "whoop-a")]
        for (a, b) in pairs {
            let v = AlarmReadback.verdict(sentEpoch: sent, reportedEpoch: reported,
                                          sentDeviceId: a, reportedDeviceId: b)
            XCTAssertEqual(v, .unattributed, "\(String(describing: a)) / \(String(describing: b))")
            XCTAssertFalse(AlarmReadback.countsAsRejection(v))
            XCTAssertFalse(AlarmReadback.clearsRejectionStreak(v))
        }
    }

    func testOnlyAProvenAgreementClearsTheStreak() {
        XCTAssertTrue(AlarmReadback.clearsRejectionStreak(.matches))
        XCTAssertFalse(AlarmReadback.clearsRejectionStreak(.mismatch))
        XCTAssertFalse(AlarmReadback.clearsRejectionStreak(.differentStrap))
        XCTAssertFalse(AlarmReadback.clearsRejectionStreak(.unattributed))
    }

    func testSuffixShape() {
        XCTAssertEqual(AlarmReadback.suffix(.matches), "  ✓ matches")
        XCTAssertEqual(AlarmReadback.suffix(.mismatch), "  ⚠️ MISMATCH — strap didn't accept the time")
        XCTAssertEqual(AlarmReadback.suffix(.differentStrap), "  (readback is from a different strap — not comparable)")
        XCTAssertEqual(AlarmReadback.suffix(.unattributed), "  (no strap recorded for one of these — not comparable)")
    }

    // MARK: - #2322: same strap, but was it the same ARM?

    private let armedAt: Double = 1_789_728_000   // wall clock when the arm went out, seconds

    func testAReadbackOlderThanTheArmIsNotComparable() {
        // The shape from #2322: an arm goes out, its readback frame fails to decode, so the PREVIOUS
        // readback is still what is stored. Judging it blames the strap for answering a question it was
        // never asked on this arm.
        let v = AlarmReadback.verdict(sentEpoch: sent, reportedEpoch: reported,
                                      sentDeviceId: "whoop-a", reportedDeviceId: "whoop-a",
                                      sentAt: armedAt, reportedAt: armedAt - 60)
        XCTAssertEqual(v, .staleReadback)
        XCTAssertFalse(AlarmReadback.countsAsRejection(v),
                       "a readback from an earlier arm must not climb the streak")
        XCTAssertFalse(AlarmReadback.clearsRejectionStreak(v), "nor may it clear a real refusal")
    }

    func testAReadbackThatAnsweredThisArmIsStillJudged() {
        // The guard must not swallow the real signal it sits in front of.
        XCTAssertEqual(AlarmReadback.verdict(sentEpoch: sent, reportedEpoch: reported,
                                             sentDeviceId: "whoop-a", reportedDeviceId: "whoop-a",
                                             sentAt: armedAt, reportedAt: armedAt + 1), .mismatch)
        XCTAssertEqual(AlarmReadback.verdict(sentEpoch: sent, reportedEpoch: sent + 5,
                                             sentDeviceId: "whoop-a", reportedDeviceId: "whoop-a",
                                             sentAt: armedAt, reportedAt: armedAt + 1), .matches)
    }

    func testAnInstallWithNoArrivalStampsJudgesAsBefore() {
        // nil means the key was never written (an install predating them). Staleness is then not judged
        // rather than guessed, so behaviour is byte-identical to the pre-#2322 verdict.
        XCTAssertEqual(AlarmReadback.verdict(sentEpoch: sent, reportedEpoch: reported,
                                             sentDeviceId: "whoop-a", reportedDeviceId: "whoop-a"),
                       .mismatch)
        XCTAssertEqual(AlarmReadback.verdict(sentEpoch: sent, reportedEpoch: reported,
                                             sentDeviceId: "whoop-a", reportedDeviceId: "whoop-a",
                                             sentAt: armedAt, reportedAt: nil), .mismatch)
    }

    func testACrossStrapPairIsNamedBeforeStaleness() {
        // Both faults at once: the strap problem is the one that sends the reader to the right device.
        XCTAssertEqual(AlarmReadback.verdict(sentEpoch: sent, reportedEpoch: reported,
                                             sentDeviceId: "whoop-a", reportedDeviceId: "whoop-b",
                                             sentAt: armedAt, reportedAt: armedAt - 60), .differentStrap)
    }

    func testStaleHasItsOwnSuffix() {
        XCTAssertEqual(AlarmReadback.suffix(.staleReadback), "  (readback predates this arm — not comparable)")
    }

    // MARK: - "I have no alarm stored" (#2893)

    /// The plainest refusal a strap can give, and until #2893 the one the streak never counted: the strap
    /// was asked what it has armed and answered nothing at all.
    func testTheStrapReportingNoAlarmIsARefusal() {
        let verdict = AlarmReadback.noAlarmVerdict(sentDeviceId: "whoop-a", reportedDeviceId: "whoop-a",
                                                   sentAt: armedAt, reportedAt: armedAt + 1)
        XCTAssertEqual(verdict, .reportsNoAlarm)
        XCTAssertTrue(AlarmReadback.countsAsRejection(verdict))
        XCTAssertFalse(AlarmReadback.clearsRejectionStreak(verdict))
        XCTAssertEqual(AlarmReadback.suffix(.reportsNoAlarm), "  ⚠️ strap reports NO alarm stored")
    }

    /// It passes the same three guards as every other readback, in the same order. An answer that cannot
    /// be tied to an arm of ours blames a strap for something we never asked it, which is the #1635
    /// lesson; none of these counts.
    func testAnUnattributableNoAlarmAnswerCountsForNothing() {
        for verdict in [
            AlarmReadback.noAlarmVerdict(sentDeviceId: nil, reportedDeviceId: "whoop-a"),
            AlarmReadback.noAlarmVerdict(sentDeviceId: "whoop-a", reportedDeviceId: ""),
            AlarmReadback.noAlarmVerdict(sentDeviceId: "whoop-a", reportedDeviceId: "whoop-b",
                                         sentAt: armedAt, reportedAt: armedAt + 1),
            AlarmReadback.noAlarmVerdict(sentDeviceId: "whoop-a", reportedDeviceId: "whoop-a",
                                         sentAt: armedAt, reportedAt: armedAt - 60),
        ] {
            XCTAssertFalse(AlarmReadback.countsAsRejection(verdict), "\(verdict)")
            XCTAssertFalse(AlarmReadback.clearsRejectionStreak(verdict), "\(verdict)")
        }
        XCTAssertEqual(AlarmReadback.noAlarmVerdict(sentDeviceId: "whoop-a", reportedDeviceId: "whoop-b"),
                       .differentStrap)
        XCTAssertEqual(AlarmReadback.noAlarmVerdict(sentDeviceId: "whoop-a", reportedDeviceId: "whoop-a",
                                                    sentAt: armedAt, reportedAt: armedAt - 60), .staleReadback)
    }

    /// An install with no arrival stamps judges as before here too: staleness is not guessed, so a strap
    /// that says it kept nothing is still believed.
    func testNoAlarmWithoutArrivalStampsStillCounts() {
        XCTAssertEqual(AlarmReadback.noAlarmVerdict(sentDeviceId: "whoop-a", reportedDeviceId: "whoop-a"),
                       .reportsNoAlarm)
    }

    /// The timed verdict is unchanged by the new branch: a sentinel epoch is NOT routed through it, so
    /// nothing starts reading "the strap stored 1970" where it used to read "the strap stored nothing".
    func testTheTimedVerdictIsUntouched() {
        XCTAssertEqual(AlarmReadback.verdict(sentEpoch: sent, reportedEpoch: sent,
                                             sentDeviceId: "whoop-a", reportedDeviceId: "whoop-a"), .matches)
        XCTAssertEqual(AlarmReadback.verdict(sentEpoch: sent, reportedEpoch: 0,
                                             sentDeviceId: "whoop-a", reportedDeviceId: "whoop-a"), .mismatch)
    }

<<<<<<< HEAD
    // MARK: - Stored status (WHOOP 5/MG Alarms screen)

    func testStored_missingOrNonPositiveSentEpoch_isNotSent() {
        for bad in [nil, 0, -10] {
            XCTAssertEqual(
                AlarmReadback.stored(expectedEpoch: sent, sentEpoch: bad, sentAt: armedAt,
                                     sentDeviceId: "w5", reportedEpoch: sent, reportedAt: armedAt + 5,
                                     noneAt: nil, reportedDeviceId: "w5"),
                .notSent)
        }
    }

    func testStored_missingOrMismatchedExpectedEpoch() {
        XCTAssertEqual(
            AlarmReadback.stored(expectedEpoch: nil, sentEpoch: nil, sentAt: nil,
                                 sentDeviceId: "w5", reportedEpoch: nil, reportedAt: nil,
                                 noneAt: nil, reportedDeviceId: "w5"),
            .notSent)
        XCTAssertEqual(
            AlarmReadback.stored(expectedEpoch: nil, sentEpoch: sent, sentAt: armedAt,
                                 sentDeviceId: "w5", reportedEpoch: sent, reportedAt: armedAt + 5,
                                 noneAt: nil, reportedDeviceId: "w5"),
            .noAnswer)
        XCTAssertEqual(
            AlarmReadback.stored(expectedEpoch: 0, sentEpoch: sent, sentAt: armedAt,
                                 sentDeviceId: "w5", reportedEpoch: sent, reportedAt: armedAt + 5,
                                 noneAt: nil, reportedDeviceId: "w5"),
            .noAnswer)
        XCTAssertEqual(
            AlarmReadback.stored(expectedEpoch: sent + 121, sentEpoch: sent, sentAt: armedAt,
                                 sentDeviceId: "w5", reportedEpoch: sent, reportedAt: armedAt + 5,
                                 noneAt: nil, reportedDeviceId: "w5"),
            .noAnswer)
    }

    func testStored_missingOrDifferentDeviceIds_isNoAnswer() {
        let pairs: [(String?, String?)] = [(nil, "w5"), ("w5", nil), ("", "w5"), ("w5", ""), ("w5", "w4")]
        for (a, b) in pairs {
            XCTAssertEqual(
                AlarmReadback.stored(expectedEpoch: sent, sentEpoch: sent, sentAt: armedAt,
                                     sentDeviceId: a, reportedEpoch: sent, reportedAt: armedAt + 5,
                                     noneAt: nil, reportedDeviceId: b),
                .noAnswer)
        }
    }

    func testStored_missingOrStaleTimestamps_isNoAnswer() {
        for badSentAt in [nil, 0.0, -1.0] {
            XCTAssertEqual(
                AlarmReadback.stored(expectedEpoch: sent, sentEpoch: sent, sentAt: badSentAt,
                                     sentDeviceId: "w5", reportedEpoch: sent, reportedAt: armedAt + 5,
                                     noneAt: nil, reportedDeviceId: "w5"),
                .noAnswer)
        }
        XCTAssertEqual(
            AlarmReadback.stored(expectedEpoch: sent, sentEpoch: sent, sentAt: armedAt,
                                 sentDeviceId: "w5", reportedEpoch: sent, reportedAt: armedAt - 1,
                                 noneAt: armedAt - 2, reportedDeviceId: "w5"),
            .noAnswer)
        XCTAssertEqual(
            AlarmReadback.stored(expectedEpoch: sent, sentEpoch: sent, sentAt: armedAt,
                                 sentDeviceId: "w5", reportedEpoch: sent, reportedAt: nil,
                                 noneAt: nil, reportedDeviceId: "w5"),
            .noAnswer)
    }

    func testStored_answerAtSameTimeAsSent_isValid() {
        XCTAssertEqual(
            AlarmReadback.stored(expectedEpoch: sent, sentEpoch: sent, sentAt: armedAt,
                                 sentDeviceId: "w5", reportedEpoch: sent + 10, reportedAt: armedAt,
                                 noneAt: nil, reportedDeviceId: "w5"),
            .kept(epoch: sent + 10))
        XCTAssertEqual(
            AlarmReadback.stored(expectedEpoch: sent, sentEpoch: sent, sentAt: armedAt,
                                 sentDeviceId: "w5", reportedEpoch: nil, reportedAt: nil,
                                 noneAt: armedAt, reportedDeviceId: "w5"),
            .nothing)
    }

    func testStored_noneAtNewerOrEqual_isNothing() {
        XCTAssertEqual(
            AlarmReadback.stored(expectedEpoch: sent, sentEpoch: sent, sentAt: armedAt,
                                 sentDeviceId: "w5", reportedEpoch: sent, reportedAt: armedAt + 5,
                                 noneAt: armedAt + 5, reportedDeviceId: "w5"),
            .nothing)
        XCTAssertEqual(
            AlarmReadback.stored(expectedEpoch: sent, sentEpoch: sent, sentAt: armedAt,
                                 sentDeviceId: "w5", reportedEpoch: sent, reportedAt: armedAt + 5,
                                 noneAt: armedAt + 10, reportedDeviceId: "w5"),
            .nothing)
    }

    func testStored_reportedTimeWinsWithoutValidEpoch_isNoAnswer() {
        for badReported in [nil, 0, -5] {
            XCTAssertEqual(
                AlarmReadback.stored(expectedEpoch: sent, sentEpoch: sent, sentAt: armedAt,
                                     sentDeviceId: "w5", reportedEpoch: badReported, reportedAt: armedAt + 10,
                                     noneAt: armedAt + 5, reportedDeviceId: "w5"),
                .noAnswer)
        }
    }

    func testStored_keptCarriesReportedEpoch_andOtherReportsMismatch() {
        XCTAssertEqual(
            AlarmReadback.stored(expectedEpoch: sent, sentEpoch: sent, sentAt: armedAt,
                                 sentDeviceId: "w5", reportedEpoch: sent + 30, reportedAt: armedAt + 5,
                                 noneAt: armedAt + 2, reportedDeviceId: "w5"),
            .kept(epoch: sent + 30))
        XCTAssertEqual(
            AlarmReadback.stored(expectedEpoch: sent, sentEpoch: sent, sentAt: armedAt,
                                 sentDeviceId: "w5", reportedEpoch: sent + 121, reportedAt: armedAt + 5,
                                 noneAt: nil, reportedDeviceId: "w5"),
            .other(epoch: sent + 121))
    }
=======
    /// The strap rings, the next day's time goes out at once and is refused: nothing is cleared while it may still buzz.
    func testARepeatStaysBackWhileTheStrapMayStillBeRinging() {
        let rang = 1_798_059_600
        XCTAssertEqual(AlarmReadback.repeatHold(lastFired: rang, now: rang), 180)
        XCTAssertEqual(AlarmReadback.repeatHold(lastFired: rang, now: rang + 179), 1)
        XCTAssertEqual(AlarmReadback.repeatHold(lastFired: rang, now: rang + 180), 0)
        XCTAssertEqual(AlarmReadback.repeatHold(lastFired: rang, now: rang - 60), 0, "a clock set back holds nothing")
        XCTAssertEqual(AlarmReadback.repeatHold(lastFired: 0, now: 20), 0, "it never rang")
    }

    /// The report of DX23876/noop_forge#165: 07:00 sent, the strap still names 11:00.
    func testAnArmTheStrapDidNotKeepIsSentAgainAFewTimes() {
        let now = 1_798_037_365, seven = 1_798_059_600, eleven = 1_798_074_000
        let kept = AlarmReadback.verdict(sentEpoch: seven, reportedEpoch: eleven,
                                         sentDeviceId: "whoop-a", reportedDeviceId: "whoop-a")
        for refusal in [kept, .reportsNoAlarm] {
            XCTAssertTrue(AlarmReadback.shouldRepeatArm(refusal, sentEpoch: seven, now: now, repeats: 0))
            XCTAssertTrue(AlarmReadback.shouldRepeatArm(refusal, sentEpoch: seven, now: now, repeats: 1))
            XCTAssertFalse(AlarmReadback.shouldRepeatArm(refusal, sentEpoch: seven, now: now, repeats: 2))
            XCTAssertFalse(AlarmReadback.shouldRepeatArm(refusal, sentEpoch: seven, now: seven, repeats: 0),
                           "a wake time that has come is not armed again")
        }
        for other in [AlarmReadback.Verdict.matches, .differentStrap, .unattributed, .staleReadback] {
            XCTAssertFalse(AlarmReadback.shouldRepeatArm(other, sentEpoch: seven, now: now, repeats: 0))
        }
    }
>>>>>>> v13.2.0-dx
}
