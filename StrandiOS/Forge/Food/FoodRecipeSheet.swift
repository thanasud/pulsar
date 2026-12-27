#if os(iOS)
import SwiftUI
import StrandDesign

/// Save a meal's foods as a recipe: a name and how many servings they make. When the foods went into a pot of meal
/// prep, they can become the pot instead (`FoodPot.split`): they leave the day and each portion is logged later as
/// its share of every ingredient (plan "Topf aus Zutaten", the second way).
struct FoodRecipeSheet: View {
    let batch: FoodEntryBatch
    let model: ForgeFoodModel
    @EnvironmentObject private var repo: Repository
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var servings = 1.0
    @State private var asPot = false

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name)
                Stepper(value: $servings, in: 0.5...40, step: 0.5) {
                    LabeledContent("Servings", value: FoodPortionText.servings(servings))
                }
                Section {
                    Toggle("Cooked as a pot", isOn: $asPot)
                } footer: {
                    Text("The foods leave this day and become a pot. Log a portion of it whenever you eat one.")
                }
                Section("Foods") {
                    ForEach(batch.entries.filter { $0.grams != nil }) { entry in
                        LabeledContent(entry.name, value: "\(FoodText.grams(entry.grams)) g")
                    }
                }
            }
            .navigationTitle("Save as recipe")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: cancel) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
<<<<<<< HEAD
        .solidSheet()
=======
        .onAppear(perform: suggestName)
    }

    /// A single plate's dish brings its own name.
    private func suggestName() {
        guard name.isEmpty, let id = batch.entries.first?.recipeId, let dish = model.dishNames[id] else { return }
        name = dish
>>>>>>> v13.2.0-dx
    }

    private func cancel() { dismiss() }
    private func save() {
        Task {
            // A single plate's dish is kept as itself (`FoodPot.keepDish`); anything else takes the usual way.
            if await model.keepDish(batch.entries, name: name, servings: servings, repo: repo) {
                dismiss()
                return
            }
            if asPot {
                _ = await model.split(batch.entries, name: name, servings: servings, repo: repo)
            } else {
                _ = await model.makeRecipe(name: name, from: batch.entries, servings: servings, repo: repo)
            }
            dismiss()
        }
    }
}
#endif
