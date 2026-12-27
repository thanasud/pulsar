import SwiftUI
import StrandCore
#if os(macOS)
import AppKit
#endif
#if os(iOS)
import UIKit
#endif
import UniformTypeIdentifiers
import StrandDesign
import StrandAnalytics
import WhoopStore
// The R22 card reads the flag COUNT off `Whoop5Config.enableR22Sequence` rather than restating it (#174).
import WhoopProtocol

/// The "WHOOP 5 / MG" Settings card: developer experiments for protocol features NOOP has not mapped yet
/// (R22 deep data, raw-frame capture, the MG ECG gate, the optical phase markers). Split out of `SettingsView`
/// with its switches, dialogs and exports (code-health 2026-12-14, item 2); the page hands it the model and
/// the one alert it shows.
struct FiveMGSettingsCard: View {
    let model: AppModel
    /// Shows the page's single-OK alert with a title and a message.
    let showAlert: (String, String) -> Void

    private var live: LiveState { model.live }

    /// Opt-in WHOOP 5/MG "R22" deep-data unlock (off by default) — the one probe that writes a
    /// persistent feature flag to the strap. See [PuffinExperiment.deepDataKey]. (#174)
    @AppStorage(PuffinExperiment.deepDataKey) private var deepDataEnabled = false

    /// #174: set when the deep-data switch is turned OFF, so the app can OFFER to clear the flags on the
    /// strap instead of silently leaving them set. The switch alone has never written anything in either
    /// direction — it gates sends — so turning it off used to change nothing on the hardware while reading
    /// like an undo. Asking is the right shape rather than writing automatically: the strap may not be
    /// connected, and a write to bonded hardware is not something a toggle should do unannounced.
    @State private var confirmingDeepDataDisable = false

    /// Opt-in WHOOP 5/MG protocol experiments (off by default). See [PuffinExperiment].
    @AppStorage(PuffinExperiment.defaultsKey) private var puffinExperiments = false

    /// Opt-in WHOOP 5/MG raw-frame capture to a file (off by default). See [PuffinFrameRecorder].
    @AppStorage(PuffinFrameRecorder.enabledKey) private var puffinCapture = false

    /// #891 opt-in: writes the device-config key `enable_raw_data_w_ecg` on an attested WHOOP MG. A
    /// persistent strap write, so it gets its own deliberate switch like #174 and #181.
    /// See [PuffinExperiment.ecgRawDataKey].
    @AppStorage(PuffinExperiment.ecgRawDataKey) private var ecgRawDataEnabled = false

    /// True when the connected strap has positively attested itself a WHOOP MG. The variant is published as
    /// its label string (`LiveState.whoop5Variant`); "MG" is `Whoop5Variant.mg.label`. nil / not-yet-
    /// identified / a plain 5.0 is not an MG.
    private var ecgVariantIsMG: Bool { live.whoop5Variant == Whoop5Variant.mg.label }

    /// The #891 ECG-gate buttons need the same encrypted bond the R22 writes do (a config write over the
    /// live-HR-only link silently fails, #269) AND a strap that has positively attested itself an MG. Not
    /// wear-gated: this stores a value, it does not start an on-wrist stream.
    private var ecgGateReady: Bool {
        #if os(macOS)
        return false
        #else
        return live.encryptedBond && ecgVariantIsMG
        #endif
    }

    /// The reason line under the #891 buttons. Each case names the ONE thing that is missing.
    private var ecgGateReason: String {
        #if os(macOS)
        return String(localized: "The ECG gate needs an iPhone or Android. A Mac can't form the encrypted bond a 5/MG requires.")
        #else
        if !live.encryptedBond {
            return String(localized: "Needs the full encrypted bond: close the official WHOOP app and pair the strap to NOOP first (a live-HR-only link can't carry a config write).")
        }
        if !ecgVariantIsMG {
            // A nil / non-MG variant lands here too, and deliberately: an unattested strap is not an MG.
            return String(localized: "Waiting for your strap to identify itself as an MG. Only a WHOOP MG has ECG electrodes, so NOOP won't write this key to anything else.")
        }
        return String(localized: "One tap writes the key; NOOP then reads it back off the strap and reports the value it actually stores — the write's own \"success\" is not treated as proof.")
        #endif
    }

    /// Icon per read-back verdict. Only a confirmed read-back gets the success mark.
    private func ecgGateIcon(_ v: EcgRawDataGateReport.Verdict) -> String {
        switch v {
        case .confirmed: return "checkmark.seal.fill"
        case .unchanged: return "xmark.seal.fill"
        case .pending:   return "ellipsis"
        default:         return "questionmark.circle"
        }
    }

    /// Tint per read-back verdict. Anything that isn't a confirmed read-back is never shown as positive.
    private func ecgGateTint(_ v: EcgRawDataGateReport.Verdict) -> Color {
        switch v {
        case .confirmed: return StrandPalette.statusPositive
        case .unchanged: return StrandPalette.statusWarning
        default:         return StrandPalette.textSecondary
        }
    }

    /// WHOOP MG ECG ("Labrador") experiment. Unlocks the gated, user-initiated ECG probe on the Devices
    /// card. Default off; with it off the four ECG opcodes are dropped by the command allowlist, so no
    /// ECG byte can reach a strap. See [PuffinExperiment.ecgKey].
    @AppStorage(PuffinExperiment.ecgKey) private var ecgEnabled = true

    /// #646/#651: the "Export raw + log" button's zip build now runs off the main actor, so a second tap
    /// mid-export would fire a second `exportPair` — two staged zips, two save panels / stacked share
    /// sheets (see the `present(activityItems:)` #455 comment). Same disable-while-busy guard as
    /// `rawCsvBusy` in `SettingsView`.
    @State private var rawAndLogBusy = false

    /// Passive WHOOP 5/MG optical experiment: the picker writes local timestamp markers into the
    /// durable deep-buffer JSONL. It never calls a BLE write path.
    @State private var showOpticalPhasePicker = false
    @State private var opticalPhaseStatus = ""

    var body: some View {
        fiveMGCard
    }

    private var rowDivider: some View { SettingsRowDivider() }

    /// The R22 "send enable sequence" button is structurally impossible on macOS — a Mac can't form the
    /// encrypted bond a 5/MG needs to accept the write (BLEManager forms a live-HR-only link there), so it
    /// stays disabled regardless of bond/wear state (#587). On iOS/Android it gates on the real bond + wear.
    private var deepDataButtonDisabled: Bool {
        #if os(macOS)
        return true
        #else
        return !live.encryptedBond || !live.worn
        #endif
    }

    /// The reason line under the R22 button. macOS gets an explicit "needs an iPhone/Android" message
    /// rather than the misleading "needs the full encrypted bond" one (a Mac can never get that bond).
    private var deepDataButtonReason: String {
        #if os(macOS)
        return String(localized: "Deep data (R22) needs an iPhone or Android. A Mac can't form the encrypted bond a 5/MG requires.")
        #else
        if !live.encryptedBond {
            return String(localized: "Needs the full encrypted bond: close the official WHOOP app and pair the strap to NOOP first (a live-HR-only link can't carry the unlock).")
        }
        return live.worn
            ? String(localized: "Wear the strap, tap once, then let it sync and share your strap log.")
            : String(localized: "Put the strap on first. The deep stream is on-wrist only.")
        #endif
    }

    /// How many flags the enable sequence actually writes. Read from the sequence rather than restated, so
    /// the card cannot drift from it again — it said "15" for the whole life of the 16-flag sequence (#174).
    private var r22FlagCount: Int { Whoop5Config.enableR22Sequence.count }

    /// The disable button is gated like the enable one MINUS the wear check: the on-wrist requirement exists
    /// because the R22 *stream* is on-wrist gated, and nothing about clearing a stored flag needs the strap
    /// worn. Making a user strap it back on to turn a feature off would be the wrong trade.
    private var deepDataDisableButtonDisabled: Bool {
        #if os(macOS)
        return true
        #else
        return !live.encryptedBond || live.r22DisableReport == BLEManager.deviceConfigProbeWaiting
        #endif
    }

    /// The reason line under the disable button. Says what the run will do and, crucially, what it can and
    /// cannot establish — the off value is inferred from the sibling namespace, so the read-back is the
    /// evidence, and a cleared flag is still not the same as observed behaviour reverting.
    private var deepDataDisableButtonReason: String {
        #if os(macOS)
        return String(localized: "Turning deep data back off needs an iPhone or Android. A Mac can't form the encrypted bond a 5/MG requires.")
        #else
        if !live.encryptedBond {
            return String(localized: "Needs the full encrypted bond: close the official WHOOP app and pair the strap to NOOP first (a live-HR-only link can't carry the write).")
        }
        return String(localized: "Writes the off value to all 16 flags and reads each one back, so you see what the strap stores rather than just that it acked. The off value is inferred from the flag NOOP already turns off this way for Garmin broadcast — it has never been seen on an R22 flag, so NOOP tries one flag first and stops if the strap refuses it. Clearing the flags is not the same as watching the deep records stop: check that by syncing afterwards.")
        #endif
    }

    private var fiveMGCard: some View {
        SettingsSection(
            icon: "flask.fill",
            title: "WHOOP 5 / MG",
            blurb: "Developer experiments for protocol features NOOP has not mapped yet. Normal recording and sync do not need them."
        ) {
            SettingsRowStack(spacing: NoopMetrics.rowSpacing) {
                Toggle(isOn: $puffinExperiments) {
                    Text("Try WHOOP 5/MG protocol probes")
                        .font(SettingsRowFont.value)
                        .foregroundStyle(StrandPalette.textPrimary)
                }
                .toggleStyle(.switch)
                .appleInspiredTint("settings.controls")
                Text("On a 5/MG connection NOOP will send a puffin realtime-stream request after the handshake, and log what comes back. If you have a 5/MG strap, turning this on and sharing your strap log helps map the protocol. No effect on WHOOP 4.0.")
                    .settingsCaption()

                rowDivider

                // MARK: R22 deep-data unlock — the one probe that writes to the strap.
                Toggle(isOn: $deepDataEnabled) {
                    Text("Unlock WHOOP 5/MG deep data (R22)")
                        .font(SettingsRowFont.value)
                        .foregroundStyle(StrandPalette.textPrimary)
                }
                .toggleStyle(.switch)
                .appleInspiredTint("settings.controls")
                // #174: turning the switch OFF used to write nothing — it only hid the enable button, so the
                // strap kept every flag the enable sequence set while the UI implied it had been undone.
                // Now it offers the real undo. Turning it ON still writes nothing until the button is tapped.
                .onChangeCompat(of: deepDataEnabled) { on in if !on { confirmingDeepDataDisable = true } }
                Text("Legacy R22 feature-flag experiment. The strap accepts these writes, but NOOP has not observed them enabling a separate live stream. This is not required for normal WHOOP 5/MG support or for the Raw Data Collector. It writes persistent strap settings and may do nothing on your firmware.")
                    .settingsCaption()

                if deepDataEnabled {
                    NoopButton("Send enable sequence to strap", systemImage: "bolt.badge.automatic", kind: .primary) {
                        model.ble.enableWhoop5DeepData()
                    }
                    .disabled(deepDataButtonDisabled)
                    Text(deepDataButtonReason)
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textTertiary)

                    // #174: the undo. Offered whenever the flags may be set — which is any time the opt-in
                    // has been on, not only right after a send, because the flags persist across launches
                    // and the app has no record of what a previous install wrote.
                    NoopButton("Turn deep data back off", systemImage: "bolt.slash", kind: .secondary) {
                        model.ble.disableWhoop5DeepData()
                    }
                    .disabled(deepDataDisableButtonDisabled)
                    Text(deepDataDisableButtonReason)
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textTertiary)

                    // Live R22 telemetry (#174): proof of what the strap is doing right now.
                    // The threshold and the number are both driven off the sequence itself — they were
                    // hardcoded to 15 while the sequence carried 16, so the card declared success one flag
                    // early and named a count that had already drifted.
                    if live.r22FlagsAccepted > 0 {
                        Label(live.r22FlagsAccepted >= r22FlagCount
                              ? "Strap accepted all \(r22FlagCount) R22 flags"
                              : "Strap accepted \(live.r22FlagsAccepted)/\(r22FlagCount) R22 flags…",
                              systemImage: live.r22FlagsAccepted >= r22FlagCount ? "checkmark.seal.fill" : "ellipsis")
                            .font(StrandFont.caption)
                            .foregroundStyle(live.r22FlagsAccepted >= r22FlagCount ? StrandPalette.statusPositive : StrandPalette.textSecondary)
                    }
                    if live.deepPacketsThisSession > 0 {
                        Label(live.deepPacketsThisSession == 1
                              ? "1 type-0x2F historical-offload frame seen outside our sync. These are history (e.g. another app pulling the strap's backlog), not a live R22 stream (#494)."
                              : "\(live.deepPacketsThisSession) type-0x2F historical-offload frames seen outside our sync. These are history (e.g. another app pulling the strap's backlog), not a live R22 stream (#494).",
                              systemImage: "clock.arrow.circlepath")
                            .settingsCaption()
                    } else if live.r22FlagsAccepted >= r22FlagCount {
                        Text("Flags accepted, but the enable sequence doesn't start a separate live stream. The deep records arrive as part of the normal history sync (#494).")
                            .settingsCaption()
                    }

                }

                // #174: the disable run's per-key result. Shown verbatim because the interesting part is
                // the read-back table, not a green tick — a write that acked SUCCESS but did not move
                // the stored value renders here as "unchanged", which is the case worth seeing.
                //
                // OUTSIDE the `if deepDataEnabled` block on purpose. The commonest way to reach a disable
                // run is flipping the switch OFF and confirming, which means the pref is already false while
                // the run is walking its plan — so nesting this inside that block hid the progress line and
                // the whole read-back table for exactly the run a user is most likely to start. The report
                // is about what is on the STRAP, which outlives the app's opt-in: it stays legible (and
                // dismissable) whatever the switch says.
                if let report = live.r22DisableReport {
                    if report == BLEManager.deviceConfigProbeWaiting {
                        Label("Clearing R22 flags and reading each one back\u{2026}", systemImage: "ellipsis")
                            .settingsCaption()
                    } else {
                        Text(report)
                            .font(StrandFont.caption.monospaced())
                            .foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                        NoopButton("Dismiss disable report", systemImage: "xmark", kind: .secondary) {
                            model.ble.clearR22DisableReport()
                        }
                    }
                }

                // MARK: #891 ECG raw-data gate — the second device-config key this app may write, MG-only.
                Divider().overlay(StrandPalette.hairline)

                Toggle(isOn: $ecgRawDataEnabled) {
                    Text("ECG raw-data gate (WHOOP MG only)")
                        .font(SettingsRowFont.value)
                        .foregroundStyle(StrandPalette.textPrimary)
                }
                .toggleStyle(.switch)
                .tint(StrandPalette.accent)
                Text("Your strap listed its own device-config keys, and one of them is enable_raw_data_w_ecg. On an MG with no ECG subscription it reads '0' — while all three ECG commands answer SUCCESS and send no data at all (#891). This is the leading guess for what's holding ECG shut. Nobody knows whether flipping it actually produces ECG data: finding out is the point, and \"still nothing\" is a useful answer worth posting to #891.")
                    .settingsCaption()

                if ecgRawDataEnabled {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(StrandPalette.statusWarningForeground)
                            .accessibilityHidden(true)
                        Text("This writes a setting that STAYS ON YOUR STRAP until you change it back — it isn't an app preference, and closing NOOP won't undo it. \"Turn gate off\" below writes '0' again, in one tap. Only this one key is ever written; the other six your strap listed are never touched.")
                            .font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.statusWarningForeground)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)

                    NoopButton("Turn gate on (write '1')", systemImage: "waveform.path.ecg", kind: .primary) {
                        model.ble.setEcgRawDataGate(true)
                    }
                    .disabled(!ecgGateReady)
                    NoopButton("Turn gate off (write '0')", systemImage: "arrow.uturn.backward", kind: .secondary) {
                        model.ble.setEcgRawDataGate(false)
                    }
                    .disabled(!ecgGateReady)
                    Text(ecgGateReason)
                        .settingsCaption()

                    // The read-back — the ONLY thing reported as a result. The write's own ack is in the
                    // strap log for the record and is deliberately not surfaced as an outcome here.
                    if let report = live.ecgRawDataGate {
                        Label(report.summary, systemImage: ecgGateIcon(report.verdict))
                            .font(StrandFont.caption)
                            .foregroundStyle(ecgGateTint(report.verdict))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Divider().overlay(StrandPalette.hairline)

                // MARK: WHOOP MG ECG (Labrador) — MG-only, writes ECG control commands. NOT medical.
                Toggle(isOn: $ecgEnabled) {
                    Text("ECG on a WHOOP MG")
                        .font(SettingsRowFont.value)
                        .foregroundStyle(StrandPalette.textPrimary)
                }
                .toggleStyle(.switch)
                .tint(StrandPalette.accent)
                // Turning the switch off also tells the strap to stop, so a stream can't be left running
                // by a user who simply flips the toggle back. `ecgStopCapture` is deliberately reachable
                // with the opt-in already off (see BLEManager.ecgStopOverride). When the strap isn't a
                // connected MG the send can't happen — the Devices "Stop" control then stays offered via
                // `ecgMayBeRunning` so there is still a route once the link is back.
                // `reportsResult: false`: switching a setting off must not pop the Devices result sheet.
                .onChangeCompat(of: ecgEnabled) { on in if !on { model.ecgStopCapture(reportsResult: false) } }
                Text("Records an ECG with the electrodes in the clasp of a WHOOP MG. Only an MG can do this, a WHOOP 5.0 has no electrodes. You start every reading yourself, under Saved ECGs or on the Devices screen.")
                    .settingsCaption()

                if ecgEnabled {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(StrandPalette.statusWarningForeground)
                            .accessibilityHidden(true)
                        Text("NOOP is not a medical device and this is not an ECG test. Anything the strap reports here — including any heart-rhythm classification it happens to send — is unvalidated instrumentation for protocol research, not a measurement and not a diagnosis. Never use it to make a decision about your health. If you have symptoms or are worried about your heart, talk to a doctor.")
                            .font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.statusWarningForeground)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }

                Toggle(isOn: $puffinCapture) {
                    Text("Record puffin frames to a file")
                        .font(SettingsRowFont.value)
                        .foregroundStyle(StrandPalette.textPrimary)
                }
                .toggleStyle(.switch)
                .appleInspiredTint("settings.controls")
                Text("Saves every raw 5/MG frame (with a timestamp and the live heart rate) to a JSON file you can share to help map the biometric layout. This only records frames the strap already sent (it never writes to your strap), so it is safe to leave on. Export the file and attach it to a protocol-mapping issue.")
                    .settingsCaption()

                if puffinCapture {
                    rowDivider
                    Text("Optical block experiment")
                        .font(SettingsRowFont.value)
                        .foregroundStyle(StrandPalette.textPrimary)
                    Text("Mark the start of each physical phase while wearing or handling the strap. NOOP aligns the marker to the timestamp inside delayed history buffers, then the offline analyzer compares block activation, header bytes and raw ADC changes. It does not assume a wavelength or calculate SpO₂/BP.")
                        .settingsCaption()
                    HStack(spacing: NoopMetrics.space3) {
                        NoopButton("Mark phase…", systemImage: "flag.fill", kind: .primary) {
                            showOpticalPhasePicker = true
                        }
                        NoopButton("Export experiment…", systemImage: "square.and.arrow.up", kind: .secondary) {
                            exportOpticalExperiment()
                        }
                        Spacer(minLength: 0)
                    }
                    if !opticalPhaseStatus.isEmpty {
                        Text(opticalPhaseStatus)
                            .settingsCaption()
                    }
                }

                if live.puffinCaptureCount > 0 {
                    Text(live.puffinCaptureCount == 1
                         ? "1 frame captured this session."
                         : "\(live.puffinCaptureCount) frames captured this session.")
                        .settingsCaption()
                    HStack(spacing: NoopMetrics.space3) {
                        NoopButton("Export frames…", systemImage: "square.and.arrow.up", kind: .primary) {
                            exportPuffinCaptures()
                        }

                        #if os(macOS)
                        NoopButton("Reveal in Finder", systemImage: "folder", kind: .secondary) {
                            revealPuffinCaptures()
                        }
                        #endif
                        Spacer(minLength: 0)
                    }
                    // One-tap "matched pair" export (#510): hands a reporter BOTH the raw capture file
                    // and the strap log together (timestamped, same minute) so a protocol-mapping issue
                    // arrives with the frames AND the context that produced them.
                    Button {
                        exportRawAndLog()
                    } label: {
                        if rawAndLogBusy {
                            HStack(spacing: NoopMetrics.space1 + 2) {
                                ProgressView().controlSize(.small)
                                Text("Exporting…")
                            }
                        } else {
                            Label("Export raw + log", systemImage: "square.and.arrow.up.on.square")
                        }
                    }
                    .buttonStyle(NoopButtonStyle(.secondary))
                    .disabled(rawAndLogBusy)
                    Text("Saves the raw capture and the strap log together as a matched pair. Attach both to a protocol-mapping issue.")
                        .settingsCaption()
                }
            }
        }
    }

    private func markOpticalPhase(_ phase: PuffinOpticalExperimentPhase) {
        if model.ble.markWhoop5OpticalPhase(phase) {
            opticalPhaseStatus = String(localized: "Marked: \(phase.displayName)")
        } else {
            opticalPhaseStatus = String(localized: "Marker wasn't saved. Keep frame recording on and try again.")
        }
    }

    /// Flush the in-flight capture, then copy it to a user-chosen location (save panel on macOS) or
    /// hand it to the system share sheet (iOS).
    private func exportPuffinCaptures() {
        Task { @MainActor in
            await model.ble.flushPuffinCaptures()
            guard let src = live.puffinCaptureURL else { return }
            // Suggest a friendly, timestamped name so a reporter saving several captures gets sortable,
            // non-colliding files (#510) — e.g. noop-raw-capture-260617-1042.json.
            let suggested = FileExport.timestampedName("noop-raw-capture", ext: "json")
            #if os(macOS)
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.json]
            panel.nameFieldStringValue = suggested
            panel.canCreateDirectories = true
            guard panel.runModal() == .OK, let dest = panel.url else { return }
            let fm = FileManager.default
            do {
                if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
                try fm.copyItem(at: src, to: dest)
            } catch {
                showAlert(String(localized: "Export failed"),
                          BackupProblemText.say(BackupProblemText.code(writing: error), restoring: false))
            }
            #else
            FileExport.exportFile(at: src, suggestedName: suggested)
            #endif
        }
    }

    /// Export the durable JSONL used by the optical comparison CLI. Closing its append handle first
    /// makes the user-selected copy complete; logging reopens lazily on the next buffer or marker.
    private func exportOpticalExperiment() {
        guard let src = model.ble.whoop5OpticalExperimentURL() else {
            showAlert(String(localized: "Nothing to export"), String(localized: "No WHOOP 5/MG deep buffers or phase markers have been recorded yet."))
            return
        }
        FileExport.exportFile(
            at: src,
            suggestedName: FileExport.timestampedName("noop-whoop5-optical-experiment", ext: "jsonl"))
    }

    /// One-tap matched-pair export (#510): export the raw puffin capture AND the strap log together,
    /// both stamped with the same `yyMMdd-HHmm` minute so they're obviously a pair. Reuses the existing
    /// export utilities — `FileExport.exportPair` shares both files in one iOS share sheet, and saves
    /// each via its own NSSavePanel on macOS (no new file plumbing).
    ///
    /// #646/#651: `exportPair` is now async (its file read + zip build run off the main actor), so this
    /// launches it in a `Task` — the button action itself stays synchronous from the caller's perspective.
    /// `rawAndLogBusy` disables the button for the duration: without it a second tap mid-export fires a
    /// second `exportPair` (two staged zips, two save panels / stacked share sheets).
    private func exportRawAndLog() {
        rawAndLogBusy = true
        Task { @MainActor in
            // `defer` so the flag is cleared on ANY exit (#961 follow-up), including cancellation. It
            // cleared correctly before, but only because `exportPair` is non-throwing — the guard should
            // not depend on that. Otherwise the button stays disabled behind a spinner that never stops.
            defer { rawAndLogBusy = false }
            // #652: `flushPuffinCaptures` is async now (encode+write moved off the main actor), so await
            // it here — the file must be current before we read `puffinCaptureURL` to export it.
            await model.ble.flushPuffinCaptures()
            guard let capture = live.puffinCaptureURL else {
                showAlert(String(localized: "Nothing to export"), String(localized: "No raw capture has been recorded yet this session."))
                return
            }
            let stamp = FileExport.timestamp()
            // Carry the same diagnostics as the other two strap-log exports. This is the pair a bug
            // report is most likely to attach, so it is the last place that should be missing them.
            let extra = await DebugDataDiagnostics.dynamicLines(repo: model.repo)
            await FileExport.exportPair(
                file: capture, fileSuggestedName: "noop-raw-capture-\(stamp).json",
                text: live.exportableLogText(extraHeaderLines: extra),
                textSuggestedName: "noop-strap-log-\(stamp).txt")
        }
    }

    #if os(macOS)
    /// Flush, then reveal the capture file in Finder so the user can grab it directly.
    private func revealPuffinCaptures() {
        Task { @MainActor in
            await model.ble.flushPuffinCaptures()
            guard let url = live.puffinCaptureURL else { return }
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }
    #endif
}

/// The hairline between two rows of a Settings card. The new design's card draws its own lines between rows,
/// so this draws nothing there.
struct SettingsRowDivider: View {
    var body: some View {
        if NoopVisualStyle.skin != .forge {
            Rectangle()
                .fill(StrandPalette.hairline.opacity(0.38))
                .frame(height: 0.5)
                .padding(.vertical, 4)
        }
    }
}
