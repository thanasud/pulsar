#if os(iOS)
import SwiftUI
import StrandCore

/// The day's food note as one line on the Day view; a tap opens what it is made of. The whole card is in History.
struct FoodNoteLine: View {
    let day: Result<FoodQuality.Note, FoodQuality.MissingError>?
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 8) {
                Label("Nutrition quality", systemImage: "leaf.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(ForgeColor.text)
                    .labelStyle(TintedIconLabel(tint: ForgeColor.nutrientLeaf))
                    .lineLimit(2)
                Spacer(minLength: 8)
                if let note {
                    Text("\(FoodText.note(note.score)) · \(FoodText.noteWord(note.score))")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(FoodQualityRing.tint(note.score))
                        .monospacedDigit().contentTransition(.numericText())
                } else {
                    Text(verbatim: "–").font(.subheadline).foregroundStyle(ForgeColor.secondary)
                }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(ForgeColor.tertiary)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
            .background(ForgeCardSurface(radius: ForgeRadius.card))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .animation(.smooth, value: note?.score)
    }

    private var note: FoodQuality.Note? { if case .success(let n) = day { n } else { nil } }
}
#endif
