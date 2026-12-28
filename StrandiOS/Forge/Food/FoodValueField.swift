#if os(iOS)
import SwiftUI
import StrandCore

/// One numeric field with its unit, empty meaning unknown.
struct FoodValueField: View {
    let title: String
    let unit: FoodNutrient.Unit
    @Binding var value: Double?

    var body: some View {
        // Not LabeledContent: its field takes the width first and cut "Carbohydrate (required)".
        HStack(spacing: 4) {
            Text(title).frame(maxWidth: .infinity, alignment: .leading)
            TextField("–", value: $value, format: .number.precision(.fractionLength(0...2)))
                .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 88)
                .accessibilityLabel(Text(title))
            Text(unitText).foregroundStyle(ForgeColor.secondary)
        }
    }

    private var unitText: String {
        switch unit { case .kcal: "kcal"; case .g: "g"; case .mg: "mg"; case .ug: "µg" }
    }
}
#endif
