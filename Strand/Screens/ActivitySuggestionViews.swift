import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore
import WhoopStore

// MARK: - Activity detection on screen (fork decision 2026-10-31)
//
// Three surfaces, one state (`ActivitySuggestionCenter`): the fixed prompt at the top of Today, the rows in
// the Updates inbox and the logging sheet, which every path opens. The colour is Effort's, the domain the
// detected movement belongs to; the one graphic is the span's own heart rate as a glowing thread.

/// The prompt pinned above Today's reorderable cards. It slides in when something was detected and stays
/// until it is answered or put off with "Later"; with several open it names the newest and how many more.
struct ActivitySuggestionPrompt: View {
    @EnvironmentObject var repo: Repository
    @ObservedObject private var center = ActivitySuggestionCenter.shared
    @State private var showList = false
    /// The new design's Today puts the prompt under the rings as a short card: what and how long in one line,
    /// then the answers. The rings stay the first thing on the page.
    var compact = false

    var body: some View {
        let toAsk = center.toAsk
        VStack(spacing: 0) {
            if let group = toAsk.first {
                ActivitySuggestionCard(group: group, more: toAsk.count - 1, onMore: { showList = true }, compact: compact)
                    .id(group.id)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(StrandMotion.interactive, value: toAsk.first?.id)
        .task {
            center.attach(repo)
            await center.reload()
        }
        .sheet(isPresented: $showList) {
            ActivitySuggestionListSheet()
        }
    }
}

/// One suggestion as a card, an evening of several stretches as one, built to the SwiftUI design rules (grid spacing of 4, 8, 12 and 16, five type
/// sizes, one accent): what was detected, how long as the one large number, when and how hard in one line,
/// the span's own heart rate as the dashboard's glowing thread, and one row of three compact answers.
struct ActivitySuggestionCard: View {
    @EnvironmentObject var repo: Repository
    let group: ActivitySuggestions.Group
    var more: Int = 0
    var onMore: (() -> Void)?
    /// Title, length and time in two lines instead of the large number and the heart-rate thread.
    var compact = false
    @State private var curve: [Double] = []
    @State private var busy = false

    private var center: ActivitySuggestionCenter { .shared }
    private var isSingle: Bool { group.members.count == 1 }
    /// Effort's colour: detected movement belongs to that domain. The only accent on the card.
    private var tint: Color {
        #if os(iOS)
        if compact { return ForgeColor.effortInk }
        #endif
        return StrandPalette.effortColor
    }

    var body: some View {
        NoopCard(padding: 16, tint: tint, kind: .state) {
            VStack(alignment: .leading, spacing: compact ? 8 : 12) {
                header
                if compact {
                    Text(detailLine)
                        .font(StrandFont.footnote)
                        .monospacedDigit()
                        .foregroundStyle(StrandPalette.textSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    hero
                }
                answers
                if more > 0, let onMore {
                    Button(action: onMore) {
                        Text("\(more) more")
                            .font(StrandFont.caption.weight(.semibold))
                            .foregroundStyle(tint)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .task(id: group.id) {
            center.markShown(group)
            // `to` is inclusive in the read; the span's end minute belongs to what came after it.
            let buckets = await repo.hrBuckets(from: group.start, to: group.end - 1, bucketSeconds: 60)
            curve = buckets.filter { $0.sampleSeconds > 0 }.map(\.bpm)
        }
        .accessibilityElement(children: .contain)
    }

    private var header: some View {
        HStack(spacing: 8) {
            ActivitySuggestionIcon(group: group)
            Text(ActivitySuggestionNotifier.title(group))
                .font(StrandFont.headline)
                .foregroundStyle(StrandPalette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if compact && isSingle {
                Text(String(localized: "\(group.activeMinutes) min"))
                    .font(StrandFont.headline)
                    .monospacedDigit()
                    .foregroundStyle(tint)
            }
            Spacer(minLength: 0)
            Button {
                StrandHaptic.selection.play()
                withAnimation(StrandMotion.interactive) { center.snooze(group) }
            } label: {
                Image(systemName: "xmark")
                    .font(StrandFont.caption.weight(.semibold))
                    .foregroundStyle(StrandPalette.textTertiary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Later")
        }
    }

    /// The length as the one large number, light rather than heavy; the span and the average heart rate in one
    /// secondary line under it; the heart-rate thread beside it.
    private var hero: some View {
        HStack(alignment: .bottom, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("\(group.activeMinutes)")
                        .font(StrandFont.rounded(40, weight: .light))
                        .monospacedDigit()
                        .foregroundStyle(StrandPalette.textPrimary)
                        .contentTransition(.numericText())
                    Text("min")
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textSecondary)
                }
                Text(detailLine)
                    .font(StrandFont.footnote)
                    .monospacedDigit()
                    .foregroundStyle(StrandPalette.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                // The kind came first because the wearer's own closest sessions were of it (`ActivityLikeBefore`).
                if isSingle, group.usualSport == nil, let like = group.members[0].likeBefore {
                    Text("Like on \(Self.likeDay(like)): \(ActivitySuggestionCenter.kindName(group.likelyKind))?")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // A walk the strap has no steps for: its times are the bounds of the stretch the strap
                // missed, not of the walking inside it, and the card may not show them as if they were
                // measured. Only ever true of a suggestion the phone's own steps spoke for.
                if group.members[0].strapStepsMissing {
                    Text("No steps from the strap here, so the times are rough")
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .layoutPriority(1)
            if curve.count >= 2 {
                Canvas { ctx, size in
                    LiquidRender.thread(ctx, size, values: curve, now: 0, tint: tint)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 40)
                .padding(.bottom, 4)
                .accessibilityHidden(true)
            }
        }
    }

    /// "Today, 18:54 to 19:30 · avg 106 bpm"
    private var detailLine: String {
        let when = ActivitySuggestionNotifier.whenLine(group)
        guard let avg = group.avgBpm else { return when }
        return when + " · " + String(localized: "avg \(avg) bpm")
    }

<<<<<<< HEAD
    /// One row of three compact answers: save as the most likely sport; "Edit" for several stretches, else the next
    /// kinds, housework and the editor behind one menu; "Not training" to discard it for good.
    private var answers: some View {
        let likely = group.likelyKind
        let others = group.usualSport != nil ? Array(group.members[0].kinds.prefix(2))
            : (group.track == .walk ? [.run, .strength] : Array(group.members[0].kinds.dropFirst().prefix(2)))
                .filter { $0 != likely }
        return HStack(spacing: 8) {
            Button {
                confirm(ActivitySuggestionCenter.likelySport(group))
            } label: {
                Label(ActivitySuggestionCenter.likelySportName(group), systemImage: "checkmark")
                    .lineLimit(1)
            }
            .buttonStyle(.noopProminent)
            .accessibilityLabel(group.usualSport == nil ? ActivitySuggestionNotifier.saveTitle(likely)
                : ActivitySuggestionNotifier.saveTitle(sport: ActivitySuggestionCenter.likelySportName(group)))
            Group {
                if isSingle {
                    Menu {
                        ForEach(others, id: \.self) { kind in
                            Button {
                                confirm(ActivitySuggestionCenter.sportToken(kind))
                            } label: {
                                Label(ActivitySuggestionCenter.kindName(kind), systemImage: Self.symbol(kind))
                            }
                        }
                        Button {
                            answer(.housework)
                        } label: {
                            Label("Housework", systemImage: "house")
                        }
                        Divider()
                        Button(action: edit) {
                            Label("Adjust", systemImage: "slider.horizontal.3")
                        }
                    } label: {
                        Text("Other kind…").lineLimit(1)
                    }
                } else {
                    Button(action: edit) { Text("Edit").lineLimit(1) }
                }
            }
            .buttonStyle(.bordered)
            // The side answers in text colour on a neutral fill: Effort's orange on its own pale wash fell
            // well under readable contrast in light appearance and made them look switched off.
            .tint(StrandPalette.textSecondary)
            Button {
                answer(.everyday)
            } label: {
                Text("Not training").lineLimit(1)
            }
            .buttonStyle(.bordered)
            .tint(StrandPalette.textSecondary)
            Spacer(minLength: 0)
=======
    private var logTitle: String {
        let kind = suggestion.likelyKind
        let name = kind == .other ? String(localized: "Workout") : ActivitySuggestionCenter.kindName(kind)
        return String(localized: "Log \(name)")
    }

    private var otherKinds: [ActivityDetectionScore.Kind] {
        (suggestion.track == .walk ? [.run, .strength] : Array(suggestion.kinds.dropFirst().prefix(2)))
            .filter { $0 != suggestion.likelyKind }
    }

    /// The button styles pad the label, so the whole button comes to the 44 points a finger needs.
    private static let labelHeight: CGFloat = 30

    private var answers: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: NoopMetrics.space2) { actions }.fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: NoopMetrics.space2) { actions }
>>>>>>> v13.2.0-dx
        }
        .font(StrandFont.subhead.weight(.semibold))
        .tint(tint)
        .disabled(busy)
    }

<<<<<<< HEAD
    private func edit() { center.openRequest = .init(group: group, origin: .today) }

    private func confirm(_ sport: String) {
=======
    @ViewBuilder private var actions: some View {
        Button { confirm(suggestion.likelyKind) } label: {
            Text(logTitle).frame(minHeight: Self.labelHeight)
        }
        .buttonStyle(.noopProminent)
        Menu {
            // The next likely kinds save in one tap; the sheet is for the time and everything else.
            ForEach(otherKinds, id: \.self) { kind in
                Button { confirm(kind) } label: {
                    Label(ActivitySuggestionCenter.kindName(kind), systemImage: Self.symbol(kind))
                }
            }
            Divider()
            Button {
                center.openRequest = .init(suggestion: suggestion, origin: .today)
            } label: {
                Label("Adjust", systemImage: "slider.horizontal.3")
            }
            .accessibilityHint("Change workout type, start time or duration before saving.")
        } label: {
            Text("Other kind…").frame(minHeight: Self.labelHeight)
        }
        .buttonStyle(.bordered)
        .tint(StrandPalette.textPrimary)
        Menu {
            Button("Not training") { answer(.everyday) }
            Button("Housework") { answer(.housework) }
        } label: {
            Text("Dismiss").frame(minHeight: Self.labelHeight)
        }
        .buttonStyle(.bordered)
        .tint(StrandPalette.textPrimary)
        .accessibilityHint("Choose why this activity was not a workout.")
    }

    private func confirm(_ kind: ActivityDetectionScore.Kind) {
>>>>>>> v13.2.0-dx
        busy = true
        Task {
            let saved = await center.confirm(group, parts: ActivitySuggestionCenter.prefill(group, sport: sport), origin: .today)
            (saved ? StrandHaptic.success : .warning).play()
            busy = false
        }
    }

    private func answer(_ a: ActivitySuggestionAnswer.Answer) {
        busy = true
        StrandHaptic.selection.play()
        Task {
            await center.answer(group, a, origin: .today)
            busy = false
        }
    }

    /// The day of the example session: its weekday within the last week, else its date.
    static func likeDay(_ ts: Int, now: Date = Date()) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(ts))
        return now.timeIntervalSince(date) < 6 * 86_400
            ? date.formatted(.dateTime.weekday(.wide))
            : date.formatted(.dateTime.day().month(.abbreviated))
    }

    static func symbol(_ kind: ActivityDetectionScore.Kind) -> String {
        switch kind {
        case .walk: return "figure.walk"
        case .run: return "figure.run"
        case .cycle: return "figure.outdoor.cycle"
        case .strength: return "figure.strengthtraining.traditional"
        case .other: return "waveform.path.ecg"
        }
    }
}

/// What the suggestion most likely is: the wearer's usual sport at that time of the week, else its kind.
private struct ActivitySuggestionIcon: View {
    let group: ActivitySuggestions.Group

    var body: some View {
        let tint = StrandPalette.effortColor
        SwiftUI.Group {
            if let sport = group.usualSport {
                WorkoutTypeIcon(workoutType: sport, size: 15, weight: .semibold, color: tint)
            } else {
                Image(systemName: ActivitySuggestionCard.symbol(group.likelyKind))
                    .font(StrandFont.subhead.weight(.semibold))
                    .foregroundStyle(tint)
            }
        }
        .frame(width: 28, height: 28)
        .background(tint.opacity(0.15), in: Circle())
        .accessibilityHidden(true)
    }
}

// MARK: - Inbox rows

/// The suggestions of the last two weeks that still wait for an answer, for the Updates inbox. Renders nothing
/// while detection is off or nothing waits.
struct ActivitySuggestionInboxSection: View {
    @EnvironmentObject var repo: Repository
    @ObservedObject private var center = ActivitySuggestionCenter.shared
    /// The inbox is itself a sheet, so the workout editor opens from here rather than from the app root.
    @State private var opening: ActivitySuggestions.Group?

    var body: some View {
        let rows = center.inbox
        Group {
            if !rows.isEmpty {
                VStack(alignment: .leading, spacing: NoopMetrics.gap) {
                    Text("Detected activities")
                        .font(StrandFont.headline)
                        .foregroundStyle(StrandPalette.textPrimary)
                    ForEach(rows) { group in ActivitySuggestionRow(group: group) { opening = group } }
                }
            }
        }
        .taskEvenWhileEmpty {
            center.attach(repo)
            await center.reload()
        }
<<<<<<< HEAD
        .sheet(item: $opening) { group in
            ManualWorkoutSheet(prefill: ActivitySuggestionCenter.prefill(group), hrSource: repo) { parts, _, typedKcal in
                await center.confirm(group, parts: parts, typedKcal: typedKcal, origin: .inbox)
=======
        // empty-card: opened from a row, so a row stands there when it opens
        .sheet(item: $opening) { s in
            ManualWorkoutSheet(prefill: ActivitySuggestionCenter.prefill(s), hrSource: repo) { row, _ in
                Task { await center.confirm(s, row: row, origin: .inbox) }
>>>>>>> v13.2.0-dx
            }
        }
    }
}

struct ActivitySuggestionRow: View {
    let group: ActivitySuggestions.Group
    let onAnswer: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            ActivitySuggestionIcon(group: group)
            VStack(alignment: .leading, spacing: 2) {
                Text(ActivitySuggestionNotifier.title(group))
                    .font(StrandFont.subhead.weight(.semibold))
                    .foregroundStyle(StrandPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(ActivitySuggestionNotifier.spanLine(group))
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            // One tap clears a span that was no training (owner 2026-12-07), without opening the sheet.
            Button {
                StrandHaptic.selection.play()
                Task { await ActivitySuggestionCenter.shared.answer(group, .everyday, origin: .inbox) }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(StrandPalette.textSecondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Not training"))
            Button("Answer", action: onAnswer)
                .buttonStyle(.bordered)
                .font(StrandFont.subhead)
        }
        .padding(12)
        .background(StrandPalette.surfaceInset, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// "+N more" on the prompt: the same list the inbox shows, on its own sheet.
struct ActivitySuggestionListSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                ActivitySuggestionInboxSection()
                    .padding(20)
            }
            .navigationTitle(Text("Detected activities"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        #if os(iOS)
        .noopSheetPresentation(largeFirst: false)
        #else
        .frame(width: 460, height: 560)
        #endif
    }
}

// MARK: - Sheet host

<<<<<<< HEAD
/// Presents the workout editor for a suggestion from anywhere: a notification tap, "Edit" on the prompt.
/// Saving confirms the suggestion under its own source.
=======
/// Presents the logging sheet for a suggestion from anywhere: a notification tap, "Adjust" on the
/// prompt, "Answer" in the inbox. Saving confirms the suggestion under its own source.
>>>>>>> v13.2.0-dx
struct ActivitySuggestionSheetHost: ViewModifier {
    @ObservedObject private var center = ActivitySuggestionCenter.shared
    let repo: Repository

    func body(content: Content) -> some View {
        content
            .sheet(item: $center.openRequest) { request in
                ManualWorkoutSheet(prefill: ActivitySuggestionCenter.prefill(request.group), hrSource: repo) { parts, _, typedKcal in
                    await center.confirm(request.group, parts: parts, typedKcal: typedKcal, origin: request.origin)
                }
            }
            .task { center.attach(repo) }
    }
}

extension View {
    func activitySuggestionSheetHost(_ repo: Repository) -> some View {
        modifier(ActivitySuggestionSheetHost(repo: repo))
    }
}
