#if os(iOS)
import SwiftUI
import StrandDesign

/// Calories without a food: a canteen plate, a restaurant meal. The sheet stays open until the entry is stored:
/// `save` answers whether it was, and the host closes the sheet then. A failed save says so and keeps the input.
struct FoodQuickSheet: View {
<<<<<<< HEAD
    /// Whether the entry was stored; the sheet stays open with its figures when it was not.
    let save: (FoodQuickEntry) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var saving = false
    @State private var saveFailed = false
=======
    let save: (FoodQuickEntry) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var saving = false
    @State private var failed = false
>>>>>>> v13.2.0-dx
    @State private var name = ""
    @State private var kcal: Double?
    @State private var protein: Double?
    @State private var carbs: Double?
    @State private var fat: Double?
    @State private var time: Date

    init(at: Date, save: @escaping (FoodQuickEntry) async -> Bool) {
        self.save = save
        _time = State(initialValue: at)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("What was it?", text: $name)
                Section("Energy") {
                    TextField("kcal", value: $kcal, format: .number).keyboardType(.numberPad)
                }
                Section("If you know them") {
                    TextField("Protein (g)", value: $protein, format: .number).keyboardType(.decimalPad)
                    TextField("Carbs (g)", value: $carbs, format: .number).keyboardType(.decimalPad)
                    TextField("Fat (g)", value: $fat, format: .number).keyboardType(.decimalPad)
                }
                DatePicker("Time", selection: $time)
<<<<<<< HEAD
                if saveFailed { SaveFailedNote() }
=======
                if failed {
                    Section {
                        Text("Not saved. Your entry is still here, try again.")
                            .font(.footnote).foregroundStyle(ForgeColor.destructive)
                    }
                }
>>>>>>> v13.2.0-dx
            }
            .navigationTitle("Calories")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: cancel) }
<<<<<<< HEAD
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: confirm).disabled(!valid || saving) }
=======
                ToolbarItem(placement: .confirmationAction) {
                    if saving { ProgressView() } else { Button("Save", action: confirm).disabled(!valid) }
                }
>>>>>>> v13.2.0-dx
            }
        }
        .presentationDetents([.medium, .large])
        .solidSheet()
    }

    private var valid: Bool { (kcal ?? -1) >= 0 && (kcal ?? 0) < 20_000 }
    private func cancel() { dismiss() }
    private func confirm() {
        let entry = FoodQuickEntry(name: name.isEmpty ? String(localized: "Quick entry") : name, kcal: kcal ?? 0,
                                   protein: protein, carbs: carbs, fat: fat, at: time)
        saving = true
<<<<<<< HEAD
        saveFailed = false
        Task {
            let stored = await save(entry)
            saving = false
            if stored { dismiss() } else { saveFailed = true }
=======
        failed = false
        Task {
            let saved = await save(entry)
            saving = false
            failed = !saved
>>>>>>> v13.2.0-dx
        }
    }
}
#endif
