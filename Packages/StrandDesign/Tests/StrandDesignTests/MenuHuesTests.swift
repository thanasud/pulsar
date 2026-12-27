import XCTest
@testable import StrandDesign

/// Menu symbols take the colour of their topic (2026-12-18). Pins the owner's table, which Android mirrors.
final class MenuHuesTests: XCTestCase {
    func testTopicTableIsTheOwnersTable() {
        let table: [MenuTopic: AppleInspiredColorRole] = [
            .heart: .red, .sleep: .indigo, .training: .orange, .food: .green, .water: .teal, .coach: .purple,
            .body: .pink, .device: .blue, .mind: .mint, .journal: .brown, .goals: .yellow, .neutral: .gray,
        ]
        XCTAssertEqual(MenuTopic.allCases.count, table.count)
        for topic in MenuTopic.allCases {
            XCTAssertEqual(topic.role, table[topic], topic.rawValue)
        }
    }

    func testTopicNamesMatchAndroid() {
        XCTAssertEqual(MenuTopic.allCases.map(\.rawValue),
                       ["heart", "sleep", "training", "food", "water", "coach", "body", "device", "mind",
                        "journal", "goals", "neutral"])
    }

    func testEveryTopicButNeutralHasItsOwnHue() {
        let hues = MenuTopic.allCases.filter { $0 != .neutral }.map(\.role.rawValue)
        XCTAssertEqual(Set(hues).count, hues.count)
        XCTAssertFalse(hues.contains(AppleInspiredColorRole.gray.rawValue))
    }

    func testTileGlyphIsWhiteOnDarkHuesAndInkOnBrightOnes() {
        for role in [AppleInspiredColorRole.blue, .red, .indigo, .purple] {
            XCTAssertEqual(MenuSymbolTile.glyph(on: role.color, dark: false), .white, role.rawValue)
        }
        XCTAssertNotEqual(MenuSymbolTile.glyph(on: AppleInspiredColorRole.yellow.color, dark: false), .white)
    }

    func testTileIsAppleSettingsSized() {
        XCTAssertEqual(MenuSymbolTile.rowSize, 29)
        XCTAssertEqual(MenuSymbolTile.cornerShare, 0.225, accuracy: 0.0001)
    }
}
