import XCTest
@testable import StrandCore

final class HealthWearableSourceTests: XCTestCase {
    private var utc: Calendar {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c
    }
    private let day0 = 1_765_843_200 // 2025-12-16 00:00 UTC

    private func candidate(_ key: String, _ kind: HealthWearableSource.Kind, hr: Int, sleep: Int)
        -> HealthWearableSource.Candidate {
        .init(key: key, name: key, kind: kind, heartRateNights: hr, sleepNights: sleep)
    }

    func testTheSourceWithMostNightsIsReadAndAPhoneNever() {
        let c = [candidate("phone", .phone, hr: 30, sleep: 30),
                 candidate("com.ouraring.oura", .ring, hr: 20, sleep: 20),
                 candidate("apple-watch", .watch, hr: 5, sleep: 5)]
        XCTAssertEqual(HealthWearableSource.choose(c, preferred: nil)?.key, "com.ouraring.oura")
        XCTAssertEqual(HealthWearableSource.choose(c, preferred: "phone")?.key, "com.ouraring.oura")
    }

    func testTheWearersPickWinsWhileItDelivers() {
        let c = [candidate("com.ouraring.oura", .ring, hr: 20, sleep: 20), candidate("apple-watch", .watch, hr: 5, sleep: 0)]
        XCTAssertEqual(HealthWearableSource.choose(c, preferred: "apple-watch")?.key, "apple-watch")
        // A pick that delivered nothing in the window falls back to the automatic choice.
        XCTAssertEqual(HealthWearableSource.choose(c, preferred: "com.garmin")?.key, "com.ouraring.oura")
        XCTAssertEqual(HealthWearableSource.choose(c, preferred: HealthWearableSource.automatic)?.key, "com.ouraring.oura")
    }

    func testAutomaticKeepsTheSourceItReadLastSoItNeverFlips() {
        let c = [candidate("com.ouraring.oura", .ring, hr: 20, sleep: 20), candidate("apple-watch", .watch, hr: 5, sleep: 5)]
        XCTAssertEqual(HealthWearableSource.choose(c, preferred: nil, previous: "apple-watch")?.key, "apple-watch")
        // Once the last source delivers nothing, the most measured one takes over.
        let gone = [candidate("com.ouraring.oura", .ring, hr: 20, sleep: 20), candidate("apple-watch", .watch, hr: 0, sleep: 0)]
        XCTAssertEqual(HealthWearableSource.choose(gone, preferred: nil, previous: "apple-watch")?.key, "com.ouraring.oura")
    }

    func testTiesGoToAWatchThenARing() {
        let c = [candidate("b-band", .band, hr: 7, sleep: 7), candidate("a-ring", .ring, hr: 7, sleep: 7),
                 candidate("z-watch", .watch, hr: 7, sleep: 7)]
        XCTAssertEqual(HealthWearableSource.choose(c, preferred: nil)?.key, "z-watch")
        XCTAssertNil(HealthWearableSource.choose([candidate("x", .other, hr: 0, sleep: 0)], preferred: nil))
    }

    func testNightsCountHeartRateBeforeSixAndSleepByItsEndDay() {
        let hr: [(source: String, ts: Int)] = [
            ("a", day0 + 3_600), ("a", day0 + 7_200),           // night of day 0, twice
            ("a", day0 + 12 * 3_600),                            // noon: not a night
            ("a", day0 + 86_400 + 2 * 3_600),                    // night of day 1
            ("b", day0 + 5 * 3_600)]
        let sleep: [(source: String, end: Int)] = [("b", day0 + 7 * 3_600), ("b", day0 + 86_400 + 7 * 3_600)]
        let c = HealthWearableSource.candidates(hr: hr, sleep: sleep,
                                                info: ["a": ("Watch", .watch), "b": ("Oura", .ring)], calendar: utc)
        XCTAssertEqual(c.map(\.key), ["a", "b"])
        XCTAssertEqual(c[0].heartRateNights, 2); XCTAssertEqual(c[0].sleepNights, 0)
        XCTAssertEqual(c[1].heartRateNights, 1); XCTAssertEqual(c[1].sleepNights, 2)
        XCTAssertEqual(c[1].name, "Oura")
    }

    func testAppleSourcesGroupEveryWatchAndKeepThePhoneOut() {
        let w1 = HealthWearableSource.appleSource(bundleId: "com.apple.health.AAA", name: "Watch",
                                                  productType: "Watch6,1", deviceModel: "Watch")
        let w2 = HealthWearableSource.appleSource(bundleId: "com.apple.health.BBB", name: "Watch",
                                                  productType: "Watch7,3", deviceModel: nil)
        XCTAssertEqual(w1.key, HealthWearableSource.appleWatchKey); XCTAssertEqual(w2.key, w1.key)
        XCTAssertEqual(w1.kind, .watch)
        let phone = HealthWearableSource.appleSource(bundleId: "com.apple.health.CCC", name: "iPhone",
                                                     productType: "iPhone14,2", deviceModel: "iPhone")
        XCTAssertEqual(phone.kind, .phone)
        let oura = HealthWearableSource.appleSource(bundleId: "com.ouraring.oura", name: "Oura",
                                                    productType: "iPhone14,2", deviceModel: nil)
        XCTAssertEqual(oura.key, "com.ouraring.oura"); XCTAssertEqual(oura.kind, .ring)
        let garmin = HealthWearableSource.appleSource(bundleId: "com.garmin.connect.mobile", name: "Connect",
                                                      productType: "iPhone14,2", deviceModel: nil)
        XCTAssertEqual(garmin.kind, .watch)
    }

    func testOnlyTheWearersPickSwitchesAndOnlyWhenItIsRead() {
        XCTAssertTrue(HealthWearableSource.switched(from: "apple-watch", to: "oura", preferred: "oura"))
        // Automatic reading an older stretch from another wearable is no switch.
        XCTAssertFalse(HealthWearableSource.switched(from: "apple-watch", to: "oura", preferred: nil))
        XCTAssertFalse(HealthWearableSource.switched(from: "apple-watch", to: "oura",
                                                     preferred: HealthWearableSource.automatic))
        // The pick delivered nothing here, so automatic read another source: no switch.
        XCTAssertFalse(HealthWearableSource.switched(from: "apple-watch", to: "garmin", preferred: "oura"))
        XCTAssertFalse(HealthWearableSource.switched(from: nil, to: "oura", preferred: "oura"))
        XCTAssertFalse(HealthWearableSource.switched(from: "oura", to: "oura", preferred: "oura"))
    }

    func testIngestKeepsOnlyTheChosenSourcesReadings() throws {
        let json = """
        {"windowStart": \(day0 - 86_400), "windowEnd": \(day0 + 2 * 86_400),
         "sources": [{"key":"com.samsung.health","name":"Samsung Health","kind":"watch"},
                     {"key":"com.ouraring.oura","name":"Oura","kind":"ring"}],
         "preferredSource": "com.ouraring.oura",
         "hr": [[\(day0 + 3_600), 55, 0], [\(day0 + 3_700), 50, 1], [\(day0 + 3_800), 51, 1]],
         "hrv": [[\(day0 + 3_600), 40, 1, 0], [\(day0 + 3_700), 60, 1, 1]],
         "resp": [[\(day0 + 3_600), 14, 0]],
         "sleep": [{"start": \(day0 - 3_600), "end": \(day0 + 6 * 3_600), "stage":"light", "source":"S", "src":0},
                   {"start": \(day0 - 1_800), "end": \(day0 + 6 * 3_600), "stage":"deep", "source":"O", "src":1}]}
        """
        let input = try JSONDecoder().decode(HealthPlatformIngest.Input.self, from: Data(json.utf8))
        let (out, chosen, all) = HealthPlatformIngest.selectingSource(input, calendar: utc)
        XCTAssertEqual(chosen?.key, "com.ouraring.oura")
        XCTAssertEqual(all.count, 2)
        XCTAssertEqual(out.hr.map { $0[1] }, [50, 51])
        XCTAssertEqual(out.hrv?.map { $0[1] }, [60])
        XCTAssertEqual(out.resp?.count, 0)
        XCTAssertEqual(out.sleep?.map(\.source), ["O"])
    }

    func testAnOlderHostWithoutSourcesKeepsEverything() throws {
        let json = """
        {"windowStart": 0, "windowEnd": 10, "hr": [[1, 55], [2, 56]]}
        """
        let input = try JSONDecoder().decode(HealthPlatformIngest.Input.self, from: Data(json.utf8))
        let (out, chosen, all) = HealthPlatformIngest.selectingSource(input)
        XCTAssertEqual(out.hr.count, 2); XCTAssertNil(chosen); XCTAssertTrue(all.isEmpty)
    }

    /// The strap NOOP reads itself also writes into the health platform through its maker's app. It outnumbered the
    /// watch there, was read as the wearer's watch and stayed picked for good.
    func testTheStrapsOwnCopyNeverStandsInForAWatch() {
        let c = [candidate("com.whoop.iphone", .other, hr: 1, sleep: 18), candidate("apple-watch", .watch, hr: 3, sleep: 2)]
        XCTAssertEqual(HealthWearableSource.choose(c, preferred: nil, previous: "com.whoop.iphone", strapRead: true)?.key, "apple-watch")
        XCTAssertTrue(HealthWearableSource.switched(from: "com.whoop.iphone", to: "apple-watch", preferred: nil, strapRead: true),
                      "both cover the same nights, so what the copy wrote is cleared")
        // Without a strap of its own NOOP has nothing better to read, and a pick is always the wearer's.
        XCTAssertEqual(HealthWearableSource.choose(c, preferred: nil)?.key, "com.whoop.iphone")
        XCTAssertEqual(HealthWearableSource.choose(c, preferred: "com.whoop.iphone", strapRead: true)?.key, "com.whoop.iphone")
        // The only source there is stays readable.
        XCTAssertEqual(HealthWearableSource.choose([c[0]], preferred: nil, strapRead: true)?.key, "com.whoop.iphone")
    }
}
