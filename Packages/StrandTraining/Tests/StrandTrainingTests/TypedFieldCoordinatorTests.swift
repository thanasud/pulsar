import XCTest
@testable import StrandTraining

@MainActor
final class TypedFieldCoordinatorTests: XCTestCase {
    func testEachFieldCommitsItsOwnTextAtOnceAndOnlyOnce() {
        let coordinator = TypedFieldCoordinator<String>()
        var written: [String] = []
        coordinator.textChanged("weight", text: "6") { written.append("weight \($0)") }
        coordinator.textChanged("weight", text: "65") { written.append("weight \($0)") }
        coordinator.textChanged("reps", text: "8") { written.append("reps \($0)") }
        coordinator.commitAll()
        coordinator.commitAll()
        XCTAssertEqual(written.sorted(), ["reps 8", "weight 65"])
    }
}
