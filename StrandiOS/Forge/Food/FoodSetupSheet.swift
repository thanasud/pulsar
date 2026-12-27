#if os(iOS)
import SwiftUI
import StrandCore
import StrandAnalytics

/// The food log's first-visit setup (owner, 2026-11-09): where branded products come from, then the extras.
/// Every choice writes the same key as Food data, and the texts that explain a switch are the same strings, so
/// the two places cannot describe a setting differently. Closing it in any way counts as done; the parent marks
/// it through `FoodProductDataPrefs.setupDoneKey`.
struct FoodSetupSheet: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(FoodProductDataPrefs.modeKey) private var modeRaw = FoodProductDataMode.none.rawValue
    @AppStorage(FoodProductDataPrefs.unknownBarcodesOnlineKey) private var unknownBarcodesOnline = false
    @State private var packs = FoodPacksModel()
    @State private var showExtras = false

    private var mode: FoodProductDataMode { FoodProductDataMode(rawValue: modeRaw) ?? .none }

    var body: some View {
        NavigationStack {
            Form {
                FoodSetupHeader(image: "foodHero", title: String(localized: "Find your products"),
                                text: String(localized: "Forge always knows the German Nutrient Database and your own foods. Branded products and barcodes can come on top."))
                Section {
                    choice(.none, title: String(localized: "Off"),
                           detail: String(localized: "Forge searches the German Nutrient Database and your own foods on this iPhone. Nothing goes online."))
                    choice(.online, title: String(localized: "Search online"),
                           detail: String(localized: "Your search words and scanned barcodes go to Open Food Facts. No account, nothing else about you."))
                    choice(.packs, title: String(localized: "Download for offline"),
                           detail: String(localized: "Products of the countries you download are searched on this iPhone, without the internet."))
                } header: {
                    Text("Branded products")
                }
                if mode == .online {
                    FoodCountriesSection(offered: packs.manifest?.usable.map(\.country))
                }
                if mode == .packs {
                    FoodPacksSection(packs: packs)
                    Section {
                        Toggle(isOn: $unknownBarcodesOnline) {
                            Text("Look up unknown barcodes online")
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } footer: {
                        Text("Only the barcode number goes to Open Food Facts, and only for a product that is not on this iPhone.")
                    }
                }
            }
            .animation(.smooth, value: modeRaw)
            .navigationTitle("Set up Nutrition")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Later", action: close) }
                ToolbarItem(placement: .confirmationAction) { Button("Continue", action: openExtras) }
            }
            .navigationDestination(isPresented: $showExtras) { FoodSetupExtras(done: close) }
            .task(id: modeRaw) { await packs.refresh(fetchManifest: mode != .none) }
        }
        .tint(ForgeColor.accent)
    }

    private func choice(_ value: FoodProductDataMode, title: String, detail: String) -> some View {
        Button { modeRaw = value.rawValue } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.body.weight(.semibold)).foregroundStyle(ForgeColor.text)
                    Text(detail).font(.footnote).foregroundStyle(ForgeColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Image(systemName: mode == value ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(mode == value ? ForgeColor.accent : ForgeColor.tertiary)
                    .font(.title3)
            }
            .padding(.vertical, 4)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(mode == value ? [.isButton, .isSelected] : .isButton)
    }

    private func openExtras() { showExtras = true }
    private func close() { dismiss() }
}

/// The setup's second step: Apple Health, the Lab score and, with the coach on, filling missing nutrients.
private struct FoodSetupExtras: View {
    let done: () -> Void
    @AppStorage(FoodHealthSync.enabledKey) private var writeHealth = true
    @AppStorage(FoodEstimate.enabledKey) private var estimateMissing = false
    @AppStorage(CoachFeaturePrefs.enabledKey) private var coachFeatureEnabled = false

    var body: some View {
        Form {
            FoodSetupHeader(image: "foodScoreHero", title: String(localized: "A few extras"),
                            text: String(localized: "You can change all of this later under Food data."))
            Section {
                Toggle("Write meals to Apple Health", isOn: $writeHealth)
            } footer: {
                Text("Each meal goes to Apple Health with its nutrients. Forge does not read its own meals back, so nothing is counted twice.")
            }
            if coachFeatureEnabled {
                Section {
                    Toggle(isOn: $estimateMissing) {
                        Text("Fill in missing nutrients")
                        Text("Recommended")
                    }
                } footer: {
                    Text("When a product leaves out vitamins and minerals, your coach finds the most similar food in the German Nutrient Database and Forge takes the missing values from it. If none is close enough, your coach estimates them. Label values always stay, and every estimate is marked. The product's name and stated values go to your coach's provider, once per product.")
                }
            }
        }
        .navigationTitle("Set up Nutrition")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", action: done) } }
    }
}

/// A setup step's picture, title and one sentence, standing free above the form.
private struct FoodSetupHeader: View {
    let image: String
    let title: String
    let text: String

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                // The frame is fixed first and the picture fills it as an overlay: a bare scaledToFill image
                // proposes its own, wider size to the row, which pushed the text below it past the left edge.
                Color.clear
                    .frame(maxWidth: .infinity)
                    .frame(height: 150)
                    .overlay { Image(image).resizable().scaledToFill() }
                    .clipShape(.rect(cornerRadius: ForgeRadius.card))
                    .accessibilityHidden(true)
<<<<<<< HEAD
                Text(title).font(ForgeFont.rounded(24)).foregroundStyle(ForgeColor.text)
                    .padding(.horizontal, 4)
                    .fixedSize(horizontal: false, vertical: true)
                Text(text).font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
                    .padding(.horizontal, 4)
                    .padding(.bottom, 4)
                    .fixedSize(horizontal: false, vertical: true)
=======
                // Four points in from the row's edge: with zero insets the cell clipped the first letter of a
                // line (the "B" of "Barcodes" in German, unslop round 2026-12-19).
                VStack(alignment: .leading, spacing: 12) {
                    Text(title).font(ForgeFont.rounded(24)).foregroundStyle(ForgeColor.text)
                    Text(text).font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 4)
>>>>>>> v13.2.0-dx
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 6))
        }
    }
}
#endif
