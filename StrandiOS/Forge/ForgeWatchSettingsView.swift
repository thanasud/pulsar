#if os(iOS)
import SwiftUI
import StrandDesign
import StrandCore
import StrandWatchLink

/// Settings › Apple Watch: how the watch app opens and how a workout behaves on the wrist. Listed only
/// while a watch is paired. Each change goes to the watch at once (`WatchWorkoutPrefs`).
struct ForgeWatchSettingsView: View {
    @AppStorage(WatchWorkoutPrefs.startPageKey) private var startPage = WatchWorkoutSettings.standard.startPage.rawValue
    @AppStorage(WatchWorkoutPrefs.zoneAlertsKey) private var zoneAlerts = WatchWorkoutSettings.standard.zoneAlerts
    @AppStorage(WatchWorkoutPrefs.splitAlertsKey) private var splitAlerts = WatchWorkoutSettings.standard.splitAlerts
    @AppStorage(WatchWorkoutPrefs.showsZonesKey) private var showsZones = WatchWorkoutSettings.standard.showsZones
    @State private var sportIds = WatchWorkoutPrefs.sportIds()
    @State private var addingSport = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                section("When the app opens", footer: "Swipe up or turn the Digital Crown for the other pages.") {
                    Picker(selection: $startPage) {
                        Text("Workouts").tag(WatchWorkoutSettings.StartPage.workouts.rawValue)
                        Text("Today").tag(WatchWorkoutSettings.StartPage.today.rawValue)
                    } label: {
                        Label { Text("Start page") } icon: { Image(systemName: "applewatch").foregroundStyle(ForgeColor.accent) }
                    }
                    .tint(ForgeColor.accent)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                }
                section("Workouts on the watch",
                        footer: "The ones you used last come first on the watch. Add or remove sports here or on the watch.") {
                    ForEach(Array(sportIds.enumerated()), id: \.element) { index, id in
                        if index > 0 { ForgeRowDivider() }
                        sportRow(id)
                    }
                    if !sportIds.isEmpty { ForgeRowDivider() }
                    Button {
                        addingSport = true
                    } label: {
                        Label { Text("Add workout").foregroundStyle(ForgeColor.accent) } icon: {
                            Image(systemName: "plus.circle.fill").foregroundStyle(ForgeColor.accent)
                        }
                        .font(.system(.callout, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .padding(.horizontal, 16)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                section("During a workout",
                        footer: "Zones come from your heart rate settings in your profile. Splits follow your distance unit.") {
                    toggle($showsZones, "Heart rate zones", "Show the zone view among the workout views",
                           symbol: "heart.circle.fill", tint: .red)
                    ForgeRowDivider()
                    toggle($zoneAlerts, "Tap when the zone changes", "Off if you just want to train without zones",
                           symbol: "waveform.path", tint: .orange)
                        .disabled(!showsZones)
                    ForgeRowDivider()
                    toggle($splitAlerts, "Split alerts", "A tap and the time at every kilometre or mile",
                           symbol: "flag.checkered", tint: .green)
                }
                ForgeGroup {
                    ForgeWatchMediaToggle()
                        .padding(14)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
        .background(ForgeColor.canvas.ignoresSafeArea())
        .navigationTitle(Text(verbatim: "Apple Watch"))
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: startPage) { changed() }
        .onChange(of: zoneAlerts) { changed() }
        .onChange(of: splitAlerts) { changed() }
        .onChange(of: showsZones) { changed() }
        .onReceive(NotificationCenter.default.publisher(for: WatchWorkoutPrefs.changedNotification)) { _ in
            // An edit made on the watch lands here too.
            let stored = WatchWorkoutPrefs.sportIds()
            if stored != sportIds { sportIds = stored }
        }
        .sheet(isPresented: $addingSport) {
            ForgeWatchAddSportSheet(listed: Set(sportIds)) { id in
                setSports(WatchSportList.adding(id, to: sportIds))
            }
        }
    }

    private func sportRow(_ id: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: sportSymbol(id))
                .font(.system(.body, weight: .semibold))
                .foregroundStyle(ForgeColor.accent)
                .frame(width: 28)
            Text(WorkoutSource.displaySport(id)).font(.system(.callout)).foregroundStyle(ForgeColor.text)
            Spacer()
            Button {
                setSports(WatchSportList.removing(id, from: sportIds))
            } label: {
                Image(systemName: "minus.circle.fill").font(.title3).foregroundStyle(.red).tapArea(11)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Remove \(WorkoutSource.displaySport(id))"))
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 44)
    }

    private func setSports(_ ids: [String]) {
        sportIds = ids
        WatchWorkoutPrefs.setSportIds(ids, at: Date())
    }

    private func changed() {
        NotificationCenter.default.post(name: WatchWorkoutPrefs.changedNotification, object: nil)
    }

    private func toggle(_ isOn: Binding<Bool>, _ title: LocalizedStringKey, _ subtitle: LocalizedStringKey,
                        symbol: String, tint: Color) -> some View {
        Toggle(isOn: isOn) {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(.callout, weight: .semibold)).foregroundStyle(ForgeColor.text)
                    Text(subtitle).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } icon: {
                Image(systemName: symbol).foregroundStyle(tint)
            }
        }
        .tint(ForgeColor.accent)
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private func section<Content: View>(_ title: LocalizedStringKey, footer: LocalizedStringKey,
                                        @ViewBuilder content: () -> Content) -> some View {
        // Built here, so the group's escaping closure holds the rows rather than the non-escaping builder.
        let rows = content()
        return VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(.footnote, weight: .semibold))
                .textCase(.uppercase)
                .foregroundStyle(ForgeColor.secondary)
                .padding(.leading, 16)
                .padding(.top, 8)
                .accessibilityAddTraits(.isHeader)
            ForgeGroup { rows }
            Text(footer)
                .settingsCaption()
                .padding(.horizontal, 16)
        }
    }
}
/// Every sport the watch can record that is not listed yet, searchable, as Apple's "Add Workout".
private struct ForgeWatchAddSportSheet: View {
    let listed: Set<String>
    let onAdd: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var sports: [(id: String, name: String)] {
        WatchTrainingPackBuilder.catalogue
            .map { (id: $0.rawValue, name: WorkoutSource.displaySport($0.rawValue)) }
            .filter { !listed.contains($0.id) }
            .filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        NavigationStack {
            List(sports, id: \.id) { sport in
                Button {
                    onAdd(sport.id)
                    dismiss()
                } label: {
                    Label { Text(sport.name).foregroundStyle(ForgeColor.text) } icon: {
                        Image(systemName: sportSymbol(sport.id)).foregroundStyle(ForgeColor.accent)
                    }
                }
            }
            .searchable(text: $query)
            .navigationTitle(Text("Add workout"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }
}
#endif
