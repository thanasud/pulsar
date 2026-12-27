import XCTest
import StrandCore
import StrandImport
@testable import NoopCore

/// A failed backup, restore or export in plain words: every code has its own cause, and no code reaches the screen.
final class BackupProblemTextTests: XCTestCase {
    func testEveryRestoreFailureHasItsProblem() {
        let cases: [(BackupArchive.RestoreFailure, BackupProblemText.Problem)] = [
            (.archiveUnreadable("zip"), .unreadable), (.noDatabaseEntry, .notBackup), (.notSQLite, .notBackup),
            (.foreignBackup, .notBackup), (.damaged(complaint: "page 5"), .damaged), (.contentDamaged, .damaged),
            (.copyFailedKept("EIO"), .notWritten), (.postRestoreRolledBack(complaint: "page 5"), .rolledBack),
            (.postRestoreRemoved(complaint: "page 5"), .removed), (.importFailed("EBUSY"), .notRestored),
            (.copyFailedKept(BackupArchive.noSpaceCause), .noSpace), (.importFailed(BackupArchive.noSpaceCause), .noSpace),
        ]
        for (failure, expected) in cases {
            let code = BackupProblemText.code(failure)
            XCTAssertEqual(BackupProblemText.problem(code: code, restoring: true), expected, code)
        }
    }

    func testEveryWriteFailureHasItsProblem() {
        let full = CocoaError(.fileWriteOutOfSpace)
        let cases: [(Error, BackupProblemText.Problem)] = [
            (BackupArchive.WriteError.integrity(complaint: "page 5"), .dataDamaged),
            (BackupArchive.WriteError.incomplete, .incomplete), (BackupArchive.WriteError.unverified, .unverified),
            (BackupArchive.WriteError.snapshot(complaint: BackupArchive.cause(full)), .noSpace), (full, .noSpace),
            (CocoaError(.fileWriteNoPermission), .notSaved),
        ]
        for (error, expected) in cases {
            let code = BackupProblemText.code(writing: error)
            XCTAssertEqual(BackupProblemText.problem(code: code, restoring: false), expected, code)
        }
    }

    func testEveryProblemHasItsOwnWords() {
        XCTAssertEqual(Set(BackupProblemText.Problem.allCases.map(BackupProblemText.message)).count,
                       BackupProblemText.Problem.allCases.count)
    }

    /// Codes Android adds itself, and one nobody knows: the words claim no cause and never show the code.
    func testAndroidGetsWordsForItsOwnCodes() async throws {
        for (code, restoring, expected) in [("openInput", true, BackupProblemText.Problem.fileMissing), ("noCore", false, .storeUnavailable),
                                            ("inputMigration", false, .entriesUnread), ("write:EIO", false, .notSaved),
                                            ("blue:EIO", true, .notRestored)] {
            let answer = await CoreCall.run("backup.problemText", #"{"code":"\#(code)","restoring":\#(restoring)}"#)
            XCTAssertEqual(answer, CoreRead.json(["message": BackupProblemText.message(expected)]))
            XCTAssertFalse(BackupProblemText.message(expected).contains("EIO"))
        }
    }

    func testTheCodeIsKeptForTheReport() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "backup-problem-\(UUID().uuidString)"))
        let words = BackupProblemText.say("importFailed:EBUSY", restoring: true, defaults: defaults)
        XCTAssertEqual(words, BackupProblemText.message(.notRestored))
        XCTAssertEqual(defaults.string(forKey: BackupProblemText.lastCodeKey), "importFailed:EBUSY")
    }
}
