import SwiftUI
import StrandDesign

/// The parts of the guided logger page (`WorkoutDetail.guided`): the figures are large enough to read and hit between
/// two sets, and everything they do is the logger's own.

/// One value with a large minus and plus. Tapping the number types it.
struct GuidedValueRow<Editor: View>: View {
    let title: String
    let value: String
    let focused: Bool
    let minus: () -> Void
    let plus: () -> Void
    /// Opens typed entry; nil where the value only steps.
    let edit: (() -> Void)?
    @ViewBuilder let editor: Editor

    init(title: String, value: String, focused: Bool, minus: @escaping () -> Void, plus: @escaping () -> Void,
         edit: (() -> Void)?, @ViewBuilder editor: () -> Editor) {
        self.title = title
        self.value = value
        self.focused = focused
        self.minus = minus
        self.plus = plus
        self.edit = edit
        self.editor = editor()
    }

    var body: some View {
        VStack(spacing: 2) {
            Text(title).font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
            HStack(spacing: NoopMetrics.space3) {
                step("minus", minus)
                editor.frame(maxWidth: .infinity, minHeight: 56)
                    .contentShape(Rectangle())
                    .onTapGesture { edit?() }
                step("plus", plus)
            }
        }
        .padding(NoopMetrics.space3)
        .background(StrandPalette.surfaceInset, in: RoundedRectangle(cornerRadius: NoopMetrics.groupedRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: NoopMetrics.groupedRadius, style: .continuous)
                .strokeBorder(focused ? StrandPalette.accent : .clear, lineWidth: 1.5)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(value))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: plus()
            case .decrement: minus()
            @unknown default: break
            }
        }
        .accessibilityAction(named: Text("Enter value")) { edit?() }
    }

    private func step(_ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(StrandFont.title2)
                .foregroundStyle(StrandPalette.textPrimary)
                .frame(width: 56, height: 56)
                .background(StrandPalette.surfaceRaised, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }
}

/// The guided page's one strong button, tall enough to hit between two sets.
struct GuidedButton: View {
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Label { Text(verbatim: title) } icon: { Image(systemName: "checkmark") }
                .font(StrandFont.headline).foregroundStyle(StrandPalette.forgeOnTrainingAccent)
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(StrandPalette.forgeTrainingAccent, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// How far the workout is, with a way to take the last tap back.
struct GuidedProgress: View {
    let text: String
    let done: Int
    let total: Int
    let undo: (() -> Void)?

    var body: some View {
        VStack(spacing: NoopMetrics.space2) {
            HStack {
                Text(text).font(StrandFont.subhead.monospacedDigit()).foregroundStyle(StrandPalette.textSecondary)
                Spacer()
                if let undo {
                    Button(action: undo) { Label("Undo", systemImage: "arrow.uturn.backward") }
                        .font(StrandFont.subhead.weight(.semibold)).buttonStyle(.plain)
                        .foregroundStyle(StrandPalette.textPrimary)
                }
            }
            .frame(minHeight: 32)
            ProgressView(value: Double(done), total: Double(max(total, 1)))
                .tint(StrandPalette.forgeTrainingAccent)
                .accessibilityHidden(true)
        }
    }
}

/// Opens what the guided level leaves out of a finished workout.
struct WorkoutShowEverythingButton: View {
    let action: () -> Void
    var body: some View {
        NoopButton("Show everything", kind: .secondary, fullWidth: true, action: action)
    }
}
