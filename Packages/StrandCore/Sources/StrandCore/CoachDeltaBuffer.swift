import Foundation

/// Identifies the turn, conversation and assistant reply a streamed text delta belongs to.
public struct CoachDeltaKey: Hashable, Sendable {
    public let turnID: UUID
    public let conversationID: UUID
    public let replyID: UUID

    public init(turnID: UUID, conversationID: UUID, replyID: UUID) {
        self.turnID = turnID
        self.conversationID = conversationID
        self.replyID = replyID
    }
}

/// A batched chunk ready to be applied to one assistant reply in a single publish.
public struct CoachDeltaFlush: Equatable, Sendable {
    public let key: CoachDeltaKey
    public let text: String

    public init(key: CoachDeltaKey, text: String) {
        self.key = key
        self.text = text
    }
}

/// Buffers streamed coach deltas per live turn, conversation and reply id.
/// Deltas and flushes for a turn that is no longer live are ignored.
public struct CoachDeltaBuffer: Sendable {
    private var liveTurnID: UUID?
    private var activeKey: CoachDeltaKey?
    private var pending: String = ""

    public init() {}

    /// The turn id currently allowed to buffer and flush text.
    public var currentTurnID: UUID? { liveTurnID }

    /// Whether there is buffered text waiting to be flushed.
    public var hasPending: Bool { activeKey != nil && !pending.isEmpty }

    /// Starts buffering for a new live turn, discarding any stale buffered text.
    public mutating func beginTurn(id: UUID) {
        liveTurnID = id
        activeKey = nil
        pending = ""
    }

    /// Appends a streamed delta if `turnID` is the live turn.
    /// If the conversation or reply changed within the same turn, returns the previous chunk
    /// so the caller can flush it first and preserve output order.
    @discardableResult
    public mutating func append(
        _ delta: String,
        turnID: UUID,
        conversationID: UUID,
        replyID: UUID
    ) -> CoachDeltaFlush? {
        guard liveTurnID == turnID, !delta.isEmpty else { return nil }
        let key = CoachDeltaKey(turnID: turnID, conversationID: conversationID, replyID: replyID)
        var previous: CoachDeltaFlush?
        if let active = activeKey, active != key, !pending.isEmpty {
            previous = CoachDeltaFlush(key: active, text: pending)
            pending = ""
        }
        activeKey = key
        pending.append(delta)
        return previous
    }

    /// Flushes any pending text for the live turn (or only if `turnID` matches the live turn).
    public mutating func flush(turnID: UUID? = nil) -> CoachDeltaFlush? {
        if let turnID, liveTurnID != turnID { return nil }
        guard let key = activeKey, !pending.isEmpty else {
            pending = ""
            return nil
        }
        let out = CoachDeltaFlush(key: key, text: pending)
        pending = ""
        return out
    }

    /// Ends `turnID` if it is live: flushes any pending text and clears the live turn id.
    /// Does nothing and returns nil for a stale turn id.
    public mutating func endTurn(id: UUID) -> CoachDeltaFlush? {
        guard liveTurnID == id else { return nil }
        let out = flush(turnID: id)
        liveTurnID = nil
        activeKey = nil
        pending = ""
        return out
    }
}
