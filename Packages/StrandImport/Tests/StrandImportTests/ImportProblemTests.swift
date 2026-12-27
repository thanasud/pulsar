import XCTest
import GRDB
import ZIPFoundation
@testable import StrandImport

/// What went wrong with a chosen file, told apart by real archives: the importers report "half a zip", "a locked zip"
/// and "not a zip" as one error, and a zip of holiday pictures used to import as "0 records".
final class ImportProblemTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("import-problem-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    private func zip(_ entries: [(String, String)], named name: String = "export.zip",
                     packed: Bool = false) throws -> URL {
        let url = dir.appendingPathComponent(name)
        let archive = try Archive(url: url, accessMode: .create)
        for (path, text) in entries {
            let data = Data(text.utf8)
            try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count),
                                 compressionMethod: packed ? .deflate : .none) { position, size in
                data.subdata(in: Int(position)..<Int(position) + size)
            }
        }
        return url
    }

    private func edit(_ url: URL, _ change: (inout [UInt8]) -> Void) throws {
        var bytes = [UInt8](try Data(contentsOf: url))
        change(&bytes)
        try Data(bytes).write(to: url)
    }

    /// Sets the encryption bit of every entry, in the headers and in the directory, as a real locked zip has it.
    private func lock(_ url: URL) throws {
        try edit(url) { bytes in
            for i in 0..<bytes.count - 10 where bytes[i] == 0x50 && bytes[i + 1] == 0x4B {
                if bytes[i + 2] == 0x03, bytes[i + 3] == 0x04 { bytes[i + 6] |= 1 }
                if bytes[i + 2] == 0x01, bytes[i + 3] == 0x02 { bytes[i + 8] |= 1 }
            }
        }
    }

    private func problem(_ url: URL, _ run: (URL) throws -> Void) -> ImportProblem? {
        do { try run(url); return nil } catch { return ImportFailure(error, file: url).problem }
    }
    private func whoop(_ url: URL) -> ImportProblem? { problem(url) { _ = try WhoopExportImporter().import(from: $0) } }
    private func health(_ url: URL) -> ImportProblem? { problem(url) { _ = try AppleHealthImporter().import(from: $0) } }
    private func wearable(_ url: URL) -> ImportProblem? { problem(url) { _ = try WearableExportImporter().import(from: $0) } }
    private func xiaomi(_ url: URL) -> ImportProblem? { problem(url) { _ = try XiaomiBandImporter().import(from: $0) } }

    private let cycles = "Cycle start time,Cycle end time,Recovery score %\n2026-01-01 22:00:00,2026-01-02 22:00:00,50\n"

    func testAnotherZipIsTheWrongFileForEverySource() throws {
        let url = try zip([("photos/readme.txt", "holiday")])
        XCTAssertEqual([whoop(url), health(url), wearable(url), xiaomi(url)], Array(repeating: .wrongFile, count: 4))
    }

    func testAZipWithoutItsEndIsUnfinishedForEverySource() throws {
        let url = try zip([("physiological_cycles.csv", String(repeating: cycles, count: 40))])
        try edit(url) { $0.removeLast($0.count / 2) }
        XCTAssertEqual([whoop(url), health(url), wearable(url), xiaomi(url)], Array(repeating: .unfinished, count: 4))
        let empty = dir.appendingPathComponent("empty.zip")
        try Data().write(to: empty)
        XCTAssertEqual(whoop(empty), .unfinished)
    }

    func testALockedZipAsksForNoPassword() throws {
        let url = try zip([("physiological_cycles.csv", cycles), ("export.xml", "<HealthData/>"), ("sleep.json", "{}")])
        try lock(url)
        XCTAssertEqual([whoop(url), health(url), wearable(url), xiaomi(url)], Array(repeating: .passwordProtected, count: 4))
    }

    func testAPageOrAPictureNamedZipIsTheWrongFile() throws {
        let url = dir.appendingPathComponent("export.zip")
        try Data("<!doctype html><title>Sign in</title>".utf8).write(to: url)
        XCTAssertEqual([whoop(url), health(url), wearable(url), xiaomi(url)], Array(repeating: .wrongFile, count: 4))
    }

    func testATableThatCannotBeReadIsDamagedNotTheWrongFile() throws {
        for (name, run) in [("physiological_cycles.csv", whoop), ("export.xml", health)] {
            let url = try zip([(name, cycles)], named: "\(name).zip", packed: true)
            // The first byte of the packed contents, behind the 30 byte header and the name: no packed block begins so.
            try edit(url) { $0[30 + name.utf8.count] = 0xFF }
            XCTAssertEqual(run(url), .damaged, name)
        }
    }

    func testAMissingFileAndOurasHeartRateLogAreNamed() throws {
        XCTAssertEqual(whoop(dir.appendingPathComponent("gone.zip")), .fileMissing)
        let log = dir.appendingPathComponent("heartrate.csv")
        try Data("timestamp,bpm,source\n2026-01-01T00:00:00+00:00,60,awake\n".utf8).write(to: log)
        XCTAssertEqual(wearable(log), .heartRateLogOnly)
    }

    func testAFullDiskIsNamedHoweverItIsSpelled() {
        let posix = NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))
        for error: Error in [CocoaError(.fileWriteOutOfSpace), posix, DatabaseError(resultCode: .SQLITE_FULL),
                             NSError(domain: NSCocoaErrorDomain, code: 512, userInfo: [NSUnderlyingErrorKey: posix])] {
            XCTAssertEqual(ImportProblem.classify(error), .noSpace)
        }
        XCTAssertEqual(ImportProblem.classify(NSError(domain: "other", code: 1)), .unknown)
    }

    /// The log of a failed import names the cause and no path or file name.
    func testTheTechnicalTextCarriesNoFileName() throws {
        let url = dir.appendingPathComponent("Anna private.zip")
        try Data("x".utf8).write(to: url)
        for run in [{ _ = try WhoopExportImporter().import(from: $0) }, { _ = try WearableExportImporter().import(from: $0) },
                    { _ = try AppleHealthImporter().import(from: $0) }] as [(URL) throws -> Void] {
            for file in [url, dir.appendingPathComponent("Anna gone.zip")] {
                XCTAssertThrowsError(try run(file)) { XCTAssertFalse(ImportFailure($0, file: file).technical.contains("Anna")) }
            }
        }
    }

    /// A Health app in another language may name the root file in it; the zip is read like the unpacked folder.
    func testAHealthExportNamedInAnotherLanguageIsRead() throws {
        let xml = """
        <?xml version="1.0"?><HealthData><Record type="HKQuantityTypeIdentifierStepCount" sourceName="iPhone" unit="count" \
        startDate="2026-01-01 10:00:00 +0000" endDate="2026-01-01 10:05:00 +0000" value="100"/></HealthData>
        """
        let url = try zip([("apple_health_export/экспорт.xml", xml), ("apple_health_export/clinical/other.xml", "<a/>")])
        XCTAssertEqual(try AppleHealthImporter().import(from: url).summary.recordCount, 1)
    }
}
