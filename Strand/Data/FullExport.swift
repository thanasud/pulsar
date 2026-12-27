import Foundation
#if canImport(AppKit)
import AppKit
#endif
import UniformTypeIdentifiers
import StrandCore
import WhoopStore

// Analysis migration required: no. Reads stored rows into files; no stored or derived value changes.

/// "Export everything" on the Apple apps (decision 4 of 2026-12-17): the store as readable files through the core's
/// `ReadableExport`, the same files Android writes, plus the goals and the coach's conversations
/// (`ReadableExportExtras`, shared with the Android core). Staged in NOOP's scratch folder, zipped, handed to the save
/// panel or the document picker, and removed again.
enum FullExport {
    enum Result {
        case exported(URL)
        case cancelled
        case failure(String)
    }

    /// What "Include raw strap data" adds, or nil when the store cannot be read.
    static func rawEstimate(repo: Repository) async -> ReadableExport.RawEstimate? {
        guard let store = await repo.storeHandle() else { return nil }
        return try? await ReadableExport.rawEstimate(store: store)
    }

    /// Writes the export and offers it to save. `progress` hears (files done, files in all) off the main actor.
    @MainActor
    static func run(repo: Repository, includeRaw: Bool,
                    progress: @escaping @Sendable (Int, Int) -> Void = { _, _ in }) async -> Result {
        guard let store = await repo.storeHandle() else {
            return .failure(String(localized: "Couldn't open the local store."))
        }
        let dayKey = Repository.localDayKey(Date())
        let name = ReadableExport.archiveName(dayKey: dayKey)
        let work = NoopScratch.subdirectory("noop-export-\(UUID().uuidString)")
        let folder = work.appendingPathComponent("NOOP-export-\(dayKey)", isDirectory: true)
        let archive = work.appendingPathComponent(name)
        let extraFiles = ReadableExportExtras.make()
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let options = ReadableExport.Options(includeRaw: includeRaw, appVersion: version)
        defer { try? FileManager.default.removeItem(at: work) }
        do {
            // Reading and zipping take seconds to minutes with the raw streams; off the main actor, only paths and
            // values cross.
            try await Task.detached(priority: .utility) {
                _ = try await ReadableExport.writeFolder(store: store, to: folder, options: options, extras: extraFiles,
                                                         progress: progress)
                try ReadableExport.zip(folder: folder, to: archive)
            }.value
        } catch {
            return .failure(BackupProblemText.say(BackupProblemText.code(writing: error), restoring: false))
        }

        #if os(macOS)
        let panel = NSSavePanel()
        panel.title = String(localized: "Export everything")
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = [.zip]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let dest = panel.url else { return .cancelled }
        do {
            if FileManager.default.fileExists(atPath: dest.path) {
                _ = try FileManager.default.replaceItemAt(dest, withItemAt: archive)
            } else {
                try FileManager.default.moveItem(at: archive, to: dest)
            }
            return .exported(dest)
        } catch {
            return .failure(BackupProblemText.say(BackupProblemText.code(writing: error), restoring: false))
        }
        #else
        guard let dest = await DocumentPicker.export(archive) else { return .cancelled }
        return .exported(dest)
        #endif
    }
}
