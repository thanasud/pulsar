import SwiftUI
import StrandDesign
import StrandCore
import StrandTraining

// Settings pages of the strength logger: the warm-up's steps, how the rest timer behaves, and the weights that exist
// at a place.
//
// Analysis migration required: no.

/// The warm-up every exercise gets, unless it has its own.
struct WarmupStepsSettingsView: View {
    @State private var steps = TrainingPreferences.warmupSteps

    var body: some View {
        List {
            Section {
                WarmupStepsRows(steps: $steps)
            } header: {
                Text("Share of the working weight, repetitions")
            } footer: {
                Text("“Add warm-up sets” in a workout follows these steps. An exercise can have its own in its routine.")
            }
            if steps != WarmupSteps.standard {
                Section { Button("Back to the standard steps") { steps = WarmupSteps.standard } }
            }
        }
        .forgeListBackground()
        .navigationTitle(Text("Warm-up steps"))
        .onChange(of: steps) { TrainingPreferences.setWarmupSteps($0) }
    }
}

/// What the rest timer does at zero and between the exercises of a superset.
struct RestRulesSettingsView: View {
    @State private var rules = TrainingPreferences.restRules

    var body: some View {
        List {
            Section {
                Toggle("Keep counting after zero", isOn: $rules.countPastZero)
            } footer: { Text("Shows how much longer than planned you have rested.") }
            Section {
                Picker("Sound", selection: $rules.sound) {
                    ForEach(RestTimerRules.Sound.allCases, id: \.self) { Text(StrengthRoundText.sound($0)).tag($0) }
                }
            } footer: { Text("Whether a sound plays at all stays under “When a timer ends”.") }
            Section {
                Stepper(value: $rules.betweenSupersetMembersS, in: 0...120, step: 5) {
                    Text(rules.betweenSupersetMembersS == 0 ? String(localized: "Within a superset: no timer")
                         : String(localized: "Within a superset: \(rules.betweenSupersetMembersS) s"))
                }
            } footer: { Text("Time to walk to the next exercise of a superset.") }
        }
        .forgeListBackground()
        .navigationTitle(Text("Rest timer"))
        .onChange(of: rules) { TrainingPreferences.setRestRules($0) }
    }
}

/// The dumbbells, kettlebells and fixed barbells that exist at a place, so a target is always one that can be loaded.
struct OwnedWeightsSettingsView: View {
    @State private var place: EquipmentProfiles.Place?
    @State private var weights = TrainingPreferences.ownedWeights
    @State private var adding: String?
    @State private var newWeight: Double?
    var weightUnitSetting = TrainingWeightUnitSetting()
    private var unit: TrainingWeightUnit { weightUnitSetting.unit }

    var body: some View {
        List {
            Section {
                Picker("Place", selection: $place) {
                    Text(EquipmentPlaceText.usual).tag(EquipmentProfiles.Place?.none)
                    ForEach(EquipmentProfiles.Place.allCases, id: \.self) {
                        Text(EquipmentPlaceText.name($0)).tag(EquipmentProfiles.Place?.some($0))
                    }
                }
            } footer: { Text("Name the weights you have and Forge only suggests those. Without a list nothing changes.") }
            ForEach(OwnedWeights.kinds, id: \.self) { kind in
                Section(TrainingDisplayNames.equipment(kind)) {
                    ForEach(list(kind), id: \.self) { kg in
                        Text(TrainingPreferences.formattedWeight(kg, unit: unit)).monospacedDigit()
                    }
                    .onDelete { offsets in
                        var left = list(kind)
                        left.remove(atOffsets: offsets)
                        set(left, kind)
                    }
                    Button("Add a weight") { newWeight = nil; adding = kind }
                }
            }
        }
        .forgeListBackground()
        .navigationTitle(Text("Weights I have"))
        .alert("Add a weight", isPresented: Binding(get: { adding != nil }, set: { if !$0 { adding = nil } })) {
            TextField(unit.symbol, value: $newWeight, format: .number)
            #if os(iOS)
                .keyboardType(.decimalPad)
            #endif
            Button("Add") {
                if let kind = adding, let newWeight, newWeight > 0 {
                    set(list(kind) + [TrainingPreferences.kilograms(fromDisplay: newWeight, unit: unit)], kind)
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func list(_ kind: String) -> [Double] {
        weights.places[place?.rawValue ?? OwnedWeights.usual]?[kind] ?? []
    }
    private func set(_ list: [Double], _ kind: String) {
        weights = weights.setting(list, kind: kind, place: place)
        TrainingPreferences.setOwnedWeights(weights)
    }
}
