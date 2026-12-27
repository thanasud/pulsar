#if os(iOS)
import SwiftUI
import StrandDesign
import StrandCore
import StrandTraining

// The strength offers of today in one card, on the Training tab under the plans and on the Strength page: an easier
// session, a lighter week for a lift that stands still, a set more or less for a muscle. Below them what is in force,
// each with its way back. Nothing is ever changed without a tap.
//
// The page that shows it loads the model: with nothing to offer this draws nothing at all.
//
// Analysis migration required: no.

struct StrengthOffersCard: View {
    @ObservedObject var model: StrengthRoundModel
    @EnvironmentObject private var repo: Repository

    var body: some View {
        if let cards = model.cards, !cards.hasNoOffer {
            VStack(alignment: .leading, spacing: 0) {
                if let day = cards.day { dayOffer(day) }
                ForEach(cards.stalls) { stall in
                    offer(stall.title, stall.line, take: { model.ease(stall, repo: repo) },
                          keep: { model.decline(stall.offerId, repo: repo) }, isFirst: cards.day == nil && stall == cards.stalls.first)
                }
                ForEach(cards.doses) { dose in
                    offer(dose.title, dose.line, take: { model.accept(dose, repo: repo) },
                          keep: { model.decline(dose.offer.id, repo: repo) },
                          isFirst: cards.day == nil && cards.stalls.isEmpty && dose == cards.doses.first)
                }
                inForce(cards)
            }
            .forgeCard()
            .sensoryFeedback(.success, trigger: cards.taken)
        }
    }

    private func dayOffer(_ day: StrengthRoundCards.Day) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            words(day.title, day.line)
            ForEach(day.ways) { way in
                Button { model.take(way, of: day, repo: repo) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(way.title).font(.system(.callout, weight: .semibold)).foregroundStyle(ForgeColor.trainingAccent)
                        Spacer(minLength: 8)
                        Text(way.detail).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                            .multilineTextAlignment(.trailing)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(ForgeColor.trainingAccent.opacity(0.12)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
            }
            Button(String(localized: "Keep my plan")) { model.decline(day.offerId, repo: repo) }
                .font(.system(.callout)).foregroundStyle(ForgeColor.secondary)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
    }

    private func offer(_ title: String, _ line: String, take: @escaping () -> Void, keep: @escaping () -> Void,
                       isFirst: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if !isFirst { ForgeRowDivider(inset: 0).padding(.vertical, 6) }
            words(title, line)
            // "Keep my plan" keeps its words on one line and "Take it" fills the rest; with large text one stands
            // under the other.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    takeButton(title, take)
                    keepButton(keep)
                }
                VStack(spacing: 10) {
                    takeButton(title, take)
                    keepButton(keep, fills: true)
                }
            }
            .buttonStyle(.bordered)
        }
    }

    private func takeButton(_ title: String, _ take: @escaping () -> Void) -> some View {
        Button(action: take) {
            Text("Take it").font(.system(.callout, weight: .semibold)).lineLimit(1).frame(maxWidth: .infinity, minHeight: 32)
        }
        .tint(ForgeColor.trainingAccent)
        .accessibilityLabel(Text(title))
        .accessibilityHint(Text("Take it"))
    }

    /// Neutral grey: the one colour to press is the offer's.
    private func keepButton(_ keep: @escaping () -> Void, fills: Bool = false) -> some View {
        Button(action: keep) {
            Text("Keep my plan").font(.system(.callout)).foregroundStyle(ForgeColor.text).lineLimit(1)
                .frame(maxWidth: fills ? .infinity : nil, minHeight: 32)
        }
        .tint(ForgeColor.secondary)
    }

    private func words(_ title: String, _ line: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(ForgeFont.cardTitle).foregroundStyle(ForgeColor.text)
            Text(line).font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func inForce(_ cards: StrengthRoundCards) -> some View {
        let open = cards.day != nil || !cards.stalls.isEmpty || !cards.doses.isEmpty
        let has = cards.taken != nil || !cards.eased.isEmpty || !cards.changedDoses.isEmpty
        if has {
            if open { ForgeRowDivider(inset: 0).padding(.vertical, 10) }
            if let taken = cards.taken { back(taken.title, taken.line) { model.takeBackDay(repo: repo) } }
            ForEach(cards.eased) { eased in back(eased.title, eased.line) { model.stopEasing(eased, repo: repo) } }
            ForEach(cards.changedDoses) { dose in back(dose.title, dose.line) { model.reset(dose, repo: repo) } }
        }
    }

    private func back(_ title: String, _ line: String, run: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(.callout, weight: .semibold)).foregroundStyle(ForgeColor.text)
                Text(line).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            Button("Take back", action: run)
                .font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.trainingAccent)
                .frame(minHeight: 44)
                .accessibilityLabel(Text("Take back: \(title)"))
        }
        .padding(.vertical, 4)
    }
}

/// The week of a plan whose sets rise: each muscle with its sets now against the plan's, and why in a word.
struct StrengthWeekCard: View {
    let week: StrengthRoundCards.Week
    @State private var explains = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(week.title).font(ForgeFont.cardTitle).foregroundStyle(ForgeColor.text)
                Spacer()
                Button { explains = true } label: {
                    Image(systemName: "info.circle").foregroundStyle(ForgeColor.secondary).frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Where this comes from"))
                .popover(isPresented: $explains) {
                    Text(StrengthRoundText.risingSource).font(ForgeFont.body).padding(16).frame(maxWidth: 320)
                        .fixedSize(horizontal: false, vertical: true)
                        .presentationCompactAdaptation(.popover)
                }
            }
            Text(week.line).font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(week.rows) { row in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.title).font(.system(.callout, weight: .semibold)).foregroundStyle(ForgeColor.text)
                        Text(row.reason).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    }
                    Spacer(minLength: 8)
                    Text("\(row.sets) sets").font(.system(.title3, design: .rounded, weight: .bold)).monospacedDigit()
                        .foregroundStyle(ForgeColor.text)
                    if row.sets != row.baseSets {
                        Text(StrengthRoundText.signed(row.sets - row.baseSets)).font(ForgeFont.caption.weight(.semibold))
                            .monospacedDigit().foregroundStyle(ForgeColor.trainingAccent)
                            .accessibilityLabel(Text("\(row.baseSets) in your plan"))
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .forgeCard()
    }
}
#endif
