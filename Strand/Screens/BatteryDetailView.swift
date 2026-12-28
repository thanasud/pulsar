import SwiftUI
import Charts
import StrandDesign
import StrandAnalytics

/// One truth table for every header battery control. A percentage that outlived its Bluetooth link is
/// deliberately offline, never a current reading.
enum StrapBatteryDisplayState: Equatable {
    /// No link — say nothing about charge. A stale % is worse than no %.
    case offline
    /// Linked, but no charge reading has landed yet. `charging` is still knowable on its own.
    case pending(charging: Bool)
    /// A reading from the current link, clamped to 0…100. `isRing` says whose: the ring's own charge under an
    /// active ring (#2374), the strap's under an active strap — a label names the device the number belongs to.
    case charge(pct: Double, charging: Bool, isRing: Bool)
    /// The active device is neither the strap nor a ring that has reported its charge this link (#2208), so
    /// there is no charge of the active device to show.
    ///
    /// Distinct from [offline], which asserts a strap that IS active is not connected. Collapsing the two
    /// put "strap not connected" on the header of a wearer whose ring was streaming. (#2216)
    case notActiveDevice

    /// `activeIsWhoop` is required, not defaulted: `connected` is true the moment ANY source streams and
    /// `batteryPct` is the strap's and never cleared, so without it an active ring drew the strap's charge.
    /// A defaulted flag is one a future call site can forget, reinstating #2208 in a form that compiles.
    ///
    /// A ring reports its OWN charge into `ringPct` (`LiveState.ouraBatteryPct`), cleared with the link, so under
    /// a non-WHOOP active device a non-nil `ringPct` is a reading from the ring that is live right now; nil keeps
    /// the control off. `ringCharging` is the ring's charger state, the only charging evidence a ring gives. A
    /// surface that is about the STRAP alone passes nil, so it never shows a ring's number under a strap title.
    static func resolve(activeIsWhoop: Bool, connected: Bool, batteryPct: Double?, charging: Bool?,
                        ringPct: Int?, ringCharging: Bool) -> Self {
        guard activeIsWhoop else {
            guard let ringPct else { return .notActiveDevice }
            return .charge(pct: min(100, max(0, Double(ringPct))), charging: ringCharging, isRing: true)
        }
        guard connected else { return .offline }
        guard let batteryPct else { return .pending(charging: charging == true) }
        return .charge(pct: min(100, max(0, batteryPct)), charging: charging == true, isRing: false)
    }

    /// The canonical level bands. These are the menu-bar stat's thresholds
    /// (`MenuBarContent.batteryTone`), which `TodayView`'s own strap-battery row already names as its
    /// source. The dashboard header control used to carry a SECOND set (`<=15` / `<=30`), so the same
    /// strap at 32 % read amber on Today and green on a dashboard. One reading, one band.
    ///
    /// Returns the `StrandTone`, not a `Color`, so the rule itself is testable — SwiftUI catalog colours
    /// compare by provider identity, so an assertion on the rendered colour proves nothing.
    static func tone(_ pct: Double) -> StrandTone {
        switch pct {
        case ..<15: return .critical
        case ..<35: return .warning
        default:    return .positive
        }
    }

    static func tint(_ pct: Double) -> Color { tone(pct).color }
}

/// The strap-battery read-outs shared by every compact surface.
///
/// The badge below existed twice, character for character — `TodayView`'s strap-battery row and the
/// Liquid one, whose comment says outright that it is "Reproduced verbatim from
/// `TodayView.estimateText`". A third copy for the dashboards would have made three places to fix when
/// the wording or the 48-hour boundary moves. (`BatteryDetailView.detailText` stays separate on purpose:
/// a detail screen speaks in full sentences, "About 6 hours remaining", not in a badge.)
enum StrapBatteryCopy {

    /// The compact runtime badge: "~6h left" under two days, "~9 days left" at two days or more.
    ///
    /// Returns nil while charging or without a trusted estimate (no banked discharge yet), so a surface
    /// only ever shows a runtime it can stand behind — #713. Pure: takes plain values rather than
    /// `LiveState`, so it is testable and cannot drag a 1 Hz observation into a view that just wants a
    /// string.
    ///
    /// Both originals carried a singular "~1 day left" arm. It could never run: the day arm starts at 48
    /// hours, and 48 / 24 rounds to 2, so the count is always 2 or more. Folding the copies together is
    /// what surfaced it — the string was dead in both, and is dropped here rather than re-copied.
    static func runtimeBadge(hoursRemaining: Double?, charging: Bool) -> String? {
        guard !charging, let hours = hoursRemaining, hours.isFinite, hours > 0 else { return nil }
        if hours < 48 {
            return String(localized: "~\(Int(hours.rounded()))h left")
        }
        return String(localized: "~\(Int((hours / 24).rounded())) days left")
    }

    /// The level as a whole percent, for the compact controls that show a number beside the ring.
    static func percentText(_ pct: Double) -> String { UnitFormatter.percent(pct) }
}

/// The charging bolt breathing slowly while the strap is on its charger; still under Reduce Motion, Low Power Mode and
/// "Reduce motion in NOOP" (`NoopMotionState`), as every looping animation in the app.
struct ChargingBoltPulse: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var motion = NoopMotionState.shared
    @State private var dimmed = false

    private var still: Bool { motion.poseStill(reduceMotion) }

    func body(content: Content) -> some View {
        content
            .opacity(dimmed && !still ? 0.3 : 1)
            .onAppear { start() }
            .onChangeCompat(of: still) { _ in start() }
    }

    private func start() {
        guard !still else { dimmed = false; return }
        withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { dimmed = true }
    }
}

/// Compact exact-fill header control shared by the two reference dashboards.
extension StrapBatteryDisplayState {
    /// Whether the header should show the battery at all (owner 2026-11-28: "nur wenn knapp"): the strap is not
    /// connected, or what is left will not cover a night (`MomentumBuilder.nightRuntimeHours`), or, before an estimate
    /// exists, the level is at a fifth or under. A strap on the charger shows too, with its bolt (owner 2026-12-03); a full
    /// one off the charger stays off the header, the strap page shows it.
    func needsAttention(hoursRemaining: Double?) -> Bool {
        switch self {
        case .notActiveDevice: return false
        case .pending(let charging): return charging
        case .offline: return true
        case .charge(let pct, let charging, _):
            if charging { return true }
            if let hours = hoursRemaining, hours.isFinite, hours > 0 { return hours < MomentumBuilder.nightRuntimeHours }
            return pct <= 20
        }
    }
}

struct DashboardBatteryButton: View {
    @EnvironmentObject private var live: LiveState
    var size: CGFloat = 36
    /// No ground of its own: the caller puts the ring on the ground its neighbours use (the new design's glass).
    var plainGround = false
    /// The number beside the ring. The redesign's crowded header draws the ring alone.
    var showsPercent = true
    /// The level INSIDE the ring instead of beside it (owner, 2026-11-19). A ring with the figure next to
    /// it says the same thing twice and makes the header's widest element; inside, the ring is exactly as
    /// wide as the profile picture it sits beside and still carries its number.
    var percentInside = false

    private var state: StrapBatteryDisplayState { Self.state(live) }

    /// The state the button draws, for a caller deciding whether to draw it at all.
    static func state(_ live: LiveState) -> StrapBatteryDisplayState {
        .resolve(activeIsWhoop: live.activeIsWhoop, connected: live.connected,
                 batteryPct: live.batteryPct, charging: live.charging, ringPct: nil, ringCharging: false)
    }

    var body: some View {
        // Not drawn when the strap is not the active device: every glyph would be a claim about a strap
        // nobody is wearing. (#2208)
        if case .notActiveDevice = state {
            EmptyView()
        } else {
            NavigationLink(value: TabRoute.battery) {
                // A reading shows the NUMBER beside the ring. The ring alone carried the level only as a
                // colour and an arc — the percentage existed for VoiceOver but not for anyone looking at the
                // screen, while Today's own row has shown "87% · ~3 days left" all along. Offline and
                // not-yet-read stay a plain circle: there is no number to show, and a capsule sized for one
                // would leave a gap.
                HStack(spacing: 5) {
                    ring
                    if showsPercent, case .charge(let pct, _, _) = state {
                        Text(StrapBatteryCopy.percentText(pct))
                            .font(StrandFont.captionNumber)
                            .foregroundStyle(StrandPalette.textSecondary)
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
                .padding(.trailing, isCharge && showsPercent ? 8 : 0)
                .background {
                    if isCharge && showsPercent {
                        Capsule().fill(StrandPalette.surfaceInset)
                            .overlay(Capsule().noopRestingRim())
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText)
        }
    }

    private var isCharge: Bool { if case .charge = state { return true }; return false }

    private var ring: some View {
        ZStack {
            if !plainGround {
                Circle().fill(StrandPalette.surfaceInset)
                Circle().stroke(StrandPalette.hairline, lineWidth: 1)
            }
            switch state {
            case .offline, .notActiveDevice:
                Image(systemName: "battery.0").foregroundStyle(plainGround ? StrandPalette.textPrimary : StrandPalette.textTertiary)
            case .pending(let charging):
                if charging {
                    Image(systemName: "bolt.fill").foregroundStyle(StrandPalette.statusPositive).modifier(ChargingBoltPulse())
                } else {
                    Image(systemName: "ellipsis").foregroundStyle(StrandPalette.textSecondary)
                }
            case .charge(let pct, let charging, _):
                Circle()
                    .trim(from: 0, to: max(0.015, pct / 100))
                    .stroke(tint(pct), style: StrokeStyle(lineWidth: max(2.5, size * 0.09), lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(3)
                if percentInside {
                    // The number alone, without the per-cent sign: at this size the sign costs a third of
                    // the room and says nothing the ring has not already said.
                    // On the charger the bolt stands above it: beside it, the two touched the ring.
                    VStack(spacing: -size * 0.06) {
                        if charging {
                            Image(systemName: "bolt.fill").font(.system(size: size * 0.25, weight: .bold))
                                .modifier(ChargingBoltPulse())
                        }
                        Text(verbatim: String(Int(pct.rounded())))
                            .font(.system(size: size * 0.34, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                    }
                    // Over the header's sky the band colour was hard to read; the ring carries it.
                    .foregroundStyle(plainGround ? StrandPalette.textPrimary : tint(pct))
                    .offset(y: charging ? -size * 0.03 : 0)
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
                } else {
                    Image(systemName: charging ? "bolt.fill" : "battery.100")
                        .font(.system(size: size * 0.32, weight: .semibold))
                        .foregroundStyle(tint(pct))
                }
            }
        }
        .frame(width: size, height: size)
    }

    private func tint(_ pct: Double) -> Color { StrapBatteryDisplayState.tint(pct) }

    private var accessibilityText: String {
        switch state {
        case .notActiveDevice: return ""   // not drawn; the label is unreachable and must not claim anything
        case .offline:
            // The glyph is empty without a link; VoiceOver still gets the last level the strap reported.
            if NoopVisualStyle.skin == .forge, let pct = live.batteryPct {
                return "\(String(localized: "Strap battery \(Int(pct.rounded())) percent")), \(String(localized: "Not connected"))"
            }
            return String(localized: "Strap battery, strap not connected")
        case .pending(let charging): return charging
            ? String(localized: "Strap battery charging, no reading yet")
            : String(localized: "Strap battery, no reading yet")
        case .charge(let pct, let charging, _):
            let base = charging
                ? String(localized: "Strap battery \(Int(pct.rounded())) percent, charging")
                : String(localized: "Strap battery \(Int(pct.rounded())) percent")
            // The runtime is too wide for a header capsule but must not be lost: a screen-reader user
            // gets what Today's row shows in print.
            let runtime = StrapBatteryCopy.runtimeBadge(hoursRemaining: live.batteryEstimate?.hoursRemaining,
                                                        charging: charging)
            return runtime.map { "\(base), \($0)" } ?? base
        }
    }
}

/// The strap battery page, opened from the battery control on Today.
///
/// It leads with what is known: the last level the strap reported, when it was read and how the strap is
/// linked now, all from `StrapBatteryStatusReader`, the same resolver the strap settings read. When the
/// strap is not connected the page offers the search itself rather than a refresh that cannot run.
struct BatteryDetailView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var live: LiveState
    @EnvironmentObject private var router: NavRouter

    /// Set when the wearer taps "Search again", so the page can say it is looking.
    @State private var searchingSince: Date?

    var body: some View {
        ScreenScaffold(title: "Strap battery",
                       subtitle: "The last level your strap reported, and when.") {
            StrapBatteryStatusReader(searchingSince: searchingSince, tick: 5) { status, _ in
                VStack(alignment: .leading, spacing: NoopMetrics.sectionSpacing) {
                    statusCard(status)
                    actions(status)
                    if NoopVisualStyle.skin == .forge, status.strapIsActive, live.batterySamples.count > 1 {
                        BatteryHistoryCard(samples: live.batterySamples, tint: tint(status))
                    }
                    if status.link == .connected, status.strapIsActive, let mv = live.batteryMv {
                        NoopCard {
                            detailRow("Voltage", value: UnitFormatter.localizedMark(String(format: "%.2f V", Double(mv) / 1000)))
                        }
                    }
                    NoopButton("Manage devices", systemImage: "badge.plus.radiowaves.right", kind: .secondary) {
                        router.openDevices()
                    }
                }
            }
        }
        .task { if live.connected { model.getBattery() } }
        .onChangeCompat(of: live.connected) { connected in
            if connected {
                searchingSince = nil
                model.getBattery()
            }
        }
    }

    // MARK: Status card

    /// The calm head of the page: the level ring, when it was read, and the link in words. A strap that
    /// has never reported a level gets a sentence, never an empty picture.
    @ViewBuilder
    private func statusCard(_ status: StrapBatteryStatus) -> some View {
        NoopCard(tint: tint(status)) {
            VStack(spacing: NoopMetrics.space4) {
                if !status.strapIsActive {
                    message(title: "Your strap is not the active device",
                            detail: "Another device is in use right now, so there is no strap level to show here.")
                } else if let pct = status.percent {
                    GlowRing(fraction: pct / 100, value: pct,
                             format: { StrapBatteryCopy.percentText($0) }, color: tint(status),
                             diameter: 148, lineWidth: 12)
                        .overlay(alignment: .top) {
                            if status.charging {
                                Image(systemName: "bolt.fill")
                                    .font(StrandFont.subhead.weight(.bold))
                                    .foregroundStyle(tint(status))
                                    .modifier(ChargingBoltPulse())
                                    .padding(.top, 26)
                            }
                        }
                        .accessibilityHidden(true)
                    VStack(spacing: NoopMetrics.space1) {
                        Text(headline(status))
                            .font(StrandFont.headline)
                            .foregroundStyle(StrandPalette.textPrimary)
                            .multilineTextAlignment(.center)
                        if let detail = runtimeText(status) {
                            Text(detail)
                                .font(StrandFont.subhead)
                                .foregroundStyle(StrandPalette.textSecondary)
                                .multilineTextAlignment(.center)
                        }
                    }
                } else {
                    message(title: "No battery reading yet",
                            detail: status.link == .connected
                                ? "The strap has not reported its level on this connection yet. It usually does within a few minutes."
                                : "Your strap reports its level once it connects. Keep it close to this phone.")
                }
                if status.strapIsActive { linkChips(status) }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, NoopMetrics.space2)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(accessibilitySummary(status)))
    }

    private func message(title: LocalizedStringKey, detail: LocalizedStringKey) -> some View {
        VStack(spacing: NoopMetrics.space2) {
            Image(systemName: "battery.50")
                .font(StrandFont.title2)
                .foregroundStyle(StrandPalette.textTertiary)
                .accessibilityHidden(true)
            Text(title)
                .font(StrandFont.headline)
                .foregroundStyle(StrandPalette.textPrimary)
                .multilineTextAlignment(.center)
            Text(detail)
                .font(StrandFont.subhead)
                .foregroundStyle(StrandPalette.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The link and, when the strap has said so on this link, whether it is on the wrist.
    private func linkChips(_ status: StrapBatteryStatus) -> some View {
        HStack(spacing: NoopMetrics.space2) {
            StatePill(LocalizedStringKey(StrapBatteryCopy.linkText(status.link)),
                      tone: linkTone(status.link), pulsing: status.link == .searching)
            if let onWrist = status.onWrist {
                StatePill(onWrist ? "On wrist" : "Off wrist", tone: .neutral, showsDot: false)
            }
        }
    }

    private func linkTone(_ link: StrapBatteryStatus.Link) -> StrandTone {
        switch link {
        case .connected: return .positive
        case .searching: return .accent
        case .notConnected: return .neutral
        }
    }

    // MARK: Actions

    /// One prominent action that can actually run: refresh while connected, search while not.
    @ViewBuilder
    private func actions(_ status: StrapBatteryStatus) -> some View {
        if status.strapIsActive {
            switch status.link {
            case .connected:
                NoopButton("Refresh battery", systemImage: "arrow.clockwise", kind: .primary, fullWidth: true) {
                    model.getBattery()
                }
            case .searching:
                VStack(alignment: .leading, spacing: NoopMetrics.space2) {
                    NoopButton("Searching for your strap", systemImage: "antenna.radiowaves.left.and.right",
                               kind: .primary, fullWidth: true) {}
                        .disabled(true)
                    Text("Keep the strap close to this phone. The level updates as soon as it connects.")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            case .notConnected:
                NoopButton(status.percent == nil ? "Connect your strap" : "Search again",
                           systemImage: "arrow.clockwise", kind: .primary, fullWidth: true) {
                    searchingSince = Date()
                    model.scan()
                }
            }
        }
    }

    // MARK: Words

    /// "68%, read at 14:02" style headline: the level is in the ring, so this line says when, and
    /// whether the strap is charging now.
    private func headline(_ status: StrapBatteryStatus) -> String {
        if status.charging { return String(localized: "Charging") }
        return StrapBatteryCopy.readText(status) ?? String(localized: "Time of reading not known")
    }

    /// "About 6 hours remaining", only for a level from the live link while it runs on battery.
    private func runtimeText(_ status: StrapBatteryStatus) -> String? {
        guard status.isLive, !status.charging, let estimate = live.batteryEstimate,
              estimate.hoursRemaining.isFinite, estimate.hoursRemaining > 0 else { return nil }
        if estimate.hoursRemaining < 48 {
            return String(
                format: String(localized: "About %lld hours remaining"),
                locale: AppLanguage.activeLocale,
                Int64(estimate.hoursRemaining.rounded()))
        }
        return String(
            format: String(localized: "About %lld days remaining"),
            locale: AppLanguage.activeLocale,
            Int64((estimate.hoursRemaining / 24).rounded()))
    }

    private func accessibilitySummary(_ status: StrapBatteryStatus) -> String {
        guard status.strapIsActive else { return String(localized: "Your strap is not the active device") }
        var parts: [String] = []
        if let pct = status.percent {
            parts.append(String(format: String(localized: "Strap battery %lld percent"),
                                locale: AppLanguage.activeLocale, Int64(pct.rounded())))
            parts.append(headline(status))
            if let runtime = runtimeText(status) { parts.append(runtime) }
        } else {
            parts.append(String(localized: "No battery reading yet"))
        }
        parts.append(StrapBatteryCopy.linkText(status.link))
        if let onWrist = status.onWrist {
            parts.append(onWrist ? String(localized: "On wrist") : String(localized: "Off wrist"))
        }
        return parts.joined(separator: ", ")
    }

    /// The level's band colour (`StrapBatteryDisplayState.tone`, the one set of bands every battery
    /// readout uses); grey without a level.
    private func tint(_ status: StrapBatteryStatus) -> Color {
        guard status.strapIsActive, let pct = status.percent else { return StrandPalette.textTertiary }
        return StrapBatteryDisplayState.tint(pct)
    }

    private func detailRow(_ label: LocalizedStringKey, value: String) -> some View {
        HStack { Text(label).foregroundStyle(StrandPalette.textSecondary); Spacer(); Text(value).foregroundStyle(StrandPalette.textPrimary) }
            .font(StrandFont.subhead)
    }
}

/// The charge over the readings this link has banked, as an area in the level colour: whether it is
/// draining steadily is what the runtime estimate above rests on.
private struct BatteryHistoryCard: View {
    let samples: [(ts: Int, soc: Double)]
    let tint: Color

    var body: some View {
        NoopCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Battery history").font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                Chart {
                    ForEach(Array(samples.enumerated()), id: \.offset) { _, s in
                        AreaMark(x: .value("Time", Date(timeIntervalSince1970: TimeInterval(s.ts))), y: .value("Charge", s.soc))
                            .foregroundStyle(LinearGradient(colors: [tint.opacity(0.35), tint.opacity(0.02)],
                                                            startPoint: .top, endPoint: .bottom))
                            .interpolationMethod(.monotone)
                        LineMark(x: .value("Time", Date(timeIntervalSince1970: TimeInterval(s.ts))), y: .value("Charge", s.soc))
                            .foregroundStyle(tint)
                            .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                            .interpolationMethod(.monotone)
                    }
                }
                .chartYScale(domain: 0...100)
                .chartYAxis {
                    AxisMarks(position: .trailing, values: [0, 50, 100]) { value in
                        AxisGridLine().foregroundStyle(StrandPalette.hairline)
                        AxisValueLabel { if let v = value.as(Int.self) { Text(verbatim: UnitFormatter.percentText("\(v)")) } }
                    }
                }
                .frame(height: 140)
                .spokenChart(String(localized: "Battery history"), .dated(samples.map {
                    (date: Date(timeIntervalSince1970: TimeInterval($0.ts)), value: $0.soc)
                }, as: .time), as: .percent)
            }
        }
    }
}
