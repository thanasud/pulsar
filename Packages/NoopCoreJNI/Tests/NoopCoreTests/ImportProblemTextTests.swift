import XCTest
import StrandImport
import WhoopStore
@testable import NoopCore

/// The words of a failed import: every cause has its own for every import, and Android gets the iPhone's with the
/// technical text beside them, not in them.
final class ImportProblemTextTests: XCTestCase {
    func testEveryCauseHasItsOwnWordsForEveryImport() {
        for source in ImportProblemText.Source.allCases {
            // For a table, a list or a workout file "wrong file" and "nothing usable" are one finding.
            let same = [.nutrition, .lifting, .activity, .markers].contains(source) ? 1 : 0
            let texts = Set(ImportProblem.allCases.map { ImportProblemText.message($0, source) })
            XCTAssertEqual(texts.count, ImportProblem.allCases.count - same, source.rawValue)
        }
        let wrong = Set([.whoop, .appleHealth, .xiaomi, .wearable].map { ImportProblemText.message(.wrongFile, $0) })
        XCTAssertEqual(wrong.count, 4, "the right file is another one for each import")
    }

    func testAndroidGetsTheWordsForACauseItSawItself() async {
        let full = await CoreCall.run("import.problemText", #"{"problem":"noSpace","source":"xiaomi"}"#)
        XCTAssertEqual(full, CoreRead.json(["message": ImportProblemText.message(.noSpace, .xiaomi)]))
        let odd = await CoreCall.run("import.problemText", #"{"problem":"blue","source":"whoop"}"#)
        XCTAssertEqual(odd, CoreRead.json(["message": ImportProblemText.message(.unknown, .whoop)]))
    }

    func testAWrongFileFailsWithWordsForTheScreenAndADetailForTheLog() async throws {
        let store = try await WhoopStore.inMemory()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Anna-\(UUID().uuidString).zip")
        try Data("not a zip".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        for source in ["whoop", "appleHealth", "xiaomi", "wearable"] {
            let answer = await CoreImport.run(kind: source, path: file.path, deviceId: "d", store: store)
            let wire = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(answer.utf8)) as? [String: String])
            XCTAssertEqual(wire["error"], "wrongFile", source)
            XCTAssertEqual(wire["message"], ImportProblemText.message(.wrongFile, try XCTUnwrap(.init(rawValue: source))))
            XCTAssertFalse(try XCTUnwrap(wire["detail"]).contains("Anna"))
        }
    }

    /// A WHOOP export with its tables but no row in them used to end as a successful import of nothing.
    func testAnExportWithoutARowIsNotASuccess() async throws {
        let store = try await WhoopStore.inMemory()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("empty-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("Cycle start time,Cycle end time,Recovery score %\n".utf8)
            .write(to: folder.appendingPathComponent("physiological_cycles.csv"))
        let answer = await CoreImport.run(kind: "whoop", path: folder.path, deviceId: "d", store: store)
        XCTAssertTrue(answer.contains(#""error":"nothingUsable""#), answer)
    }
}
