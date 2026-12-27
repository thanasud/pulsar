import Foundation
import XCTest
@testable import StrandCore

/// Where a night came from and how much of it was measured (`NightRecord`), as both Forge Sleep pages say it.
final class NightRecordTests: XCTestCase {

    func testTheSourceComesFromTheNightsOwnRows() {
        XCTAssertNil(NightRecord.source(deviceIds: []))
        XCTAssertNil(NightRecord.source(deviceIds: [nil]))
        XCTAssertEqual(NightRecord.source(deviceIds: ["strap-1-noop"]), .onDevice)
        // A WHOOP export wins the merge, so the night is named after it even beside a computed fragment.
        XCTAssertEqual(NightRecord.source(deviceIds: ["strap-1-noop", MetricResolver.whoopSource]), .whoopImport)
        // A ring's own hypnogram, by the row's id rather than by which device is active now.
        XCTAssertEqual(NightRecord.source(deviceIds: ["oura-1234"]), .deviceStages)
        XCTAssertEqual(NightRecord.source(deviceIds: ["strap-1"]), .onDevice)
    }

    /// Floored, never rounded: 94.8 % must not read 95 % beside the gate that flagged it; a whole night says nothing.
    func testAPartialNightIsFlooredAndAWholeOneIsNot() {
        XCTAssertEqual(NightRecord.partialPercent(coverage: 0.948), 94)
        XCTAssertEqual(NightRecord.partialPercent(coverage: 0.23), 23)
        XCTAssertNil(NightRecord.partialPercent(coverage: 0.95))
        XCTAssertNil(NightRecord.partialPercent(coverage: 1))
        XCTAssertNil(NightRecord.partialPercent(coverage: nil))
    }

    /// The old screen's rule: loud only when a sparse night reads short, quiet beside a partial-night note.
    func testTheSparseNote() {
        XCTAssertEqual(NightRecord.sparseNote(sparse: false, asleepMin: 60, typicalAsleepMin: 450, partial: false), .none)
        XCTAssertEqual(NightRecord.sparseNote(sparse: true, asleepMin: 300, typicalAsleepMin: 450, partial: false), .prominent)
        XCTAssertEqual(NightRecord.sparseNote(sparse: true, asleepMin: 400, typicalAsleepMin: 450, partial: false), .subtle)
        XCTAssertEqual(NightRecord.sparseNote(sparse: true, asleepMin: 200, typicalAsleepMin: nil, partial: false), .prominent)
        XCTAssertEqual(NightRecord.sparseNote(sparse: true, asleepMin: 300, typicalAsleepMin: 450, partial: true), .subtle)
    }
}
