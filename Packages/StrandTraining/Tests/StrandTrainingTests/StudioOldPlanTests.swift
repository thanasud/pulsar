import XCTest
@testable import StrandTraining

/// Plans stored by engine 3, written before engine 4 existed, with every week as that engine expanded it. A newer app
/// must decode them, expand each week to the very same sessions and keep them running (S27). The files under
/// `Personas/old-plans` are never rewritten: `NOOP_WRITE_OLD_PLANS=1` writes them only while the engine is still 3.
final class StudioOldPlanTests: XCTestCase {
    struct Stored: Codable {
        let plan: StudioPlan
        let weeks: [[StudioSession]]
    }

    static let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("Personas/old-plans")

    static let requests: [(String, StudioRequest)] = [
        ("engine3-half-marathon", PlanSolverTests.halfMarathonRequest()),
        ("engine3-cyclist", StudioPersonaBankTests.personas.first { $0.id == "cyclist" }!.request),
        ("engine3-hybrid", StudioPersonaBankTests.personas.first { $0.id == "hybrid" }!.request),
    ]

    func testWritesTheOldPlansOnlyUnderTheOldEngine() throws {
        guard ProcessInfo.processInfo.environment["NOOP_WRITE_OLD_PLANS"] == "1" else { return }
        try XCTSkipIf(StudioEngine.version != 3, "old plans come from the old engine only")
        try FileManager.default.createDirectory(at: Self.dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        for (name, request) in Self.requests {
            let plan = try XCTUnwrap(PlanSolver.solve(request, catalog: PlanSolverTests.library)
                .first { $0.strategy == .balanced }?.plan)
            let stored = Stored(plan: plan, weeks: (0..<plan.totalWeeks).map(plan.week))
            try encoder.encode(stored).write(to: Self.dir.appendingPathComponent("\(name).json"))
        }
    }

    func testAPlanFromTheOldEngineDecodesAndExpandsUnchanged() throws {
        for (name, request) in Self.requests {
            let data = try Data(contentsOf: Self.dir.appendingPathComponent("\(name).json"))
            let stored = try JSONDecoder().decode(Stored.self, from: data)
            XCTAssertEqual(stored.plan.engineVersion, 3, name)
            XCTAssertEqual((0..<stored.plan.totalWeeks).map(stored.plan.week), stored.weeks, "\(name): a week changed")
            // It survives storing again and today's checks still run over it.
            let raw = try XCTUnwrap(stored.plan.encoded())
            XCTAssertEqual(StudioPlan.decode(raw), stored.plan, name)
            let context = ValidationContext(catalogue: PlanSolverTests.library, profile: request.profile,
                                            today: request.today)
            let (checked, findings) = PlanValidator.validate(stored.plan, context: context)
            XCTAssertEqual(checked, stored.plan, "\(name): a running plan was changed by the check")
            XCTAssertTrue(findings.filter { $0.severity == .repaired }.isEmpty, name)
            XCTAssertEqual(PlanAudit.audit(stored.plan, context: context).weeklyLoad.count, stored.plan.totalWeeks, name)
        }
    }
}
