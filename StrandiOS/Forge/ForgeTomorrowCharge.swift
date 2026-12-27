#if os(iOS)
import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore
import WhoopStore

/// Tomorrow morning's Charge on the Sleep tab in the evening, where tonight's sleep is the decision left. The core
/// decides when it shows and what it says (`TomorrowChargeEstimate`, which Android asks through
/// `sleep.tomorrowCharge`): only from 18:00 until the day rolls at 04:00, only on recent scored nights, and always as
/// an estimate with its range, never a single figure that reads like a measured score.
struct ForgeTomorrowChargeCard: View {
    @EnvironmentObject private var repo: Repository

    var body: some View {
        // Re-read each minute, so the card appears at the evening's start and leaves when the day rolls while the
        // page stays open.
        TimelineView(.everyMinute) { context in
            if let e = estimate(now: context.date) { card(e) }
        }
    }

    private func estimate(now: Date) -> TomorrowChargeEstimate.Estimate? {
        let days = repo.days.map {
            TomorrowChargeEstimate.Day(day: $0.day, charge: $0.recovery, effort: $0.strain, asleepMin: $0.totalSleepMin)
        }
        return TomorrowChargeEstimate.estimate(days: days, todayKey: Repository.logicalDayKey(now),
                                               needMin: SleepModel.currentNeedMin(days: repo.days, restTraits: repo.restTraits),
                                               now: now)
    }

    private func card(_ e: TomorrowChargeEstimate.Estimate) -> some View {
        let name = DomainTheme.charge.productName
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 16) {
                rangeRing(e)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Tomorrow morning").font(.system(.body, weight: .semibold)).foregroundStyle(ForgeColor.text)
                    Text("\(name) likely \(e.low) to \(e.high)")
                        .font(.system(.subheadline)).foregroundStyle(ForgeColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            Rectangle().fill(ForgeColor.separator).frame(height: 0.5)
            Text(basis(e))
                .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .forgeCard(radius: ForgeRadius.card, padding: 16)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Tomorrow morning, estimate"))
        .accessibilityValue(Text(verbatim: [String(localized: "\(name) likely \(e.low) to \(e.high)"), basis(e)].joined(separator: ". ")))
    }

    /// The range drawn as an arc from its low to its high end, the middle figure inside marked "about": a ring filled
    /// to one point would look like a measured score.
    private func rangeRing(_ e: TomorrowChargeEstimate.Estimate) -> some View {
        ZStack {
            Circle().stroke(ForgeColor.charge.opacity(0.16), lineWidth: 8)
            Circle().trim(from: Double(e.low) / 100, to: Double(e.high) / 100)
                .stroke(ForgeColor.charge.opacity(0.55), style: StrokeStyle(lineWidth: 8, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text("about").font(.system(.caption2)).foregroundStyle(ForgeColor.secondary)
                Text(verbatim: "\(e.charge)").font(ForgeFont.figure(20)).foregroundStyle(ForgeColor.chargeInk)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .frame(width: 64, height: 64)
        .accessibilityHidden(true)
    }

    /// What the estimate stands on, in words: the sleep it assumes and the nights behind it.
    private func basis(_ e: TomorrowChargeEstimate.Estimate) -> String {
        let sleep = ForgeNightNeed.durationWords(Int((e.assumedSleepHours * 60).rounded()))
        let assumes = e.sleepNights > 0
            ? String(localized: "If you sleep about \(sleep) tonight, as on your last \(e.sleepNights) nights.")
            : String(localized: "If you sleep about \(sleep) tonight, your sleep need.")
        var parts = [assumes,
                     String(localized: "An estimate from today's effort and your last \(e.nights) scored nights, not a measurement.")]
        if e.building { parts.append(String(localized: "The range narrows as more nights come in.")) }
        return parts.joined(separator: " ")
    }
}
#endif
