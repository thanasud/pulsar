#if os(iOS)
import SwiftUI
import StrandDesign
import WhoopStore

/// "Last night" over the journal's morning sheet (`JournalMorningSheet`): the night's span and how the wearer slept
/// in three steps. The morning has one sheet; this is the part of the 13.1 "Last night" sheet the journal page does
/// not already ask (merge of main into 13.1, 2026-12-07; the questions moved to the journal's own day card).
///
/// The rating is stored as before: the numeric journal entry `ratingQuestion` under the wake day (1 rough, 2 okay,
/// 3 rested), written on the tap. Nothing shows when the night is missing or older than `freshHours`.
enum ForgeMorningSheet {
    /// The journal question the sleep rating is stored under.
    static let ratingQuestion = "How did you sleep?"
    /// A night that ended longer ago than this is no longer "last night".
    static let freshHours = 14.0

    struct Night: Identifiable, Equatable {
        let start: Date
        let end: Date
        let asleepMinutes: Double
        var id: Int { Int(end.timeIntervalSince1970) }
        /// The local day the night ended on, the day the rating is stored under.
        var day: String { Repository.localDayKey(end) }
    }

    /// The night to show now, or nil. Pure over its inputs so the gate can be tested.
    static func fresh(latest: Night?, now: Date) -> Night? {
        guard let night = latest, night.asleepMinutes > 0 else { return nil }
        let age = now.timeIntervalSince(night.end)
        guard age >= 0, age <= freshHours * 3_600 else { return nil }
        guard Calendar.current.isDate(night.end, inSameDayAs: now) else { return nil }
        return night
    }
}

/// The night's span and the sleep rating, at the top of the journal's morning sheet.
struct ForgeLastNightHeader: View {
    @EnvironmentObject private var repo: Repository
    @State private var night: ForgeMorningSheet.Night?
    @State private var searched = false
    @State private var rating: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static func clock(_ d: Date) -> String {
        d.formatted(.dateTime.hour().minute().locale(AppLanguage.activeLocale))
    }

    var body: some View {
        Group {
            if let night {
                VStack(alignment: .leading, spacing: 16) {
                    span(night)
                    ratingCard
                }
            } else if !searched {
                // The same cards without a figure, so the questions below stay where they are.
                VStack(alignment: .leading, spacing: 16) {
                    span(.init(start: Date(), end: Date(), asleepMinutes: 450))
                    ratingCard
                }
                .redacted(reason: .placeholder)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .animation(NoopMotion.gated(NoopMotion.card, reduced: reduceMotion), value: searched)
        .task {
            let latest = await ForgeRecentSleep.load(repo: repo, days: 2).nights.max { $0.end < $1.end }
            let found = ForgeMorningSheet.fresh(
                latest: latest.map { ForgeMorningSheet.Night(start: $0.start, end: $0.end, asleepMinutes: $0.asleepMinutes) },
                now: Date())
            if let found {
                rating = (await repo.nativeJournalNumeric(day: found.day))[ForgeMorningSheet.ratingQuestion].map { Int($0) }
            }
            night = found
            searched = true
        }
    }

    /// Fell asleep, slept for, woke: the night in one line over a bar from night to morning.
    private func span(_ night: ForgeMorningSheet.Night) -> some View {
        VStack(spacing: 14) {
            HStack {
                Label(Self.clock(night.start), systemImage: "moon.fill")
                    .foregroundStyle(StrandPalette.sleepLight)
                Spacer()
                Text(ForgeNightNeed.durationWords(Int(night.asleepMinutes.rounded())))
                    .font(.system(.title2, design: .rounded)).foregroundStyle(ForgeColor.text)
                Spacer()
                Label(Self.clock(night.end), systemImage: "sun.max.fill")
                    .labelStyle(TrailingIconLabel())
                    .foregroundStyle(StrandPalette.metricAmber)
            }
            .font(.system(.headline, design: .rounded))
            Capsule()
                .fill(LinearGradient(colors: [StrandPalette.sleepLight, StrandPalette.metricAmber],
                                     startPoint: .leading, endPoint: .trailing))
                .frame(height: 6)
                .accessibilityHidden(true)
        }
        .forgeCard(radius: ForgeRadius.card, padding: 18)
        .accessibilityElement(children: .combine)
    }

    private var ratingCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("How did you sleep?").font(.headline).foregroundStyle(ForgeColor.text)
            HStack(spacing: 10) {
                ratingButton(1, "Poorly", symbol: "face.dashed", tint: StrandPalette.metricAmber)
                ratingButton(2, "Okay", symbol: "circle.dotted", tint: StrandPalette.sleepLight)
                ratingButton(3, "Rested", symbol: "face.smiling", tint: StrandPalette.statusPositive)
            }
        }
        .forgeCard(radius: ForgeRadius.card, padding: 16)
    }

    private func ratingButton(_ value: Int, _ label: LocalizedStringKey, symbol: String, tint: Color) -> some View {
        let on = rating == value
        return Button { setRating(on ? nil : value) } label: {
            VStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 30)).foregroundStyle(tint)
                Text(label).font(.subheadline.weight(.medium)).foregroundStyle(ForgeColor.text)
            }
            .frame(maxWidth: .infinity, minHeight: 96)
            .background(RoundedRectangle(cornerRadius: ForgeRadius.inner, style: .continuous)
                .fill(tint.opacity(on ? 0.28 : 0.08)))
            .overlay(RoundedRectangle(cornerRadius: ForgeRadius.inner, style: .continuous)
                .strokeBorder(tint.opacity(on ? 0.8 : 0), lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func setRating(_ value: Int?) {
        rating = value
        guard let day = night?.day else { return }
        Task {
            if let value {
                await repo.saveJournalNumeric(day: day, question: ForgeMorningSheet.ratingQuestion, value: Double(value))
            } else {
                await repo.clearJournalAnswer(day: day, question: ForgeMorningSheet.ratingQuestion)
            }
        }
    }
}

/// A label with its icon after the text, for the wake time at the right end of the span.
private struct TrailingIconLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) { configuration.title; configuration.icon }
    }
}
#endif
