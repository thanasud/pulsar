import XCTest
import StrandCore
import StrandDesign

final class WidgetSnapshotTests: XCTestCase {
    func testAltStoreProvisionedGroupWinsOverBuildTimeIdentifier() {
        let configured = "group.com.noopapp.noop.staging"
        let remapped = configured + ".TEAM123456"

        XCTAssertEqual(
            WidgetSnapshot.resolveSuiteName(infoDictionary: [
                "AppGroupIdentifier": configured,
                "ALTAppGroups": [remapped]
            ]),
            remapped
        )
    }

    func testXcodeBuildFallsBackToConfiguredGroup() {
        XCTAssertEqual(
            WidgetSnapshot.resolveSuiteName(infoDictionary: [
                "AppGroupIdentifier": "group.example.noop"
            ]),
            "group.example.noop"
        )
    }

    func testUnrelatedAltStoreGroupsDoNotOverrideConfiguredGroup() {
        XCTAssertEqual(
            WidgetSnapshot.resolveSuiteName(infoDictionary: [
                "AppGroupIdentifier": "group.example.noop",
                "ALTAppGroups": [
                    "group.example.first",
                    "group.example.second"
                ]
            ]),
            "group.example.noop"
        )
    }

    func testSingleProvisionedGroupIsUsableWithoutConfiguredIdentifier() {
        XCTAssertEqual(
            WidgetSnapshot.resolveSuiteName(infoDictionary: [
                "ALTAppGroups": ["group.example.noop.TEAM123456"]
            ]),
            "group.example.noop.TEAM123456"
        )
    }

    func testRuntimeUnavailableSnapshotContainsNoDemoValues() {
        let snapshot = WidgetSnapshot.unavailable

        XCTAssertNil(snapshot.recovery)
        XCTAssertNil(snapshot.bpm)
        XCTAssertNil(snapshot.batteryPct)
        XCTAssertFalse(snapshot.bonded)
    }

    private func renderedSnapshot(updated: Date = Date(timeIntervalSince1970: 1_700_000_000)) -> WidgetSnapshot {
        WidgetSnapshot(recovery: 72, bpm: 58, batteryPct: 84, bonded: true, updated: updated,
                       effort: 38, rest: 81, hrv: 64, restingHr: 52,
                       effortDisplay: "38", effortWhoop: false)
    }

    func testRenderedContentFirstPublishAlwaysChanges() {
        XCTAssertTrue(WidgetSnapshot.renderedContentChanged(from: nil, to: renderedSnapshot()))
    }

    func testRenderedContentIgnoresTimestampOnlyChange() {
        let previous = renderedSnapshot()
        let next = renderedSnapshot(updated: previous.updated.addingTimeInterval(900))

        XCTAssertFalse(WidgetSnapshot.renderedContentChanged(from: previous, to: next))
    }

    func testRenderedContentDetectsLiveFieldChange() {
        let previous = renderedSnapshot()
        var next = previous
        next.bpm = 59

        XCTAssertTrue(WidgetSnapshot.renderedContentChanged(from: previous, to: next))
    }

    func testRenderedContentDetectsScoreFieldChange() {
        let previous = renderedSnapshot()
        var next = previous
        next.rest = 82

        XCTAssertTrue(WidgetSnapshot.renderedContentChanged(from: previous, to: next))
    }

    func testEnergyChangeReloadsOnlyEnergyContent() {
        let previous = renderedSnapshot()
        var next = previous
        next.energy = WidgetEnergySnapshot(day: "2026-08-22", totalKcal: 1_234,
                                           activeKcal: 345, basalKcal: 889,
                                           projectedKcal: 2_300, source: "appleSplit",
                                           confidence: "solid", asOf: Date())

        XCTAssertTrue(WidgetSnapshot.energyContentChanged(from: previous, to: next))
        XCTAssertFalse(WidgetSnapshot.glanceContentChanged(from: previous, to: next))
        XCTAssertFalse(WidgetSnapshot.ringsContentChanged(from: previous, to: next))
    }

    func testEnergyTimestampAloneDoesNotSpendAReload() {
        var previous = renderedSnapshot()
        previous.energy = WidgetEnergySnapshot(day: "2026-08-22", totalKcal: 1_234,
                                               activeKcal: 345, basalKcal: 889,
                                               projectedKcal: 2_300, source: "appleSplit",
                                               confidence: "solid", asOf: Date())
        var next = previous
        next.energy?.asOf = Date().addingTimeInterval(900)

        XCTAssertFalse(WidgetSnapshot.energyContentChanged(from: previous, to: next))
        XCTAssertFalse(WidgetSnapshot.renderedContentChanged(from: previous, to: next))
    }

    func testSnapshotWithoutEnergyKeyStillDecodes() throws {
        struct Legacy: Codable {
            let recovery: Int?
            let bpm: Int?
            let batteryPct: Int?
            let bonded: Bool
            let updated: Date
            let effort: Int?
            let rest: Int?
            let hrv: Int?
            let restingHr: Int?
            let effortDisplay: String?
            let effortWhoop: Bool?
        }
        let data = try JSONEncoder().encode(Legacy(
            recovery: 70, bpm: 58, batteryPct: 80, bonded: true, updated: Date(),
            effort: 40, rest: 82, hrv: 61, restingHr: 52,
            effortDisplay: "40", effortWhoop: false))
        let decoded = try JSONDecoder().decode(WidgetSnapshot.self, from: data)
        XCTAssertNil(decoded.energy)
        XCTAssertEqual(decoded.recovery, 70)
    }

    func testLegacyEnergyPayloadWithoutProvenanceStillDecodes() throws {
        let json = #"{"day":"2026-08-25","totalKcal":2100,"activeKcal":500,"basalKcal":1600,"projectedKcal":2300,"source":"strapWornTime","confidence":"solid","asOf":0}"#
        let decoded = try JSONDecoder().decode(WidgetEnergySnapshot.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.totalKcal, 2_100)
        XCTAssertNil(decoded.rawWhoopKcal)
        XCTAssertNil(decoded.uncertaintyPercent)
        XCTAssertNil(decoded.calibrationFactorPermille)
    }

    func testCalibrationProvenanceChangeReloadsEnergyWidget() {
        var previous = renderedSnapshot()
        previous.energy = WidgetEnergySnapshot(
            day: "2026-08-25", totalKcal: 2_100, activeKcal: 500, basalKcal: 1_600,
            projectedKcal: 2_300, source: "strapWornTime", confidence: "solid",
            rawWhoopKcal: 2_000, uncertaintyPercent: 12, asOf: Date())
        var next = previous
        next.energy?.calibrationFactorPermille = 1_050
        XCTAssertTrue(WidgetSnapshot.energyContentChanged(from: previous, to: next))
    }

    func testLiveUpdateReusesSnapshotWithinSameLocalDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let previous = renderedSnapshot(updated: Date(timeIntervalSince1970: 1_700_000_000))
        let oneHourLater = previous.updated.addingTimeInterval(3_600)

        XCTAssertFalse(WidgetSnapshot.liveUpdateRequiresFullBuild(
            previous: previous, now: oneHourLater, calendar: calendar))
    }

    func testLiveUpdateRequiresFullBuildAfterLocalDayRollover() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let previous = renderedSnapshot(updated: Date(timeIntervalSince1970: 1_700_000_000))
        let nextDay = previous.updated.addingTimeInterval(86_400)

        XCTAssertTrue(WidgetSnapshot.liveUpdateRequiresFullBuild(
            previous: previous, now: nextDay, calendar: calendar))
        XCTAssertTrue(WidgetSnapshot.liveUpdateRequiresFullBuild(
            previous: nil, now: nextDay, calendar: calendar))
    }

    /// A strap that streams all night crosses 04:00 without a new calendar day: the first tick after it builds in full.
    func testLiveUpdateRequiresFullBuildAfterTheAppsDayRollsAtFour() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let threeFifty = Date(timeIntervalSince1970: TimeInterval(20_000 * 86_400 + 3 * 3600 + 50 * 60))
        let previous = renderedSnapshot(updated: threeFifty)
        XCTAssertFalse(WidgetSnapshot.liveUpdateRequiresFullBuild(
            previous: previous, now: threeFifty.addingTimeInterval(5 * 60), calendar: calendar))
        XCTAssertTrue(WidgetSnapshot.liveUpdateRequiresFullBuild(
            previous: previous, now: threeFifty.addingTimeInterval(11 * 60), calendar: calendar))
    }

    /// The widgets' day (`WidgetDay`, StrandDesign) and the app's (`LogicalDay`, StrandCore) are one rule, hour by hour
    /// over a year, the nights the clocks change included.
    func testTheWidgetsDayIsTheAppsDay() {
        var now = Date(timeIntervalSince1970: 1_767_225_600)
        for _ in 0..<(366 * 24) {
            XCTAssertEqual(WidgetDay.key(now), LogicalDay.key(now))
            now.addTimeInterval(3_600)
        }
    }

    /// Effort belongs to one day, which rolls at 04:00; Charge and Rest are carried.
    func testYesterdaysEffortIsNotDrawnAfterTheDayRolls() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let evening = Date(timeIntervalSince1970: TimeInterval(20_000 * 86_400 + 22 * 3600))
        let snap = WidgetSnapshot(recovery: 65, bpm: nil, batteryPct: nil, bonded: true, updated: evening,
                                  effort: 58, rest: 95, effortDisplay: "58")

        XCTAssertEqual(snap.forDisplay(now: evening.addingTimeInterval(5 * 3600), calendar: calendar).effort, 58)
        let morning = snap.forDisplay(now: evening.addingTimeInterval(8 * 3600), calendar: calendar)
        XCTAssertNil(morning.effort)
        XCTAssertNil(morning.effortDisplay)
        XCTAssertEqual(morning.recovery, 65)
        XCTAssertEqual(morning.rest, 95)
    }

<<<<<<< HEAD
    func testMaskedGroupNameHidesTeamIDSuffixAndForeignGroups() {
        let configured = "group.com.thanasud.noop.staging"
        XCTAssertEqual(WidgetSnapshot.maskedGroupName(configured, configuredGroup: configured), configured)

        let suffixed = WidgetSnapshot.maskedGroupName("\(configured).TEAM123456", configuredGroup: configured)
        XCTAssertEqual(suffixed, "\(configured).…")
        XCTAssertFalse(suffixed.contains("TEAM123456"))

        let foreign = WidgetSnapshot.maskedGroupName("group.com.seller.1", configuredGroup: configured)
        XCTAssertEqual(foreign, "group.…")
        XCTAssertFalse(foreign.contains("seller"))

        XCTAssertEqual(WidgetSnapshot.maskedGroupName("group.com.noopapp.noop", configuredGroup: nil),
                       "group.com.noopapp.noop")
        XCTAssertEqual(WidgetSnapshot.maskedGroupName("", configuredGroup: configured), "?")
    }

    func testDiagnosticLineFormatsPublishedAndWidgetReadOutcome() {
        let published = Date(timeIntervalSince1970: 1_700_000_000)
        let read = Date(timeIntervalSince1970: 1_700_000_060)

        let line = WidgetSnapshot.diagnosticLine(
            groupName: "group.com.thanasud.noop.staging.TEAM123456",
            configuredGroup: "group.com.thanasud.noop.staging",
            groupGranted: true,
            lastPublished: published,
            lastRead: read,
            lastReadFound: true
        )
        XCTAssertEqual(
            line,
            "Widget snapshot: group group.com.thanasud.noop.staging.…, granted yes, "
                + "published 2023-11-14T22:13:20Z, last read 2023-11-14T22:14:20Z (found data)"
        )
        XCTAssertFalse(line.contains("TEAM123456"))

        let empty = WidgetSnapshot.diagnosticLine(
            groupName: "group.com.thanasud.noop.staging",
            configuredGroup: "group.com.thanasud.noop.staging",
            groupGranted: false,
            lastPublished: nil,
            lastRead: nil,
            lastReadFound: nil
        )
        XCTAssertEqual(
            empty,
            "Widget snapshot: group group.com.thanasud.noop.staging, granted no, published never, last read never"
        )
    }

    func testRecordWidgetReadUsesSeparateKeysWithoutMutatingSnapshot() throws {
        let suiteName = "group.test.widget.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let published = Date(timeIntervalSince1970: 1_700_000_000)
        let snap = renderedSnapshot(updated: published)
        let encoded = try JSONEncoder().encode(snap)
        defaults.set(encoded, forKey: WidgetSnapshot.storageKey)

        let readAt = Date(timeIntervalSince1970: 1_700_000_120)
        WidgetSnapshot.recordWidgetRead(found: false, defaults: defaults, now: readAt)

        XCTAssertEqual(defaults.data(forKey: WidgetSnapshot.storageKey), encoded)

        let line = WidgetSnapshot.currentDiagnosticLine(
            defaults: defaults,
            configuredGroup: "group.com.thanasud.noop.staging",
            groupName: "group.com.thanasud.noop.staging.TEAM999",
            groupGranted: true
        )
        XCTAssertEqual(
            line,
            "Widget snapshot: group group.com.thanasud.noop.staging.…, granted yes, "
                + "published 2023-11-14T22:13:20Z, last read 2023-11-14T22:15:20Z (no data)"
        )
        XCTAssertFalse(line.contains("TEAM999"))
=======
    /// The first nights: the count travels with the snapshot, a snapshot from before the field still decodes, a changed
    /// count reaches the widgets, and it is not claimed once the app's day has rolled.
    func testTheNightsUntilTheFirstChargeTravelWithTheSnapshot() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let evening = Date(timeIntervalSince1970: TimeInterval(20_000 * 86_400 + 22 * 3600))
        let snap = WidgetSnapshot(recovery: nil, bpm: nil, batteryPct: 80, bonded: true, updated: evening,
                                  chargeNightsLeft: 2)
        let data = try JSONEncoder().encode(snap)
        XCTAssertEqual(try JSONDecoder().decode(WidgetSnapshot.self, from: data).chargeNightsLeft, 2)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["chargeNightsLeft"] = nil
        let old = try JSONDecoder().decode(WidgetSnapshot.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(old.chargeNightsLeft)
        XCTAssertEqual(old.batteryPct, 80)

        var next = snap
        next.chargeNightsLeft = 1
        XCTAssertTrue(WidgetSnapshot.glanceContentChanged(from: snap, to: next))
        XCTAssertTrue(WidgetSnapshot.ringsContentChanged(from: snap, to: next))

        XCTAssertEqual(snap.forDisplay(now: evening.addingTimeInterval(5 * 3600), calendar: calendar).chargeNightsLeft, 2)
        XCTAssertNil(snap.forDisplay(now: evening.addingTimeInterval(8 * 3600), calendar: calendar).chargeNightsLeft)
    }

    /// A widget names a score's age by the watch's rule (`ScoreFreshness`): a carried night reads "Yesterday", and a
    /// snapshot the app has not refreshed for a day and a half states no score at all.
    func testAWidgetNamesTheAgeOfACarriedChargeAndHidesStaleScores() {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        let now = f.date(from: "2026-12-17 09:00")!
        let today = WidgetSnapshot(recovery: 70, bpm: nil, batteryPct: nil, bonded: true, updated: now,
                                   rest: 88, scoreDay: "2026-12-17")
        XCTAssertNil(today.chargeAge(now: now))
        XCTAssertNil(today.scoresAge(now: now))
        let carried = WidgetSnapshot(recovery: 64, bpm: nil, batteryPct: nil, bonded: true, updated: now,
                                     rest: 80, scoreDay: "2026-12-17", chargeDay: "2026-12-16", restDay: "2026-12-16")
        XCTAssertEqual(carried.chargeAge(now: now), ScoreFreshness.text(scoreDay: "2026-12-16", asOf: now, now: now))
        XCTAssertEqual(carried.forDisplay(now: now).recovery, 64, "a carried night is shown, with its age")
        let later = now.addingTimeInterval(40 * 3600)
        let stale = today.forDisplay(now: later)
        XCTAssertNil(stale.recovery)
        XCTAssertNil(stale.rest)
        XCTAssertNotNil(today.chargeAge(now: later), "a stale score names its age")
        // An older snapshot without its day claims no age while it is fresh.
        let old = WidgetSnapshot(recovery: 70, bpm: nil, batteryPct: nil, bonded: true, updated: now)
        XCTAssertNil(old.chargeAge(now: now))
>>>>>>> v13.2.0-dx
    }
}
