import Foundation
import WhoopStore
import XCTest
@testable import NoopCore

/// How often each read of Today and the other tabs asks the database, how many of those questions are the same one
/// again, and how long the read takes. Off by default: `NOOP_READ_BENCH=<file>` writes the table (the figures in
/// `docs/fork/performance.md` come from here), `NOOP_READ_DETAIL=1` adds every statement asked more than once.
@MainActor
final class CoreReadMeasurementTests: XCTestCase {
    /// Writes every operation's answer over one store file, for holding two builds of the core against each other:
    /// `NOOP_READ_DUMP=<folder>` and `NOOP_READ_STORE=<file>`, which is seeded when it does not exist yet.
    func testDumpAnswers() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let out = environment["NOOP_READ_DUMP"], let path = environment["NOOP_READ_STORE"] else {
            throw XCTSkip("set NOOP_READ_DUMP to a folder and NOOP_READ_STORE to a file")
        }
        let isNew = !FileManager.default.fileExists(atPath: path)
        CoreReadFixture.forgetHeldAdvice(after: self)
        XCTAssertEqual(ShadowSession.start(path: path, deviceId: CoreReadFixture.deviceId), 0)
        addTeardownBlock { ShadowSession.stop() }
        let store = try XCTUnwrap(ShadowSession.storeAndPath?.0)
        if isNew { try await CoreReadFixture.seed(store, heartRateDays: 28, heartRateStepS: 5) }
        for (name, op, args) in CoreReadFixture.operations {
            try await CoreCall.run(op, args).write(toFile: "\(out)/\(name).json", atomically: true, encoding: .utf8)
        }
    }

    func testMeasure() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let out = environment["NOOP_READ_BENCH"] else { throw XCTSkip("set NOOP_READ_BENCH to a file") }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("readbench-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { ShadowSession.stop(); try? FileManager.default.removeItem(at: dir) }
        CoreReadFixture.forgetHeldAdvice(after: self)
        XCTAssertEqual(ShadowSession.start(path: dir.appendingPathComponent("core.sqlite").path,
                                           deviceId: CoreReadFixture.deviceId), 0)
        let store = try XCTUnwrap(ShadowSession.storeAndPath?.0)
        try await CoreReadFixture.seed(store, heartRateDays: 28, heartRateStepS: 5)
        if let only = environment["NOOP_READ_LOOP"], let it = CoreReadFixture.operations.first(where: { $0.name == only }) {
            // For a profiler: one read over and over for twelve seconds.
            let until = Date().addingTimeInterval(12)
            while Date() < until { _ = await CoreCall.run(it.op, it.args) }
            return
        }
        let log = try StatementLog(store)
        var table = "operation\tstatements\trepeated\tsql ms\tmedian ms\tanswer bytes\n", detail = ""
        for (name, op, args) in CoreReadFixture.operations {
            _ = await CoreCall.run(op, args)
            log.take()
            let answer = await CoreCall.run(op, args)
            let asked = log.take()
            var times: [Double] = []
            for _ in 0..<5 {
                let start = DispatchTime.now()
                _ = await CoreCall.run(op, args)
                times.append(Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1e6)
            }
            log.take()
            let repeats = Dictionary(grouping: asked, by: \.full)
            let sqlMs = asked.reduce(0) { $0 + $1.seconds } * 1000
            table += "\(name)\t\(asked.count)\t\(asked.count - repeats.count)\t\(String(format: "%.1f", sqlMs))\t"
                + "\(String(format: "%.1f", times.sorted()[2]))\t\(answer.utf8.count)\n"
            guard environment["NOOP_READ_DETAIL"] != nil else { continue }
            detail += "\n== \(name) \(answer.prefix(160))\n"
            for (sql, group) in Dictionary(grouping: asked, by: \.sql).sorted(by: { a, b in
                a.value.reduce(0) { $0 + $1.seconds } > b.value.reduce(0) { $0 + $1.seconds } }) {
                let distinct = Set(group.map(\.full)).count
                let ms = group.reduce(0) { $0 + $1.seconds } * 1000
                detail += "\(group.count)x (\(distinct) distinct) \(String(format: "%.2f", ms)) ms "
                    + "\(sql.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(240))\n"
                if group.count > 1 {
                    for (full, same) in Dictionary(grouping: group, by: \.full).sorted(by: { $0.value.count > $1.value.count }).prefix(4) {
                        let flat = full.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                        detail += "      \(same.count)x …\(flat.suffix(130))\n"
                    }
                }
            }
        }
        try (table + detail).write(toFile: out, atomically: true, encoding: .utf8)
    }
}
