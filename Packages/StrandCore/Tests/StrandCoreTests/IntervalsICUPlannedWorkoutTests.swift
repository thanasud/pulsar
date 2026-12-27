import XCTest
@testable import StrandCore
import StrandAnalytics
import StrandImport

/// Planned intervals.icu workouts into guided interval templates or "listed only" (plan direction 4). The documents
/// follow the real shapes quoted in `IntervalsICUPlannedWorkout`; the step from the Karoo extension's notes and the
/// pace workout from the intervals.icu forum are kept verbatim.
final class IntervalsICUPlannedWorkoutTests: XCTestCase {

    /// Max HR 200 on the default bands: zone 1 100-120, 2 120-140, 3 140-160, 4 160-180, 5 180-200 bpm.
    private let zones = HRZones.zones(maxHR: 200)

    private func event(_ doc: String?, id: Int = 1, type: String? = "Run", name: String? = "Plan",
                       day: String = "2026-12-18", movingTime: Int? = nil) -> IntervalsICUEvent {
        IntervalsICUEvent(id: id, startDateLocal: day + "T00:00:00", category: "WORKOUT", type: type, name: name,
                          description: "from the coach", movingTime: movingTime, workoutDoc: doc)
    }

    private func convert(_ doc: String?, type: String? = "Run", zones: HRZoneSet?? = nil) -> IntervalsICUPlannedWorkout {
        IntervalsICUPlannedWorkout.from(event(doc, type: type), zones: zones ?? self.zones)!
    }

    // MARK: Guided

    func testSteadyHeartRateWorkoutIsOneBlockInItsZone() throws {
        let item = convert("""
        {"steps":[{"duration":3600,"hr":{"value":70,"units":"%hr"},"_hr":{"value":130,"start":128,"end":132}}],
         "duration":3600}
        """)
        let t = try XCTUnwrap(item.template)
        XCTAssertEqual(t.id, "icu.1")
        XCTAssertEqual(t.name, "Plan")
        XCTAssertNil(t.builtIn)
        XCTAssertNil(t.warmup)
        XCTAssertNil(t.cooldown)
        XCTAssertEqual(t.blocks.count, 1)
        XCTAssertEqual(t.blocks[0].repeats, 1)
        XCTAssertEqual(t.blocks[0].work.seconds, 3600)
        XCTAssertEqual(t.blocks[0].work.targetZone, 2)
        XCTAssertEqual(item.plannedSeconds, 3600, "the document's duration when the event has no moving time")
        XCTAssertTrue(t.isValid)
    }

    func testFiveTimesThreeAndTwoWithHeartRateBecomesWarmUpOneBlockAndCoolDown() throws {
        let item = convert("""
        {"steps":[
          {"duration":600,"warmup":true,"hr":{"start":55,"end":59,"units":"%hr"},"_hr":{"start":110,"end":118}},
          {"reps":5,"text":"5x","steps":[
             {"duration":180,"hr":{"start":83,"end":87,"units":"%hr"},"_hr":{"start":165,"end":175}},
             {"duration":120,"hr":{"start":60,"end":65,"units":"%hr"},"_hr":{"start":120,"end":130}}],
           "duration":1500},
          {"duration":300,"cooldown":true,"hr":{"start":50,"end":55,"units":"%hr"},"_hr":{"start":100,"end":110}}],
         "duration":2400,"lthr":172}
        """)
        let t = try XCTUnwrap(item.template)
        XCTAssertEqual(t.warmup?.kind, .warmup)
        XCTAssertEqual(t.warmup?.seconds, 600)
        XCTAssertEqual(t.warmup?.targetZone, 1)
        XCTAssertEqual(t.blocks.count, 1)
        XCTAssertEqual(t.blocks[0].repeats, 5)
        XCTAssertEqual(t.blocks[0].work.kind, .work)
        XCTAssertEqual(t.blocks[0].work.seconds, 180)
        XCTAssertEqual(t.blocks[0].work.targetZone, 4)
        XCTAssertEqual(t.blocks[0].recovery?.kind, .recovery)
        XCTAssertEqual(t.blocks[0].recovery?.seconds, 120)
        XCTAssertEqual(t.blocks[0].recovery?.targetZone, 2)
        XCTAssertEqual(t.cooldown?.kind, .cooldown)
        XCTAssertEqual(t.cooldown?.targetZone, 1)
        XCTAssertEqual(t.workCount, 5)
        // Forge drops the recovery after the last work phase: 600 + 5×180 + 4×120 + 300.
        XCTAssertEqual(t.plannedSeconds, 2_280)
        XCTAssertTrue(WorkoutGuidance(phases: t.phases).isValid)
    }

    func testRealResolvedStepFromAnHROnlyWorkout() throws {
        // Verbatim from a real HR-only workout read with resolve=true (karoo-betterintervals notes, 2026-11-08).
        let item = convert(#"{"steps":[{"duration":240,"hr":{"value":85,"units":"%hr"},"_hr":{"value":175.0,"start":172.0,"end":178.0}}]}"#)
        XCTAssertEqual(item.template?.blocks.first?.work.targetZone, 4)
    }

    func testUnresolvedPercentOfMaxUsesForgesOwnMaxHR() throws {
        let item = convert(#"{"steps":[{"duration":600,"hr":{"value":85,"units":"%hr"}}]}"#)
        XCTAssertEqual(item.template?.blocks.first?.work.targetZone, 4, "85 % of 200 is 170 bpm")
        let lower = convert(#"{"steps":[{"duration":600,"hr":{"value":85,"units":"%hr"}}]}"#,
                            zones: HRZones.zones(maxHR: 160))
        XCTAssertEqual(lower.template?.blocks.first?.work.targetZone, 4, "136 of 160 is still zone 4")
    }

    func testPercentOfLTHRUsesTheDocumentsLTHROnly() throws {
        let withLTHR = convert(#"{"lthr":170,"steps":[{"duration":600,"hr":{"value":95,"units":"%lthr"}}]}"#)
        XCTAssertEqual(withLTHR.template?.blocks.first?.work.targetZone, 4, "95 % of 170 is 161.5 bpm")
        let without = convert(#"{"steps":[{"duration":600,"hr":{"value":95,"units":"%lthr"}}]}"#)
        XCTAssertEqual(without.notGuidedReason, .heartRateUnresolved)
    }

    func testIntervalsICUZonesAreNotForgeZones() {
        let item = convert(#"{"steps":[{"duration":600,"hr":{"value":2,"units":"hr_zone"}}]}"#)
        XCTAssertEqual(item.notGuidedReason, .heartRateUnresolved)
        // Resolved, the same step is read in bpm.
        let resolved = convert(#"{"steps":[{"duration":600,"hr":{"value":2,"units":"hr_zone"},"_hr":{"start":125,"end":135}}]}"#)
        XCTAssertEqual(resolved.template?.blocks.first?.work.targetZone, 2)
    }

    func testDistanceStepsRunByDistanceAndNeedGPS() throws {
        let item = convert("""
        {"steps":[{"reps":6,"steps":[
           {"distance":400,"duration":95,"_hr":{"start":170,"end":178},"hr":{"start":88,"end":92,"units":"%hr"}},
           {"duration":90}]}]}
        """)
        let t = try XCTUnwrap(item.template)
        XCTAssertEqual(t.blocks[0].work.meters, 400)
        XCTAssertNil(t.blocks[0].work.seconds, "the estimated duration of a distance step is ignored")
        XCTAssertEqual(t.blocks[0].recovery?.seconds, 90)
        XCTAssertNil(t.blocks[0].recovery?.targetZone)
        XCTAssertTrue(t.requiresGPS)
    }

    func testHeartRateWinsOverPowerOnTheSameStepAndRampsRunWithoutAZone() throws {
        let item = convert("""
        {"steps":[
          {"duration":600,"ramp":true,"warmup":true,"hr":{"start":55,"end":75,"units":"%hr"}},
          {"duration":1200,"power":{"value":80,"units":"%ftp"},"_power":{"value":200},
           "hr":{"value":75,"units":"%hr"},"_hr":{"start":148,"end":152}},
          {"duration":300,"freeride":true,"power":{"value":50,"units":"%ftp"}}]}
        """, type: "Ride")
        let t = try XCTUnwrap(item.template)
        XCTAssertNil(t.warmup?.targetZone)
        XCTAssertEqual(t.blocks.map(\.work.targetZone), [3, nil])
    }

    func testSingleStepsPairWithAFollowingRecovery() throws {
        let item = convert("""
        {"steps":[{"duration":300,"_hr":{"start":165,"end":175}},{"duration":120,"intensity":"recovery"},
                  {"duration":300,"_hr":{"start":182,"end":190}}]}
        """)
        let t = try XCTUnwrap(item.template)
        XCTAssertEqual(t.blocks.count, 2)
        XCTAssertEqual(t.blocks[0].recovery?.seconds, 120)
        XCTAssertEqual(t.blocks[1].work.targetZone, 5)
    }

    func testAStepWithoutAnyTargetIsGuidedByTimeAlone() throws {
        let item = convert(#"{"steps":[{"duration":1800,"text":"easy, by feel"}]}"#)
        XCTAssertEqual(item.template?.blocks.first?.work.seconds, 1800)
        XCTAssertNil(item.template?.blocks.first?.work.targetZone)
    }

    // MARK: Listed only

    func testPowerOnlyWorkoutIsListed() {
        let item = convert("""
        {"steps":[{"duration":600,"warmup":true,"power":{"start":50,"end":65,"units":"%ftp"},"_power":{"start":125,"end":162}},
                  {"reps":4,"steps":[{"duration":480,"power":{"value":95,"units":"%ftp"}},{"duration":240,"power":{"value":55,"units":"%ftp"}}]}],
         "ftp":250}
        """, type: "Ride")
        XCTAssertNil(item.template)
        XCTAssertEqual(item.notGuidedReason, .powerTargets)
        XCTAssertEqual(item.name, "Plan")
        XCTAssertEqual(item.description, "from the coach")
    }

    func testPaceOnlyWorkoutIsListed() {
        // Verbatim from the intervals.icu forum (a workout_doc the API returned for a pace description).
        let item = convert(#"{"steps":[{"pace":{"end":376,"start":330,"units":"secs/km"},"duration":600},{"reps":2,"text":"2x","steps":[{"pace":{"end":230,"start":210,"units":"secs/km"},"distance":1000,"duration":220},{"pace":{"end":360,"start":310,"units":"secs/km"},"duration":120}],"distance":2720.430107526882,"duration":680},{"pace":{"end":376,"start":330,"units":"secs/km"},"duration":600}],"locales":[],"options":{},"distance":6134.356606559764,"duration":1880,"strain_score":null,"average_watts":0,"normalized_power":0,"variability_index":null,"polarization_index":null}"#)
        XCTAssertEqual(item.notGuidedReason, .paceTargets)
        XCTAssertEqual(item.plannedSeconds, 1880)
    }

    func testNestedRepeatsAreListed() {
        let item = convert("""
        {"steps":[{"reps":3,"steps":[{"reps":2,"steps":[{"duration":60,"_hr":{"start":170,"end":180}},{"duration":60}]},
                                       {"duration":180}]}]}
        """)
        XCTAssertEqual(item.notGuidedReason, .nestedRepeats)
    }

    func testARepeatOfThreeStepsIsListed() {
        let item = convert("""
        {"steps":[{"reps":3,"steps":[{"duration":60,"_hr":{"start":182,"end":190}},{"duration":120,"_hr":{"start":150,"end":158}},
                                     {"duration":120}]}]}
        """)
        XCTAssertEqual(item.notGuidedReason, .repeatShape)
    }

    func testTooManyRepeatsAndOpenEndedStepsAreListed() {
        XCTAssertEqual(convert(#"{"steps":[{"reps":40,"steps":[{"duration":20},{"duration":10}]}]}"#).notGuidedReason,
                       .tooLong)
        XCTAssertEqual(convert(#"{"steps":[{"until_lap_press":true,"_hr":{"start":120,"end":130}}]}"#).notGuidedReason,
                       .openEnded)
        XCTAssertEqual(convert(#"{"steps":[{"_hr":{"start":120,"end":130}}]}"#).notGuidedReason, .openEnded)
    }

    func testHeartRateTargetsWithoutZonesAreListed() {
        let item = IntervalsICUPlannedWorkout.from(event(#"{"steps":[{"duration":600,"_hr":{"start":120,"end":130}}]}"#),
                                                   zones: nil)
        XCTAssertEqual(item?.notGuidedReason, .noHeartRateZones)
        // A workout by time alone needs no zones.
        let plain = IntervalsICUPlannedWorkout.from(event(#"{"steps":[{"duration":600}]}"#), zones: nil)
        XCTAssertNotNil(plain?.template)
    }

    func testGarbageNeverCrashesAndNeverGuesses() {
        let cases: [(String?, IntervalsICUPlannedWorkout.NotGuidedReason)] = [
            (nil, .noSteps),
            ("{}", .noSteps),
            (#"{"steps":"- 10m Z2"}"#, .noSteps),
            (#"{"steps":[]}"#, .noSteps),
            ("not json at all", .noSteps),
            (#"{"steps":[42]}"#, .unreadable),
            (#"{"steps":[{"reps":"five","steps":[{"duration":60}]}]}"#, .unreadable),
            (#"{"steps":[{"reps":2}]}"#, .unreadable),
            (#"{"steps":[{"duration":600,"_hr":{"units":"bpm"}}]}"#, .unreadable),
            (#"{"steps":[{"duration":600,"_hr":{"start":"fast","end":3}}]}"#, .unreadable),
            (#"{"steps":[{"duration":600,"_hr":{"start":20,"end":400}}]}"#, .unreadable),
            (#"{"steps":[{"duration":"10m","_hr":{"start":120,"end":130}}]}"#, .openEnded),
            (#"{"steps":[{"duration":100000}]}"#, .tooLong),
            (#"{"steps":[{"distance":5,"duration":2}]}"#, .tooLong),
        ]
        for (doc, reason) in cases {
            let item = convert(doc)
            XCTAssertNil(item.template, doc ?? "nil")
            XCTAssertEqual(item.notGuidedReason, reason, doc ?? "nil")
        }
    }

    func testStrengthAndYogaAreNotGuided() {
        let doc = #"{"steps":[{"duration":600}]}"#
        XCTAssertEqual(convert(doc, type: "WeightTraining").notGuidedReason, .sport)
        XCTAssertEqual(convert(doc, type: "Yoga").notGuidedReason, .sport)
        XCTAssertNotNil(convert(doc, type: "Ride").template)
        XCTAssertNotNil(convert(doc, type: "VirtualRide").template)
        XCTAssertNotNil(convert(doc, type: "Swim").template)
        XCTAssertNotNil(convert(doc, type: nil).template)
    }

    func testIdentityNameAndPlannedTime() throws {
        let e = event(#"{"steps":[{"duration":600}],"duration":600}"#, id: 987, name: nil, movingTime: 900)
        let item = try XCTUnwrap(IntervalsICUPlannedWorkout.from(e, zones: zones))
        XCTAssertEqual(item.id, "icu.987")
        XCTAssertEqual(item.eventID, 987)
        XCTAssertEqual(item.day, "2026-12-18")
        XCTAssertNil(item.name)
        XCTAssertEqual(item.template?.name, "intervals.icu")
        XCTAssertEqual(item.plannedSeconds, 900, "the event's moving time comes first")
        XCTAssertTrue(IntervalsICUPlannedWorkout.isPlanTemplateID(item.id))
        XCTAssertFalse(IntervalsICUPlannedWorkout.isPlanTemplateID(IntervalLibrary.studioTodayID))
    }
}
