#if os(iOS)
import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore
import WhoopStore
import WhoopProtocol

// The Devices page of the new design (13.5.0, Devices design A): the strap in use with its battery, then what waits to be
// sorted out, then everything else. State, sheets and alerts stay in `DevicesContent`; this draws and opens them.
//
// `live` ticks once a second, so only the small views here that need it observe it.
//
// Analysis migration required: no. Reads only.

extension DevicesContent {
    private var inUse: PairedDevice? { activeDevices.first { $0.status == .active } }

    var forgeContent: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space4) {
            DevicesLive {
                if let guide = live.reconnectGuide { repairGuideBanner(guide) }
            }
            StrapChoiceCard(ble: model.ble,
                            onPick: { model.pickHeardStrap($0) },
                            onDismiss: { model.ble.clearStrapChoice() })
            if let device = inUse {
                forgeInUse(device)
            } else {
                Text("No device is in use.")
                    .font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
                Button("Add a device") { showAddWizard = true }
                    .buttonStyle(NoopButtonStyle(.primary, fullWidth: true))
            }
            ForgeDevicesToSortOut(
                entries: registry.devices.filter { SourceCoordinator.isWhoop($0) }.count,
                merge: { mergeConfirmText = ""; showMergeConfirm = true })
            forgeOthers
        }
        .modifier(ForgeDevicesUpkeep(registered: registry.devices.count, active: activeDevices.count,
                                     compare: { await loadStrapCompare() }, merging: $showMergeConfirm,
                                     sheet: { mergeConfirmSheet }))
    }

    @ViewBuilder private func forgeInUse(_ device: PairedDevice) -> some View {
        // The reader's own tick ends "Searching" even while the link says nothing new.
        StrapBatteryStatusReader(searchingSince: searchingSince, tick: 5) { status, _ in
            forgeCard(device, .head, searching: status.link == .searching)
        }
        if SourceCoordinator.isWhoop(device) {
            ForgeDevicesBattery(isWhoop5: DeviceFamily.isWhoop5Registry(model: device.model, brand: device.brand),
                                searchingSince: $searchingSince)
            VStack(spacing: 0) {
                DeviceSyncStatusCard(hasStrap: true, row: true)
                ForgeTodayDivider()
                ForgeStrapHealthRow()
                ForgeTodayDivider()
                NavigationLink {
                    ScreenScaffold(title: "Strap details") {
                        DevicesLive { forgeCard(device, .details) }
                    }
                } label: {
                    ForgeDevicesRow(symbol: "info.circle", title: String(localized: "Strap details"))
                }
                .buttonStyle(.plain)
            }
            .forgeCard(radius: ForgeRadius.card, padding: 0)
        } else {
            DevicesLive { forgeCard(device, .details) }
        }
    }

    /// The same card the old list draws, with every action under the same conditions, laid out for this page.
    private func forgeCard(_ device: PairedDevice, _ layout: DeviceCard.Layout, searching: Bool = false) -> DeviceCard {
        var card = bandCard(device)
        card.layout = layout
        if let connect = card.onConnect {
            card.onConnect = { searchingSince = Date(); connect() }
        }
        card.searching = searching
        return card
    }

    @ViewBuilder private var forgeOthers: some View {
        ForgeSectionTitle(title: "Other devices")
        ForEach(activeDevices.filter { $0.status != .active }) { device in
            DevicesLive { bandCard(device) }
        }
        if activeDevices.count > 1 {
            Text("Tap a name to use that device.")
                .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
            strapSwitcher
        }
        if let strapCompare { compareCard(strapCompare) }
        VStack(spacing: 0) {
            NavigationLink {
                TrainingSensorsView()
            } label: {
                ForgeDevicesRow(symbol: "dot.radiowaves.left.and.right", title: String(localized: "Training sensors"),
                                detail: String(localized: "Power meter, foot pod, trainer"))
            }
            .buttonStyle(.plain)
            // With no device in use the button stands in its place above.
            if inUse != nil {
                ForgeTodayDivider()
                Button { showAddWizard = true } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "plus").frame(width: 24).accessibilityHidden(true)
                        Text("Add a device").font(ForgeFont.body)
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(ForgeColor.accent)
                    .frame(minHeight: 44)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .forgeCard(radius: ForgeRadius.card, padding: 0)
        if !removedDevices.isEmpty { removedSection }
    }
}

/// What the page reads while it is open, and the merge sheet, out of `DevicesContent.body`.
private struct ForgeDevicesUpkeep<Sheet: View>: ViewModifier {
    let registered: Int
    let active: Int
    let compare: () async -> Void
    @Binding var merging: Bool
    @ViewBuilder let sheet: () -> Sheet
    @EnvironmentObject private var model: AppModel

    func body(content: Content) -> some View {
        content
            .task(id: registered) { await model.refreshWhoopFoldOffer() }
            .task(id: active) { await compare() }
            .background { OlderStrapRecordsTicker() }
            // Scrolls, because with the keyboard up and large text the sheet's words do not fit.
            .sheet(isPresented: $merging) { ScrollView { sheet() }.presentationDetents([.large]) }
    }
}

// MARK: - Rows

/// A row of one of the page's cards, opening something.
private struct ForgeDevicesRow: View {
    let symbol: String
    let title: String
    var detail: String? = nil
    var value: String? = nil
    var busy = false

    var body: some View {
        HStack(spacing: 12) {
            ForgeTodayRowLead(symbol: symbol, tint: ForgeColor.secondary, title: title, detail: detail)
            Spacer(minLength: 4)
            if let value {
                Text(verbatim: value).font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
                    .multilineTextAlignment(.trailing)
            }
            if busy {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: "chevron.right")
                    .font(.system(.footnote, weight: .semibold))
                    .foregroundStyle(ForgeColor.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .frame(minHeight: 44)
        .padding(.horizontal, 16).padding(.vertical, 12)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// "Strap history" with what `DeviceSyncStatusCard` says, and Sync now while there is a link.
struct ForgeStrapHistoryRow: View {
    let detail: String
    let accessibility: String
    /// The last sync failed. The button says Try again and stays on screen when the strap is away,
    /// disabled, because a sync cannot start until the strap is connected.
    var failed = false
    @EnvironmentObject private var live: LiveState
    @EnvironmentObject private var model: AppModel

    private var title: String {
        if live.backfilling { return String(localized: "Syncing…") }
        if failed { return String(localized: "Try again") }
        return live.strapReady ? String(localized: "Sync now") : String(localized: "Pairing…")
    }

    private var canSync: Bool { live.connected && live.strapReady && !live.backfilling }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                lead
                Spacer(minLength: 4)
                button.fixedSize()
            }
            VStack(alignment: .leading, spacing: 8) {
                lead
                button.padding(.leading, 36)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    private var lead: some View {
        ForgeTodayRowLead(symbol: "arrow.triangle.2.circlepath", tint: ForgeColor.secondary,
                          title: String(localized: "Strap history"), detail: detail)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(accessibility))
    }

    @ViewBuilder private var button: some View {
        if live.connected || failed {
            Button {
                model.ble.syncNow()
                model.getBattery()
            } label: {
                ForgeTodayButtonLabel(title: title, prominent: false)
            }
            .buttonStyle(.plain)
            .disabled(!canSync)
            .opacity(canSync ? 1 : 0.5)
        }
    }
}

/// Strap Health with its word, from the same reading its page shows.
private struct ForgeStrapHealthRow: View {
    var body: some View {
        NavigationLink {
            StrapHealthView()
        } label: {
            StrapBatteryStatusReader { status, now in
                StrapHealthReader(battery: status, now: now) { page in
                    ForgeDevicesRow(symbol: "waveform.path.ecg", title: String(localized: "Strap Health"),
                                    value: page.flatMap { word($0.tone, connected: status.link == .connected) })
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func word(_ tone: StrapHealthPage.Tone, connected: Bool) -> String? {
        switch tone {
        case .attention: return String(localized: "Check")
        case .problem: return String(localized: "Problem")
        case .good, .neutral:
            if !connected { return String(localized: "Not connected") }
            return tone == .good ? String(localized: "Good") : nil
        }
    }
}

// MARK: - Battery

/// The big level, what stands beside it, the chart and, without a link, Reconnect. One clock for all of it.
private struct ForgeDevicesBattery: View {
    let isWhoop5: Bool
    @Binding var searchingSince: Date?
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var live: LiveState
    /// The banked readings of the strap in use, for the chart while there is no link.
    @State private var stored: [ForgeBatteryChart.Point] = []

    var body: some View {
        StrapBatteryStatusReader(searchingSince: searchingSince, tick: 5) { status, clock in
            // To the minute, so the chart does not redraw with every tick.
            let now = Date(timeIntervalSince1970: (clock.timeIntervalSince1970 / 60).rounded(.down) * 60)
            let hours = hoursLeft(status)
            let points = status.link == .connected
                ? live.batterySamples.map { ForgeBatteryChart.Point(ts: $0.ts, soc: $0.soc) } : stored
            VStack(alignment: .leading, spacing: NoopMetrics.space4) {
                figure(status, hours: hours, now: now)
                if points.count > 1, let last = points.last {
                    ForgeBatteryChart(
                        points: points,
                        now: max(Int(now.timeIntervalSince1970), last.ts),
                        runsOut: hours.map { Int(now.timeIntervalSince1970 + $0 * 3_600) },
                        tone: status.link == .connected ? StrapBatteryDisplayState.tone(last.soc) : nil)
                        .equatable()
                        .padding(.horizontal, -NoopMetrics.screenHPadding)
                }
                if status.strapIsActive, status.link == .notConnected, !live.rebootInProgress {
                    reconnect(hint: status.percent != nil)
                }
            }
        }
        .task { if live.connected { model.getBattery() } }
        .task(id: "\(live.connected)|\(repo.deviceId)") { await readStored() }
        .onChangeCompat(of: live.connected) { connected in
            if connected {
                searchingSince = nil
                model.getBattery()
            }
        }
    }

    /// `hint` is off while the words for "no reading yet" above already say it.
    private func reconnect(hint: Bool) -> some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            Button {
                searchingSince = Date()
                model.scan()
            } label: {
                Text("Reconnect")
                    .font(.system(.body, weight: .semibold))
                    .foregroundStyle(StrandPalette.forgeOnAccent)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Capsule().fill(ForgeColor.accent))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            if hint {
                Text("Keep the strap close to this phone.")
                    .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
    }

    private func readStored() async {
        guard !live.connected, let store = await repo.storeHandle() else { return }
        let now = Int(Date().timeIntervalSince1970)
        guard let rows = try? await store.batterySamples(deviceId: repo.deviceId, from: now - 14 * 86_400, to: now,
                                                         limit: 2_000, newest: true) else { return }
        let series = rows.compactMap { row -> (ts: Int, soc: Double)? in row.soc.map { (ts: row.ts, soc: $0) } }
        stored = BatterySeries.cleaned(series).map { ForgeBatteryChart.Point(ts: $0.ts, soc: $0.soc) }
    }

    /// The hours the level lasts: only for a level from the live link while it runs on battery.
    private func hoursLeft(_ status: StrapBatteryStatus) -> Double? {
        guard status.isLive, !status.charging, let hours = live.batteryEstimate?.hoursRemaining,
              hours.isFinite, hours > 0 else { return nil }
        return hours
    }

    @ViewBuilder private func figure(_ status: StrapBatteryStatus, hours: Double?, now: Date) -> some View {
        if status.strapIsActive, let pct = status.percent {
            let tone = StrapBatteryDisplayState.tone(pct)
            let color: Color = !status.isLive ? ForgeColor.secondary : tone == .positive ? ForgeColor.text : tone.color
            let level = (Text(verbatim: "\(Int(pct.rounded()))").font(ForgeFont.rounded(80, .semibold))
                         + Text(verbatim: UnitFormatter.percentSuffix).font(ForgeFont.rounded(36, .semibold)))
                .monospacedDigit()
                .foregroundStyle(color)
                .lineLimit(1)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .lastTextBaseline, spacing: 12) {
                    level.fixedSize()
                    beside(status, hours: hours, now: now).fixedSize()
                }
                VStack(alignment: .leading, spacing: 4) {
                    level
                    beside(status, hours: hours, now: now)
                }
            }
            .padding(.horizontal, 4)
            .accessibilityElement(children: .combine)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Text("No battery reading yet").font(ForgeFont.rowLabel).foregroundStyle(ForgeColor.text)
                Text(status.link == .connected
                     ? "The strap has not reported its level on this connection yet. It usually does within a few minutes."
                     : "Your strap reports its level once it connects. Keep it close to this phone.")
                    .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                pack
            }
            .padding(.horizontal, 4)
        }
    }

    private func beside(_ status: StrapBatteryStatus, hours: Double?, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if !status.isLive {
                line(String(localized: "Last reading"))
                note(status.readAt.map { Self.moment($0, now: now) } ?? String(localized: "Time of reading not known"))
            } else if status.charging {
                Label("Charging", systemImage: "bolt.fill")
                    .font(ForgeFont.rowLabel).foregroundStyle(StrandPalette.statusPositive)
            } else if let hours {
                line(hours < 48
                     ? String(localized: "About \(Int(hours.rounded())) hours left")
                     : String(localized: "About \(Int((hours / 24).rounded())) days left"))
                let end = Int(now.timeIntervalSince1970 + hours * 3_600)
                note(String(localized: "Until about \(hours < 48 ? Self.moment(end, now: now) : Self.day(end))"))
            } else if let read = StrapBatteryCopy.readText(status) {
                note(read)
            }
            pack
        }
    }

    /// The charge of an attached battery pack, whenever the strap has told it on this link.
    @ViewBuilder private var pack: some View {
        if isWhoop5, live.connected, let soc = live.packSocPct {
            note(String(localized: "Battery pack \(UnitFormatter.percent(soc))"))
        }
    }

    private func line(_ text: String) -> some View {
        Text(verbatim: text).font(ForgeFont.rowLabel).foregroundStyle(ForgeColor.text)
    }

    private func note(_ text: String) -> some View {
        Text(verbatim: text).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
    }

    static func day(_ unix: Int) -> String {
        Date(timeIntervalSince1970: TimeInterval(unix))
            .formatted(.dateTime.day().month(.abbreviated).locale(AppLanguage.activeLocale))
    }

    /// "Today at 08:40", "Tomorrow at 14:00", "3 Dec at 22:10".
    private static func moment(_ unix: Int, now: Date) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(unix))
        let time = AppClock.hourMinute(unix: unix)
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                           to: calendar.startOfDay(for: date)).day ?? 0
        switch days {
        case 0: return String(localized: "Today at \(time)")
        case -1: return String(localized: "Yesterday at \(time)")
        case 1: return String(localized: "Tomorrow at \(time)")
        default: return String(localized: "\(day(unix)) at \(time)")
        }
    }
}

/// The banked level over up to 14 days, edge to edge, and dashed on to the day it runs out. Straight lines between the
/// readings, so the drawing never passes a value nobody read.
private struct ForgeBatteryChart: View, Equatable {
    struct Point: Equatable {
        let ts: Int
        let soc: Double
    }

    let points: [Point]
    let now: Int
    let runsOut: Int?
    /// The level's band while connected; nil draws it grey.
    let tone: StrandTone?

    private static let labelRow: CGFloat = 26

    var body: some View {
        Canvas { context, size in draw(&context, size: size) }
            .frame(height: 230)
            // Larger words would run into each other in a chart of fixed height.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .spokenChart(String(localized: "Battery history"), .dated(points.map {
                (date: Date(timeIntervalSince1970: TimeInterval($0.ts)), value: $0.soc)
            }, as: .time), as: .percent)
    }

    private func draw(_ context: inout GraphicsContext, size: CGSize) {
        guard let first = points.first, let last = points.last else { return }
        let end = max(now, runsOut ?? now)
        let span = Double(max(1, end - first.ts))
        let base = size.height - Self.labelRow
        let top: CGFloat = 22
        // The newest dot keeps clear of the edge and of the "100%" and "50%" words.
        let width = size.width - (runsOut == nil ? 40 : 32)
        func x(_ ts: Int) -> CGFloat { CGFloat(Double(ts - first.ts) / span) * width }
        func y(_ soc: Double) -> CGFloat { base - CGFloat(min(100, max(0, soc)) / 100) * (base - top) }
        func rule(_ height: CGFloat) -> Path {
            Path { $0.move(to: CGPoint(x: 0, y: height)); $0.addLine(to: CGPoint(x: size.width, y: height)) }
        }

        for level in [100.0, 50] {
            context.stroke(rule(y(level)), with: .color(ForgeColor.separator), lineWidth: 0.5)
            context.draw(Text(verbatim: UnitFormatter.percent(level)).font(.caption2).foregroundStyle(ForgeColor.secondary),
                         at: CGPoint(x: size.width - 16, y: y(level) - 3), anchor: .bottomTrailing)
        }
        context.stroke(rule(base), with: .color(ForgeColor.separator), lineWidth: 0.5)

        let color = tone?.color ?? ForgeColor.secondary
        var line = Path()
        line.addLines(points.map { CGPoint(x: x($0.ts), y: y($0.soc)) })
        var area = line
        area.addLine(to: CGPoint(x: x(last.ts), y: base))
        area.addLine(to: CGPoint(x: x(first.ts), y: base))
        area.closeSubpath()
        context.fill(area, with: .linearGradient(Gradient(colors: [color.opacity(0.35), color.opacity(0.02)]),
                                                 startPoint: CGPoint(x: 0, y: top), endPoint: CGPoint(x: 0, y: base)))
        context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))

        let newest = CGPoint(x: x(last.ts), y: y(last.soc))
        if let runsOut {
            var ahead = Path()
            ahead.move(to: newest)
            ahead.addLine(to: CGPoint(x: x(runsOut), y: base))
            context.stroke(ahead, with: .color(color), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [1, 7]))
        }
        for (radius, fill) in [(CGFloat(7), ForgeColor.canvas), (CGFloat(5), color)] {
            context.fill(Path(ellipseIn: CGRect(x: newest.x - radius, y: newest.y - radius,
                                                width: radius * 2, height: radius * 2)), with: .color(fill))
        }

        drawDays(&context, size: size, first: first.ts, x: x)
    }

    /// Today first, then the day it runs out, the first day and the days between: a word that would touch one already
    /// there is left out.
    private func drawDays(_ context: inout GraphicsContext, size: CGSize, first: Int, x: (Int) -> CGFloat) {
        let calendar = Calendar.current
        func date(_ ts: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(ts)) }
        func word(_ day: Date, month: Bool) -> String {
            if calendar.isDate(day, inSameDayAs: date(now)) { return String(localized: "Today") }
            let style: Date.FormatStyle = month || calendar.component(.day, from: day) == 1
                ? .dateTime.day().month(.abbreviated) : .dateTime.day()
            return day.formatted(style.locale(AppLanguage.activeLocale))
        }
        let end = max(now, runsOut ?? now)
        var labels: [(ts: Int, month: Bool)] = [(now, false)]
        if let runsOut { labels.append((runsOut, true)) }
        labels.append((first, true))
        let step = max(1, (end - first) / 86_400 / 6 + 1)
        var day = calendar.startOfDay(for: date(first))
        while let next = calendar.date(byAdding: .day, value: step, to: day), Int(next.timeIntervalSince1970) < end {
            day = next
            labels.append((min(end, Int(next.timeIntervalSince1970) + 12 * 3_600), false))
        }
        var taken: [ClosedRange<CGFloat>] = []
        var days: Set<Date> = []
        for label in labels {
            guard days.insert(calendar.startOfDay(for: date(label.ts))).inserted else { continue }
            let text = context.resolve(Text(verbatim: word(date(label.ts), month: label.month))
                .font(.caption2).foregroundStyle(ForgeColor.secondary))
            let half = text.measure(in: size).width / 2
            let at = min(max(x(label.ts), half + 16), size.width - half - 16)
            let room = (at - half - 6)...(at + half + 6)
            guard !taken.contains(where: { $0.overlaps(room) }) else { continue }
            taken.append(room)
            context.draw(text, at: CGPoint(x: at, y: size.height - Self.labelRow / 2))
        }
    }
}

// MARK: - To sort out

/// What waits for the wearer: several WHOOP entries and records from before a pairing. Nothing while neither has anything
/// to say.
private struct ForgeDevicesToSortOut: View {
    /// WHOOP entries in the registry.
    let entries: Int
    let merge: () -> Void
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var older = OlderStrapRecordsModel.shared

    private var merging: Bool { model.whoopFoldMoved != nil || model.whoopFoldOffered }
    private var records: Bool { !older.statuses.isEmpty || older.notice != nil }

    var body: some View {
        if merging || records {
            title
            VStack(spacing: 0) {
                entriesRow
                if merging && records { ForgeTodayDivider() }
                ForEach(older.statuses) { status in
                    if status.id != older.statuses.first?.id { ForgeTodayDivider() }
                    recordsRow(title: Self.title(status), detail: Self.detail(status),
                               busy: older.working == status.pairingId)
                }
                // What the last answer did, once nothing waits any more.
                if older.statuses.isEmpty, let notice = older.notice {
                    recordsRow(title: String(localized: "Older records set aside"), detail: notice, busy: false)
                }
            }
            .forgeCard(radius: ForgeRadius.card, padding: 0)
        }
    }

    private var title: some View {
        let count = (merging ? 1 : 0) + max(older.statuses.count, older.notice == nil ? 0 : 1)
        return HStack(spacing: 8) {
            Text("To sort out").font(ForgeFont.section).foregroundStyle(ForgeColor.text)
                .accessibilityAddTraits(.isHeader)
            Text(verbatim: "\(count)")
                .font(.system(.footnote, weight: .bold)).monospacedDigit()
                .foregroundStyle(Color.black)
                .padding(.horizontal, 6)
                .frame(minWidth: 22, minHeight: 22)
                .background(Capsule().fill(StrandPalette.metricAmber))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
        .padding(.top, 12)
    }

    @ViewBuilder private var entriesRow: some View {
        if let moved = model.whoopFoldMoved {
            HStack(spacing: 12) {
                ForgeTodayRowLead(
                    symbol: "arrow.triangle.merge", tint: ForgeColor.secondary,
                    title: String(localized: "Merging your WHOOP entries"),
                    detail: String(localized: "Your strap's history is moving into one WHOOP entry. Nothing is deleted. \(moved) readings so far."))
                Spacer(minLength: 4)
                ProgressView().accessibilityHidden(true)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
        } else if model.whoopFoldOffered {
            Button(action: merge) {
                ForgeDevicesRow(symbol: "arrow.triangle.merge",
                                title: entries > 1 ? String(localized: "\(entries) WHOOP entries")
                                    : String(localized: "Several WHOOP entries"),
                                detail: model.whoopFoldError ?? String(localized: "Same person? Merge them into one."))
            }
            .buttonStyle(.plain)
        }
    }

    /// Opens the question itself, with its buttons, its typed word and its notes.
    private func recordsRow(title: String, detail: String, busy: Bool) -> some View {
        NavigationLink {
            ScreenScaffold(title: "Older records set aside") {
                OlderStrapRecordsCard(place: .devices)
            }
        } label: {
            ForgeDevicesRow(symbol: "clock.arrow.circlepath", title: title, detail: detail, busy: busy)
        }
        .buttonStyle(.plain)
    }

    private static func title(_ status: OlderStrapRecords.Status) -> String {
        switch status.phase {
        case .arriving, .keeping: return OlderStrapRecordsText.words(status).title
        case .ask, .leftOver:
            return status.days == 1 ? String(localized: "1 day of older records")
                : String(localized: "\(status.days) days of older records")
        }
    }

    private static func detail(_ status: OlderStrapRecords.Status) -> String {
        if status.phase == .keeping { return OlderStrapRecordsText.words(status).detail }
        let first = ForgeDevicesBattery.day(status.firstTs), last = ForgeDevicesBattery.day(status.lastTs)
        let days = first == last ? first : "\(first) – \(last)"
        return String(localized: "\(days). Kept aside, not counted.")
    }
}

// MARK: - The device in use, and its details

extension DeviceCard {
    /// Name, state and menu, with a refused pairing's help and the history note under them.
    var forgeHead: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space3) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(device.displayName).font(ForgeFont.section).foregroundStyle(ForgeColor.text)
                            .fixedSize(horizontal: false, vertical: true)
                        if device.sourceKind == .oura { StatePill("Beta", tone: .warning, showsDot: false) }
                    }
                    // "WHOOP 5.0" over "WHOOP 5.0 / MG" says it twice; under a name of the wearer's own it says which.
                    if !profile.displayModel.hasPrefix(device.displayName) {
                        Text(profile.displayModel).font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
                    }
                    HStack(spacing: 6) {
                        Circle().fill(stateColor).frame(width: 8, height: 8).accessibilityHidden(true)
                        Text(verbatim: stateWord).font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                actionsMenu
            }
            if bondRefused, let hint = pairingHint {
                Label("Pairing needs attention", systemImage: "exclamationmark.triangle.fill")
                    .font(ForgeFont.rowLabel)
                    .foregroundStyle(StrandPalette.statusWarningForeground)
                pairingHelp(hint)
            }
            if let access = liveStrapLock?.access {
                StrapHistoryAccessNote(access: access)
            }
        }
        .padding(.horizontal, 4)
    }

    private var isSearching: Bool { searching && !isLiveConnected && !isReconnecting && isActive }

    /// `DevicePillState` decides; a link that is up reads "Connected", a running search "Searching".
    private var stateWord: String {
        if isSearching { return StrapBatteryCopy.linkText(.searching) }
        if isLiveConnected, !bondRefused, !isReconnecting { return StrapBatteryCopy.linkText(.connected) }
        return pillState.label
    }

    private var stateColor: Color {
        if isLiveConnected { return pillState.tone.color }
        return isReconnecting || isSearching ? StrandPalette.statusWarning : ForgeColor.secondary
    }

    private func pairingHelp(_ hint: String) -> some View {
        DisclosureGroup("How to fix pairing", isExpanded: $showsPairingHelp) {
            Text(hint)
                .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, NoopMetrics.space2)
        }
        .font(ForgeFont.body)
        .foregroundStyle(ForgeColor.secondary)
        .accessibilityLabel(hint)
    }

    /// The strap's figures and what the device can do. Also the whole of a device in use that is not a WHOOP.
    var forgeDetails: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space4) {
            VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                if SourceCoordinator.isWhoop(device) { ForgeDevicesFact(label: "Name", value: device.displayName) }
                if let pct = liveBatteryPct { batteryTube(pct) }
                if SourceCoordinator.isWhoop(device), device.status == .active {
                    ForgeDevicesKnown(deviceId: device.id)
                }
                if let mv = liveBatteryMv {
                    ForgeDevicesFact(label: "Voltage",
                                     value: UnitFormatter.localizedMark(String(format: "%.2f V", Double(mv) / 1000)))
                }
                if let liveFirmware { ForgeDevicesFact(label: "Firmware", value: liveFirmware) }
                if let lock = liveStrapLock?.lockState, lock == "locked" || lock == "unlocked" {
                    ForgeDevicesFact(label: "Lock state", value: lock == "locked"
                                     ? String(localized: "Strap locked") : String(localized: "Strap unlocked"))
                }
                if SourceCoordinator.isWhoop(device), isLiveConnected { ForgeDevicesWrist() }
                if let liveHistoryLayout { ForgeDevicesFact(label: "History layout", value: "v\(liveHistoryLayout)") }
                Text(verbatim: lastSeenLine).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                // A refused pairing keeps its help on the page itself.
                if !bondRefused, let hint = pairingHint { pairingHelp(hint) }
            }
            .forgeCard()
            VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                Text("More about this device").font(ForgeFont.rowLabel).foregroundStyle(ForgeColor.text)
                    .accessibilityAddTraits(.isHeader)
                deviceCapabilityDetails
            }
            .forgeCard()
        }
    }
}

/// What the app already holds about the strap in use. Nothing here asks the strap for anything.
private struct ForgeDevicesKnown: View {
    let deviceId: String
    @EnvironmentObject private var live: LiveState
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var behavior: BehaviorStore
    @State private var lastRecord: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space3) {
            if let ts = live.lastSyncedAt { ForgeDevicesFact(label: "Last sync", value: stamp(ts)) }
            if let lastRecord { ForgeDevicesFact(label: "Last saved record", value: stamp(Double(lastRecord))) }
            if let alarm { ForgeDevicesFact(label: "Alarm on the strap", value: stamp(alarm)) }
        }
        .task(id: live.lastSyncedAt) { lastRecord = await repo.latestHRSampleTs() }
    }

    /// The time the strap last reported back, while the alarm is on and that time is still to come.
    private var alarm: Double? {
        let defaults = UserDefaults.standard
        guard behavior.smartAlarmEnabled,
              let epoch = defaults.object(forKey: "alarm.lastReportedEpoch") as? Int,
              Double(epoch) > Date().timeIntervalSince1970,
              (defaults.string(forKey: "alarm.lastReportedDeviceId") ?? deviceId) == deviceId
        else { return nil }
        return Double(epoch)
    }

    private func stamp(_ ts: Double) -> String {
        Date(timeIntervalSince1970: ts).formatted(date: .abbreviated, time: .shortened)
    }
}

private struct ForgeDevicesFact: View {
    let label: LocalizedStringKey
    let value: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                Text(label).foregroundStyle(ForgeColor.secondary)
                Spacer()
                Text(verbatim: value).foregroundStyle(ForgeColor.text)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(label).foregroundStyle(ForgeColor.secondary)
                Text(verbatim: value).foregroundStyle(ForgeColor.text)
            }
        }
        .font(ForgeFont.body)
        .accessibilityElement(children: .combine)
    }
}

/// On or off the wrist, once the strap has said so on this link.
private struct ForgeDevicesWrist: View {
    @EnvironmentObject private var live: LiveState

    var body: some View {
        if let onWrist = live.wristEventThisLink {
            ForgeDevicesFact(label: "Wrist", value: onWrist ? String(localized: "On wrist") : String(localized: "Off wrist"))
        }
    }
}
#endif
