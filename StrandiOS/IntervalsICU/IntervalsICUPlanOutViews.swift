#if os(iOS)
import SwiftUI
import StrandCore
import StrandDesign

/// "Send planned sessions" on the intervals.icu page. Off by default; switching it on opens the preview, and only the
/// Send button under it sends and leaves the switch on.
///
/// Analysis migration required: no.
struct IntervalsICUPlanOutSection: View {
    @StateObject private var model = IntervalsICUPlanOutModel()
    @EnvironmentObject private var repo: Repository
    @State private var asksToStop = false

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            SettingsSubGroup(title: "Send planned sessions",
                             note: Text("Your plan's next 14 days on your intervals.icu calendar.")) {
                SettingsSubToggle(title: "Send planned sessions", hint: Text("New, please test"), isOn: Binding(
                    get: { model.isOn },
                    set: { on in
                        if on { model.openPreview(repo: repo) }
                        else if model.left > 0 { asksToStop = true }
                        else { model.stop(takeOff: false, repo: repo) }
                    }))
                    .disabled(model.isBusy)
                if model.isOn {
                    SettingsSubAction(title: model.busy == .previewing ? "Preparing…" : "Preview and send") {
                        model.openPreview(repo: repo)
                    }
                    .disabled(model.isBusy)
                } else if model.left > 0 {
                    SettingsSubAction(title: model.busy == .clearing ? "Taking them off…" : "Take sent sessions off the calendar",
                                      role: .destructive) {
                        model.stop(takeOff: true, repo: repo)
                    }
                    .disabled(model.isBusy)
                }
            }
            lines
        }
        .task { await model.reload(repo: repo) }
        .sheet(item: $model.preview) { IntervalsICUPlanOutSheet(model: model, preview: $0).environmentObject(repo) }
        .confirmationDialog("Stop sending planned sessions?", isPresented: $asksToStop, titleVisibility: .visible) {
            Button("Stop and take them off", role: .destructive) { model.stop(takeOff: true, repo: repo) }
            Button("Stop and leave them there") { model.stop(takeOff: false, repo: repo) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Only sessions Forge sent are taken off, from today on.")
        }
    }

    @ViewBuilder private var lines: some View {
        let failure = model.problem ?? model.status.lastError.map { IntervalsICUText.error(code: $0) }
        VStack(alignment: .leading, spacing: 2) {
            if let sent = model.lastSent {
                Text(verbatim: String(localized: "Last sent \(sent.formatted(.relative(presentation: .named)))")).settingsCaption()
            }
            if let checked = model.lastChecked {
                Text(verbatim: String(localized: "Last checked \(checked.formatted(.relative(presentation: .named)))"))
                    .settingsCaption()
            }
            if let failure {
                Text(verbatim: failure).settingsCaption().foregroundStyle(StrandPalette.statusWarningForeground)
            }
        }
        .padding(.horizontal, 6)
    }
}

/// Exactly what a send changes on the calendar, then "Send".
private struct IntervalsICUPlanOutSheet: View {
    @ObservedObject var model: IntervalsICUPlanOutModel
    let preview: IntervalsICUPlanOutModel.Preview
    @EnvironmentObject private var repo: Repository
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: NoopMetrics.space4) {
                    let content = preview.content
                    if content.isEmpty {
                        Text("There is no planned session in the next 14 days. Follow a plan in Training first.")
                            .settingsCaption()
                    } else if content.rows.isEmpty && content.removing == 0 {
                        Text("Your calendar already shows your plan.").settingsCaption()
                    }
                    if !content.rows.isEmpty {
                        SettingsList { ForEach(content.rows) { row($0) } }
                    }
                    if content.removing > 0 {
                        Text("No longer in your plan and taken off: \(content.removing)").settingsCaption()
                    }
                    footer(content)
                    if let problem = model.problem {
                        Text(verbatim: problem).settingsCaption().foregroundStyle(StrandPalette.statusWarningForeground)
                    }
                }
                .padding(NoopMetrics.space4)
            }
            .navigationTitle(Text("Preview"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .noopSheetPresentation(largeFirst: true)
    }

    @ViewBuilder private func footer(_ content: IntervalsICUPlanOutPreview) -> some View {
        if let result = preview.result {
            Text("Sessions sent: \(result.sent)")
                .font(StrandFont.subhead.weight(.semibold)).foregroundStyle(StrandPalette.textPrimary)
        } else if !content.isEmpty, !content.rows.isEmpty || content.removing > 0 || !model.isOn {
            Button { model.send(repo: repo) } label: { model.busy == .sending ? Text("Sending…") : Text("Send") }
                .buttonStyle(NoopButtonStyle(.primary, fullWidth: true))
                .disabled(model.isBusy)
            Text("After that Forge keeps the calendar up to date. It changes only the sessions it sent itself.")
                .settingsCaption()
        }
    }

    private func row(_ row: IntervalsICUPlanOutPreview.Row) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: IntervalsICUText.day(row.day)).font(.system(.subheadline, weight: .semibold))
                Spacer(minLength: 8)
                Text(verbatim: IntervalsICUText.duration(seconds: row.minutes * 60)).font(.system(.subheadline)).monospacedDigit()
            }
            .foregroundStyle(StrandPalette.textSecondary)
            Text(verbatim: row.name).font(.system(.body)).foregroundStyle(StrandPalette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if row.stepsMissing {
                Text("Goes without its steps, so a device cannot guide it.").settingsCaption()
            }
        }
        .padding(.vertical, NoopMetrics.space2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
#endif
