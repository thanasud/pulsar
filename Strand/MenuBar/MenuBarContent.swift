import SwiftUI
import Combine
import Foundation
import StrandCore
import StrandDesign
import WhoopStore

// MARK: - Menu-Bar Extra (NOOP)
//
// A glanceable presence in the macOS menu bar. The label shows a tiny heart-dot
// tinted by the current HR zone plus the live HR (or "—" when not streaming).
// The popover gives the three rings (Charge, Effort, Rest), last night's stages, the live HR, the strap battery, and
// a small action area to start/stop the live feed or reconnect.
//
// The MenuBarExtra Scene itself is wired in StrandApp centrally; this file only
// supplies the two content views.

// MARK: - Label

/// The compact menu-bar item: a zone-tinted dot + the live HR number.
public struct MenuBarLabel: View {
    /// The one value the label draws, never the app objects it is read from: every render of the label repaints
    /// the status item in every menu bar (`MenuBarReading`).
    @StateObject private var source: MenuBarReadingSource

    init(model: AppModel) {
        _source = StateObject(wrappedValue: MenuBarReadingSource(model: model))
    }

    private func dotColor(_ reading: MenuBarReading) -> Color {
        guard reading.connected else { return StrandPalette.textTertiary }
        if let zone = reading.zone { return StrandPalette.hrZoneColor(zone) }
        return StrandPalette.statusPositive
    }

    public var body: some View {
        let reading = source.reading
        HStack(spacing: 4) {
            Image(systemName: reading.connected ? "heart.fill" : "heart")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(dotColor(reading))
            Text(reading.displayHR.map(String.init) ?? "—")
                .font(StrandFont.rounded(12, weight: .semibold))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(reading.displayHR.map { "Heart rate \($0) beats per minute" } ?? "Strap not connected")
    }
}

/// Feeds `MenuBarLabel` its `MenuBarReading`, read once the changes behind it have landed (`LiveHRBannerInputs`).
@MainActor
final class MenuBarReadingSource: ObservableObject {
    @Published private(set) var reading: MenuBarReading

    init(model: AppModel) {
        let live = model.live
        let read = {
            MenuBarReading(bpm: model.bpm, heartRate: live.heartRate, lastRR: live.rr.last, connected: live.connected)
        }
        reading = read()
        let changes = LiveHRBannerInputs.settled([model.liveHR.$bpm.map { _ in () }.eraseToAnyPublisher(),
                                                  live.$heartRate.map { _ in () }.eraseToAnyPublisher(),
                                                  live.$rr.map { _ in () }.eraseToAnyPublisher(),
                                                  live.$connected.map { _ in () }.eraseToAnyPublisher()])
        MenuBarReading.drawn(changes.map { _ in read() }.eraseToAnyPublisher()).assign(to: &$reading)
    }
}

// MARK: - Popover content

/// The popover shown when the menu-bar item is clicked.
public struct MenuBarContent: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var live: LiveState
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var liveHR: LiveHeartRate
    /// The menu-bar popover is a SEPARATE scene from the main window, so it doesn't inherit the
    /// window's appearance — drive it from the same setting directly.
    @AppStorage(AppearanceMode.storageKey) private var appearanceRaw = AppearanceMode.system.rawValue

    public init() {}

    // MARK: Derived values

    private var displayHR: Int? {
        MenuBarReading.displayHR(bpm: liveHR.bpm, heartRate: live.heartRate, lastRR: live.rr.last)
    }


    /// Charge and Effort as Today's rings resolve them (`TodaySnapshot`): calibrating and the recalibration floor
    /// included, Effort from today's own row, never from a carried night.
    private var rings: (charge: Double?, effort: Double?) { repo.cachedTodayRings() }

    /// The night last night's stages describe, anchored the way the widget anchors it (`widgetAnchor`).
    private var anchor: DailyMetric? { Repository.widgetAnchor(days: repo.days) }

    /// Today's Rest, as its ring shows it (`loadRest`).
    @State private var rest: Double?
    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = ""

    /// True when the pill should read the green "STREAMING" state. A live Oura ring has no WHOOP-style
    /// encrypted bond, so it signals via `streamingLiveHR`; the WHOOP path still keys off `bonded` (its
    /// encrypted-bond + buzz semantics). Either one being true means HR is actively streaming.
    private var isStreaming: Bool { live.streamingLiveHR || live.bonded }

    private var connectionTone: StrandTone {
        isStreaming ? .positive : live.connected ? .accent : .critical
    }

    private var connectionTitle: String {
        isStreaming ? String(localized: "STREAMING")
            : live.connected ? String(localized: "CONNECTED") : String(localized: "OFFLINE")
    }

    /// #2208: the strap's charge, or nil when it is not the active device's to report. This surface read
    /// `live.batteryPct` with NO gate, so it showed the strap's last percentage with nothing connected and
    /// under an active ring alike. One accessor so the number and its tint cannot disagree.
    private var strapBatteryPct: Double? {
        (live.connected && live.activeIsWhoop) ? live.batteryPct : nil
    }

    private var batteryTone: StrandTone {
        guard let pct = strapBatteryPct else { return .neutral }
        switch pct {
        case ..<15: return .critical
        case ..<35: return .warning
        default:    return .positive
        }
    }

    /// Public-palette color for a tone (StrandTone.color is module-internal).
    private func toneColor(_ tone: StrandTone) -> Color {
        switch tone {
        case .neutral:  return StrandPalette.textSecondary
        case .accent:   return StrandPalette.accent
        case .positive: return StrandPalette.statusPositive
        case .warning:  return StrandPalette.statusWarning
        case .critical: return StrandPalette.statusCritical
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            ringsBlock
            sleepStagesBar
            Divider().overlay(StrandPalette.hairline)
            statsRow
            Divider().overlay(StrandPalette.hairline)
            syncLine
            actions
        }
        .padding(16)
        .frame(width: 268)
        .background(NoopChromeSurface())
        .preferredColorScheme(AppearanceMode.resolve(appearanceRaw).colorScheme)
        .task(id: repo.refreshSeq) { await loadRest() }
    }

    /// Rest as Today's ring resolves it (`TodaySnapshot.read`).
    private func loadRest() async {
        rest = await TodaySnapshot.read(repo: repo, now: Date()).rest
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("NOOP")
                    .font(StrandFont.headline)
                    .foregroundStyle(StrandPalette.textPrimary)
                Text("ALL YOUR DATA · NONE OF THE CLOUD")
                    .font(StrandFont.overline)
                    .tracking(StrandFont.overlineTracking)
                    .foregroundStyle(StrandPalette.textTertiary)
            }
            Spacer(minLength: 8)
            StatePill("\(connectionTitle)", tone: connectionTone, pulsing: live.bonded)
        }
    }

    // MARK: Three rings + sleep stages (2026-12-12)

    /// Charge, Effort and Rest side by side as Today shows them, the live pulse under them.
    private var ringsBlock: some View {
        VStack(spacing: 10) {
            HStack(spacing: 0) {
                scoreRing(String(localized: "Charge"), value: rings.charge, fraction: (rings.charge ?? 0) / 100,
                          color: StrandPalette.chargeColor, unit: "%") { "\(Int($0.rounded()))" }
                // Stored Effort is 0 to 100; the number follows the wearer's 100 or 21 scale.
                scoreRing(String(localized: "Effort"), value: rings.effort, fraction: (rings.effort ?? 0) / 100,
                          color: StrandPalette.effortColor, unit: nil) { [scale = UnitPrefs.resolveEffortScale(effortScaleRaw)] in
                    UnitFormatter.effortDisplay($0, scale: scale)
                }
                scoreRing(String(localized: "Rest"), value: rest, fraction: (rest ?? 0) / 100,
                          color: StrandPalette.restColor, unit: "%") { "\(Int($0.rounded()))" }
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("HEART RATE")
                    .font(StrandFont.overline)
                    .tracking(StrandFont.overlineTracking)
                    .foregroundStyle(StrandPalette.textTertiary)
                Spacer(minLength: 4)
                Text(displayHR.map(String.init) ?? "—")
                    .font(StrandFont.number(22))
                    .foregroundStyle(displayHR == nil ? StrandPalette.textTertiary : StrandPalette.textPrimary)
                    .contentTransition(.numericText())
                    .animation(StrandMotion.gentle, value: displayHR)
                Text("bpm")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
            }
        }
    }

    private func scoreRing(_ title: String, value: Double?, fraction: Double, color: Color, unit: String?,
                           format: @escaping (Double) -> String) -> some View {
        VStack(spacing: 4) {
            if let value {
                FlatScoreRing(fraction: fraction, value: value, format: format, color: color,
                              diameter: 62, lineWidth: 6, unit: unit)
            } else {
                Circle()
                    .stroke(StrandPalette.hairline.opacity(0.55), lineWidth: 6)
                    .frame(width: 62, height: 62)
                    .overlay(Text("—").font(StrandFont.number(18)).foregroundStyle(StrandPalette.textTertiary))
            }
            Text(title)
                .font(StrandFont.caption)
                .foregroundStyle(StrandPalette.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(value.map { format($0) + (unit ?? "") } ?? "—"))
    }

    /// "1h 36m" in the reader's language.
    private static func duration(minutes: Double) -> String {
        let f = DateComponentsFormatter()
        f.allowedUnits = [.hour, .minute]
        f.unitsStyle = .abbreviated
        f.zeroFormattingBehavior = .dropLeading
        return f.string(from: minutes.rounded() * 60) ?? ""
    }

    /// Last night's stages as one coloured bar, deep, REM and light in their share of the time asleep.
    @ViewBuilder
    private var sleepStagesBar: some View {
        let stages: [(String, Double, Color)] = [
            (String(localized: "Deep"), anchor?.deepMin ?? 0, StrandPalette.sleepDeep),
            (String(localized: "REM"), anchor?.remMin ?? 0, StrandPalette.sleepREM),
            (String(localized: "Light"), anchor?.lightMin ?? 0, StrandPalette.sleepLight),
        ]
        let total = stages.reduce(0) { $0 + $1.1 }
        if total > 0 {
            VStack(alignment: .leading, spacing: 5) {
                GeometryReader { geo in
                    HStack(spacing: 2) {
                        ForEach(stages, id: \.0) { stage in
                            if stage.1 > 0 {
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .fill(stage.2)
                                    .frame(width: max(2, (geo.size.width - 4) * stage.1 / total))
                            }
                        }
                    }
                }
                .frame(height: 8)
                HStack(spacing: 10) {
                    ForEach(stages, id: \.0) { stage in
                        HStack(spacing: 4) {
                            Circle().fill(stage.2).frame(width: 6, height: 6)
                            Text(stage.0 + " " + Self.duration(minutes: stage.1))
                                .font(StrandFont.caption)
                                .foregroundStyle(StrandPalette.textSecondary)
                        }
                    }
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: Stats row

    private var statsRow: some View {
        HStack(spacing: 0) {
            statCell(
                "BATTERY",
                strapBatteryPct.map { "\(Int($0.rounded()))%" } ?? "—",
                tint: strapBatteryPct == nil ? StrandPalette.textPrimary : toneColor(batteryTone)
            )
            cellDivider
            statCell(
                "RESTING HR",
                repo.today?.restingHr.map { "\($0)" } ?? "—",
                tint: StrandPalette.textPrimary
            )
            cellDivider
            statCell(
                "HRV",
                repo.today?.avgHrv.map { "\(Int($0.rounded()))" } ?? "—",
                tint: StrandPalette.textPrimary
            )
        }
    }

    private func statCell(_ label: String, _ value: String, tint: Color) -> some View {
        VStack(spacing: 3) {
            Text(label)
                .font(StrandFont.overline)
                .tracking(StrandFont.overlineTracking)
                .foregroundStyle(StrandPalette.textTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(value)
                .font(StrandFont.number(17, weight: .medium))
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity)
    }

    private var cellDivider: some View {
        Rectangle()
            .fill(StrandPalette.hairline)
            .frame(width: 1, height: 26)
    }

    // MARK: Sync status

    /// Honest sync line (ports the Android Live line, ed6a31d): pulsing pill while an offload runs,
    /// the stalled-offload error if the last one died, else "History synced N ago". The popover body
    /// is rebuilt on every open, so the relative label is fresh without a timer.
    ///
    /// The slot always reserves its height, even with nothing to say (never synced, no error): the
    /// MenuBarExtra panel animates every height change, so the pill<->text<->empty swaps (sync state
    /// lands right after first layout; `backfilling` toggles per offload chunk) made the popover
    /// visibly slide into place from the corner on open and bounce while open. Pinning a constant
    /// 24pt height stops the panel resizing under those swaps. A rare multi-line error may still grow it.
    private var syncLine: some View {
        ZStack(alignment: .leading) {
            if live.backfilling {
                StatePill("Syncing strap history…", tone: .accent, pulsing: true)
            } else if let error = live.lastSyncError {
                Text(error)
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.statusWarningForeground)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let at = live.lastSyncedAt {
                Text("History synced \(relativeAgo(at))")
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textTertiary)
            }
        }
        .frame(minHeight: 24, alignment: .leading)
    }

    // MARK: Actions

    private var actions: some View {
        VStack(spacing: 8) {
            if live.bonded {
                menuButton(
                    live.liveFeedActive ? "Stop live feed" : "Start live feed",
                    systemImage: live.liveFeedActive ? "pause.fill" : "play.fill",
                    tone: .accent
                ) {
                    if live.liveFeedActive { model.stopRealtimeHR() } else { model.startRealtimeHR() }
                }
            } else {
                menuButton(
                    live.connected ? "Re-scan strap" : "Scan & connect",
                    systemImage: "antenna.radiowaves.left.and.right",
                    tone: .accent
                ) {
                    model.scan()
                }
            }

            HStack(spacing: 8) {
                menuButton("Refresh battery", systemImage: "battery.100", tone: .neutral, compact: true) {
                    model.getBattery()
                }
                if live.connected {
                    menuButton("Disconnect", systemImage: "xmark.circle", tone: .critical, compact: true) {
                        model.disconnect()
                    }
                }
            }
        }
    }

    private func menuButton(
        _ title: String,
        systemImage: String,
        tone: StrandTone,
        compact: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 12, weight: .semibold))
                Text(title)
                    .font(StrandFont.subhead)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(toneColor(tone))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(toneColor(tone).opacity(0.12))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(toneColor(tone).opacity(0.26), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

#if DEBUG
private extension DailyMetric {
    static func sample(recovery: Double, restingHr: Int, hrv: Double) -> DailyMetric {
        DailyMetric(
            day: "2026-06-06",
            totalSleepMin: 452, efficiency: 92, deepMin: 96, remMin: 110, lightMin: 240,
            disturbances: 7, restingHr: restingHr, avgHrv: hrv, recovery: recovery,
            strain: 12.4, exerciseCount: 1, spo2Pct: 97, skinTempDevC: 0.2, respRateBpm: 14.6
        )
    }
}

@MainActor
private func previewEnv(
    connected: Bool,
    bonded: Bool,
    hr: Int?,
    battery: Double?,
    metric: DailyMetric?
) -> (Repository, LiveState, AppModel) {
    let repo = Repository(deviceId: "preview")
    if let metric { repo.days = [metric] }
    repo.loaded = true
    let model = AppModel()
    let live = model.live
    live.connected = connected
    live.bonded = bonded
    live.heartRate = hr
    live.batteryPct = battery
    return (repo, live, model)
}

#Preview("Label — zones") {
    let (_, _, model) = previewEnv(
        connected: true, bonded: true, hr: 148, battery: 78,
        metric: .sample(recovery: 71, restingHr: 51, hrv: 62)
    )
    return HStack(spacing: 20) {
        MenuBarLabel(model: model)
        MenuBarLabel(model: model)
    }
    .padding(24)
    .background(StrandPalette.surfaceBase)
    .preferredColorScheme(.dark)
}

#Preview("Popover — streaming") {
    let (repo, live, model) = previewEnv(
        connected: true, bonded: true, hr: 132, battery: 78,
        metric: .sample(recovery: 71, restingHr: 51, hrv: 62)
    )
    return MenuBarContent()
        .environmentObject(repo)
        .environmentObject(live)
        .environmentObject(model)
        .environmentObject(model.liveHR)
}

#Preview("Popover — offline / no data") {
    let (repo, live, model) = previewEnv(
        connected: false, bonded: false, hr: nil, battery: nil, metric: nil
    )
    return MenuBarContent()
        .environmentObject(repo)
        .environmentObject(live)
        .environmentObject(model)
        .environmentObject(model.liveHR)
}
#endif
