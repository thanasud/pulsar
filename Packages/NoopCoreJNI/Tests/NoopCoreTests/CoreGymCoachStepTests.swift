import Foundation
import XCTest
import StrandTraining
@testable import NoopCore

/// The gym coach's weight step on Android comes from what Android stores, resolved by the iPhone's rule
/// (`TrainingPreferences.resolveWeightUnit` and `weightStep(for:unit:configuredKg:platePairs:steps:)`), so both phones
/// offer the same next weight.
final class CoreGymCoachStepTests: XCTestCase {
    private let lb = 1 / 2.20462262185

    /// An imperial phone with no Training unit choice is a pound gym: the pound step, not the kilogram one.
    func testAnUnsetUnitFollowsTheUnitSystem() {
        let prefs = CoreGymCoach.StepPrefs.from(["system": "imperial", "stepKg": 1.0])
        XCTAssertEqual(prefs.resolvedUnit, .pounds)
        XCTAssertEqual(prefs.step(for: ["dumbbell"]), TrainingPreferences.defaultImperialWeightIncrementKg, accuracy: 1e-9)
        XCTAssertEqual(prefs.step(for: ["dumbbell"]), 5 * lb, accuracy: 1e-4)
        let stored = CoreGymCoach.StepPrefs.from(["system": "imperial", "stepKg": 1.0, "stepLbKg": 10 * lb])
        XCTAssertEqual(stored.step(for: ["cable"]), 10 * lb, accuracy: 1e-9)
        // An explicit choice wins over the unit system.
        let metric = CoreGymCoach.StepPrefs.from(["unit": "kilograms", "system": "imperial", "stepKg": 1.0])
        XCTAssertEqual(metric.resolvedUnit, .kilograms)
        XCTAssertEqual(metric.step(for: ["dumbbell"]), 1.0, accuracy: 1e-9)
        XCTAssertEqual(CoreGymCoach.StepPrefs.from([:]).step(for: ["dumbbell"]), 2.5, accuracy: 1e-9)
    }

    /// A barbell steps by two of the smallest plates the wearer keeps for that unit (the standard plates while none
    /// are saved), with equipment read in its canonical form: the same answer as the iPhone's resolver.
    func testABarbellStepsByTheSavedPlates() {
        let saved = CoreGymCoach.StepPrefs.from(["unit": "kilograms", "platesKg": "25.0,20.0,10.0,2.5"])
        XCTAssertEqual(saved.step(for: ["Olympic Barbell"]), 5.0, accuracy: 1e-9)
        let standard = CoreGymCoach.StepPrefs.from(["unit": "kilograms"])
        XCTAssertEqual(standard.step(for: ["barbell"]), 2.5, accuracy: 1e-9)
        let pounds = CoreGymCoach.StepPrefs.from(["unit": "pounds", "platesKg": "0.5", "platesLbKg": "\(5 * lb),\(2.5 * lb)"])
        XCTAssertEqual(pounds.step(for: ["barbell"]), 5 * lb, accuracy: 1e-9)
        XCTAssertEqual(pounds.step(for: ["barbell"]),
                       TrainingPreferences.weightStep(for: ["barbell"], unit: .pounds, configuredKg: nil,
                                                      platePairs: "\(5 * lb),\(2.5 * lb)", steps: nil),
                       accuracy: 1e-12)
    }
}
