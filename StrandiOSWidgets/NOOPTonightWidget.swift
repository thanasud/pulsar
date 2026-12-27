import WidgetKit
import SwiftUI
import StrandDesign

/// The night ahead on the home screen: when to go to bed for a full night, the next alarm if one will ring, and a note
/// when the strap needs a charge first. Reads only the App Group snapshot the app writes (`WidgetTonightSnapshot`); a tap
/// opens Sleep.
struct NOOPTonightEntry: TimelineEntry {
    let date: Date
    let tonight: WidgetTonightSnapshot?
}

struct NOOPTonightProvider: TimelineProvider {
    func placeholder(in context: Context) -> NOOPTonightEntry {
        let now = Date()
        let calendar = Calendar.current
        let evening = calendar.date(bySettingHour: 22, minute: 45, second: 0, of: WidgetDay.date(now)) ?? now
        let morning = calendar.date(byAdding: .minute, value: 8 * 60, to: evening)
        return NOOPTonightEntry(date: now, tonight: WidgetTonightSnapshot(
            nights: [.init(day: WidgetDay.key(now), bedtime: evening)], alarm: morning, chargeUntil: nil, uses24Hour: true))
    }

    func getSnapshot(in context: Context, completion: @escaping (NOOPTonightEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context)
                                     : NOOPTonightEntry(date: Date(), tonight: WidgetTonightSnapshot.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NOOPTonightEntry>) -> Void) {
        let now = Date()
        let tonight = WidgetTonightSnapshot.load()
        let moments = [now] + (tonight?.turns(after: now) ?? [])
        completion(Timeline(entries: moments.map { NOOPTonightEntry(date: $0, tonight: tonight) }, policy: .atEnd))
    }
}

struct NOOPTonightWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: NOOPTonightEntry

    private var bedtime: Date? { entry.tonight?.bedtime(at: entry.date) }
    private var charge: Bool { entry.tonight?.chargeFirst(at: entry.date) ?? false }
    private var alarm: String? {
        guard let tonight = entry.tonight, let fire = tonight.alarm(at: entry.date) else { return nil }
        return tonight.clock(fire, now: entry.date)
    }

    var body: some View {
        Group {
            if bedtime == nil {
                empty
            } else if family == .systemMedium {
                medium
            } else {
                small
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(URL(string: "noop://sleep"))
        .accessibilityElement(children: .combine)
    }

    private var title: some View {
        Label("Tonight", systemImage: "moon.stars.fill")
            .font(.caption.weight(.semibold))
            .foregroundStyle(DomainTheme.rest.color)
            .lineLimit(1)
    }

    private func figure(_ size: CGFloat) -> some View {
        Text(verbatim: bedtime.flatMap { bed in entry.tonight.map { $0.clock(bed, now: bed) } } ?? "–")
            .font(.system(size: size, weight: .bold, design: .rounded)).monospacedDigit()
            .foregroundStyle(StrandPalette.textPrimary)
            .lineLimit(1).minimumScaleFactor(0.6)
    }

    /// What the time is for, or that it has come.
    private var caption: some View {
        Text(bedtime.map { $0 <= entry.date } ?? false ? "Time for bed" : "Bedtime for a full night")
            .font(.caption).foregroundStyle(StrandPalette.textSecondary)
            .lineLimit(2).minimumScaleFactor(0.8)
    }

    @ViewBuilder private var alarmLine: some View {
        if let alarm {
            Label { Text("Alarm \(alarm)") } icon: { Image(systemName: "alarm.fill") }
                .font(.caption.weight(.medium)).monospacedDigit()
                .foregroundStyle(StrandPalette.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
    }

    private var chargeLine: some View {
        Label("Charge the strap before bed", systemImage: "battery.25")
            .font(.caption.weight(.medium))
            .foregroundStyle(StrandPalette.statusWarningForeground)
            .lineLimit(2).minimumScaleFactor(0.8)
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 4) {
            title
            Spacer(minLength: 0)
            figure(32)
            // Little room: the note to charge is the one that needs acting on, so it takes the caption's place.
            if charge { chargeLine } else { caption }
            alarmLine
        }
    }

    private var medium: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                title
                Spacer(minLength: 0)
                figure(34)
                caption
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if alarm != nil || charge {
                VStack(alignment: .leading, spacing: 8) {
                    Spacer(minLength: 0)
                    alarmLine
                    if charge { chargeLine }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 6) {
            title
            Text("Open NOOP once to fill this widget.")
                .font(.caption).foregroundStyle(StrandPalette.textSecondary)
        }
    }
}

struct NOOPTonightWidget: Widget {
    let kind = WidgetTonightSnapshot.widgetKind

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: NOOPTonightProvider()) { entry in
            NOOPTonightWidgetView(entry: entry)
                .appGroupNotice().containerBackground(StrandPalette.surfaceBase, for: .widget)
        }
        .configurationDisplayName("NOOP Tonight")
        .description("Bedtime for a full night, the next alarm and a note when the strap needs charging first.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

/// What today was eaten and the night ahead, bundled so the main bundle keeps its number of entries.
struct NOOPDayWidgets: WidgetBundle {
    var body: some Widget {
        NOOPFoodWidget()
        NOOPTonightWidget()
    }
}
