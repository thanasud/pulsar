import XCTest
@testable import StrandCore

final class DataExitsTests: XCTestCase {

    func testFreshInstallLetsNothingOutOnItsOwn() {
        let routes = DataExits.all(DataExitInputs())
        XCTAssertFalse(routes.contains { $0.state == .automatic })
        // Only the exports by hand are open, and only when the wearer taps them.
        XCTAssertEqual(routes.filter { $0.state != .off }.map(\.exit), [.manualExport])
    }

    func testCoachNeedsBothTheSwitchAndAProvider() {
        XCTAssertEqual(DataExits.state(.coach, DataExitInputs(coachEnabled: true)), .off)
        XCTAssertEqual(DataExits.state(.coach, DataExitInputs(coachConnected: true, coachRunsOnSchedule: true)), .off)
        XCTAssertEqual(DataExits.state(.coach, DataExitInputs(coachEnabled: true, coachConnected: true)), .whenYouAct)
        XCTAssertEqual(DataExits.state(.coach, DataExitInputs(coachEnabled: true, coachConnected: true,
                                                               coachRunsOnSchedule: true)), .automatic)
    }

    func testBackupFolderNeedsAFolderBeforeItCanRunByItself() {
        XCTAssertEqual(DataExits.state(.backupFolder, DataExitInputs(autoBackup: true)), .off)
        XCTAssertEqual(DataExits.state(.backupFolder, DataExitInputs(backupFolderChosen: true)), .whenYouAct)
        XCTAssertEqual(DataExits.state(.backupFolder, DataExitInputs(backupFolderChosen: true, autoBackup: true)),
                       .automatic)
    }

    func testRoutesThePlatformLacksAreLeftOut() {
        let without = DataExits.all(DataExitInputs()).map(\.exit)
        XCTAssertFalse(without.contains(.healthWriteBack))
        XCTAssertFalse(without.contains(.shortcutsExport))
        let with = DataExits.all(DataExitInputs(healthWriteBack: false, shortcutsExport: true))
        XCTAssertEqual(with.first { $0.exit == .healthWriteBack }?.state, .off)
        XCTAssertEqual(with.first { $0.exit == .shortcutsExport }?.state, .automatic)
    }

    func testHevyProjectAndUpdateCheck() {
        XCTAssertEqual(DataExits.state(.hevy, DataExitInputs(hevyAutoSync: true)), .off)
        XCTAssertEqual(DataExits.state(.hevy, DataExitInputs(hevyConnected: true)), .whenYouAct)
        XCTAssertEqual(DataExits.state(.hevy, DataExitInputs(hevyConnected: true, hevyAutoSync: true)), .automatic)
        XCTAssertEqual(DataExits.state(.projectSharing, DataExitInputs(projectSharing: true)), .whenYouAct)
        XCTAssertEqual(DataExits.state(.updateCheck, DataExitInputs(updateCheck: true)), .automatic)
    }

    func testWeatherRunsByItselfOnceAllowed() {
        XCTAssertEqual(DataExits.state(.weather, DataExitInputs()), .off)
        XCTAssertEqual(DataExits.state(.weather, DataExitInputs(weather: true)), .automatic)
    }

    func testOrderFollowsTheCaseList() {
        let all = DataExits.all(DataExitInputs(healthWriteBack: true, shortcutsExport: false)).map(\.exit)
        XCTAssertEqual(all, DataExit.allCases)
    }
}
