import Foundation
import XCTest
@testable import StrandPush

/// Android's push is a transport around this package (`CorePushBridge.kt`), so what can still drift is the seam:
/// the names Kotlin maps the core's failure codes and endpoint problems to, and whether OkHttp sends exactly the
/// bytes and headers the core built. These oracles go to `android/app/src/test/resources/core_parity/`, where
/// `CoreParityTest.kt` runs Android's side over them. Rewrite with `NOOP_WRITE_PARITY=1 swift test --filter PushParity`.
final class PushParityOracleTests: XCTestCase {
    static let dir = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("android/app/src/test/resources/core_parity", isDirectory: true)

    struct Oracle {
        let name: String
        let inputs: [[String: Any]]
        let run: ([String: Any]) -> Any
    }

    static let token = "parity-token"

    static func transportInput(_ batch: PushBatch) -> [String: Any] {
        var headers = PushRequests.batchHeaders(token: "", contentEncoding: nil)
        headers["Authorization"] = nil
        return ["token": token, "body": batch.body.base64EncodedString(), "headers": headers]
    }

    static func oracles() throws -> [Oracle] {
        let hr = try PushProtocol.appendBatch(
            version: .v1_0, stream: PushStreams.hrSample, sourceId: AgentBridgeExample.sourceId, deviceId: "strap-a",
            startCursor: nil, records: (0..<3).map { i in
                PushAppendRecord(position: Int64(i + 1), key: ["ts": .int(1_797_400_000 + Int64(i))], data: ["bpm": .int(60 + Int64(i))])
            })
        return [
            Oracle(name: "PushWire.failureCodes",
                   inputs: PushFailureCode.allCases.map { ["code": $0.rawValue] },
                   run: { $0["code"] ?? NSNull() }),
            Oracle(name: "PushWire.endpointProblems",
                   inputs: PushEndpointPolicy.Problem.allCases.map { ["problem": $0.rawValue] },
                   run: { $0["problem"] ?? NSNull() }),
            // Android compresses the body and adds the token; the receiver must still see the core's bytes.
            Oracle(name: "PushWire.transport",
                   inputs: [transportInput(hr), transportInput(try AgentBridgeExample.batch())],
                   run: { input in
                       var headers = input["headers"] as? [String: String] ?? [:]
                       headers["Authorization"] = "Bearer \(input["token"] as? String ?? "")"
                       return ["body": input["body"] ?? NSNull(), "headers": headers, "contentEncoding": "gzip"]
                   }),
        ]
    }

    func testEveryPushOracleMatchesTheCore() throws {
        let write = ProcessInfo.processInfo.environment["NOOP_WRITE_PARITY"] == "1"
        for oracle in try Self.oracles() {
            let url = Self.dir.appendingPathComponent("\(oracle.name).json")
            if write {
                let cases = oracle.inputs.map { ["input": $0, "output": oracle.run($0)] }
                let data = try JSONSerialization.data(withJSONObject: ["function": oracle.name, "cases": cases],
                                                      options: [.prettyPrinted, .sortedKeys])
                try data.write(to: url)
                continue
            }
            let file = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
            let cases = try XCTUnwrap(file["cases"] as? [[String: Any]])
            let committed = cases.compactMap { $0["input"] as? [String: Any] }
            // A new failure code or problem must reach the oracle, or Android would never be asked about it.
            XCTAssertEqual(committed.map(Self.key), oracle.inputs.map(Self.key), "\(oracle.name): regenerate the oracle")
            for (i, c) in cases.enumerated() {
                let input = try XCTUnwrap(c["input"] as? [String: Any])
                let expected = c["output"] as? NSObject
                let actual = oracle.run(input) as? NSObject
                XCTAssertEqual(expected, actual, "\(oracle.name) case \(i)")
            }
        }
    }

    static func key(_ input: [String: Any]) -> String {
        (try? JSONSerialization.data(withJSONObject: input, options: [.sortedKeys]))
            .map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}
