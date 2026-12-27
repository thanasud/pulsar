#if os(iOS)
import SwiftUI
import StrandCore
import WhoopStore

/// Changes a pot: its name, how many portions it makes, and each ingredient's amount (plan "Topf aus Zutaten", N2).
/// When portions of it were logged already, saving asks whether they follow the change; the rule is the core's
/// (`FoodPot.change`).
struct FoodPotEditSheet: View {
    let pot: FoodRecipe
    let model: ForgeFoodModel

    @EnvironmentObject private var repo: Repository
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var servings = 1.0
    @State private var grams: [String] = []
    @State private var removed: Set<Int> = []
    @State private var logged = 0
    @State private var asking = false

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name)
                Stepper(value: $servings, in: 0.5...40, step: 0.5) {
                    LabeledContent("Servings", value: FoodPortionText.servings(servings))
                }
                Section("Ingredients") {
                    ForEach(Array(pot.items.enumerated()), id: \.offset) { index, item in
                        if !removed.contains(index), grams.indices.contains(index) {
                            HStack {
                                Text(item.name).lineLimit(2)
                                Spacer(minLength: 8)
                                TextField("Grams", text: $grams[index])
                                    .keyboardType(.decimalPad)
                                    .multilineTextAlignment(.trailing)
                                    .frame(maxWidth: 80)
                                Text("g").foregroundStyle(ForgeColor.secondary)
                            }
                            .swipeActions { Button("Remove", role: .destructive) { removed.insert(index) } }
                        }
                    }
                }
            }
            .navigationTitle("Change pot")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: close) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: saveTapped).disabled(edited == nil)
                }
            }
            .confirmationDialog("Change the portions already logged?", isPresented: $asking, titleVisibility: .visible) {
                Button("Change them too") { save(restating: true) }
                Button("Only portions from now on") { save(restating: false) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("\(logged) portions of this pot are in your log.")
            }
            .task {
                name = pot.name
                servings = pot.servings
                grams = pot.items.map { FoodPortionText.number($0.grams) }
                logged = await model.loggedPortions(of: pot, repo: repo)
            }
        }
    }

    /// The pot as edited; nil while a name or an amount is missing.
    private var edited: FoodRecipe? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, servings > 0 else { return nil }
        var items: [FoodRecipe.Item] = []
        for (index, item) in pot.items.enumerated() where !removed.contains(index) {
            guard grams.indices.contains(index),
                  let value = Double(grams[index].replacingOccurrences(of: ",", with: ".")), value > 0 else { return nil }
            var next = item
            next.grams = value
            items.append(next)
        }
        guard !items.isEmpty else { return nil }
        var next = pot
        next.name = trimmed
        next.servings = servings
        next.items = items
        return next
    }

    private func close() { dismiss() }

    private func saveTapped() {
        if logged > 0 { asking = true } else { save(restating: false) }
    }

    private func save(restating: Bool) {
        guard let edited else { return }
        Task {
            guard await model.change(pot, to: edited, restating: restating, repo: repo) else { return }
            dismiss()
        }
    }
}
#endif
