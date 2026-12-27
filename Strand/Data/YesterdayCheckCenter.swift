import Foundation

/// Asks the app to show "How was yesterday?" (effort and soreness) as a sheet from wherever the wearer is: a tap on
/// the session rating notification or on the row in the inbox. `YesterdayCheckSheetHost` presents it.
@MainActor
final class YesterdayCheckCenter: ObservableObject {
    static let shared = YesterdayCheckCenter()
    /// Counts up on every request, so asking twice in a row opens the sheet twice.
    @Published private(set) var requests = 0
    /// One session's own rating, asked for by its rating notification (a tap or "Rate exactly"): that session, not
    /// whichever one "How was yesterday?" waits for.
    @Published private(set) var session: SessionRequest?
    init() {}
    func open() { requests += 1 }

    struct SessionRequest: Identifiable, Equatable {
        let startTs: Int
        let sport: String
        let durationS: Double?
        var id: Int { startTs }
    }

    func openRating(startTs: Int, sport: String, durationS: Double?) {
        session = SessionRequest(startTs: startTs, sport: sport, durationS: durationS)
    }

    func closeRating() { session = nil }
}
