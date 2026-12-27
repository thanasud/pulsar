#if os(iOS)
import SwiftUI
import StrandDesign
import StrandCore
import StrandImport
import WhoopStore

/// Data sources › intervals.icu (docs/fork/intervals-icu/PLAN.md): the wearer's own intervals.icu account, connected
/// with the athlete id and the personal API key. Wellness up with a preview, workouts up, activities down and the
/// plan down, each with its switch and its mode, and what was sent. The core does every send and fetch
/// (`IntervalsICUSync`); this page is `IntervalsICUModel`'s face. Android's counterpart is built from the same facade.
///
/// Analysis migration required: no.
struct IntervalsICUView: View {
    @EnvironmentObject private var repo: Repository
    @StateObject private var model = IntervalsICUModel()
    @State private var athleteDraft = IntervalsICUSettings.load().athleteID
    @State private var keyDraft = ""
    @State private var confirmDisconnect = false

    var body: some View {
        ScreenScaffold(title: "intervals.icu",
                       subtitle: "Send your values and workouts to your own intervals.icu account, and fetch activities and your plan back.") {
            VStack(alignment: .leading, spacing: NoopMetrics.space4) {
                // The page's own photograph, decorative only (it replaced the running goal's stand-in).
                GoalHeroImage(name: "intervalsHero")
                    .frame(height: 200)
                    .clipShape(RoundedRectangle(cornerRadius: ForgeRadius.card, style: .continuous))
                connectionGroup
                if let message = model.message {
                    Text(verbatim: message)
                        .settingsCaption()
                        .foregroundStyle(model.failed ? StrandPalette.statusWarningForeground : StrandPalette.textSecondary)
                        .padding(.horizontal, 6)
                }
                if model.isConnected {
                    wellnessGroup
                    uploadGroup
                    downloadGroup
                    planGroup
                    IntervalsICUPlanOutSection()
                    ledgerGroup
                }
                Text("Data goes only to your own intervals.icu account. Forge runs no server for it.")
                    .settingsCaption()
                    .padding(.horizontal, 6)
            }
        }
        .task { await model.reload(repo: repo) }
        .sheet(item: $model.preview) { preview in
            IntervalsICUPreviewSheet(model: model, preview: preview)
                .environmentObject(repo)
        }
        .confirmationDialog("Disconnect intervals.icu?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) { model.disconnect(repo: repo) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The key and the list of what was sent are removed from this phone. Data already in intervals.icu and activities already imported stay.")
        }
    }

    // MARK: - Connection

    @ViewBuilder
    private var connectionGroup: some View {
        if model.isConnected {
            SettingsSubGroup(title: "Connection") {
                IntervalsICUValueRow(title: String(localized: "Connected as"),
                                     value: model.athleteName ?? model.settings.athleteID)
                SettingsSubAction(title: "Disconnect", role: .destructive) { confirmDisconnect = true }
                    .disabled(model.isBusy)
            }
        } else {
            SettingsSubGroup(title: "Connection",
                             note: Text("In intervals.icu under Settings, Developer settings.")) {
                VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                    TextField("Athlete ID", text: $athleteDraft)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    // A secure field: the key is a live credential and has no business legible on screen.
                    SecureField("API key", text: $keyDraft)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                .padding(.vertical, NoopMetrics.space2)
                SettingsSubAction(title: model.busy == .connecting ? "Connecting…" : "Connect") {
                    model.connect(athleteID: athleteDraft, key: keyDraft, repo: repo)
                    keyDraft = ""
                }
                .disabled(model.isBusy || athleteDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                          || keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    // MARK: - Wellness up

    private var wellnessGroup: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            SettingsSubGroup(title: "Send values") {
                directionToggle(.wellness, title: "Send values")
                if model.settings.isEnabled(.wellness) {
                    modeRow(.wellness, title: String(localized: "Send"))
                    ForEach(IntervalsICUText.offeredFields, id: \.self) { field in
                        Toggle(isOn: Binding(get: { model.settings.isOn(field) },
                                             set: { model.setField($0, field) })) {
                            SettingsRowLabel(title: Text(verbatim: IntervalsICUText.field(field)))
                        }
                        .toggleStyle(.switch)
                        .tint(StrandPalette.chargeColor)
                    }
                    SettingsSubAction(title: model.busy == .previewing ? "Preparing…" : "Preview and send") {
                        model.openPreview(repo: repo)
                    }
                    .disabled(model.isBusy)
                }
            }
            sentStatusLines(.wellness)
        }
    }

    // MARK: - Workouts up

    private var uploadGroup: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            SettingsSubGroup(title: "Upload workouts",
                             note: Text("Only workouts Forge recorded itself go up automatically.")) {
                directionToggle(.upload, title: "Upload workouts")
                if model.settings.isEnabled(.upload) {
                    modeRow(.upload, title: String(localized: "Upload"))
                }
            }
            sentStatusLines(.upload)
        }
    }

    // MARK: - Activities down

    private var downloadGroup: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            SettingsSubGroup(title: "Fetch activities",
                             note: Text("intervals.icu does not hand out activities that came from Strava.")) {
                directionToggle(.download, title: "Fetch activities")
                if model.settings.isEnabled(.download) {
                    modeRow(.download, title: String(localized: "Fetch"))
                    SettingsSubAction(title: model.busy == .running(.download) ? "Fetching…" : "Fetch now") {
                        model.run(.download, repo: repo)
                    }
                    .disabled(model.isBusy)
                }
            }
            if model.lastSuccess(.download) != nil, let fetched = model.status.download.lastCount {
                Text("\(fetched) fetched, \(model.lastDownloadSkipped) skipped")
                    .settingsCaption()
                    .padding(.horizontal, 6)
            }
            statusLines(.download, success: { String(localized: "Last fetched \($0)") })
        }
    }

    // MARK: - Plan down

    private var planGroup: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            SettingsSubGroup(title: "Plan") {
                directionToggle(.plan, title: "Fetch plan")
                if model.settings.isEnabled(.plan) {
                    modeRow(.plan, title: String(localized: "Fetch"))
                    SettingsSubAction(title: model.busy == .running(.plan) ? "Fetching…" : "Fetch plan") {
                        model.run(.plan, repo: repo)
                    }
                    .disabled(model.isBusy)
                }
            }
            statusLines(.plan, success: { String(localized: "Last fetched \($0)") })
            if model.settings.isEnabled(.plan) {
                planList
            }
        }
    }

    @ViewBuilder
    private var planList: some View {
        if model.plan.isEmpty {
            Text(model.planFetchedAt == nil ? "No plan fetched yet." : "Nothing planned for the next 14 days.")
                .settingsCaption()
                .padding(.horizontal, 6)
        } else {
            IntervalsICUListHeader(text: String(localized: "Next 14 days"))
            SettingsList {
                ForEach(model.plan) { item in
                    IntervalsICUPlanRow(item: item)
                }
            }
            Text("Workouts Forge can guide are offered first when you start intervals.")
                .settingsCaption()
                .padding(.horizontal, 6)
        }
    }

    // MARK: - What was sent

    @ViewBuilder
    private var ledgerGroup: some View {
        if !model.ledger.isEmpty {
            VStack(alignment: .leading, spacing: NoopMetrics.space2) {
                IntervalsICUListHeader(text: String(localized: "What was sent"))
                SettingsList {
                    ForEach(model.ledger.prefix(30), id: \.localKey) { row in
                        IntervalsICULedgerRow(row: row)
                    }
                }
            }
        }
    }

    // MARK: - Pieces

    private func directionToggle(_ direction: IntervalsICUDirection, title: LocalizedStringKey) -> some View {
        SettingsSubToggle(title: title, isOn: Binding(get: { model.settings.isEnabled(direction) },
                                                      set: { model.setEnabled($0, direction) }))
    }

    /// When a direction runs: on the button, or on its own.
    private func modeRow(_ direction: IntervalsICUDirection, title: String) -> some View {
        HStack(spacing: 8) {
            SettingsRowLabel(title: Text(verbatim: title))
            Spacer(minLength: 8)
            Picker(title, selection: Binding(get: { model.settings.mode(direction) },
                                             set: { model.setMode($0, direction) })) {
                ForEach(IntervalsICUMode.allCases, id: \.self) { mode in
                    Text(verbatim: IntervalsICUText.mode(mode, direction)).tag(mode)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .settingsMenuTint()
        }
        .frame(minHeight: SettingsListMetrics.rowHeight - 16)
    }

    /// A sending direction's lines: when something last went, and when it last checked and found nothing new.
    private func sentStatusLines(_ direction: IntervalsICUDirection) -> some View {
        let sent = model.lastSent(direction)
        // Only when the last good run is later than the last one that sent something.
        let checked = model.lastSuccess(direction).flatMap { checked -> Date? in
            if let sent, sent >= checked { return nil }
            return checked
        }
        return statusLines(direction, success: { String(localized: "Last sent \($0)") }, last: sent,
                           checked: checked)
    }

    /// The last success and the last error of a direction, under its card.
    @ViewBuilder
    private func statusLines(_ direction: IntervalsICUDirection, success: (String) -> String) -> some View {
        statusLines(direction, success: success, last: model.lastSuccess(direction), checked: nil)
    }

    /// `last` in `success`'s words, `checked` as "Last checked", then the last error.
    @ViewBuilder
    private func statusLines(_ direction: IntervalsICUDirection, success: (String) -> String, last: Date?,
                             checked: Date?) -> some View {
        let error = model.lastError(direction)
        if last != nil || checked != nil || error != nil {
            VStack(alignment: .leading, spacing: 2) {
                if let last {
                    Text(verbatim: success(last.formatted(.relative(presentation: .named))))
                        .settingsCaption()
                }
                if let checked {
                    Text(verbatim: String(localized: "Last checked \(checked.formatted(.relative(presentation: .named)))"))
                        .settingsCaption()
                }
                if let error {
                    Text(verbatim: model.longFailing(direction)
                         ? String(localized: "This has not worked for three days. \(error)")
                         : error)
                        .settingsCaption()
                        .foregroundStyle(StrandPalette.statusWarningForeground)
                }
            }
            .padding(.horizontal, 6)
        }
    }
}

// MARK: - Rows

/// A name and its value on a card, opening nothing.
private struct IntervalsICUValueRow: View {
    let title: String
    let value: String

    var body: some View {
        HStack(spacing: 8) {
            SettingsRowLabel(title: Text(verbatim: title))
            Spacer(minLength: 8)
            Text(verbatim: value)
                .font(.system(.body))
                .foregroundStyle(StrandPalette.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .frame(maxWidth: .infinity, minHeight: SettingsListMetrics.rowHeight - 16)
        .accessibilityElement(children: .combine)
    }
}

/// The small header above a list card, like a group's title.
private struct IntervalsICUListHeader: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(.system(.subheadline, weight: .semibold))
            .foregroundStyle(StrandPalette.textSecondary)
            .accessibilityAddTraits(.isHeader)
            .padding(.leading, 6)
    }
}

/// One planned workout: day, name, duration, and whether Forge guides it or why not.
private struct IntervalsICUPlanRow: View {
    let item: IntervalsICUPlannedWorkout

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: IntervalsICUText.day(item.day))
                    .font(.system(.subheadline, weight: .semibold))
                    .foregroundStyle(StrandPalette.textSecondary)
                Spacer(minLength: 8)
                if let seconds = item.plannedSeconds, seconds > 0 {
                    Text(verbatim: IntervalsICUText.duration(seconds: seconds))
                        .font(.system(.subheadline))
                        .monospacedDigit()
                        .foregroundStyle(StrandPalette.textSecondary)
                }
            }
            Text(verbatim: item.name ?? item.sport ?? String(localized: "Planned workout"))
                .font(.system(.body))
                .foregroundStyle(StrandPalette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Text(verbatim: item.notGuidedReason.map { IntervalsICUText.reason($0) } ?? IntervalsICUText.guidedByHeartRate)
                .settingsCaption()
        }
        .padding(.vertical, NoopMetrics.space2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// One sent day: the day and the fields that went.
private struct IntervalsICULedgerRow: View {
    let row: IntervalsICULinkRow

    var body: some View {
        let fields = IntervalsICUWellnessLedger.fields(fromPayloadHash: row.payloadHash)
            .map { IntervalsICUText.field($0) }
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: IntervalsICUText.day(row.day ?? row.localKey))
                .font(.system(.body))
                .foregroundStyle(StrandPalette.textPrimary)
            if !fields.isEmpty {
                Text(verbatim: fields.joined(separator: ", "))
                    .settingsCaption()
            }
        }
        .padding(.vertical, NoopMetrics.space2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Preview

/// The button mode's preview: per day exactly the fields and values that will go, then "Send". After sending it says
/// how many days went.
struct IntervalsICUPreviewSheet: View {
    @ObservedObject var model: IntervalsICUModel
    let preview: IntervalsICUModel.Preview
    @EnvironmentObject private var repo: Repository
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: NoopMetrics.space4) {
                    if preview.days.isEmpty {
                        Text("Forge has nothing to send for these days yet.")
                            .settingsCaption()
                            .padding(.horizontal, 6)
                    }
                    ForEach(preview.days, id: \.day) { day in
                        VStack(alignment: .leading, spacing: NoopMetrics.space2) {
                            IntervalsICUListHeader(text: IntervalsICUText.day(day.day))
                            SettingsList {
                                ForEach(day.items, id: \.key) { item in
                                    IntervalsICUValueRow(title: IntervalsICUText.field(key: item.key), value: item.value)
                                }
                            }
                        }
                    }
                    if let sent = preview.sentCount {
                        Text("Days sent: \(sent)")
                            .font(StrandFont.subhead.weight(.semibold))
                            .foregroundStyle(StrandPalette.textPrimary)
                            .padding(.horizontal, 6)
                    } else {
                        Button {
                            model.sendPreview(repo: repo)
                        } label: {
                            model.busy == .sending ? Text("Sending…") : Text("Send")
                        }
                        .buttonStyle(NoopButtonStyle(.primary, fullWidth: true))
                        .disabled(model.isBusy || preview.days.isEmpty)
                        if preview.requested.count < 7 {
                            Button("Show the last 7 days") { model.openPreview(count: 7, repo: repo) }
                                .buttonStyle(NoopButtonStyle(.tertiary))
                                .disabled(model.isBusy)
                        }
                    }
                    if model.failed, let message = model.message {
                        Text(verbatim: message)
                            .settingsCaption()
                            .foregroundStyle(StrandPalette.statusWarningForeground)
                            .padding(.horizontal, 6)
                    }
                }
                .padding(NoopMetrics.space4)
            }
            .navigationTitle(Text("Preview"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .noopSheetPresentation(largeFirst: true)
    }
}
#endif
