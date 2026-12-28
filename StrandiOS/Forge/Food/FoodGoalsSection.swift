#if os(iOS)
import SwiftUI
import StrandCore

/// The calorie goal (follow the energy plan, or a fixed number) and how it splits into protein, carbohydrate and fat.
struct FoodGoalsSection: View {
    @Binding var fixedKcal: Double
    @Binding var protein: Double
    @Binding var carbs: Double
    @Binding var fat: Double
    /// Today's calorie goal, where a fixed goal starts and what the shares are read in grams against.
    var todayKcal: Double? = nil

    var body: some View {
        Section {
            Toggle("Fixed calorie goal", isOn: fixedOn)
            if fixedKcal > 0 {
                Stepper(value: $fixedKcal, in: 1_200...6_000, step: 50) {
                    LabeledContent("Goal", value: "\(FoodText.kcal(fixedKcal)) kcal")
                }
            }
            Stepper(value: $protein, in: 10...40, step: 5) { LabeledContent("Protein", value: share(protein, kcalPerGram: 4)) }
            Stepper(value: $carbs, in: 20...65, step: 5) { LabeledContent("Carbs", value: share(carbs, kcalPerGram: 4)) }
            Stepper(value: $fat, in: 15...45, step: 5) { LabeledContent("Fat", value: share(fat, kcalPerGram: 9)) }
        } header: {
            Text("Goals")
        } footer: {
            Text(footer)
        }
    }

    private func share(_ percent: Double, kcalPerGram: Double) -> String {
        guard let kcal = fixedKcal > 0 ? fixedKcal : todayKcal else { return "\(Int(percent)) %" }
        let total = max(1, protein + carbs + fat)
        return "\(Int(percent)) % · \(Int((kcal * percent / total / kcalPerGram).rounded())) g"
    }

    /// The toggle's state is "a fixed number is set"; switching it on starts from today's goal, else 2,000 kcal.
    private var fixedOn: Binding<Bool> {
        Binding(get: { fixedKcal > 0 }, set: { let start = todayKcal.map { min(6_000, max(1_200, ($0 / 50).rounded() * 50)) } ?? 2_000
            fixedKcal = $0 ? (fixedKcal > 0 ? fixedKcal : start) : 0 })
    }

    private var footer: String {
        let total = Int(protein + carbs + fat)
        let base = fixedKcal > 0 ? String(localized: "Your fixed goal replaces the energy plan's.")
                                 : String(localized: "The calorie goal follows your energy plan.")
        let split = total == 100 ? "" : " " + String(localized: "The shares add up to \(total) %; Rhova scales them to 100 %.")
        return base + split
    }
}
#endif
