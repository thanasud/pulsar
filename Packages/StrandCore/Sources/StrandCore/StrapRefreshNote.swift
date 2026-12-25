import Foundation

/// What a pull to refresh adds about the strap to the verdict on the connected services
/// (`ConnectedSourceRefresh`), which leaves the strap out as soon as another source answered.
///
/// Analysis migration required: no. Words on a pull, not a stored value.
public enum StrapRefreshNote: Equatable, Sendable {
    /// A strap is set up but nothing can be asked of it now.
    case away
    /// Its history is arriving at this moment, not merely asked for.
    case syncing

    /// Nil when there is nothing to say: no strap is set up, or it is there and has nothing under way.
    public static func resolve(hasStrap: Bool, ready: Bool, syncing: Bool) -> StrapRefreshNote? {
        guard hasStrap else { return nil }
        if syncing { return .syncing }
        return ready ? nil : .away
    }
}
