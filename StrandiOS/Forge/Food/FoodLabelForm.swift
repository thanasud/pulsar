#if os(iOS)
import SwiftUI
import StrandCore
import StrandImport

/// A label's values in a form: filled from a photo read on the phone, every field editable, saved as the wearer's
/// own food with the barcode when there is one.
struct FoodLabelForm: View {
    let barcode: String?
    /// Why the form stands here instead of the product.
    var note: LocalizedStringKey?
    var lookAgain: (() -> Void)?
    let saved: (FoodItem) -> Void

    @EnvironmentObject private var repo: Repository
    @State private var name = ""
    @State private var brand = ""
    @State private var serving: Double?
    @State private var values: [FoodNutrient: Double] = [:]
    @State private var showCamera = false
    @State private var reading = false
    @State private var readFailed = false
    @State private var saving = false
    @State private var saveFailed = false

    private static let fields: [FoodNutrient] = [.energyKcal, .fatG, .satFatG, .carbsG, .sugarG, .fiberG, .proteinG, .saltG]

    var body: some View {
        Form {
            if let note {
                Section {
                    Text(note).foregroundStyle(ForgeColor.text)
                    if let lookAgain { Button("Look up again", action: lookAgain) }
                }
            }
            Section {
                Button(action: openCamera) {
                    if reading { ProgressView() } else { Label("Photograph the nutrition label", systemImage: "camera") }
                }
                .disabled(reading)
            } footer: {
                Text(readFailed ? String(localized: "The label could not be read. Type the values instead.")
                                : String(localized: "The photo is read on this iPhone. Check every value before saving."))
            }
            Section {
                TextField("Name (required)", text: $name)
                TextField("Brand", text: $brand)
                if let barcode { LabeledContent("Barcode", value: barcode) }
            }
            Section("Per 100 g") {
                ForEach(Self.fields, id: \.self) { nutrient in
                    FoodValueField(title: fieldTitle(nutrient), unit: nutrient.unit, value: valueBinding(nutrient))
                }
                FoodValueField(title: String(localized: "Portion"), unit: .g, value: $serving)
                if let energy = FoodEnergy.check(NutrientAmounts(values)), energy.isMissing || energy.disagrees {
                    Button { values[.energyKcal] = (energy.computed * 10).rounded() / 10 } label: {
                        Label(String(localized: "Use \(FoodText.kcal(energy.computed)) kcal from the nutrients"),
                              systemImage: "equal.circle")
                    }
                }
            }
            Section {
                Button(action: save) {
                    if saving { ProgressView() } else { Text("Save food") }
                }
                .disabled(!complete || saving)
            } footer: {
                if saveFailed {
                    SaveFailedNote()
                } else if !complete {
                    Text("Name, protein, carbohydrate and fat are required. Calories can be left out.")
                }
            }
        }
        .sheet(isPresented: $showCamera) {
            FoodCamera(onImage: read, onCancel: { showCamera = false }).ignoresSafeArea()
        }
    }

    private func fieldTitle(_ nutrient: FoodNutrient) -> String {
        switch nutrient {
        case .proteinG: return String(localized: "Protein (required)")
        case .carbsG: return String(localized: "Carbohydrate (required)")
        case .fatG: return String(localized: "Fat (required)")
        default: return FoodText.nutrient(nutrient)
        }
    }

    private var complete: Bool {
        // Energy may be left out: it is worked out from protein, carbohydrate and fat when the form is saved.
        !name.trimmingCharacters(in: .whitespaces).isEmpty && FoodEnergy.required.allSatisfy { values[$0] != nil }
    }

    /// The form's field for one nutrient, over the one dictionary that holds them all.
    private func valueBinding(_ nutrient: FoodNutrient) -> Binding<Double?> {
        Binding(get: { values[nutrient] }, set: {
            values[nutrient] = $0
            if nutrient == .saltG { values[.sodiumMg] = nil }
        })
    }

    private func openCamera() { showCamera = true }

    private func read(_ image: UIImage) {
        showCamera = false
        guard let jpeg = FoodPhoto.jpeg(image, longestSide: 2_400, quality: 0.9) else { readFailed = true; return }
        reading = true
        readFailed = false
        Task {
            let reading = await FoodLabelReader.shared.read(jpeg)
            self.reading = false
            readFailed = reading?.per100.isEmpty ?? true
            for (key, value) in reading?.per100 ?? [:] { if let n = FoodNutrient(rawValue: key) { values[n] = value } }
            if let amount = reading?.servingAmount { serving = amount }
        }
    }

    private func save() {
        // A second tap while the first is still writing made the same food twice.
        guard !saving else { return }
        saving = true
        saveFailed = false
        Task {
            defer { saving = false }
            guard let store = await repo.storeHandle() else { saveFailed = true; return }
            var amounts = NutrientAmounts(values)
            if amounts[.sodiumMg] == nil, let salt = amounts[.saltG] { amounts[.sodiumMg] = salt / 2.5 * 1_000 }
            let energy = FoodEnergy.filling(amounts)
            amounts = energy.amounts
            let item = FoodItem(id: "own:new", source: .online, name: name.trimmingCharacters(in: .whitespaces),
                                brand: brand.isEmpty ? nil : brand, servingG: serving, per100g: amounts, barcode: barcode,
                                estimatedKeys: energy.filled ? [FoodEnergy.mark] : nil)
            if let kept = await FoodLibrary.saveOwn(store: store, item, origin: .label) { saved(kept) } else { saveFailed = true }
        }
    }
}
#endif
