import SwiftUI
import StrandAnalytics
import StrandCore
import StrandDesign
import WhoopStore

/// What this sport usually does to the wearer's next morning, as one line on the workout's page. The journal's
/// "Activity Cost" list has the figures behind it; both read `ActivityCostRead`. Nothing is drawn until the engine
/// itself calls the sport's figure solid.
struct ActivityUsualLine: View {
    let line: String?

    var body: some View {
        if let line {
            NoopCard {
                HStack(alignment: .firstTextBaseline, spacing: NoopMetrics.space2) {
                    Image(systemName: "sunrise")
                        .foregroundStyle(StrandPalette.chargeColor)
                        .accessibilityHidden(true)
                    Text(verbatim: line)
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    /// The line for one workout, nil while there is nothing reliable to say. The page holds it, because a view that
    /// draws nothing yet would never start its own read.
    @MainActor static func read(row: WorkoutRow, repo: Repository) async -> String? {
        // The journal's own list, without its display-only heart-rate pass: only the sport and the start are read.
        let workouts = await repo.workoutRows(reconcileHrCap: 0)
        let days = repo.days
        let sport = row.sport
        return await Task.detached(priority: .utility) {
            ActivityCostRead.usual(sport: sport, in: ActivityCostRead.costs(workouts: workouts, days: days))
                .map(ActivityCostText.line)
        }.value
    }
}
