#if os(iOS)
import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore
import WhoopStore

/// The day's burn and drinking on the Nutrition page, as two rows of one card (unslop round, 2026-12-19).
///
/// The Today tiles for energy and water stood here side by side at half width; the energy tile's ring and legend did
/// not fit, so its title and figure were cut and both tiles grew to nearly a screen's height. Two rows say the same
/// two facts and lead to the same pages (Energy, Drinking).
struct FoodEnergyWaterCard: View {
    /// The figure under the day's ring, so the card says the same number.
    var burned: Double? = nil
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @State private var energy: DailyEnergySummary? = FoodEnergyWaterCard.keptEnergy
    @State private var totalML: Double? = ForgeLastValues.value(ForgeLastValues.dayKey("hydration.total"))
    private static var keptEnergy: DailyEnergySummary? {
        ForgeLastValues.value(ForgeLastValues.dayKey("food.energy.today"))
    }

    var body: some View {
        ForgeGroup {
            NavigationLink(value: TabRoute.energy) {
                ForgeRow(systemImage: "flame.fill", tint: StrandPalette.forgeEnergyActive,
                         title: String(localized: "Energy"),
                         subtitle: ForgeEnergyWidget.partsLine(energy),
                         value: (burned ?? energy?.totalBurnedSoFar).map { Self.number($0) }, unit: "kcal")
            }
            .buttonStyle(.plain)
            ForgeRowDivider(inset: 56)
            NavigationLink(value: TabRoute.hydration) {
                ForgeRow(systemImage: "drop.fill", tint: StrandPalette.metricCyan,
                         title: String(localized: "Hydration"), subtitle: waterGoalLine,
                         value: totalML.map { UnitFormatter.localizedMark(String(format: "%.1f", HydrationGoal.litres(fromML: $0))) },
                         unit: "L")
            }
            .buttonStyle(.plain)
        }
        // The burn so far moves with the raw streams (`derivedReload`); a logged drink moves only the series counter,
        // and the key's day turns over at the logical day's 04:00 too.
        .task(id: [AnyHashable(repo.derivedReload), AnyHashable(repo.reloadKey(.series))]) { await load() }
    }

    /// "of 4.2 L · 38 %", from the same goal the Drinking page uses.
    private var waterGoalLine: String? {
        guard let totalML else { return nil }
        let goal = Double(repo.hydrationGoalML(profileSex: profile.sex))
        guard goal > 0 else { return nil }
        let litres = UnitFormatter.localizedMark(String(format: "%.1f", HydrationGoal.litres(fromML: goal)))
        let share = (totalML / goal).formatted(.percent.precision(.fractionLength(0)).locale(AppLanguage.activeLocale))
        return String(localized: "of \(litres) L") + " · " + share
    }

    private static func number(_ value: Double) -> String {
        Int(value.rounded()).formatted(.number.locale(AppLanguage.activeLocale))
    }

    private func load() async {
        let today = Repository.logicalDayKey(Date())
        async let summaries = repo.energySummaries(days: 1, profile: Repository.analyticsProfile(profile))
        async let water = repo.hydrationTotal(day: today)
        let (all, ml) = await (summaries, water)
        guard !Task.isCancelled else { return }
        energy = all.first { $0.day == today }
        totalML = ml
        ForgeLastValues.keep(energy, ForgeLastValues.dayKey("food.energy.today"))
        ForgeLastValues.keep(ml, ForgeLastValues.dayKey("hydration.total"))
    }
}
#endif
