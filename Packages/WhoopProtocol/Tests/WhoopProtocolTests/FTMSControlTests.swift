import XCTest
@testable import WhoopProtocol

/// The bytes of FTMS trainer control. Expected values are written out by hand from the field tables, not produced by
/// the code under test.
final class FTMSControlTests: XCTestCase {

    // MARK: Features and ranges

    func testFeatureBits() throws {
        // Measures cadence (bit 1) and power (bit 14); can be told resistance (2), power (3) and simulation (13).
        let f = try XCTUnwrap(FTMSFeatures([0x02, 0x40, 0x00, 0x00, 0x0C, 0x20, 0x00, 0x00]))
        XCTAssertEqual(f.machine, [.cadence, .powerMeasurement])
        XCTAssertEqual(f.targets, [.resistance, .power, .indoorBikeSimulation])
        XCTAssertTrue(f.holdsPower)
        XCTAssertEqual(f.encoded, [0x02, 0x40, 0x00, 0x00, 0x0C, 0x20, 0x00, 0x00])
        XCTAssertFalse(try XCTUnwrap(FTMSFeatures([0, 0, 0, 0, 0x04, 0, 0, 0])).holdsPower)
        XCTAssertNil(FTMSFeatures([0x02, 0x40, 0x00, 0x00, 0x0C, 0x20, 0x00]))
    }

    func testPowerRange() throws {
        // 25 to 800 W in steps of 5.
        let r = try XCTUnwrap(FTMSPowerRange([0x19, 0x00, 0x20, 0x03, 0x05, 0x00]))
        XCTAssertEqual([r.minimum, r.maximum, r.step], [25, 800, 5])
        XCTAssertEqual(r.encoded, [0x19, 0x00, 0x20, 0x03, 0x05, 0x00])
        XCTAssertEqual(r.clamp(10), 25)
        XCTAssertEqual(r.clamp(-40), 25)
        XCTAssertEqual(r.clamp(2_000), 800)
        XCTAssertEqual(r.clamp(202), 200)
        XCTAssertEqual(r.clamp(203), 205)
        // The step never carries a target past the maximum.
        // One press moves on every trainer, both ways, also on one that only knows steps of twenty watts.
        for (step, press) in [(1, 10), (3, 12), (5, 10), (20, 20), (25, 25)] {
            let range = try XCTUnwrap(FTMSPowerRange(minimum: 0, maximum: 1_000, step: step))
            XCTAssertEqual(range.press, press)
            let at = range.clamp(200)
            XCTAssertEqual(range.clamp(at - range.press), at - press)
            XCTAssertEqual(range.clamp(at + range.press), at + press)
        }
        let tight = try XCTUnwrap(FTMSPowerRange(minimum: 0, maximum: 107, step: 10))
        XCTAssertEqual(tight.clamp(107), 100)
        // A step of 0 and a negative minimum are read as the harmless value.
        let loose = try XCTUnwrap(FTMSPowerRange([0xF6, 0xFF, 0xE8, 0x03, 0x00, 0x00]))
        XCTAssertEqual([loose.minimum, loose.maximum, loose.step], [0, 1000, 1])
        XCTAssertNil(FTMSPowerRange([0x19, 0x00, 0x20, 0x03, 0x05]))
        XCTAssertNil(FTMSPowerRange([0, 0, 0, 0, 0, 0]))
        XCTAssertNil(FTMSPowerRange([0x20, 0x03, 0x19, 0x00, 0x01, 0x00]))
    }

    func testResistanceRange() throws {
        let r = try XCTUnwrap(FTMSResistanceRange([0x00, 0x00, 0xE8, 0x03, 0x0A, 0x00]))
        XCTAssertEqual([r.minimum, r.maximum, r.step], [0, 100, 1])
        XCTAssertNil(FTMSResistanceRange([0x00]))
    }

    // MARK: Control point

    func testCommandsAreTheBytesTheSpecificationNames() {
        let cases: [(FTMSCommand, [UInt8])] = [
            (.requestControl, [0x00]), (.reset, [0x01]), (.setTargetPower(200), [0x05, 0xC8, 0x00]),
            (.setTargetPower(1_000), [0x05, 0xE8, 0x03]), (.startOrResume, [0x07]), (.stop, [0x08, 0x01]),
            (.pause, [0x08, 0x02]),
        ]
        for (command, bytes) in cases {
            XCTAssertEqual(command.encoded, bytes)
            XCTAssertEqual(FTMSCommand(bytes), command)
        }
        XCTAssertEqual(FTMSCommand.setTargetPower(-5).encoded, [0x05, 0x00, 0x00])
        XCTAssertEqual(FTMSCommand.setTargetPower(99_999).encoded, [0x05, 0xFF, 0x7F])
    }

    /// Wheel size and calibration change something lasting; no command can carry them.
    func testLastingChangesCannotBeWritten() {
        XCTAssertNil(FTMSCommand([0x12, 0x00, 0x52]))
        XCTAssertNil(FTMSCommand([0x13, 0x01]))
        XCTAssertNil(FTMSCommand([0x08, 0x03]))
        XCTAssertNil(FTMSCommand([]))
    }

    func testAnswers() throws {
        let ok = try XCTUnwrap(FTMSControlResponse([0x80, 0x05, 0x01]))
        XCTAssertEqual(ok.opCode, .setTargetPower)
        XCTAssertEqual(ok.result, .success)
        XCTAssertEqual(ok.encoded, [0x80, 0x05, 0x01])
        let names = (UInt8(0)...6).map { FTMSResult(code: $0).name }
        XCTAssertEqual(names, ["unknown", "success", "notSupported", "invalidParameter", "failed", "controlNotPermitted",
                               "unknown"])
        XCTAssertEqual(FTMSResult(code: 0x77).code, 0x77)
        XCTAssertNil(FTMSControlResponse([0x80, 0x05]))
        XCTAssertNil(FTMSControlResponse([0x05, 0x80, 0x01]))
    }

    func testStatus() {
        let cases: [([UInt8], FTMSStatus?)] = [
            ([0x01], .reset), ([0x02, 0x01], .stopped), ([0x02, 0x02], .paused), ([0x02], nil), ([0x03], .safetyKey),
            ([0x04], .started), ([0x08, 0xFA, 0x00], .targetPower(250)), ([0x08, 0xFA], nil), ([0xFF], .controlLost),
            ([0x12, 0, 0, 0, 0, 0, 0], .other(0x12)), ([], nil),
        ]
        for (bytes, expected) in cases { XCTAssertEqual(FTMSStatus(bytes), expected, "\(bytes)") }
        for s in [FTMSStatus.reset, .stopped, .paused, .safetyKey, .started, .targetPower(250), .controlLost] {
            XCTAssertEqual(FTMSStatus(s.encoded), s)
        }
    }

    // MARK: Indoor bike data

    /// Speed 30.00 km/h, cadence 90 rpm, 200 W: flags 0x0044.
    func testIndoorBikeBasics() throws {
        let packet: [UInt8] = [0x44, 0x00, 0xB8, 0x0B, 0xB4, 0x00, 0xC8, 0x00]
        let d = try XCTUnwrap(FTMSIndoorBikeData(packet))
        XCTAssertEqual(d.speedKmh, 30)
        XCTAssertEqual(d.cadence, 90)
        XCTAssertEqual(d.powerWatts, 200)
        XCTAssertNil(d.averagePowerWatts)
        XCTAssertEqual(d.encoded, packet)
    }

    func testIndoorBikeEveryFieldRoundTripsAndAgreesWithTheLiveDecoder() throws {
        var d = FTMSIndoorBikeData()
        d.speedKmh = 31.5; d.averageSpeedKmh = 29.25; d.cadence = 88.5; d.averageCadence = 85; d.distanceM = 70_000
        d.resistanceLevel = -3; d.powerWatts = 245; d.averagePowerWatts = 231; d.energyKcal = 512
        d.energyPerHourKcal = 800; d.energyPerMinuteKcal = 13; d.heartRate = 151; d.metabolicEquivalent = 11.2
        d.elapsedS = 3_600; d.remainingS = 900
        XCTAssertEqual(FTMSIndoorBikeData(d.encoded), d)
        let live = try XCTUnwrap(FTMSDecode.indoorBike(d.encoded))
        XCTAssertEqual(live.speedKmh ?? 0, 31.5, accuracy: 1e-9)
        XCTAssertEqual(live.cadence, 88.5)
        XCTAssertEqual(live.powerWatts, 245)
        XCTAssertEqual(live.distanceM, 70_000)
        XCTAssertEqual(live.totalEnergyKcal, 512)
        XCTAssertEqual(live.heartRate, 151)
        XCTAssertEqual(live.elapsedTimeSec, 3_600)
    }

    func testIndoorBikeCutShortKeepsWhatFits() throws {
        let d = try XCTUnwrap(FTMSIndoorBikeData([0x44, 0x02, 0xB8, 0x0B, 0xB4, 0x00, 0xC8]))
        XCTAssertEqual(d.speedKmh, 30)
        XCTAssertEqual(d.cadence, 90)
        XCTAssertNil(d.powerWatts)
        XCTAssertNil(d.heartRate, "the odd byte of the watts is not read as a pulse")
        XCTAssertNil(FTMSIndoorBikeData([0x44]))
    }

    func testIndoorBikeEnergyNotAvailable() throws {
        let d = try XCTUnwrap(FTMSIndoorBikeData([0x01, 0x01, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]))
        XCTAssertNil(d.speedKmh)
        XCTAssertNil(d.energyKcal)
        XCTAssertNil(d.energyPerHourKcal)
        XCTAssertNil(d.energyPerMinuteKcal)
    }
}
