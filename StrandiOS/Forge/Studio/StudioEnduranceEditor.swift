#if os(iOS)
import SwiftUI
import StrandDesign
import StrandTraining

// The endurance step builder (ui-brief.md §6): the session's profile on top, full width, a tap on a bar opens that
// step; below it the steps as a native list, repeat groups as their own sections with ×N. Simple mode sets targets as
// feelings; Detailed adds zone, pace, heart rate and power. The profile follows every change at once.
//
// Analysis migration required: no.

struct StudioEnduranceEditor: View {
    @Binding var session: StudioSession
    let detailed: Bool
    /// What the sheet shows above the steps (its photo header), scrolled with them.
    var top: AnyView? = nil

    @State private var editing: StudioStepRef?

    private var steps: [StudioStep] { StudioEnduranceEdit.steps(session) }

    private var tint: Color { StudioKind.tint(session.family).color }

    var body: some View {
        List {
            if let top {
                Section {
                    top.listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                }
            }
            Section {
                profile
                    .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
                    .listRowBackground(Color.clear)
            }
            ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                if step.isGroup {
                    groupSection(step, index: index)
                } else {
                    Section { stepRow(step, ref: StudioStepRef(top: index, child: nil)) }
                }
            }
            Section { addMenu }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .contentMargins(.top, 0, for: .scrollContent)
        .scrollContentBackground(.hidden)
        .sheet(item: $editing) { ref in
            StudioStepSheet(step: binding(ref), family: session.family, detailed: detailed)
                .presentationDetents([.medium, .large])
                .solidSheet()
        }
    }

    // MARK: Profile

    private var profile: some View {
        let bars = StudioProfileBar.bars(for: session)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(String(localized: "Session profile"))
                    .font(.system(.title3, design: .rounded, weight: .bold))
                    .foregroundStyle(ForgeColor.text)
                Spacer()
                Text(String(localized: "Tap a bar to change it"))
                    .font(.system(.caption, weight: .medium))
                    .foregroundStyle(ForgeColor.secondary)
            }
            // The tallest step sets the height, so an easy run is a calm low band, not a tall empty box.
            StudioStepProfile(bars: bars, tint: tint, unitHeight: 72)
                .frame(height: 72 * CGFloat(bars.map(\.height).max() ?? 0.3))
                .contentShape(Rectangle())
                .overlay {
                    GeometryReader { proxy in
                        Color.clear.contentShape(Rectangle())
                            .onTapGesture(coordinateSpace: .local) { point in
                                let x = point.x / max(proxy.size.width, 1)
                                if let bar = StudioEnduranceEdit.bar(at: x, in: bars) {
                                    editing = StudioEnduranceEdit.ref(ofFlattened: bar.id, in: steps)
                                }
                            }
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(String(localized: "Session profile"))
                .accessibilityValue(StudioEnduranceEdit.profileValue(bars: bars.count, minutes: session.minutes))
        }
    }

    // MARK: Rows

    private func groupSection(_ group: StudioStep, index: Int) -> some View {
        Section {
            ForEach(Array(group.children.enumerated()), id: \.element.id) { c, child in
                stepRow(child, ref: StudioStepRef(top: index, child: c))
            }
            .onDelete { offsets in
                StudioEnduranceEdit.deleteChildren(group: index, offsets: offsets, in: &session)
            }
            Button {
                StudioEnduranceEdit.addChild(group: index, in: &session)
            } label: {
                Label(String(localized: "Add a step to the set"), systemImage: "plus")
            }
        } header: {
            Stepper(value: Binding(get: { group.repeats }, set: { value in
                StudioEnduranceEdit.setRepeats(group: index, value, in: &session)
            }), in: StudioEnduranceEdit.repeatsRange) {
                Text(String(localized: "Repeat \(group.repeats)×"))
                    .font(.system(.subheadline, weight: .semibold))
                    .foregroundStyle(ForgeColor.text)
                    .textCase(nil)
            }
        }
    }

    private func stepRow(_ step: StudioStep, ref: StudioStepRef) -> some View {
        Button { editing = ref } label: {
            HStack(spacing: 12) {
                // The step's effort as a deep tile: hard steps in the kind's colour, easy ones a step quieter.
                StudioDeepSymbol(symbol: StudioStepText.symbol(step.role),
                                 tint: StudioEnduranceEdit.isHard(step) ? tint : tint.opacity(0.55),
                                 size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(StudioEnduranceEdit.title(step))
                        .font(.system(.body, design: .rounded, weight: .bold))
                        .foregroundStyle(ForgeColor.text)
                    Text(StudioStepText.target(step.target, detailed: detailed))
                        .font(.system(.footnote, weight: .medium))
                        .foregroundStyle(ForgeColor.secondary)
                    if let tip = StudioStepText.tip(step.cue) {
                        Text(tip)
                            .font(ForgeFont.caption)
                            .foregroundStyle(ForgeColor.secondary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                Text(StudioStepText.length(step.length))
                    .font(.system(.title3, design: .rounded, weight: .bold))
                    .foregroundStyle(ForgeColor.text)
                    .monospacedDigit()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .swipeActions {
            Button(role: .destructive) { delete(ref) } label: { Label(String(localized: "Delete"), systemImage: "trash") }
        }
        .accessibilityElement(children: .combine)
    }

    private var addMenu: some View {
        Menu {
            ForEach(StudioStep.Role.allCases, id: \.self) { role in
                Button(StudioStepText.role(role)) { append(StudioStepText.template(role)) }
            }
            Divider()
            Button(String(localized: "Repeat set")) {
                append(StudioEnduranceEdit.repeatSet())
            }
        } label: {
            Label(String(localized: "Add step"), systemImage: "plus.circle.fill")
                .font(.system(.callout, weight: .semibold))
        }
    }

    // MARK: Editing

    private func append(_ step: StudioStep) { StudioEnduranceEdit.append(step, in: &session) }

    private func delete(_ ref: StudioStepRef) { StudioEnduranceEdit.delete(ref, in: &session) }

    private func binding(_ ref: StudioStepRef) -> Binding<StudioStep> {
        Binding(get: { StudioEnduranceEdit.step(ref, in: steps) },
                set: { value in StudioEnduranceEdit.replace(ref, with: value, in: &session) })
    }
}

#endif
