import XCTest
@testable import StrandPush

/// Progress storage, ported from Android's `EndpointScopedProgressStoreTest` and `PushCursorTest`, plus the
/// one-time adoption of what Android's encrypted preferences held.
final class PushProgressTests: XCTestCase {
    func testEndpointChangeIsolatesProgressWhileSameEndpointCanRotateToken() throws {
        let store = MemoryPushStore()
        let first = PushNamespaceProgress(store: store, namespace: "endpoint-a")
        let sameUrlNewToken = PushNamespaceProgress(store: store, namespace: "endpoint-a")
        let changedUrl = PushNamespaceProgress(store: store, namespace: "endpoint-b")
        let cursor = PushCursor(rowId: 42, keySha256: String(repeating: "b", count: 64))
        let window = PushWindowProgress(window: PushWindow(fromDay: "2026-08-05", toDay: "2026-08-18", startTsInclusive: 1, endTsExclusive: 2),
                                        batchId: "batch", dayHashes: ["2026-08-18": String(repeating: "a", count: 64)])
        try first.saveProgress(PushStreams.hrSample, deviceId: "strap", cursor: cursor, sweep: .start)
        try first.saveWindow(PushStreams.journal, deviceId: "strap", window)
        XCTAssertEqual(sameUrlNewToken.cursor(PushStreams.hrSample, deviceId: "strap"), cursor)
        XCTAssertEqual(sameUrlNewToken.window(PushStreams.journal, deviceId: "strap"), window)
        XCTAssertNil(changedUrl.cursor(PushStreams.hrSample, deviceId: "strap"))
        XCTAssertNil(changedUrl.window(PushStreams.journal, deviceId: "strap"))
    }

    func testKnownDevicesAreScopedByNamespace() {
        let store = MemoryPushStore()
        PushNamespaceProgress(store: store, namespace: "a").rememberDeviceId("strap-1")
        PushNamespaceProgress(store: store, namespace: "b").rememberDeviceId("strap-2")
        XCTAssertEqual(PushNamespaceProgress(store: store, namespace: "a").knownDeviceIds(), ["strap-1"])
        XCTAssertEqual(store.string(forKey: "known_devices"), #"["a:strap-1","b:strap-2"]"#)
    }

    func testKeysAreTheOnesAndroidWrote() throws {
        let store = MemoryPushStore()
        let progress = PushNamespaceProgress(store: store, namespace: "ns")
        try progress.saveProgress(PushStreams.rrInterval, deviceId: "d", cursor: PushCursor(rowId: 7, keySha256: "k"),
                                  sweep: PushSweep(doneSeq: 3, targetSeq: 9, lastKey: ["ts": 100, "rrMs": 800, "seq": 0]))
        let keys = store.snapshot.keys.sorted()
        XCTAssertEqual(keys.count, 5)
        XCTAssertTrue(keys.allSatisfy { $0.hasPrefix("append.rrInterval.") && $0.split(separator: ".")[2].count == 64 })
        let prefix = String(keys[0].split(separator: ".").prefix(3).joined(separator: "."))
        XCTAssertEqual(store.string(forKey: prefix + ".sweepLast"), #"[["ts",100],["rrMs",800],["seq",0]]"#)
        XCTAssertEqual(store.string(forKey: prefix + ".row"), "7")
    }

    func testARowidCursorCarriesOverAsTheSweepDoneUpToIt() {
        let store = MemoryPushStore()
        let progress = PushNamespaceProgress(store: store, namespace: "ns")
        let prefix = progressPrefix(store: store, progress: progress)
        store.set("41", forKey: prefix + ".row")
        store.set("k", forKey: prefix + ".key")
        XCTAssertEqual(progress.sweep(PushStreams.hrSample, deviceId: "d"), .carryingOver(rowId: 41))
    }

    func testLegacyAdoptionCopiesAndroidPreferencesOnce() throws {
        // What Android's encrypted progress preferences held for one namespace "ns" and device "d".
        let scratch = MemoryPushStore()
        let writer = PushNamespaceProgress(store: scratch, namespace: "ns")
        writer.rememberDeviceId("d")
        try writer.saveProgress(PushStreams.hrSample, deviceId: "d", cursor: PushCursor(rowId: 12, keySha256: "f"),
                                sweep: PushSweep(doneSeq: 4, targetSeq: nil, lastKey: ["ts": 9]))
        var legacy: [String: PushValue] = ["known_devices": .array(["ns:d"]), "unrelated": "x"]
        for (key, value) in scratch.snapshot where key.hasPrefix("append.") {
            legacy[key] = key.hasSuffix(".key") || key.hasSuffix(".sweepLast") ? .string(value) : .int(Int64(value)!)
        }
        let store = MemoryPushStore()
        XCTAssertEqual(PushLegacyProgress.adopt(legacy, into: store), 5)
        let adopted = PushNamespaceProgress(store: store, namespace: "ns")
        XCTAssertEqual(adopted.knownDeviceIds(), ["d"])
        XCTAssertEqual(adopted.cursor(PushStreams.hrSample, deviceId: "d"), PushCursor(rowId: 12, keySha256: "f"))
        XCTAssertEqual(adopted.sweep(PushStreams.hrSample, deviceId: "d"), PushSweep(doneSeq: 4, targetSeq: nil, lastKey: ["ts": 9]))
        XCTAssertNil(store.string(forKey: "unrelated"))
        XCTAssertEqual(PushLegacyProgress.adopt(["append.x.y.row": 1], into: store), 0)
    }

    func testNamespaceIsTheOneAndroidDerived() {
        // SHA-256("<source>\0<url>\0<version>\0<state>"), first 12 bytes: the same function Android used, so
        // adopted progress lands in the namespace the core computes.
        let ns = PushNamespace.of(sourceId: sourceA, endpointURL: "https://example.com/push", version: .v1_0,
                                  receiverStateId: PushCapabilities.unscopedReceiverStateId)
        XCTAssertEqual(ns, "4b8d17f4934d87b7a4517b70")
        XCTAssertNotEqual(ns, PushNamespace.of(sourceId: sourceA, endpointURL: "https://example.com/push", version: .v1_1,
                                               receiverStateId: PushCapabilities.unscopedReceiverStateId))
    }

    func testCorruptDayHashesReadAsNone() {
        XCTAssertEqual(PushNamespaceProgress.parseDayHashes("2026-08-18:zz"), [:])
        XCTAssertEqual(PushNamespaceProgress.parseDayHashes("2026-02-30:\(String(repeating: "a", count: 64))"), [:])
    }

    private func progressPrefix(store: MemoryPushStore, progress: PushNamespaceProgress) -> String {
        try? progress.saveProgress(PushStreams.hrSample, deviceId: "d", cursor: nil, sweep: .start)
        let key = store.snapshot.keys.first { $0.hasPrefix("append.hrSample.") }!
        for k in store.snapshot.keys { store.set(nil, forKey: k) }
        return String(key.split(separator: ".").prefix(3).joined(separator: "."))
    }
}
