import XCTest
@testable import WhoopProtocol

/// The record of a sensor check, fed with packets built from the public service specifications.
final class SensorDiagnosisTests: XCTestCase {

    /// Cycling Power Measurement: flags 0x0020 (crank data), 250 W, 1,000 turns, event time 2,048.
    private let power: [UInt8] = [0x20, 0x00, 0xFA, 0x00, 0xE8, 0x03, 0x00, 0x08]

    func testAWorkingPowerMeterSaysWhatWasHeard() throws {
        var d = SensorDiagnosis(device: .powerMeter, startedAt: 100)
        d.didConnect(at: 101)
        d.sawService("00001818-0000-1000-8000-00805F9B34FB", characteristics: ["2a63", "2A65"], at: 102)
        d.packet("2A63", power, at: 103)
        d.packet("2A63", [0x20, 0x00, 0x2C, 0x01, 0xE9, 0x03, 0x00, 0x0C], at: 104)
        d.packet("2A63", power, at: 108)
        XCTAssertEqual(d.verdict, .works)
        XCTAssertEqual(d.services, ["1818"])
        let c = try XCTUnwrap(d.channels["2A63"])
        XCTAssertEqual(c.packets, 3)
        XCTAssertEqual(c.unread, 0)
        XCTAssertEqual(c.lengths, [8: 3])
        XCTAssertEqual(c.flags, [0x20])
        XCTAssertEqual(c.longestGap, 4)
        XCTAssertEqual(try XCTUnwrap(c.perSecond), 0.4, accuracy: 1e-9)
        XCTAssertEqual(c.fields[.power]?.low, 250)
        XCTAssertEqual(c.fields[.power]?.high, 300)
        XCTAssertEqual(c.fields[.power]?.count, 3)
        XCTAssertEqual(c.fields[.crankRevolutions]?.last, 1_000)
        XCTAssertTrue(d.report.contains("power: 3 values, 250.00 to 300.00, last 250.00"))
        XCTAssertTrue(d.report.contains("hex 2000fa00e8030008"))
    }

    func testSilenceMissingFieldsAndUnreadablePacketsAreToldApart() {
        var d = SensorDiagnosis(device: .footpod, startedAt: 0)
        XCTAssertEqual(d.verdict, .neverConnected)
        d.didConnect(at: 1)
        XCTAssertEqual(d.verdict, .silent)
        d.packet("ABCD", [1, 2, 3], at: 2)
        XCTAssertEqual(d.verdict, .notUnderstood)
        XCTAssertEqual(d.channels["ABCD"]?.unread, 1)
        XCTAssertEqual(d.missing, [.speed, .cadence])
        // Running Speed and Cadence with only the speed left in a cut packet: 3 m/s = 768 / 256.
        d.packet("2A53", [0x00, 0x00, 0x03], at: 3)
        XCTAssertEqual(d.verdict, .partly)
        XCTAssertEqual(d.missing, [.cadence])
        // Whole: stride length 2.40 m, 174 steps a minute.
        d.packet("2A53", [0x01, 0x00, 0x03, 174, 0xF0, 0x00], at: 4)
        XCTAssertEqual(d.verdict, .works)
        XCTAssertEqual(d.channels["2A53"]?.fields[.strideLength]?.last, 2.4)
    }

    func testACadenceOnlySensorIsComplete() {
        var d = SensorDiagnosis(device: .cyclingSensor, startedAt: 0)
        d.packet("2A5B", [0x02, 0x0A, 0x00, 0x00, 0x04], at: 1)
        XCTAssertEqual(d.verdict, .works)
        XCTAssertEqual(d.missing, [])
    }

    func testErrorsKeepTheirCodeAndWhereItCameFrom() {
        var d = SensorDiagnosis(device: .trainer, startedAt: 10)
        d.error(.connect, .androidGatt, 133, at: 12.5)
        d.packet("2AD9", [0x80, 0x05, 0x01], at: 13)                    // target power accepted
        d.packet("2AD9", [0x80, 0x05, 0x05], at: 14)                    // control not permitted
        XCTAssertEqual(d.problems.map(\.code), [133, 5])
        XCTAssertEqual(d.problems[0].after, 2.5)
        XCTAssertTrue(d.report.contains("error after 2.50 s: connect androidGatt 133\n"))
        XCTAssertTrue(d.report.contains("write fitnessMachine 5 (control not permitted) at 2AD9"))
        for i in 0..<100 { d.error(.subscribe, .coreBluetoothATT, 5, at: 20 + Double(i)) }
        XCTAssertEqual(d.problems.count, SensorDiagnosis.maxProblems)
    }

    func testTheRecordStaysSmallAndSurvivesEncoding() throws {
        var d = SensorDiagnosis(device: .heartRate, startedAt: 0)
        for i in 0..<5_000 { d.packet("2A37", [0x00, UInt8(60 + i % 100)], at: Double(i)) }
        d.packet("2A37", [0x01, 0x2C, 0x00], at: 5_000)                 // 16-bit value, 44 bpm
        d.packet("2A37", [], at: 5_001)
        let c = try XCTUnwrap(d.channels["2A37"])
        XCTAssertEqual(c.examples.count, 4, "three to begin with and one for the new flags")
        XCTAssertEqual(c.fields[.heartRate]?.low, 44)
        XCTAssertEqual(c.fields[.heartRate]?.high, 159)
        XCTAssertEqual(c.unread, 1)
        let back = try JSONDecoder().decode(SensorDiagnosis.self, from: JSONEncoder().encode(d))
        XCTAssertEqual(back, d)
        XCTAssertEqual(back.report, d.report)
    }

    // What a sensor advertises names the kind of device before anyone connects. In the machine's service data the
    // second and third byte hold one bit per machine type: 0 treadmill, 4 rower, 5 indoor bike.
    func testDeviceFromAdvertisement() {
        typealias Device = SensorDiagnosis.Device
        XCTAssertEqual(Device(advertised: ["1818"]), .powerMeter)
        XCTAssertEqual(Device(advertised: ["180F", "1814"]), .footpod)
        XCTAssertEqual(Device(advertised: ["1816"]), .cyclingSensor)
        XCTAssertEqual(Device(advertised: ["180D"]), .heartRate)
        XCTAssertEqual(Device(advertised: ["1818", "1826"], machine: [0x01, 0x20, 0x00]), .trainer)
        XCTAssertEqual(Device(advertised: ["1826"], machine: [0x01, 0x01, 0x00]), .treadmill)
        XCTAssertEqual(Device(advertised: ["1826"], machine: [0x01, 0x10, 0x00]), .rower)
        XCTAssertNil(Device(advertised: ["180F"]))
        XCTAssertNil(Device(advertised: []))
    }
}
