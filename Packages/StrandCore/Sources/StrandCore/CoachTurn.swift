// i18n: table — the status words are catalogue keys; `CoachThinkingLine` looks them up.
import Foundation

/// Visible phase of a coach turn. Read by both the transcript status line and the header.
public enum CoachPhase: Equatable, Sendable {
    case idle
    case readingData
    case thinking
    case using(toolKey: String)
    case writing
    case listening
}

/// Snapshot of the currently active coach turn.
public struct CoachTurnState: Equatable, Sendable {
    public let id: UUID
    public let asked: Bool
    public var phase: CoachPhase
    public var since: Date

    public init(id: UUID = UUID(), asked: Bool, phase: CoachPhase, since: Date) {
        self.id = id
        self.asked = asked
        self.phase = phase
        self.since = since
    }
}

/// Why a coach turn ended.
public enum CoachTurnOutcome: Equatable, Sendable {
    case completed
    case stopped
    case cutOff
    case failed
}

/// Pure rules for coach turn phases, queue draining and status labels.
public enum CoachTurn {
    /// Seconds in a single phase before the status switches to the "still working" copy.
    public static let slowThreshold: TimeInterval = 10

    /// Returns the next queued item to send at the end of a turn.
    /// Drains after every turn (asked or not), except when an asked turn failed.
    public static func next<Item>(queue: [Item], asked: Bool, failed: Bool) -> Item? {
        guard !queue.isEmpty else { return nil }
        if asked && failed { return nil }
        return queue.first
    }

    /// Whether a turn outcome should trigger queue draining.
    public static func shouldDrain(asked: Bool, outcome: CoachTurnOutcome) -> Bool {
        switch outcome {
        case .completed:
            return true
        case .stopped, .cutOff:
            return false
        case .failed:
            return !asked
        }
    }

    /// Localization key for the status label of `phase`.
    /// After 10 seconds in one phase without text, switches to the "still working" key.
    public static func label(phase: CoachPhase, asked: Bool = true, elapsed: TimeInterval) -> String {
        switch phase {
        case .idle:
            return ""
        case .listening:
            return "Listening…"
        case .readingData:
            if elapsed >= slowThreshold {
                return "Still working, this one takes longer…"
            }
            return asked ? "Reading your data…" : "Writing your note…"
        case .thinking:
            if elapsed >= slowThreshold {
                return "Still working, this one takes longer…"
            }
            return asked ? "Thinking…" : "Writing your note…"
        case .using:
            if elapsed >= slowThreshold {
                return "Still working, this one takes longer…"
            }
            return "Looking at: %@"
        case .writing:
            // The words are arriving, so a long answer is not a slow one.
            return asked ? "Writing…" : "Writing your note…"
        }
    }
}
