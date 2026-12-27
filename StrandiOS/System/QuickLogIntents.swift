#if os(iOS)
import AppIntents
import Foundation
import StrandAnalytics
import StrandCore

// Coffee, mood and medication as Shortcuts actions beside "Log Water": each writes what the Log widget and the plus
// sheet write (`QuickLogWidgetBridge.store`). They carry no spoken phrase of their own, because the system takes ten
// App Shortcuts and `NOOPShortcuts` holds ten; they are in the Shortcuts app and on the Action button.

struct LogCoffeeIntent: AppIntent {
    static let title: LocalizedStringResource = "Log Coffee"
    static let description = IntentDescription("Log a cup of coffee now, with its caffeine in milligrams.")
    static let openAppWhenRun = false

    @Parameter(title: "Caffeine (mg)", default: 80)
    var milligrams: Int

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard (1...1000).contains(milligrams) else { throw QuickLogShortcutError.implausible }
        guard let repo = await BackupDataIntent.repository() else { throw QuickLogShortcutError.notRunning }
        guard await QuickLogWidgetBridge.store(repo: repo, id: QuickLog.coffee, token: UUID().uuidString,
                                               amount: Double(milligrams), unit: JournalUnit.mg.rawValue, scale: nil) != nil
        else { throw QuickLogShortcutError.notSaved }
        await QuickLogWidgetBridge.refresh(repo: repo)
        return .result(dialog: "Logged a coffee with \(milligrams) mg of caffeine.")
    }
}

struct LogMoodIntent: AppIntent {
    static let title: LocalizedStringResource = "Log Mood"
    static let description = IntentDescription("Log how today feels, from 1 (bad) to 5 (very good).")
    static let openAppWhenRun = false

    @Parameter(title: "Mood (1 to 5)", inclusiveRange: (1, 5))
    var mood: Int

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard (1...5).contains(mood) else { throw QuickLogShortcutError.implausible }
        guard let repo = await BackupDataIntent.repository() else { throw QuickLogShortcutError.notRunning }
        guard await QuickLogWidgetBridge.store(repo: repo, id: QuickLog.mood, token: UUID().uuidString, amount: nil,
                                               unit: nil, scale: mood) != nil else { throw QuickLogShortcutError.notSaved }
        await QuickLogWidgetBridge.refresh(repo: repo)
        let word = JournalBook.steps(QuickLog.mood, languageTag: JournalLanguage.tag).first { $0.value == mood }?.word ?? "\(mood)"
        return .result(dialog: "Logged your mood: \(word).")
    }
}

/// A medication from the wearer's journal, with the amount taken last.
struct MedicationEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Medication"
    static let defaultQuery = MedicationQuery()
    var id: String
    var name: String
    var detail: String?
    var amount: Double?
    var unit: String?

    var displayRepresentation: DisplayRepresentation {
        if let detail { return DisplayRepresentation(title: "\(name)", subtitle: "\(detail)") }
        return DisplayRepresentation(title: "\(name)")
    }
}

struct MedicationQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [MedicationEntity] {
        await all().filter { identifiers.contains($0.id) }
    }
    func suggestedEntities() async throws -> [MedicationEntity] { await all() }

    @MainActor
    private func all() async -> [MedicationEntity] {
        guard let repo = await BackupDataIntent.repository(), let board = await QuickLogWidgetBridge.board(repo: repo) else { return [] }
        return board.items.filter(\.medication).map {
            MedicationEntity(id: $0.id, name: $0.name, detail: $0.detail, amount: $0.amount, unit: $0.unit)
        }
    }
}

struct LogMedicationIntent: AppIntent {
    static let title: LocalizedStringResource = "Log Medication"
    static let description = IntentDescription("Log a medication from your journal now, with the amount you entered last.")
    static let openAppWhenRun = false

    @Parameter(title: "Medication")
    var medication: MedicationEntity

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let repo = await BackupDataIntent.repository() else { throw QuickLogShortcutError.notRunning }
        guard await QuickLogWidgetBridge.store(repo: repo, id: medication.id, token: UUID().uuidString,
                                               amount: medication.amount, unit: medication.unit, scale: nil) != nil
        else { throw QuickLogShortcutError.notSaved }
        await QuickLogWidgetBridge.refresh(repo: repo)
        let name = medication.name
        return .result(dialog: "Logged \(name).")
    }
}
#endif
