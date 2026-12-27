import Foundation
import SemanticMemory
import StrandAnalytics

// The coach's letters (2026-12-12, "Briefe"): the weekly review written by the coach in its own voice, from the week's
// figures and what the memory recalls about the wearer, and the chat a letter opens. Shared by both phones.

/// The rules a letter is written under, on top of the persona.
enum CoachLetterWriting {
    /// The last letter the coach tried to write, so a check that repeats never asks twice.
    static let attemptKey = "messages.letters.attempt"

    /// What `attemptKey` holds: the letter and the app's words it was written from. New figures for the same week
    /// change the words, the inbox drops the coach's old prose (`AppMessageInbox.upsert`), and this lets it write once
    /// more. Android keeps the same value (`WeekRecapNotifier`).
    static func attempt(id: String, body: String) -> String { id + "|" + body }

    static let rules = """
    Write a short personal letter to the wearer about the week described below, in two or three short paragraphs \
    separated by a blank line. Warm and plain, like a coach who knows them: start with the week as it was, then one \
    thing worth noticing, then one small idea for the coming week. Use only the figures given under Evidence and what \
    the Memory says; never invent a number, never claim a cause, never diagnose, never name a medicine. No greeting \
    line and no signature: the page adds both. No headings, no lists, no tables, no technical terms.
    """

    /// The question the memory is asked for a week's letter: what the wearer said and did around these days.
    static func recallQuestion(weekStart: String) -> String {
        "Week of \(weekStart): sleep, Charge, training, how I felt, journal, plans and goals"
    }

    /// The model's reply as paragraphs, every one checked against the evidence like the inbox messages; nil when
    /// nothing is left.
    static func paragraphs(_ reply: String, evidence: [String], maxParagraphs: Int = 4,
                           defaults: UserDefaults = .standard) -> String? {
        let blocks = reply.replacingOccurrences(of: "\r", with: "")
            .components(separatedBy: "\n\n")
            .map { $0.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { ForgeNoteFigures.guarded($0, sources: evidence, defaults: defaults) }
            .filter { !$0.isEmpty }
        return blocks.isEmpty ? nil : blocks.prefix(maxParagraphs).joined(separator: "\n")
    }
}

extension AICoachEngine {
    /// Whether a letter may offer "Talk about it": the coach is on and connected. Without it the chat cannot answer.
    var canChat: Bool { CoachFeaturePrefs.isEnabled && isConfigured }

    /// Whether the coach may write a letter now: on, proactive, connected and allowed to read the data.
    var canWriteLetter: Bool {
        CoachFeaturePrefs.isEnabled && proactiveLevel != .off && isConfigured && dataConsent
    }

    /// The coach's own words for a letter of `kind` (its app words in `body`), or nil when the coach may not write
    /// or the words did not survive the check. One cheap model call; the memory adds what the wearer said that week.
    func writeLetter(kind: AppMessageKind, id: String, body: String,
                     defaults: UserDefaults = .standard) async -> String? {
        guard kind.isLetter, canWriteLetter, !sending else { return nil }
        let evidence = [body]
        var memoryText = ""
        if kind == .weekRecap {
            let weekStart = id.split(separator: ":").last.map(String.init) ?? ""
            memoryText = await semanticRecall(CoachLetterWriting.recallQuestion(weekStart: weekStart))
        }
        let misfit = await letterFeedbackClause()
        let system = persona.systemPreamble + "\n\n" + ForgeCoachNotes.voiceClause + "\n\n"
            + CoachLetterWriting.rules + "\n\n" + (misfit.isEmpty ? "" : misfit + "\n\n")
            + CoachReplyLanguage.current.promptClause
        var user = "Evidence:\n" + evidence.map { "- " + $0 }.joined(separator: "\n")
        if !memoryText.isEmpty { user += "\n\nMemory:\n" + memoryText }
        guard let reply = await cheapComplete(system: system, user: user, role: .cardAnalysis) else { return nil }
        return CoachLetterWriting.paragraphs(reply, evidence: evidence + [memoryText], defaults: defaults)
    }

    /// "Talk about it" under a letter: the chat that holds it, or a new one that opens with it, so the next question has
    /// it to hand either way.
    func openLetter(title: String, text: String) {
        if let held = CoachDayChat.holding(text, in: conversations), focusConversation(containing: held) {
            openChatFullHeight = true
            return
        }
        newConversation()
        messages.append(ChatMessage(role: .assistant, text: title + "\n\n" + text, origin: .nudge))
        openChatFullHeight = true
    }
}
