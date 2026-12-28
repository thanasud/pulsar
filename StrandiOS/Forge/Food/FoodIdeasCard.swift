#if os(iOS)
import SwiftUI
import StrandCore

/// The wearer's own dishes that fit what today still leaves (`FoodIdeas`): pots with portions left and kept meals, one
/// tap logs one. Shown only while something fits, so the page never holds an empty card.
struct FoodIdeasCard: View {
    let ideas: [FoodIdea]
    let log: (FoodIdea) async -> Void
    /// The page reads again after each one, so a quick second press would log it twice.
    @State private var logging = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Your own dishes that fit what is left today.")
                .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
            ForEach(ideas) { idea in
                FoodIdeaRow(idea: idea) {
                    guard !logging else { return }
                    logging = true
                    Task { await log(idea); logging = false }
                }
            }
        }
        .forgeCard(padding: 16)
    }
}

private struct FoodIdeaRow: View {
    let idea: FoodIdea
    let log: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            FoodThumbnail(motif: idea.motif)
            VStack(alignment: .leading, spacing: 2) {
                Text(idea.name).font(ForgeFont.cardTitle).foregroundStyle(ForgeColor.text).lineLimit(2)
                Text(detail).font(ForgeFont.caption).monospacedDigit().foregroundStyle(ForgeColor.secondary)
            }
            Spacer(minLength: 8)
            Button("Log \(idea.name)", systemImage: "plus.circle.fill", action: log)
                .labelStyle(.iconOnly).font(.title2).tint(ForgeColor.food)
                .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityElement(children: .contain)
    }

    private var detail: String {
        let energy = String(localized: "\(FoodText.kcal(idea.kcal)) kcal · \(FoodText.grams(idea.proteinG)) g protein")
        guard idea.kind == .pot else { return energy }
        return (idea.servings < 1 ? String(localized: "Half a portion") : String(localized: "1 portion")) + " · " + energy
    }
}

extension ForgeFoodModel {
    /// What fits today, from what the page already holds; empty on another day and while the day is still being read.
    var ideas: [FoodIdea] {
        guard isToday, let summary, let goal = calories?.kcal else { return [] }
        return FoodIdeas.fitting(pots: pots, meals: savedMeals, leftKcal: goal - countedKcal,
                                 leftProteinG: macroGoals.map { $0.proteinG - (summary.totals[.proteinG] ?? 0) },
                                 today: summary.entries)
    }

    func log(_ idea: FoodIdea, repo: Repository) async {
        switch idea.kind {
        case .pot:
            guard let pot = pots.first(where: { $0.id == idea.sourceId }) else { return }
            await logPortion(of: pot, servings: idea.servings, at: defaultTime(), meal: nil, repo: repo)
        case .meal:
            guard let meal = savedMeals.first(where: { $0.id == idea.sourceId }) else { return }
            await logSavedMeal(meal, repo: repo)
        }
    }
}
#endif
