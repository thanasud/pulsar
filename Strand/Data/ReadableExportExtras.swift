import Foundation
import StrandCore

// Analysis migration required: no. Reads stored goals and conversations into files; nothing stored changes.

/// The two files of "Export everything" that live outside the store (package E, 2026-12-17): the goals, kept in
/// the goal preferences, and the coach's conversations, kept in the coach's own file. One builder for both apps
/// (the Android core reaches it through `export.readable.write`), so the two write the same `goals.json` and
/// `coach_conversations.json`.
enum ReadableExportExtras {
    static func make(goals: any GoalPreferenceStorage = GoalPreferences.standard) -> [ReadableExport.Extra] {
        var extras: [ReadableExport.Extra] = []
        if let data = GoalBackupBundle.readableJSON(from: goals) {
            extras.append(.init(kind: .goals, data: data))
        }
        let conversations = CoachConversationStore.load()
        if !conversations.isEmpty {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            if let data = try? encoder.encode(conversations) {
                extras.append(.init(kind: .coachConversations, data: data))
            }
        }
        return extras
    }
}
