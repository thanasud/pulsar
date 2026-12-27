import XCTest
@testable import StrandTraining

/// Planned sessions as files. The FIT bytes were built by a second encoder written from the profile (its own CRC and
/// packing), the text files by hand; neither is output of the code under test.
final class SessionFileTests: XCTestCase {
    private let athlete: AthleteProfile = {
        var p = AthleteProfile(computedFor: "2026-12-22")
        p.criticalPower = StudioEstimate(value: 250, basis: .personal)
        p.criticalSpeed = StudioEstimate(value: 4, basis: .personal)
        p.criticalSwimSpeed = StudioEstimate(value: 1.25, basis: .personal)
        return p
    }()

    private func session(_ family: PlannedDay.Family, _ steps: [StudioStep], id: String = "ride-1",
                         title: String = "4 × 4 Minuten") -> StudioSession {
        StudioSession(id: id, family: family, effort: .hard, title: title, weekday: .tuesday, minutes: 45,
                      content: .endurance(StudioEndurance(steps: steps)))
    }

    /// Ten easy minutes, four times four hard minutes with two easy ones between, then an open end.
    private var ride: StudioSession {
        session(.cycling, [
            StudioStep(id: "w", role: .warmup, length: .seconds(600), target: .effort(.easy)),
            StudioStep(id: "g", role: .work, length: .open, children: [
                StudioStep(id: "on", role: .work, length: .seconds(240), target: .criticalPowerShare(low: 1.06, high: 1.20)),
                StudioStep(id: "off", role: .recover, length: .seconds(120), target: .effort(.recovery)),
            ], repeats: 4),
            StudioStep(id: "c", role: .cooldown, length: .open),
        ])
    }

    private func options(_ values: SessionFile.Values? = nil, text: [String: String] = [:], pool: Int = 25,
                         about: String? = nil) -> SessionFile.Options {
        SessionFile.Options(values: values, about: about, stepText: text, poolLengthM: pool, createdAt: 1_798_000_000)
    }

    private func output(_ s: StudioSession, _ f: SessionFile.Format, _ o: SessionFile.Options? = nil,
                        profile: AthleteProfile?? = nil, line: UInt = #line) throws -> SessionFile.Output {
        switch SessionFile.write(s, as: f, profile: profile ?? athlete, options: o ?? options()) {
        case .success(let out): return out
        case .failure(let r): XCTFail("\(r)", line: line); throw r
        }
    }

    private func refusal(_ s: StudioSession, _ f: SessionFile.Format, _ o: SessionFile.Options? = nil,
                         profile: AthleteProfile?? = nil) -> SessionFile.Refusal? {
        if case .failure(let r) = SessionFile.write(s, as: f, profile: profile ?? athlete, options: o ?? options()) {
            return r
        }
        return nil
    }

    private func text(_ o: SessionFile.Output) -> String { String(decoding: o.bytes, as: UTF8.self) }

    private func assertHex(_ bytes: [UInt8], _ golden: String, line: UInt = #line) {
        XCTAssertEqual(bytes.map { String(format: "%02x", $0) }.joined(), golden.filter { !$0.isWhitespace }, line: line)
    }

    // MARK: Golden files

    func testZwoGolden() throws {
        let out = try output(ride, .zwo, options(text: ["w": "Locker & leicht"], about: "Vier harte Blöcke"))
        XCTAssertEqual(text(out), """
        <?xml version="1.0" encoding="UTF-8"?>
        <workout_file>
            <author>NOOP Forge</author>
            <name>4 × 4 Minuten</name>
            <description>Vier harte Blöcke</description>
            <sportType>bike</sportType>
            <tags/>
            <workout>
                <Warmup Duration="600" PowerLow="0.56" PowerHigh="0.75"><textevent timeoffset="0" message="Locker &amp; leicht"/></Warmup>
                <IntervalsT Repeat="4" OnDuration="240" OffDuration="120" OnPower="1.13" OffPower="0.5"/>
                <Cooldown Duration="300" PowerLow="0.55" PowerHigh="0.45"/>
            </workout>
        </workout_file>

        """)
        XCTAssertEqual(out.filename, "4-4-Minuten.zwo")
        XCTAssertEqual(out.values, .percent)
        XCTAssertEqual(out.notes, [.openStepTimed, .valueFromEffort])
    }

    func testErgGolden() throws {
        let out = try output(ride, .erg)
        XCTAssertEqual(text(out).components(separatedBy: "\r\n"), [
            "[COURSE HEADER]", "VERSION = 2", "UNITS = ENGLISH", "DESCRIPTION = 4 × 4 Minuten",
            "FILE NAME = 4-4-Minuten.erg", "FTP = 250", "MINUTES WATTS", "[END COURSE HEADER]", "[COURSE DATA]",
            "0\t140", "10\t188",
            "10\t282.5", "14\t282.5", "14\t125.5", "16\t125.5", "16\t282.5", "20\t282.5", "20\t125.5", "22\t125.5",
            "22\t282.5", "26\t282.5", "26\t125.5", "28\t125.5", "28\t282.5", "32\t282.5", "32\t125.5", "34\t125.5",
            "34\t138", "39\t113", "[END COURSE DATA]", "",
        ])
    }

    /// Shares alone make a percent file: no threshold needed.
    func testMrcGoldenWithoutAThreshold() throws {
        let out = try output(ride, .mrc, profile: .some(nil))
        XCTAssertEqual(text(out).components(separatedBy: "\r\n"), [
            "[COURSE HEADER]", "VERSION = 2", "UNITS = ENGLISH", "DESCRIPTION = 4 × 4 Minuten",
            "FILE NAME = 4-4-Minuten.mrc", "MINUTES PERCENT", "[END COURSE HEADER]", "[COURSE DATA]",
            "0\t56", "10\t75",
            "10\t113", "14\t113", "14\t50", "16\t50", "16\t113", "20\t113", "20\t50", "22\t50",
            "22\t113", "26\t113", "26\t50", "28\t50", "28\t113", "32\t113", "32\t50", "34\t50",
            "34\t55", "39\t45", "[END COURSE DATA]", "",
        ])
    }

    func testFitGoldenBikeInWatts() throws {
        let out = try output(ride, .fit, options(text: ["w": "Einrollen"]))
        assertHex(out.bytes, """
        0e205c085c0100002e4649542d9240000000000400010001028403048c0404860005ff009564168c80018e454100001a0004
        0401000b010006028408200701020005003420c3972034204d696e7574656e00000000000000000000000000000000000042
        00001b0009fe028401010002048603010004048605048606048607010000180702000000c0270900040000000074040000a4
        0400000245696e726f6c6c656e0000000000000000000000000000000201000080a903000400000000f10400001405000000
        00000000000000000000000000000000000000000000000002020000c0d40100040000000059040000720400000100000000
        000000000000000000000000000000000000000002030006010000000204000000ffffffffffffffffff0000000000000000
        0000000000000000000000000000000002040005ffffffff0200000000ffffffffffffffff03000000000000000000000000
        000000000000000000000000022c
        """)
        XCTAssertEqual(out.notes, [])
    }

    func testFitGoldenBikeInPercentNeedsNoThreshold() throws {
        let golden = """
        0e205c085c0100002e4649542d9240000000000400010001028403048c0404860005ff009564168c80018e454100001a0004
        0401000b010006028408200701020005003420c3972034204d696e7574656e00000000000000000000000000000000000042
        00001b0009fe028401010002048603010004048605048606048607010000180702000000c02709000400000000380000004b
        0000000245696e726f6c6c656e0000000000000000000000000000000201000080a9030004000000006a0000007800000000
        00000000000000000000000000000000000000000000000002020000c0d4010004000000002d000000370000000100000000
        000000000000000000000000000000000000000002030006010000000204000000ffffffffffffffffff0000000000000000
        0000000000000000000000000000000002040005ffffffff0200000000ffffffffffffffff03000000000000000000000000
        0000000000000000000000009d42
        """
        assertHex(try output(ride, .fit, options(.percent, text: ["w": "Einrollen"])).bytes, golden)
        assertHex(try output(ride, .fit, options(.percent, text: ["w": "Einrollen"]), profile: .some(nil)).bytes, golden)
    }

    func testFitGoldenRun() throws {
        let run = session(.running, [
            StudioStep(id: "w", role: .warmup, length: .seconds(300)),
            StudioStep(id: "g", role: .work, length: .open, children: [
                StudioStep(id: "on", role: .work, length: .meters(1000), target: .criticalSpeedShare(low: 0.95, high: 1)),
                StudioStep(id: "off", role: .recover, length: .untilHeartRateBelow(bpm: 120, maxSeconds: 180)),
            ], repeats: 5),
            StudioStep(id: "c", role: .cooldown, length: .seconds(300), target: .heartRate(low: 120, high: 140)),
        ], id: "run-1", title: "Tempo")
        let out = try output(run, .fit)
        assertHex(out.bytes, """
        0e205c085c0100002e4649542d9240000000000400010001028403048c0404860005ff00fc579d3c80018e454100001a0004
        0401000b0100060284082007010100050054656d706f00000000000000000000000000000000000000000000000000000042
        00001b0009fe028401010002048603010004048605048606048607010000180702000000e09304000200000000ffffffffff
        ffffff0200000000000000000000000000000000000000000000000002010001a08601000000000000da0e0000a00f000000
        00000000000000000000000000000000000000000000000002020002dc0000000200000000ffffffffffffffff0100000000
        000000000000000000000000000000000000000002030006010000000205000000ffffffffffffffffff0000000000000000
        0000000000000000000000000000000002040000e09304000100000000dc000000f000000003000000000000000000000000
        000000000000000000000000490c
        """)
        XCTAssertEqual(out.notes, [.recoveryWithoutLimit])
        // A pace has no percent: the same bytes, and it is said.
        let percent = try output(run, .fit, options(.percent))
        XCTAssertEqual(percent.bytes, out.bytes)
        XCTAssertEqual(percent.notes, [.recoveryWithoutLimit, .staysAbsolute])
    }

    func testFitGoldenSwim() throws {
        let swim = session(.swimming, [
            StudioStep(id: "w", role: .warmup, length: .meters(200)),
            StudioStep(id: "g", role: .work, length: .open, children: [
                StudioStep(id: "on", role: .work, length: .meters(100), target: .cssShare(low: 0.97, high: 1.01)),
                StudioStep(id: "off", role: .recover, length: .seconds(15)),
            ], repeats: 8),
        ], id: "swim-1", title: "CSS")
        assertHex(try output(swim, .fit, options(pool: 50)).bytes, """
        0e205c08370100002e4649546a0940000000000400010001028403048c0404860005ff008369497980018e454100001a0006
        0401000b01000602840820070e02840f01000105110400435353000000000000000000000000000000000000000000000000
        00000000008813004200001b0009fe028401010002048603010004048605048606048607010000180702000001204e000002
        00000000ffffffffffffffff0200000000000000000000000000000000000000000000000002010001102700000000000000
        bc040000ef0400000000000000000000000000000000000000000000000000000002020000983a00000200000000ffffffff
        ffffffff0100000000000000000000000000000000000000000000000002030006010000000208000000ffffffffffffffff
        ff000000000000000000000000000000000000000000000000a783
        """)
    }

    // MARK: Running as ZWO, and values that change on the way

    func testRunAsZwoTurnsDistanceIntoTime() throws {
        let run = session(.running, [
            StudioStep(role: .steady, length: .meters(1000), target: .pace(fastS: 240, slowS: 260)),
            StudioStep(role: .recover, length: .untilHeartRateBelow(bpm: 120, maxSeconds: 90), target: .effort(.recovery)),
        ])
        let out = try output(run, .zwo)
        XCTAssertTrue(text(out).contains("<sportType>run</sportType>"))
        // 250 s at the middle of 240 to 260 s/km; 1000/260/4 = 0.9615 and 1000/240/4 = 1.0417, middle 1.002.
        XCTAssertTrue(text(out).contains("<SteadyState Duration=\"250\" Power=\"1.002\"/>"), text(out))
        XCTAssertTrue(text(out).contains("<SteadyState Duration=\"90\" Power=\"0.65\"/>"), text(out))
        XCTAssertEqual(out.notes, [.distanceAsTime, .recoveryAtItsLongest])
    }

    func testAPulseTargetBecomesTheShareOfItsEffortAndSaysSo() throws {
        var known = athlete
        known.maxHeartRate = StudioEstimate(value: 190, basis: .measured)
        let s = session(.cycling, [StudioStep(role: .steady, length: .seconds(600), target: .zone(2))])
        let mrc = try output(s, .mrc, profile: known)
        XCTAssertEqual(mrc.notes, [.targetAsEffort])
        XCTAssertTrue(text(mrc).contains("0\t65.5\r\n10\t65.5"), text(mrc))
        // FIT keeps the pulse: 60 to 70 % of 190.
        let fit = try output(s, .fit, options(.percent), profile: known)
        XCTAssertEqual(fit.notes, [])
        // Without a maximal pulse the zone is only an effort, so watts stand in for it.
        XCTAssertEqual(try output(s, .fit).notes, [.targetAsEffort])
    }

    func testAPulseThatCannotBeReadIsFreeInZwoAndRefusedAsACourse() throws {
        let s = session(.cycling, [StudioStep(role: .steady, length: .seconds(600), target: .heartRate(low: 130, high: 140))])
        let zwo = try output(s, .zwo)
        XCTAssertTrue(text(zwo).contains("<FreeRide Duration=\"600\" FlatRoad=\"1\"/>"))
        XCTAssertEqual(zwo.notes, [.targetLeftOut])
        XCTAssertEqual(refusal(s, .erg), .targetUnreadable)
        XCTAssertEqual(refusal(s, .mrc), .targetUnreadable)
    }

    func testGroupsThatAreNotPairsAreWrittenOut() throws {
        let one = StudioStep(role: .work, length: .seconds(60), target: .criticalPowerShare(low: 1, high: 1))
        let s = session(.cycling, [StudioStep(role: .work, length: .open, children: [one, one, one], repeats: 3)])
        XCTAssertEqual(text(try output(s, .zwo)).components(separatedBy: "<SteadyState").count - 1, 9)
    }

    // MARK: Refusals

    func testRefusals() {
        let strength = StudioSession(family: .strength, effort: .hard, title: "A", weekday: .monday, minutes: 45,
                                     content: .strength(StudioStrength(exercises: [])))
        XCTAssertEqual(refusal(strength, .fit), .notEndurance)
        XCTAssertEqual(SessionFile.formats(for: strength), [])
        let run = session(.running, [StudioStep(role: .steady, length: .seconds(60), target: .effort(.easy))])
        XCTAssertEqual(refusal(run, .erg), .sportNotInFormat)
        XCTAssertEqual(refusal(ride, .zwo, options(.absolute)), .valuesNotInFormat)
        XCTAssertEqual(refusal(ride, .erg, options(.percent)), .valuesNotInFormat)
        XCTAssertEqual(refusal(ride, .erg, profile: .some(nil)), .thresholdMissing)
        XCTAssertEqual(refusal(session(.cycling, []), .fit), .empty)
        XCTAssertEqual(refusal(session(.cycling, [StudioStep(role: .work, length: .seconds(0))]), .fit), .empty)
        let watts = session(.cycling, [StudioStep(role: .work, length: .seconds(60), target: .power(low: 200, high: 220))])
        XCTAssertEqual(refusal(watts, .zwo, profile: .some(nil)), .thresholdMissing)
        XCTAssertEqual(refusal(watts, .mrc, profile: .some(nil)), .thresholdMissing)
        XCTAssertNil(refusal(watts, .erg, profile: .some(nil)), "typed watts need no threshold")
        let distance = session(.cycling, [StudioStep(role: .work, length: .meters(5000), target: .effort(.easy))])
        XCTAssertEqual(refusal(distance, .erg), .distanceWithoutPace)
        XCTAssertNil(refusal(distance, .fit))
        let endless = session(.cycling, [StudioStep(role: .work, length: .open, children: [
            StudioStep(role: .work, length: .seconds(60), target: .effort(.easy))], repeats: 1_000_000)])
        XCTAssertEqual(refusal(endless, .zwo), .tooLong)
    }

    func testFormatsBySport() {
        let step = [StudioStep(role: .steady, length: .seconds(60))]
        XCTAssertEqual(SessionFile.formats(for: session(.cycling, step)), [.zwo, .fit, .erg, .mrc])
        XCTAssertEqual(SessionFile.formats(for: session(.running, step)), [.zwo, .fit])
        XCTAssertEqual(SessionFile.formats(for: session(.swimming, step)), [.fit])
    }

    func testTitlesCannotBreakAFile() throws {
        let s = session(.cycling, [StudioStep(role: .work, length: .seconds(60), target: .effort(.easy))],
                        title: "\"<b>\n[END COURSE HEADER]\r\n../x")
        XCTAssertTrue(text(try output(s, .zwo)).contains("<name>&quot;&lt;b&gt; [END COURSE HEADER] ../x</name>"))
        let erg = try output(s, .erg)
        XCTAssertEqual(text(erg).components(separatedBy: "\r\n[END COURSE HEADER]").count, 2)
        XCTAssertEqual(erg.filename, "b-END-COURSE-HEADER-x.erg")
        let long = session(.cycling, [StudioStep(role: .work, length: .seconds(60))], title: String(repeating: "ü", count: 90))
        XCTAssertNoThrow(try output(long, .fit))
    }
}
