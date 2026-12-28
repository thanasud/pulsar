import SwiftUI
import StrandAnalytics
import StrandCore
import StrandDesign

/// Strap Health: how the strap is doing, in one sentence and with at most one thing to do, then last night as a strip
/// and a line for skin contact, clock, battery and connection. The judgement is the core's (`StrapHealth`) and the words
/// are shared with Android (`StrapHealthText`); this only draws them.
///
/// Analysis migration required: no.
struct StrapHealthView: View {
    @EnvironmentObject private var model: AppModel

    /// Set by the page's own "Reconnect strap", so the battery status can say it is searching.
    @State private var searchingSince: Date?

    var body: some View {
        ScreenScaffold(title: "Strap Health", subtitle: "What your strap reports about itself.") {
            StrapBatteryStatusReader(searchingSince: searchingSince) { status, now in
                StrapHealthReader(battery: status, now: now) { page in
                    if let page {
                        StrapHealthContent(page: page) {
                            searchingSince = Date()
                            // An explicit Connect: one fresh handshake even while it is switched off (`BLEManager.connect`).
                            model.ble.connect()
                        }
                    } else {
                        ProgressView().frame(maxWidth: .infinity).padding(.vertical, 48)
                    }
                }
            }
        }
    }
}

/// Reads the page each time the clock ticks, the link changes or the battery is read, all on the one clock it is handed.
struct StrapHealthReader<Content: View>: View {
    let battery: StrapBatteryStatus
    let now: Date
    @ViewBuilder let content: (StrapHealthPage?) -> Content

    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var live: LiveState
    @State private var page: StrapHealthPage?

    private struct Key: Equatable {
        let battery: StrapBatteryStatus
        let now: Date
        let radio: StrapRadioState
    }

    var body: some View {
        content(page)
        .task(id: Key(battery: battery, now: now, radio: live.strapRadio)) { await read() }
    }

    private func read() async {
        guard let store = await repo.storeHandle() else { return }
        let window = await SleepWindowProvider.refresh(repo: repo)
        let args = CommandLine.arguments
        let demo = args.contains("--demo-seed") || args.contains("--demo-data")
        var reading = await StrapHealth.read(reader: repo.storeReader(store), facts: demo ? StrapHealthDemo.facts(now) : model.ble.strapLinkFacts,
                                             battery: demo ? StrapHealthDemo.battery(now) : battery, window: window, now: now)
        if demo {
            let kind = args.firstIndex(of: "--demo-strap").flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
            reading = StrapHealthDemo.reading(kind: kind, now: now)
        }
        guard !Task.isCancelled else { return }
        page = StrapHealthText.page(reading, now: now)
    }
}

struct StrapHealthContent: View {
    let page: StrapHealthPage
    let connect: () -> Void
    @EnvironmentObject private var router: NavRouter

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.sectionSpacing) {
            verdict
            if let night = page.night { StrapNightCard(night: night) }
            if !page.rows.isEmpty {
                SettingsSubGroup {
                    ForEach(page.rows) { row in
                        StrapHealthRow(row: row)
                    }
                }
            }
        }
    }

    private var verdict: some View {
        NoopCard {
            VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                HStack(alignment: .firstTextBaseline, spacing: NoopMetrics.space3) {
                    Image(systemName: page.tone.symbol).foregroundStyle(page.tone.colour).accessibilityHidden(true)
                    Text(verbatim: page.headline).foregroundStyle(StrandPalette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                }
                .font(StrandFont.title2)
                Text(verbatim: page.detail)
                    .font(StrandFont.body).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let step = page.step { action(step) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func action(_ step: StrapHealthPage.Step) -> some View {
        switch step.action {
        case .connect:
            NoopButton(LocalizedStringKey(step.label), systemImage: "arrow.triangle.2.circlepath", kind: .primary, action: connect)
        case .devices:
            NoopButton(LocalizedStringKey(step.label), systemImage: "sensor.tag.radiowaves.forward", kind: .primary) { router.openDevices() }
        case .bluetooth:
            if let radio = page.radio.flatMap(StrapRadioState.init(rawValue:)) { StrapRadioButton(radio: radio).tint(StrandPalette.accent) }
        case .firmwareHelp:
            Link(destination: StrapHistoryAccess.helpURL) { Label(step.label, systemImage: "arrow.up.right.square") }
                .buttonStyle(.bordered).tint(StrandPalette.accent)
        }
    }
}

/// Last night from left to right: what the strap recorded, and where it did not.
struct StrapNightCard: View {
    let night: StrapHealthPage.Night

    var body: some View {
        NoopCard {
            VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                Text(verbatim: night.title).font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                GeometryReader { geo in
                    HStack(spacing: 0) {
                        ForEach(Array(night.parts.enumerated()), id: \.offset) { _, part in
                            Rectangle().fill(part.state.colour).frame(width: geo.size.width * part.share)
                        }
                    }
                }
                .frame(height: 28)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                HStack {
                    Text(verbatim: night.from)
                    Spacer()
                    Text(verbatim: night.to)
                }
                .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                VStack(alignment: .leading, spacing: NoopMetrics.space2) {
                    ForEach(night.keys) { key in
                        HStack(spacing: NoopMetrics.space2) {
                            RoundedRectangle(cornerRadius: 3, style: .continuous).fill(key.state.colour).frame(width: 12, height: 12)
                            Text(verbatim: key.label).font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: night.spoken))
    }
}

private struct StrapHealthRow: View {
    let row: StrapHealthPage.Row

    private var symbol: String {
        switch row.id {
        case "contact": return "hand.raised.fingers.spread"
        case "clock": return "clock"
        case "battery": return "battery.75percent"
        default: return "antenna.radiowaves.left.and.right"
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: NoopMetrics.space3) {
            Image(systemName: symbol).foregroundStyle(StrandPalette.textSecondary).frame(width: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: row.title).foregroundStyle(StrandPalette.textPrimary)
                    Spacer(minLength: NoopMetrics.space3)
                    // The colour only marks what needs a look; the word says it, so it is never colour alone.
                    Text(verbatim: row.value)
                        .foregroundStyle(row.tone == .attention || row.tone == .problem ? row.tone.colour : StrandPalette.textPrimary)
                        .multilineTextAlignment(.trailing)
                }
                .font(StrandFont.body.weight(.semibold))
                if let detail = row.detail {
                    Text(verbatim: detail).font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }
}

private extension StrapHealthPage.Tone {
    var colour: Color {
        switch self {
        case .good: return StrandPalette.statusPositive
        case .attention: return StrandPalette.statusWarningForeground
        case .problem: return StrandPalette.statusCritical
        case .neutral: return StrandPalette.textSecondary
        }
    }

    var symbol: String {
        switch self {
        case .good: return "checkmark.circle.fill"
        case .attention: return "exclamationmark.circle.fill"
        case .problem: return "exclamationmark.triangle.fill"
        case .neutral: return "info.circle.fill"
        }
    }
}

private extension StrapNight.State {
    var colour: Color {
        switch self {
        case .pulse: return StrandPalette.statusPositive
        case .noPulse: return StrandPalette.statusWarning
        case .offWrist: return StrandPalette.textTertiary
        case .empty: return StrandPalette.statusCritical
        case .pending: return StrandPalette.surfaceInset
        }
    }
}
