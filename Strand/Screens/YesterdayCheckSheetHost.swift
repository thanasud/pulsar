import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore
import StrandTraining
import WhoopStore

/// "How was yesterday?" as a sheet, so the Training tab does not carry a card for a question answered once a day.
/// It opens only while a session is waiting for its rating; the answers are the card's own (`YesterdayCheckCard`).
struct YesterdayCheckSheet: View {
    @Environment(\.dismiss) private var dismiss
    /// Kept from the moment it opened: answering the effort clears the ask in the guidance, and the sheet must stay.
    @State private var ask: TrainingGuidanceReader.RatingAsk
    /// The card's own height, so the sheet is as tall as its content and leaves no empty space below.
    @State private var contentHeight: CGFloat = 360

    init(ask: TrainingGuidanceReader.RatingAsk) { _ask = State(initialValue: ask) }

    var body: some View {
        NavigationStack {
            ScrollView {
                YesterdayCheckCard(ask: ask).padding(16)
                    .background(GeometryReader { Color.clear.preference(key: YesterdayCheckHeightKey.self, value: $0.size.height) })
            }
            .onPreferenceChange(YesterdayCheckHeightKey.self) { contentHeight = $0 }
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button(String(localized: "Done")) { dismiss() } } }
        }
        .presentationDetents([.height(min(max(contentHeight + 64, 240), 640))])
        .solidSheet()
    }
}

/// One session's rating as a sheet: the card the workout page shows, opened from its notification.
struct SessionRatingSheet: View {
    @Environment(\.dismiss) private var dismiss
    let request: YesterdayCheckCenter.SessionRequest

    var body: some View {
        NavigationStack {
            ScrollView {
                SessionRPECard(startTs: request.startTs, sport: request.sport, durationS: request.durationS).padding(16)
            }
            .navigationTitle(request.sport)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(String(localized: "Done")) { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct YesterdayCheckHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct YesterdayCheckSheetHost: ViewModifier {
    @ObservedObject private var center = YesterdayCheckCenter.shared
    @EnvironmentObject private var repo: Repository
    private struct Presented: Identifiable {
        let ask: TrainingGuidanceReader.RatingAsk
        var id: Int { ask.startTs }
    }
    @State private var presented: Presented?

    func body(content: Content) -> some View {
        content
            .onChangeCompat(of: center.requests) { _ in
                if let ask = repo.trainingGuidance?.askRating { presented = Presented(ask: ask) }
            }
            .sheet(item: $presented) { YesterdayCheckSheet(ask: $0.ask) }
            // The rating notification of one session opens that session's own rating (the card's editor).
            .sheet(item: Binding(get: { center.session }, set: { if $0 == nil { center.closeRating() } })) { request in
                SessionRatingSheet(request: request).environmentObject(repo)
            }
    }
}

extension View {
    func yesterdayCheckSheetHost() -> some View { modifier(YesterdayCheckSheetHost()) }
}

/// The inbox row for a session that waits for its rating: the same question, opened on the same sheet.
struct YesterdayCheckInboxSection: View {
    @EnvironmentObject private var repo: Repository
    @State private var opening: TrainingGuidanceReader.RatingAsk?

    /// Whether the row shows, so the inbox does not claim to be empty beside it.
    static func isShown(_ guidance: TrainingGuidanceReader.Snapshot?) -> Bool {
        guidance?.askYesterday == true && guidance?.askRating != nil
    }

    var body: some View {
        if Self.isShown(repo.trainingGuidance), let ask = repo.trainingGuidance?.askRating {
            Button { opening = ask } label: {
                NoopCard {
                    HStack(spacing: 12) {
                        Image(systemName: "figure.run").foregroundStyle(StrandPalette.accent).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(TrainingFlagshipText.yesterdayTitle).font(StrandFont.headline)
                                .foregroundStyle(StrandPalette.textPrimary)
                            Text(TrainingFlagshipText.yesterdayEffort(WorkoutSource.localizedDisplaySport(ask.sport)))
                                .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                            .foregroundStyle(StrandPalette.textTertiary).accessibilityHidden(true)
                    }
                }
            }
            .buttonStyle(.plain)
            // The inbox is itself a sheet, so the question opens from here rather than from the app root.
            .sheet(item: $opening) { YesterdayCheckSheet(ask: $0) }
        }
    }
}

extension TrainingGuidanceReader.RatingAsk: Identifiable { var id: Int { startTs } }
