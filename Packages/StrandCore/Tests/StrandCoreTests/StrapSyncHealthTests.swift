import XCTest
import WhoopProtocol
import WhoopStore
@testable import StrandCore

/// When the strap's history stops arriving (`StrapSyncHealth`) and when a switched-off handshake is tried again
/// (`HelloRetrySchedule`).
///
/// 2026-12-09: a WHOOP MG's handshake was switched off after three unanswered tries on 2026-12-07 and never tried
/// again. For two days only live heart rate arrived, no motion, steps or sleep data, and no screen the wearer looks
/// at said so. The night was found from heart rate alone, short and mostly awake.
final class StrapSyncHealthTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func ago(hours: Double) -> Date { now.addingTimeInterval(-hours * 3_600) }

    private func facts(connected: Bool = true, connectedFor hours: Double? = 5, handshakeOff: Bool = false,
                       pairingRefused: Bool = false, radio: StrapRadioState = .ready) -> StrapLinkFacts {
        StrapLinkFacts(hasStrap: true, connected: connected,
                       connectedSince: hours.map { ago(hours: $0) },
                       handshakeOff: handshakeOff, pairingRefused: pairingRefused, radio: radio)
    }

    // MARK: - The handshake is tried again

    func testALatchFromBeforeTheScheduleIsDueAtOnce() {
        XCTAssertTrue(HelloRetrySchedule.isDue(latchedAt: nil, retries: 0, now: now))
    }

    func testTheFirstRetryWaitsAnHour() {
        XCTAssertFalse(HelloRetrySchedule.isDue(latchedAt: ago(hours: 0.9), retries: 0, now: now))
        XCTAssertTrue(HelloRetrySchedule.isDue(latchedAt: ago(hours: 1), retries: 0, now: now))
    }

    func testEachFailedRetryWaitsLongerUpToSixHours() {
        XCTAssertFalse(HelloRetrySchedule.isDue(latchedAt: ago(hours: 2.9), retries: 1, now: now))
        XCTAssertTrue(HelloRetrySchedule.isDue(latchedAt: ago(hours: 3), retries: 1, now: now))
        XCTAssertFalse(HelloRetrySchedule.isDue(latchedAt: ago(hours: 5.9), retries: 2, now: now))
        XCTAssertTrue(HelloRetrySchedule.isDue(latchedAt: ago(hours: 6), retries: 2, now: now))
        XCTAssertFalse(HelloRetrySchedule.isDue(latchedAt: ago(hours: 5.9), retries: 40, now: now))
        XCTAssertTrue(HelloRetrySchedule.isDue(latchedAt: ago(hours: 6), retries: 40, now: now))
    }

    // MARK: - The warning

    func testHistoryArrivingShowsNothing() {
        XCTAssertNil(StrapSyncHealth.warning(facts(), lastHistoryAt: ago(hours: 1), lastSeenAt: ago(hours: 0),
                                             now: now))
    }

    /// An arrival noted while the phone's clock ran ahead must not keep the warning away until that day has come.
    func testAnArrivalInTheFutureProvesNothing() {
        let ahead = now.addingTimeInterval(7 * 86_400)
        XCTAssertFalse(StrapSyncHealth.isDelivering(lastArrivalAt: ahead, now: now))
        XCTAssertTrue(StrapSyncHealth.isDelivering(lastArrivalAt: now.addingTimeInterval(30), now: now))
        XCTAssertEqual(StrapSyncHealth.warning(facts(), lastHistoryAt: ago(hours: 30), lastSeenAt: now, lastArrivalAt: ahead,
                                               now: now)?.kind, .noHistory)
        XCTAssertEqual(StrapSyncHealth.warning(facts(connected: false), lastHistoryAt: ago(hours: 30), lastSeenAt: nil,
                                               lastArrivalAt: ahead, now: now)?.kind, .outOfRange)
    }

    /// Records from before the pairing hold back "nothing arrives" and prove nothing about the strap's clock.
    func testOlderRecordsQuietTheMissingHistoryButNotTheClock() {
        XCTAssertNotNil(StrapSyncHealth.warning(facts(), lastHistoryAt: nil, lastSeenAt: now, now: now))
        XCTAssertNil(StrapSyncHealth.warning(facts(), lastHistoryAt: nil, lastSeenAt: now, olderArrivedAt: ago(hours: 1), now: now))
        var wrong = facts()
        wrong.clock = StrapClockVerdict(standing: .wrong, evidence: .readBack,
                                        observedAt: Int(ago(hours: 2).timeIntervalSince1970), strapTime: 0)
        XCTAssertEqual(StrapSyncHealth.warning(wrong, lastHistoryAt: nil, lastSeenAt: now, olderArrivedAt: ago(hours: 1),
                                               now: now)?.cause, .clockWrong)
    }

    /// Links of four minutes, over and over: none lasts for the settle time, and still nothing comes over.
    func testAStrapThatKeepsLosingItsLinkIsNamed() {
        func link(_ from: Double, _ to: Double) -> StrapLink {
            StrapLink(start: now.addingTimeInterval(-from * 60), end: now.addingTimeInterval(-to * 60))
        }
        func cause(_ links: [StrapLink], connected: Bool = true, history: Double? = 30, arrival: Date? = nil) -> StrapSyncWarning.Cause? {
            var f = facts(connected: connected, connectedFor: connected ? 1.0 / 60 : nil)
            f.earlierLinks = links
            return StrapSyncHealth.warning(f, lastHistoryAt: history.map { ago(hours: $0) }, lastSeenAt: now, lastArrivalAt: arrival,
                                           now: now)?.cause
        }
        let dropping: [StrapLink] = [link(30, 26), link(25, 21), link(20, 16), link(15, 11), link(10, 6)]
        XCTAssertEqual(cause(dropping), .linkDrops)
        XCTAssertEqual(cause(dropping, history: nil), .linkDrops, "a strap that never handed anything over")
        XCTAssertEqual(cause(dropping, connected: false), .linkDrops, "and between two links")
        // No fault: too little time in all, something came over in between, the history is recent, or it is one long visit.
        XCTAssertNil(cause(Array(dropping.suffix(3))))
        XCTAssertNil(cause(dropping, arrival: now.addingTimeInterval(-22 * 60)))
        XCTAssertNil(cause(dropping, history: 1))
        XCTAssertNil(cause([link(300, 200), link(20, 10)]))
        // A morning at home, an afternoon away, back a minute ago: the morning's links lie before the history was overdue.
        XCTAssertNil(cause([link(420, 380), link(370, 330), link(320, 305)], history: 5))
        // Gone since: away, not dropping.
        XCTAssertNil(cause([link(90, 86), link(85, 81), link(80, 76), link(75, 71), link(70, 66)], connected: false))
    }

    func testNoStrapShowsNothing() {
        let none = StrapLinkFacts(hasStrap: false, connected: false, connectedSince: nil, handshakeOff: false,
                                  pairingRefused: false)
        XCTAssertNil(StrapSyncHealth.warning(none, lastHistoryAt: nil, lastSeenAt: nil, now: now))
    }

    func testASwitchedOffHandshakeWithOnlyLiveHeartRateWarnsSinceTheLastHistory() {
        let warning = StrapSyncHealth.warning(facts(handshakeOff: true), lastHistoryAt: ago(hours: 45),
                                              lastSeenAt: ago(hours: 0), now: now)
        XCTAssertEqual(warning, StrapSyncWarning(kind: .noHistory, cause: .handshakeOff, since: ago(hours: 45),
                                                 urgent: true))
    }

    func testAKnownCauseWarnsEvenBetweenLinks() {
        let warning = StrapSyncHealth.warning(facts(connected: false, connectedFor: nil, handshakeOff: true),
                                              lastHistoryAt: ago(hours: 5), lastSeenAt: ago(hours: 0.1), now: now)
        XCTAssertEqual(warning?.cause, .handshakeOff)
        XCTAssertEqual(warning?.urgent, false)
    }

    func testAWrongClockIsNamedAtOnceAndBetweenLinks() {
        let read = Int(now.timeIntervalSince1970) - 60
        var f = facts(connectedFor: 0.1)
        f.clock = StrapClockVerdict(standing: .wrong, evidence: .readBack, observedAt: read, strapTime: 31_541_335)
        XCTAssertEqual(StrapSyncHealth.warning(f, lastHistoryAt: ago(hours: 30), lastSeenAt: ago(hours: 0), now: now),
                       StrapSyncWarning(kind: .noHistory, cause: .clockWrong, since: ago(hours: 30), urgent: false))
        XCTAssertEqual(StrapSyncHealth.warning(f, lastHistoryAt: nil, lastSeenAt: nil, now: now)?.cause, .clockWrong)
        f.connected = false; f.connectedSince = nil
        XCTAssertEqual(StrapSyncHealth.warning(f, lastHistoryAt: ago(hours: 30), lastSeenAt: ago(hours: 1), now: now)?.cause,
                       .clockWrong)
    }

    func testAClockThatIsUnknownOrWasRightSinceIsNotBlamed() {
        var f = facts()
        f.clock = StrapClockVerdict(standing: .unknown, evidence: .noAnswer, observedAt: 1_799_999_000)
        XCTAssertEqual(StrapSyncHealth.warning(f, lastHistoryAt: ago(hours: 30), lastSeenAt: ago(hours: 0), now: now)?.cause,
                       .unknown)
        // History came in after the wrong reading.
        f.clock = StrapClockVerdict(standing: .wrong, evidence: .liveTime, observedAt: Int(ago(hours: 40).timeIntervalSince1970))
        XCTAssertEqual(StrapSyncHealth.warning(f, lastHistoryAt: ago(hours: 30), lastSeenAt: ago(hours: 0), now: now)?.cause,
                       .unknown)
        f.clock.observedAt = Int(now.timeIntervalSince1970)
        XCTAssertNil(StrapSyncHealth.warning(f, lastHistoryAt: ago(hours: 1), lastSeenAt: ago(hours: 0), now: now),
                     "history is arriving")
    }

    func testARefusedPairingNamesItsCause() {
        let warning = StrapSyncHealth.warning(facts(connected: false, connectedFor: nil, pairingRefused: true),
                                              lastHistoryAt: ago(hours: 8), lastSeenAt: ago(hours: 8), now: now)
        XCTAssertEqual(warning?.kind, .noHistory)
        XCTAssertEqual(warning?.cause, .pairingRefused)
    }

    func testAConnectedStrapWithNoHistoryAndNoKnownCauseStillWarns() {
        let warning = StrapSyncHealth.warning(facts(), lastHistoryAt: ago(hours: 4), lastSeenAt: ago(hours: 0),
                                              now: now)
        XCTAssertEqual(warning?.kind, .noHistory)
        XCTAssertEqual(warning?.cause, .unknown)
    }

    func testAFreshLinkGetsTimeToCatchUp() {
        XCTAssertNil(StrapSyncHealth.warning(facts(connectedFor: 0.2), lastHistoryAt: ago(hours: 30),
                                             lastSeenAt: ago(hours: 0), now: now))
    }

    func testAShortGapIsNoWarning() {
        XCTAssertNil(StrapSyncHealth.warning(facts(handshakeOff: true), lastHistoryAt: ago(hours: 2),
                                             lastSeenAt: ago(hours: 0), now: now))
    }

    func testAStrapAwayForLongerThanSixHoursIsOutOfRangeNotAPairingFault() {
        let warning = StrapSyncHealth.warning(facts(connected: false, connectedFor: nil),
                                              lastHistoryAt: ago(hours: 7), lastSeenAt: ago(hours: 7), now: now)
        XCTAssertEqual(warning, StrapSyncWarning(kind: .outOfRange, cause: .unknown, since: ago(hours: 7),
                                                 urgent: false))
    }

    func testAStrapAwayForAShortWhileShowsNothing() {
        XCTAssertNil(StrapSyncHealth.warning(facts(connected: false, connectedFor: nil),
                                             lastHistoryAt: ago(hours: 2), lastSeenAt: ago(hours: 2), now: now))
    }

    // MARK: - A locked strap

    func testALockedStrapIsNamedAtOnceAndNeverUrgent() {
        var f = facts(connectedFor: 0.1)
        f.historyAccess = .locked
        XCTAssertEqual(StrapSyncHealth.warning(f, lastHistoryAt: nil, lastSeenAt: nil, now: now),
                       StrapSyncWarning(kind: .noHistory, cause: .locked, since: nil, urgent: false))
        // An empty history alone is not a lock: it keeps the plain warning once the link has settled.
        f.historyAccess = .heldBack
        XCTAssertNil(StrapSyncHealth.warning(f, lastHistoryAt: ago(hours: 30), lastSeenAt: nil, now: now))
        XCTAssertEqual(StrapSyncHealth.warning(facts(), lastHistoryAt: ago(hours: 30), lastSeenAt: nil, now: now)?.cause, .unknown)
    }

    func testAPairingFaultStillComesFirst() {
        var f = facts(pairingRefused: true)
        f.historyAccess = .locked
        XCTAssertEqual(StrapSyncHealth.warning(f, lastHistoryAt: nil, lastSeenAt: nil, now: now)?.cause, .pairingRefused)
    }

    func testAMayLockFirmwareAloneWarnsNothingExtra() {
        var f = facts(connectedFor: 0.1)
        f.historyAccess = .mayLock
        XCTAssertNil(StrapSyncHealth.warning(f, lastHistoryAt: nil, lastSeenAt: nil, now: now))
    }

    // MARK: - Read from the store

    func testTheStoreSuppliesTheLastHistoryAndTheLastLiveHeartRate() async throws {
        let store = try await WhoopStore.inMemory()
        let t = Int(now.timeIntervalSince1970)
        let historyEnd = t - 45 * 3_600
        try await store.insert(Streams(hr: [HRSample(ts: t - 60, bpm: 60)],
                                       gravity: [GravitySample(ts: historyEnd - 60, x: 0, y: 0, z: 1),
                                                 GravitySample(ts: historyEnd, x: 0, y: 0, z: 1)]),
                               deviceId: "my-whoop")
        try await store.insert(Streams(gravity: [GravitySample(ts: t - 60, x: 0, y: 0, z: 1)]),
                               deviceId: "another-strap")
        let warning = await StrapSyncHealth.read(store: store, deviceId: "my-whoop", facts: facts(handshakeOff: true),
                                                 now: now)
        XCTAssertEqual(warning?.since, Date(timeIntervalSince1970: TimeInterval(historyEnd)))
        XCTAssertEqual(warning?.cause, .handshakeOff)
    }

    /// The link keeps the last WHOOP for good; a wearer who now wears a watch or a ring has no strap to miss.
    func testAWatchOrRingAsTheActiveDeviceIsNoSilentStrap() async throws {
        let store = try await WhoopStore.inMemory()
        let yesterday = Int(ago(hours: 24).timeIntervalSince1970)
        let away = facts(connected: false, connectedFor: nil)
        for device in ["my-whoop", HealthPlatformDevice.appleWatch, HealthPlatformDevice.healthConnectWatch, "oura-1A2B"] {
            try await store.insert(Streams(hr: [HRSample(ts: yesterday, bpm: 60)]), deviceId: device)
            let reading = await TodayStateLine.strapReading(store: store, deviceId: device, facts: away, now: now)
            XCTAssertEqual(reading.warning?.kind, device == "my-whoop" ? .outOfRange : nil, device)
            XCTAssertEqual(reading.lastContactTs, device == "my-whoop" ? yesterday : nil, device)
        }
    }

    /// 2026-12-29: after a restore the strap wrote under a new id. An app that had just started still read the old one and
    /// said "out of reach since yesterday" beside a heart line that ran up to the minute.
    func testTheLastContactCountsUnderEveryIdOfTheStrap() async throws {
        let store = try await WhoopStore.inMemory()
        let old = Int(ago(hours: 45).timeIntervalSince1970), recent = Int(now.timeIntervalSince1970) - 60
        try DeviceRegistryStore(dbQueue: store.registryWriter).add(PairedDevice(
            id: "whoop-new", brand: "WHOOP", model: "5.0", sourceKind: .liveBLE, capabilities: [], status: .active,
            addedAt: recent, lastSeenAt: recent))
        try await store.insert(Streams(hr: [HRSample(ts: old, bpm: 60)]), deviceId: "my-whoop")
        let away = facts(connected: false, connectedFor: nil)
        let before = await TodayStateLine.strapReading(store: store, deviceId: "my-whoop", facts: away, now: now)
        XCTAssertEqual(before.warning?.kind, .outOfRange)
        try await store.insert(Streams(hr: [HRSample(ts: recent, bpm: 60)]), deviceId: "whoop-new")
        for id in ["my-whoop", "whoop-new"] {
            let reading = await TodayStateLine.strapReading(store: store, deviceId: id, facts: away, now: now)
            XCTAssertNil(reading.warning, id)
            XCTAssertEqual(reading.lastContactTs, recent, id)
        }
    }

    // MARK: - No Bluetooth

    /// Bluetooth switched off for a while is no fault: the strap stores its data. After as long as a strap may be away
    /// it is named, and then as Bluetooth and not as "out of reach".
    func testBluetoothOffWaitsAsLongAsAWalkAndIsNotNamedOutOfReach() {
        let off = facts(connected: false, connectedFor: nil, radio: .off)
        XCTAssertNil(StrapSyncHealth.warning(off, lastHistoryAt: ago(hours: 0.1), lastSeenAt: nil, now: now))
        XCTAssertNil(StrapSyncHealth.warning(off, lastHistoryAt: ago(hours: 9), lastSeenAt: ago(hours: 5), now: now))
        let warning = StrapSyncHealth.warning(off, lastHistoryAt: ago(hours: 7), lastSeenAt: nil, now: now)
        XCTAssertEqual(warning, StrapSyncWarning(kind: .noBluetooth, cause: .bluetoothOff, since: ago(hours: 7), urgent: false))
        XCTAssertEqual(warning?.radio, .off)
        XCTAssertEqual(StrapSyncHealth.warning(off, lastHistoryAt: nil, lastSeenAt: nil, now: now)?.cause, .bluetoothOff)
    }

    /// Back after days without the phone: the oldest data comes first, so the newest stored moment stays days old for
    /// hours. No fault while something new keeps coming; one again when it stops.
    func testAStrapThatIsStillHandingOverIsNotBlamed() {
        func warning(arrived hours: Double?) -> StrapSyncWarning? {
            StrapSyncHealth.warning(facts(connectedFor: 2), lastHistoryAt: ago(hours: 60), lastSeenAt: ago(hours: 0),
                                    lastArrivalAt: hours.map { ago(hours: $0) }, now: now)
        }
        XCTAssertNil(warning(arrived: 0.05))
        XCTAssertEqual(warning(arrived: 1)?.kind, .noHistory)
        XCTAssertEqual(warning(arrived: nil)?.kind, .noHistory)
        // The link dropped while it was at it: contact was a moment ago, not sixty hours.
        XCTAssertNil(StrapSyncHealth.warning(facts(connected: false, connectedFor: nil), lastHistoryAt: ago(hours: 60),
                                             lastSeenAt: nil, lastArrivalAt: ago(hours: 0.5), now: now))
    }

    func testEveryNamedCauseHasItsOwnWarningAndTheRestClaimsNothing() {
        let causes = StrapRadioState.allCases.map {
            StrapSyncHealth.warning(facts(connected: false, connectedFor: nil, radio: $0), lastHistoryAt: ago(hours: 7),
                                    lastSeenAt: nil, now: now)?.radio
        }
        XCTAssertEqual(causes, StrapRadioState.allCases.map { $0.isProblem ? $0 : nil })
        XCTAssertEqual(StrapRadioState.allCases.filter(\.isProblem), [.off, .notAllowed, .unsupported])
    }

    /// The radio explains a refused pairing or a switched-off handshake, never the other way round.
    func testNoBluetoothComesBeforeWhatWasKnownAboutTheStrap() {
        let warning = StrapSyncHealth.warning(
            facts(connected: false, connectedFor: nil, handshakeOff: true, pairingRefused: true, radio: .notAllowed),
            lastHistoryAt: ago(hours: 30), lastSeenAt: nil, now: now)
        XCTAssertEqual(warning?.cause, .bluetoothNotAllowed)
        XCTAssertEqual(warning?.urgent, true)
    }

    func testAHeldLinkProvesTheRadioAndTheWarningGoesWithTheCause() {
        XCTAssertNil(StrapSyncHealth.warning(facts(connected: true, radio: .off), lastHistoryAt: ago(hours: 1),
                                             lastSeenAt: ago(hours: 0), now: now))
        XCTAssertNil(StrapSyncHealth.warning(facts(connected: false, connectedFor: nil, radio: .ready),
                                             lastHistoryAt: ago(hours: 1), lastSeenAt: nil, now: now))
        XCTAssertNil(StrapSyncHealth.warning(
            StrapLinkFacts(hasStrap: false, connected: false, connectedSince: nil, handshakeOff: false,
                           pairingRefused: false, radio: .off), lastHistoryAt: nil, lastSeenAt: nil, now: now))
    }
}
