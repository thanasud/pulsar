import XCTest
import GRDB
@testable import WhoopStore

/// The Apple Watch registry row moves from "apple-health" to "apple-watch"; nothing else under
/// "apple-health" moves, and a row that is not the watch is never touched.
final class AppleWatchDeviceIdMigrationTests: XCTestCase {
    private func device(_ id: String, _ kind: SourceKind, _ status: DeviceStatus = .active) -> PairedDevice {
        PairedDevice(id: id, brand: "Apple", model: "Apple Watch", sourceKind: kind,
                     capabilities: [.hr, .sleep], status: status, addedAt: 1, lastSeenAt: 1)
    }

    func testWatchRowAndItsDayOwnershipMove() async throws {
        let store = try await WhoopStore.inMemory()
        let registry = DeviceRegistryStore(dbQueue: store.registryWriter)
        try registry.add(device("apple-health", .liveAppleWatch))
        try registry.setDayOwner(day: "2026-12-01", deviceId: "apple-health", locked: true)
        try await store.registryWriter.write { try AppleWatchDeviceIdMigration.migrate($0) }

        let ids = try registry.all().map(\.id)
        XCTAssertTrue(ids.contains("apple-watch"))
        XCTAssertFalse(ids.contains("apple-health"))
        XCTAssertEqual(try registry.activeDeviceId(), "apple-watch")
        XCTAssertEqual(try registry.dayOwner("2026-12-01")?.deviceId, "apple-watch")
    }

    func testRowThatIsNotTheWatchStays() async throws {
        let store = try await WhoopStore.inMemory()
        let registry = DeviceRegistryStore(dbQueue: store.registryWriter)
        try registry.add(device("apple-health", .fileImport, .paired))
        try await store.registryWriter.write { try AppleWatchDeviceIdMigration.migrate($0) }
        XCTAssertEqual(try registry.all().map(\.id).filter { $0.hasPrefix("apple") }, ["apple-health"])
    }

    func testExistingNewRowWinsWithoutConflict() async throws {
        let store = try await WhoopStore.inMemory()
        let registry = DeviceRegistryStore(dbQueue: store.registryWriter)
        try registry.add(device("apple-health", .liveAppleWatch, .paired))
        try registry.add(device("apple-watch", .liveAppleWatch))
        try await store.registryWriter.write { try AppleWatchDeviceIdMigration.migrate($0) }
        XCTAssertEqual(try registry.all().map(\.id).filter { $0.hasPrefix("apple") }, ["apple-watch"])
    }

    /// An older build ran once more on the store and wrote its row back beside the moved one: the next load folds
    /// it in, and a second load has nothing left to do.
    func testARowAnOlderBuildWroteBackIsFoldedOnLoad() async throws {
        let store = try await WhoopStore.inMemory()
        let registry = DeviceRegistryStore(dbQueue: store.registryWriter)
        try registry.add(device("apple-watch", .liveAppleWatch, .paired))
        try registry.add(device("apple-health", .liveAppleWatch, .paired))
        XCTAssertTrue(try registry.foldOldWatchRow())
        XCTAssertEqual(try registry.all().map(\.id).filter { $0.hasPrefix("apple") }, ["apple-watch"])
        XCTAssertFalse(try registry.foldOldWatchRow())
    }

    func testTheWatchStaysTheDeviceInUseWhenItsOldRowWas() async throws {
        let store = try await WhoopStore.inMemory()
        let registry = DeviceRegistryStore(dbQueue: store.registryWriter)
        try registry.add(device("apple-watch", .liveAppleWatch, .paired))
        try registry.add(device("apple-health", .liveAppleWatch, .paired))
        try registry.setActive("apple-health")
        try registry.foldOldWatchRow()
        XCTAssertEqual(try registry.activeDeviceId(), "apple-watch")
        XCTAssertEqual(try registry.all().filter { $0.status == .active }.count, 1)
    }
}
