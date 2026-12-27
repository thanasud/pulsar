import Foundation
import GRDB
import ZIPFoundation

/// Why a chosen file could not be imported, as far as it matters to the person who chose it. The screens turn it into
/// words and a next step (`ImportProblemText`, one text for both phones); the technical text stays for the log.
public enum ImportProblem: String, Codable, CaseIterable, Sendable {
    /// The file is gone or may not be read any more.
    case fileMissing
    /// Readable, but not the export that was asked for.
    case wrongFile
    /// A .zip whose end is missing: a download or a copy that did not finish.
    case unfinished
    case passwordProtected
    /// The right kind of file, with contents that cannot be read.
    case damaged
    case tooLarge
    /// This device has no room for the import.
    case noSpace
    /// The right export, without anything NOOP can use.
    case nothingUsable
    /// Oura's raw heart-rate log alone (#857).
    case heartRateLogOnly
    /// NOOP's own database did not open.
    case storeUnavailable
    /// Nothing above fits; claims no cause.
    case unknown

    /// The problem behind `error`. `file` is what was imported: a failed archive is looked at once more, since "not a
    /// zip", "half a zip" and "a locked zip" reach the importers as the same error.
    public static func classify(_ error: Error, file: URL? = nil) -> ImportProblem {
        if let failure = error as? ImportFailure { return failure.problem }
        if isOutOfSpace(error) { return .noSpace }
        switch error {
        case let error as ImportError:
            let archive = file.map(ZipState.init) ?? .notAZip
            switch error {
            case .fileNotFound: return .fileMissing
            case .notAZipOrFolder:
                switch archive {
                case .notAZip: return .wrongFile
                case .unfinished: return .unfinished
                case .locked: return .passwordProtected
                case .complete:
                    // Opened, so what is inside is the matter; without a file to look at, nothing more is known.
                    return .damaged
                }
            case .missingEntry: return archive == .locked ? .passwordProtected : .wrongFile
            case .emptyExport: return archive == .locked ? .passwordProtected : .nothingUsable
            case .xmlParseFailed, .damagedEntry: return .damaged
            case .tooLarge: return .tooLarge
            case .heartRateLogOnly: return .heartRateLogOnly
            }
        case let error as DatabaseError:
            // A Mi Fitness file is a database: "not a database" and "malformed" are about it, not about NOOP's store.
            switch error.resultCode {
            case .SQLITE_NOTADB: return .wrongFile
            case .SQLITE_CORRUPT: return .damaged
            default: return .unknown
            }
        default:
            break
        }
        let cocoa = error as NSError
        guard cocoa.domain == NSCocoaErrorDomain else { return .unknown }
        switch CocoaError.Code(rawValue: cocoa.code) {
        case .fileNoSuchFile, .fileReadNoSuchFile, .fileReadNoPermission, .fileReadUnknown: return .fileMissing
        case .fileReadTooLarge: return .tooLarge
        default: return .unknown
        }
    }

    /// A full disk, however the layer below spelled it.
    public static func isOutOfSpace(_ error: Error) -> Bool {
        if let database = error as? DatabaseError { return database.resultCode == .SQLITE_FULL }
        var next: NSError? = error as NSError
        for _ in 0..<4 {
            guard let current = next else { return false }
            if current.domain == NSCocoaErrorDomain, current.code == CocoaError.Code.fileWriteOutOfSpace.rawValue { return true }
            if current.domain == NSPOSIXErrorDomain, current.code == Int(ENOSPC) { return true }
            next = current.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }
}

/// An import that failed, with its cause and the technical text for the log. The text never carries a path or a file
/// name: a shared log must not tell what somebody's files are called.
public struct ImportFailure: Error, Equatable, Sendable {
    public let problem: ImportProblem
    public let technical: String

    public init(problem: ImportProblem, technical: String) {
        self.problem = problem
        self.technical = technical
    }

    /// `file` must still exist: it is looked at to tell the archive problems apart.
    public init(_ error: Error, file: URL? = nil) {
        if let failure = error as? ImportFailure { self = failure; return }
        problem = .classify(error, file: file)
        technical = Self.technicalText(error)
    }

    private static func technicalText(_ error: Error) -> String {
        switch error {
        case ImportError.fileNotFound: return "file not found"
        case ImportError.notAZipOrFolder: return "not a readable folder or zip"
        case let error as ImportError: return error.description
        case let error as DatabaseError: return "SQLite \(error.extendedResultCode.rawValue)"
        case let error as Archive.ArchiveError: return "zip \(error)"
        default:
            let error = error as NSError
            return "\(error.domain) \(error.code)"
        }
    }
}

/// What a failed archive looks like from the outside. Reads its first bytes and its directory, never its contents.
enum ZipState: Equatable {
    case notAZip, unfinished, locked, complete

    init(_ url: URL) {
        guard let handle = try? FileHandle(forReadingFrom: url) else { self = .notAZip; return }
        defer { try? handle.close() }
        let head = [UInt8]((try? handle.read(upToCount: 8)) ?? Data())
        // An empty file is a download that never began to arrive.
        guard !head.isEmpty else { self = .unfinished; return }
        guard head.count >= 4, head[0] == 0x50, head[1] == 0x4B else { self = .notAZip; return }
        let size = (try? handle.seekToEnd()) ?? 0
        // The end record is the last thing in a zip, behind it only a comment of at most 65535 bytes.
        let tailStart = size > 65_557 ? size - 65_557 : 0
        guard (try? handle.seek(toOffset: tailStart)) != nil,
              let tail = try? handle.readToEnd().map({ [UInt8]($0) }),
              let end = Self.lastIndex(of: [0x50, 0x4B, 0x05, 0x06], in: tail), end + 20 <= tail.count else {
            self = .unfinished; return
        }
        // Bit 0 of an entry's flags says it is encrypted. The first entry stands in the header itself; the others in
        // the directory, which a zip larger than 4 GB keeps elsewhere, so there only the first is known.
        if head.count >= 7, head[2] == 0x03, head[6] & 1 == 1 { self = .locked; return }
        let count = Int(tail[end + 10]) | (Int(tail[end + 11]) << 8)
        let length = Self.int32(tail, end + 12), offset = Self.int32(tail, end + 16)
        guard offset != 0xFFFF_FFFF, length < 64 << 20, (try? handle.seek(toOffset: UInt64(offset))) != nil,
              let directory = try? handle.read(upToCount: length).map({ [UInt8]($0) }) else { self = .complete; return }
        var at = 0
        for _ in 0..<count {
            guard at + 46 <= directory.count, directory[at] == 0x50, directory[at + 1] == 0x4B else { break }
            if directory[at + 8] & 1 == 1 { self = .locked; return }
            at += 46 + [28, 30, 32].reduce(0) { $0 + (Int(directory[at + $1]) | (Int(directory[at + $1 + 1]) << 8)) }
        }
        self = .complete
    }

    private static func int32(_ bytes: [UInt8], _ at: Int) -> Int {
        (0..<4).reduce(0) { $0 | (Int(bytes[at + $1]) << (8 * $1)) }
    }

    private static func lastIndex(of mark: [UInt8], in bytes: [UInt8]) -> Int? {
        guard bytes.count >= mark.count else { return nil }
        return stride(from: bytes.count - mark.count, through: 0, by: -1).first { Array(bytes[$0..<$0 + mark.count]) == mark }
    }
}
