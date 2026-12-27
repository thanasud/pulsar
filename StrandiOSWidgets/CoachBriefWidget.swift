import WidgetKit
import SwiftUI
import StrandDesign

/// K10: A Lock Screen / Home Screen widget showing the stored Coach morning brief.
///
/// Design contract (see PRD-K10 + D8):
/// - The widget reads **stored** brief text from the App Group — it NEVER calls the network.
///   The brief is generated on a schedule by `CoachBriefScheduler` (K5) and mirrored into the
///   App Group via `publishToWidget`. The widget just displays whatever text is there.
/// - Tap → opens the Coach tab (via the app's URL scheme / deeplink).
/// - Supported families: `accessoryRectangular` (Lock Screen), `systemSmall` (Home Screen).
///   The Lock Screen accessory shows the first line; the Home Screen widget shows more.
struct CoachBriefEntry: TimelineEntry {
    let date: Date
    let brief: WidgetCoachBrief?

    /// When the brief is from: its time while it is today's, its day afterwards.
    var stamp: String? {
        guard let brief, let written = brief.written else { return nil }
        return brief.age(at: date) ?? written.formatted(.dateTime.hour().minute())
    }
}

struct CoachBriefProvider: TimelineProvider {
    func placeholder(in context: Context) -> CoachBriefEntry {
        CoachBriefEntry(
            date: Date(),
            brief: WidgetCoachBrief(text: "Recovery is strong today. A harder session this afternoon fits.", written: Date())
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (CoachBriefEntry) -> Void) {
        completion(CoachBriefEntry(date: Date(), brief: WidgetCoachBrief.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<CoachBriefEntry>) -> Void) {
        let now = Date()
        let brief = WidgetCoachBrief.load()
        // Now, and at 04:00, when the app's day rolls and the brief names its day instead of its time.
        let entries = [now, WidgetDay.nextTurn(after: now)].map { CoachBriefEntry(date: $0, brief: brief) }
        // Refresh every 30 minutes — the app pushes a reload via WidgetCenter when a new brief is
        // published, so this is just a safety net for when the app isn't running.
        let next = Calendar.current.date(byAdding: .minute, value: 30, to: now)
            ?? now.addingTimeInterval(1800)
        completion(Timeline(entries: entries, policy: .after(next)))
    }
}

struct CoachBriefWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: CoachBriefEntry

    var body: some View {
        switch family {
        case .accessoryRectangular:
            rectangular
        case .accessoryInline:
            inline
        default:
            small
        }
    }

    // MARK: - Lock Screen: accessoryRectangular

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: "sparkles")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(StrandPalette.accent)
                Text("Coach")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(StrandPalette.textSecondary)
                Spacer(minLength: 0)
                if let stamp = entry.stamp {
                    Text(stamp)
                        .font(.caption2)
                        .foregroundStyle(StrandPalette.textTertiary)
                }
            }
            Text(briefDisplay)
                .font(.system(size: 11))
                .foregroundStyle(StrandPalette.textPrimary)
                .lineLimit(3)
                .minimumScaleFactor(0.8)
        }
    }

    // MARK: - Lock Screen: accessoryInline

    private var inline: some View {
        Text(briefOneLine)
    }

    // MARK: - Home Screen: systemSmall

    private var small: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(StrandPalette.accent)
                Text("Coach Brief")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(StrandPalette.textSecondary)
                Spacer()
            }
            if entry.brief == nil {
                VStack(alignment: .leading, spacing: 4) {
                    Text("No brief yet")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(StrandPalette.textTertiary)
                    Text("Enable Morning Brief in Coach settings to see today's readiness here.")
                        .font(.system(size: 11))
                        .foregroundStyle(StrandPalette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text(briefDisplay)
                    .font(.system(size: 12))
                    .foregroundStyle(StrandPalette.textPrimary)
                    .lineLimit(5)
                    .minimumScaleFactor(0.8)
            }
            Spacer(minLength: 0)
            if let stamp = entry.stamp {
                Text(stamp)
                    .font(.caption2)
                    .foregroundStyle(StrandPalette.textTertiary)
            }
        }
        .padding(12)
    }

    // MARK: - Text helpers

    /// The full brief text for the widget body, or a placeholder when there's no brief.
    private var briefDisplay: String {
        entry.brief?.text ?? String(localized: "No brief yet")
    }

    /// One-line summary for the inline accessory (capped at ~100 chars).
    private var briefOneLine: String {
        guard let brief = entry.brief else { return String(localized: "No brief yet") }
        let text = brief.text
        // One line has no corner for the time: a brief from another day says so first.
        let coach = brief.age(at: entry.date).map { "Coach (\($0))" } ?? "Coach"
        let firstLine = text.split(separator: "\n", omittingEmptySubsequences: true)
            .first.map(String.init) ?? text
        let trimmed = firstLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > 100 else { return "\(coach): \(trimmed)" }
        let cut = trimmed.index(trimmed.startIndex, offsetBy: 100)
        return "\(coach): \(trimmed[..<cut].trimmingCharacters(in: .whitespaces))…"
    }
}

struct CoachBriefWidget: Widget {
    static let kind = "CoachBriefWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: CoachBriefProvider()) { entry in
            if #available(iOS 17.0, *) {
                CoachBriefWidgetView(entry: entry)
                    .widgetURL(URL(string: "noop://coach"))
                    .appGroupNotice().containerBackground(StrandPalette.surfaceBase, for: .widget)
            } else {
                CoachBriefWidgetView(entry: entry)
                    .padding()
                    .background(StrandPalette.surfaceBase)
            }
        }
        .configurationDisplayName("Coach Brief")
        .description("Today's coaching brief at a glance. Tap to open Coach.")
        .supportedFamilies([
            .systemSmall,
            .accessoryRectangular,
            .accessoryInline,
        ])
    }
}
