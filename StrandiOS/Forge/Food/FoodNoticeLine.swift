#if os(iOS)
import SwiftUI

/// The line above Add: what just happened, and Undo when a deletion can come back.
struct FoodNoticeLine: View {
    let text: String
    var undo: (() -> Void)?

    var body: some View {
        HStack(spacing: 12) {
            Text(text)
                .font(ForgeFont.body)
                .foregroundStyle(ForgeColor.text)
            Spacer(minLength: 8)
            if let undo {
                Button("Undo", action: undo)
                    .font(ForgeFont.rowLabel)
                    .foregroundStyle(ForgeColor.nutritionAccent)
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 44)
        .background(ForgeColor.fill, in: Capsule())
        .padding(.horizontal, 24)
    }
}
#endif
