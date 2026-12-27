import SwiftUI
import StrandDesign
import StrandTraining

/// The workout as one picture to share: what was done, the muscles, and nothing from the body. The wearer sees it
/// first and decides about the weights; it leaves the phone only through the share sheet.
///
/// Analysis migration required: no.
struct StrengthWorkoutPictureSheet: View {
    let workout: NativeWorkout
    let exercises: [String: TrainingExercise]
    @State private var showsWeights = true
    @Environment(\.dismiss) private var dismiss

    private var content: StrengthWorkoutPicture {
        StrengthWorkoutPicture(workout: workout, exercises: exercises, showsWeights: showsWeights)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: NoopMetrics.sectionGap) {
                    StrengthWorkoutPictureCard(content: content)
                        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    Toggle("Show weights", isOn: $showsWeights).frame(minHeight: 44)
                    NoopButton("Share", systemImage: "square.and.arrow.up", kind: .primary, fullWidth: true) {
                        TrendsReportRenderer.exportPNG(page: StrengthWorkoutPictureCard(content: content),
                                                       suggestedName: "forge-workout-\(StrengthDraftBuilder.day(workout)).png")
                    }
                }
                .padding(NoopMetrics.screenPadding)
            }
            .background(StrandPalette.surfaceBase.ignoresSafeArea())
            .navigationTitle(Text("Share as a picture"))
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
    }
}

/// The picture itself, always dark over the photo, at a fixed size so that it renders the same on every phone.
struct StrengthWorkoutPictureCard: View {
    let content: StrengthWorkoutPicture
    private static let size = CGSize(width: 340, height: 510)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(content.title).font(.system(size: 26, weight: .bold)).lineLimit(2).minimumScaleFactor(0.7)
                    Text(content.day).font(.system(size: 14)).opacity(0.8)
                }
                Spacer(minLength: 8)
                if !content.muscles.isEmpty { TrainingMiniMusclePreview(values: content.muscles) }
            }
            Spacer(minLength: 0)
            HStack(alignment: .firstTextBaseline, spacing: 18) {
                ForEach(content.facts) { fact in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(fact.value).font(.system(size: 22, weight: .bold)).lineLimit(1).minimumScaleFactor(0.6)
                        Text(fact.label).font(.system(size: 12)).opacity(0.8)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                ForEach(content.lines) { line in
                    HStack(alignment: .firstTextBaseline) {
                        Text(line.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        Spacer(minLength: 8)
                        Text(line.detail).font(.system(size: 13).monospacedDigit()).opacity(0.85).lineLimit(1).layoutPriority(1)
                    }
                }
                if let more = content.more { Text(more).font(.system(size: 12)).opacity(0.8) }
            }
            Text(verbatim: "NOOP Forge").font(.system(size: 12, weight: .semibold)).opacity(0.7)
        }
        .foregroundStyle(.white)
        .padding(20)
        .frame(width: Self.size.width, height: Self.size.height)
        .background {
            Image("goalPhoto_strength").resizable().scaledToFill()
                .overlay(LinearGradient(colors: [.black.opacity(0.55), .black.opacity(0.35), .black.opacity(0.85)],
                                        startPoint: .top, endPoint: .bottom))
        }
        .clipped()
        .dynamicTypeSize(.large)
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .combine)
    }
}
