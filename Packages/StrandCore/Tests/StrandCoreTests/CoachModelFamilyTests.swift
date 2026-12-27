import XCTest
import StrandCore

/// "Use the newest model" moves within one family and never across (owner decision 2026-12-21).
final class CoachModelFamilyTests: XCTestCase {
    func testGPTFamiliesAreTheTier() {
        XCTAssertEqual(CoachModelFamily.family(of: "gpt-6.1-terra"), "gpt-terra")
        XCTAssertEqual(CoachModelFamily.family(of: "gpt-6.3-astra"), "gpt-astra")
        XCTAssertEqual(CoachModelFamily.family(of: "gpt-5"), "gpt-")
        XCTAssertEqual(CoachModelFamily.family(of: "gpt-5-mini"), "gpt-mini")
        XCTAssertNil(CoachModelFamily.family(of: "o3-mini"))
        XCTAssertNil(CoachModelFamily.family(of: "gpt-5-codex"))
    }

    func testTerraNeverBecomesAstra() {
        let ids = ["gpt-7-astra", "gpt-6.3-astra", "gpt-6.1-terra", "gpt-6.4-sol"]
        XCTAssertNil(CoachModelFamily.newer(than: "gpt-6.1-terra", in: ids))
        XCTAssertEqual(CoachModelFamily.newer(than: "gpt-6.3-astra", in: ids), "gpt-7-astra")
        XCTAssertEqual(CoachModelFamily.newer(than: "gpt-6.1-sol", in: ids), "gpt-6.4-sol")
    }

    func testTheNewestOfSeveralNewerVersionsWinsAndOlderOnesAreIgnored() {
        let ids = ["gpt-6-terra", "gpt-6.2-terra", "gpt-7.1-terra", "gpt-7-terra"]
        XCTAssertEqual(CoachModelFamily.newer(than: "gpt-6.1-terra", in: ids), "gpt-7.1-terra")
        XCTAssertNil(CoachModelFamily.newer(than: "gpt-7.1-terra", in: ids))
    }

    func testOlderGenerationsFollowTheirOwnLine() {
        let ids = ["gpt-5.4-mini", "gpt-6.3-astra", "gpt-5.4"]
        XCTAssertEqual(CoachModelFamily.newer(than: "gpt-5-mini", in: ids), "gpt-5.4-mini")
        XCTAssertEqual(CoachModelFamily.newer(than: "gpt-5", in: ids), "gpt-5.4")
    }

    func testDatedSnapshotsAreNeverMoved() {
        let ids = ["gpt-6.2-terra", "gpt-6.1-terra-2026-05-01"]
        XCTAssertNil(CoachModelFamily.newer(than: "gpt-6.1-terra-2026-05-01", in: ids))
        XCTAssertEqual(CoachModelFamily.newer(than: "gpt-6.1-terra", in: ids), "gpt-6.2-terra")
    }

    func testClaudeLinesStaySeparate() {
        let ids = ["claude-opus-5", "claude-sonnet-4-6", "claude-sonnet-5-1", "claude-haiku-4-5-20251001", "claude-haiku-4-5-20260301"]
        XCTAssertEqual(CoachModelFamily.newer(than: "claude-sonnet-4-6", in: ids), "claude-sonnet-5-1")
        XCTAssertEqual(CoachModelFamily.newer(than: "claude-opus-4-8", in: ids), "claude-opus-5")
        XCTAssertEqual(CoachModelFamily.newer(than: "claude-haiku-4-5-20251001", in: ids), "claude-haiku-4-5-20260301")
        XCTAssertNil(CoachModelFamily.newer(than: "claude-3-5-sonnet-latest", in: ids), "a rolling alias has no family")
    }

    func testGeminiConcreteVersionsFollowTheirLineAndAliasesStay() {
        let ids = ["gemini-3.1-pro", "gemini-3.1-flash", "gemini-3.1-flash-lite", "gemini-pro-latest"]
        XCTAssertEqual(CoachModelFamily.newer(than: "gemini-2.5-flash", in: ids), "gemini-3.1-flash")
        XCTAssertEqual(CoachModelFamily.newer(than: "gemini-2.5-flash-lite", in: ids), "gemini-3.1-flash-lite")
        XCTAssertNil(CoachModelFamily.newer(than: "gemini-pro-latest", in: ids))
    }
}
