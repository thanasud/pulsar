#if os(iOS)
import StrandCore
import StrandDesign
import StrandTraining
import SwiftUI

/// Thresholds learned from training, each an offer the wearer accepts or declines. Nothing changes without a yes.
///
/// Analysis migration required: no. An accepted value reaches the plan like a typed one.
struct LearnedThresholdsView: View {
    let cards: [ThresholdCard]
    /// One filled button a page: false on a page that has its own.
    var filled = true
    let answer: (ThresholdCard, Answer) -> Void
    enum Answer { case accept, decline, clear }

    var body: some View {
        ForEach(cards) { card($0) }
    }

    private func card(_ c: ThresholdCard) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: c.title).font(ForgeFont.cardTitle).foregroundStyle(ForgeColor.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                SettingsInfoButton(title: Text(verbatim: c.title), text: Text(verbatim: c.info.paragraphs))
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: c.value).font(ForgeFont.figure(28)).foregroundStyle(ForgeColor.text)
                if c.estimate { Text("Estimate").font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary) }
            }
            .accessibilityElement(children: .combine)
            Text(verbatim: c.detail).font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
            buttons(c)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeCard()
    }

    @ViewBuilder private func buttons(_ c: ThresholdCard) -> some View {
        if let accept = c.accept {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { yes(c, accept); no(c) }
                VStack(alignment: .leading, spacing: 10) { yes(c, accept); no(c) }
            }
        }
        if let clear = c.clear {
            Button(clear) { answer(c, .clear) }.buttonStyle(.bordered).controlSize(.large)
        }
    }

    @ViewBuilder private func yes(_ c: ThresholdCard, _ title: String) -> some View {
        if filled && c.id == cards.first(where: { $0.accept != nil })?.id {
            Button { answer(c, .accept) } label: { Text(verbatim: title).foregroundStyle(ForgeColor.onTrainingAccent) }
                .buttonStyle(.borderedProminent).tint(ForgeColor.trainingAccent).controlSize(.large)
        } else {
            Button(title) { answer(c, .accept) }.buttonStyle(.bordered).controlSize(.large)
        }
    }

    @ViewBuilder private func no(_ c: ThresholdCard) -> some View {
        if let decline = c.decline { Button(decline) { answer(c, .decline) }.buttonStyle(.bordered).controlSize(.large) }
    }
}

/// Reads the offers of a page and carries out the answers. The page owns it.
@MainActor final class LearnedThresholds: ObservableObject {
    @Published private(set) var cards: [ThresholdCard] = []
    private var learned: [SessionMeasures.Learned] = []

    func load(_ setup: StudioSetup?, repo: Repository, maxHeartRate: Double, weightKg: Double?) async {
        guard let store = await repo.storeHandle() else { return }
        let reader = repo.storeReader(store)
        let known = setup?.statedThresholds ?? [:]
        learned = await Task.detached(priority: .utility) {
            await SessionMeasures.learn(reader: reader, maxHeartRate: maxHeartRate, weightKg: weightKg, stated: known)
        }.value
        cards = learned.compactMap(ThresholdCard.make)
    }

    /// Only what waits for an answer, for a page about something else.
    var offers: [ThresholdCard] { cards.filter { $0.accept != nil } }

    /// Why a value is still missing, one line a threshold.
    var missing: [(name: String, why: String)] {
        learned.filter { $0.offer == nil && $0.accepted == nil }.compactMap { l in
            l.refusal.map { (ThresholdCardText.name(l.kind), ThresholdCardText.refusal($0, l.kind)) }
        }
    }

    func answer(_ card: ThresholdCard, _ answer: LearnedThresholdsView.Answer, repo: Repository) async {
        guard let l = learned.first(where: { $0.kind.rawValue == card.kind }), let store = await repo.storeHandle() else { return }
        switch answer {
        case .accept: if let offer = l.offer { await SessionMeasures.answer(offer, .accepted, store: store) }
        case .decline: if let offer = l.offer { await SessionMeasures.answer(offer, .declined, store: store) }
        case .clear: await SessionMeasures.clear(l.kind, store: store)
        }
    }
}
#endif
