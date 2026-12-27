#if os(iOS)
import SwiftUI
import StrandCore

/// The weather's one switch (Settings, Your data). Off until the wearer said yes; off again, nothing more is asked.
///
/// Analysis migration required: no.
struct WeatherSettingsView: View {
    @EnvironmentObject private var repo: Repository
    @State private var on = false
    @State private var read = false

    var body: some View {
        Form {
            Section {
                Toggle(String(localized: "Read the weather"), isOn: Binding { on } set: { set($0) }).disabled(!read)
            } footer: { Text(RacePage.consentInfo) }
            .listRowBackground(ForgeColor.card)
            Section { Text(RaceText.source).foregroundStyle(ForgeColor.secondary) }.listRowBackground(ForgeColor.card)
        }
        .scrollContentBackground(.hidden)
        .background(ForgeColor.canvas.ignoresSafeArea())
        .navigationTitle(String(localized: "Weather"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard let store = await repo.storeHandle() else { return }
            on = await RaceWeatherKeeper.consent(store) == true
            read = true
        }
    }

    private func set(_ value: Bool) {
        on = value
        Task {
            guard let store = await repo.storeHandle() else { return }
            await RaceWeatherKeeper.setConsent(value, store: store)
        }
    }
}
#endif
