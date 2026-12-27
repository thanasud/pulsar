import WidgetKit
import SwiftUI
import StrandDesign

/// One moment of the fitness widgets: the app's last payload (nil before the first publish).
struct FitnessEntry: TimelineEntry {
    let date: Date
    let snapshot: FitnessWidgetSnapshot?

    /// The payload's numbers belong to an earlier day than the app's day the widget is drawing on (it rolls at 04:00).
    var isStale: Bool { snapshot?.isStale(at: date) ?? false }
}

/// The one provider all ten fitness widgets share. The app reloads them whenever it publishes new
/// numbers; a second entry at 04:00, when the app's day rolls, lets each widget mark yesterday's numbers as such even when the
/// app stays closed.
struct FitnessProvider: TimelineProvider {
    func placeholder(in context: Context) -> FitnessEntry {
        FitnessEntry(date: Date(), snapshot: .placeholder)
    }

    func getSnapshot(in context: Context, completion: @escaping (FitnessEntry) -> Void) {
        completion(FitnessEntry(date: Date(),
                                snapshot: FitnessWidgetSnapshot.load() ?? (context.isPreview ? .placeholder : nil)))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<FitnessEntry>) -> Void) {
        let now = Date()
        let snapshot = FitnessWidgetSnapshot.load()
        var entries = [FitnessEntry(date: now, snapshot: snapshot)]
        let turn = WidgetDay.nextTurn(after: now)
        entries.append(FitnessEntry(date: turn, snapshot: snapshot))
        completion(Timeline(entries: entries, policy: .after(turn.addingTimeInterval(86_400))))
    }
}
