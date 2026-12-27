package com.noop.ui

import android.content.ComponentName
import android.content.Context
import android.content.SharedPreferences
import android.content.pm.PackageManager
import android.widget.Toast
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Autorenew
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.Palette
import androidx.compose.material.icons.filled.Science
import androidx.compose.material.icons.filled.CloudSync
import androidx.compose.material.icons.filled.Upload
import androidx.compose.material.icons.filled.Vibration
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.noop.analytics.Baselines
import com.noop.R
import com.noop.core.StudioText
import com.noop.ble.PuffinExperiment
import com.noop.ingest.RawSensorExport
import kotlinx.coroutines.launch

// MARK: - Settings cards hosted by the Forge Settings pages
//
// Fork (DX23876): the Charge, Health & wellness and Advanced cards of the classic Settings screen, which the
// Forge Settings hub shows on pages of their own ([ClassicSettingsCard]). The rest of the classic screen went
// with the classic shell on 2026-12-09.

// MARK: - Screen

@Composable
fun SettingsScreen(
    vm: AppViewModel,
    onOpenSelfHostedPush: () -> Unit = {},
    // Fork (DX23876): the Forge Settings hub shows these cards on its own pages.
    cards: Set<ClassicSettingsCard>,
) {
    fun shows(card: ClassicSettingsCard) = card in cards
    val context = LocalContext.current
    val scope = rememberCoroutineScope()

    // The profile store is stable for the lifetime of this screen; a version counter
    // forces recomposition after each mutating write (SharedPreferences isn't reactive).
    val profile = remember { ProfileStore.from(context) }
    var rev by remember { mutableStateOf(0) }
    fun mutate(block: () -> Unit) { block(); rev++ }

    // #820 made a BLE callback a writer of `noop_experiments`: a strap FAMILY switch clears the
    // 5/MG-only probes. Without this the toggles below would keep showing their old state until you
    // navigated away and back, because an unkeyed remember{} reads once per composition. macOS gets
    // this free — @AppStorage republishes on any UserDefaults write — and Compose needs it spelled
    // out. Bumping `rev` is the whole mechanism; every experiment read below is keyed on it. Deliberately
    // not stated as a count — it was already wrong before the #1635 toggle was added to the list.
    DisposableEffect(Unit) {
        val expPrefs = context.getSharedPreferences(PuffinExperiment.PREFS, Context.MODE_PRIVATE)
        // Strong local for the effect's lifetime: Android holds these listeners WEAKLY, so one that is
        // only referenced by the register call gets collected and silently stops firing.
        val listener = SharedPreferences.OnSharedPreferenceChangeListener { _, key ->
            // `key` is @Nullable on modern SDKs — it arrives null when the whole file is cleared — so
            // the null check is required to compile, not just defensive. A clear() is not something
            // this app does, but treating it as "everything changed" is the correct reading anyway.
            if (key == null || key in PuffinExperiment.FIVE_MG_GATED_KEYS) rev++
        }
        expPrefs.registerOnSharedPreferenceChangeListener(listener)
        onDispose { expPrefs.unregisterOnSharedPreferenceChangeListener(listener) }
    }

    // "Use weight from Health Connect": the importer rewrites the profile weight after every sync, and
    // the periodic auto-sync can land while this screen is open. Same mechanism as above, so the weight
    // row and its "From Health Connect" caption follow the write instead of waiting for a re-entry.
    DisposableEffect(Unit) {
        val profilePrefs = context.getSharedPreferences(ProfileStore.PREFS, Context.MODE_PRIVATE)
        // Held strongly for the effect's lifetime, for the same weak-listener reason as above.
        val listener = SharedPreferences.OnSharedPreferenceChangeListener { _, key ->
            if (key == null || key in ProfileStore.HEALTH_CONNECT_WEIGHT_KEYS) rev++
        }
        profilePrefs.registerOnSharedPreferenceChangeListener(listener)
        onDispose { profilePrefs.unregisterOnSharedPreferenceChangeListener(listener) }
    }

    // "Recalibrate Charge baseline" confirm dialog (Charge advanced). Writes now-seconds to BOTH the
    // noop.hrvBaselineEpoch and noop.recoveryBaselineEpoch prefs so foldHistory re-seeds every baseline
    // that feeds Charge from tonight onward; the standing analyze loop picks it up on its next pass.
    // Fixes a baseline poisoned by a bad first week (worn sick, or early nights that anchored too high).
    var showRecalibrateConfirm by remember { mutableStateOf(false) }

    // EXPERIMENTAL WHOOP 5/MG protocol probes (off by default). Mirrors the macOS @AppStorage toggle;
    // SharedPreferences isn't reactive, so the Switch drives a local mutableState that the store reads.
    val puffinExperiment = remember { PuffinExperiment.from(context) }

    // "Sleep staging (V2)" — V2 is the DEFAULT for every strap (WHOOP 4 and 5/MG); turn it OFF to fall back
    // to V1. Model-agnostic, so it lives outside the 5/MG-only card. 4.0 is unvalidated either way (#319/#347).
    var sleepStagerMethod by remember { mutableStateOf(puffinExperiment.sleepStagerMethod) }
    // "Motion-aware wake refinement" (#364 follow-up) — OFF by default. Self-gates on observed gravity +
    // step density, so it is a no-op on a sparse (e.g. WHOOP 4.0) night regardless of this switch.
    var motionAwareWake by remember { mutableStateOf(puffinExperiment.motionAwareWake) }

    // #477 Power saving: battery-adaptive strap-sync cadence + optional HRV-capture pause. Local mirrors.

    // --- v5 Health & wellness toggle group. All SharedPreferences-backed (not reactive), so each Switch
    // drives a local mirror that writes straight through to the same keys the v5 engine readers use.
    // Illness watch routes through the ViewModel so the banner recomputes live; the rest are pref writes
    // the engines pick up on the next analytics pass / offload. All opt-in / safe-default per spec.
    var illnessWatch by remember { mutableStateOf(NoopPrefs.illnessWatch(context)) }
    var cycleTracking by remember { mutableStateOf(NoopPrefs.cycleTracking(context)) }
    var cycleHidden by remember { mutableStateOf(NoopPrefs.cycleAwarenessHidden(context)) }
    var hydrationTracking by remember { mutableStateOf(NoopPrefs.hydrationTracking(context)) }
    var rhythmEnabled by remember { mutableStateOf(RhythmConsent.isEnabled(context)) }
    var coachSignals by remember { mutableStateOf(NoopPrefs.coachSignals(context)) }
    var autoDetectWorkouts by remember { mutableStateOf(NoopPrefs.autoDetectWorkouts(context)) }
    var journalReminder by remember { mutableStateOf(NoopPrefs.journalReminderEnabled(context)) }
    // Keep the screen on during a manual workout recording (#703), default OFF. The live-workout
    // screen reads this same "workoutKeepScreenOn" key. String shared verbatim with the iOS/Mac twin
    // (AppStorage "workoutKeepScreenOn"). Read/written inline against the shared prefs store.
    var workoutKeepScreenOn by remember {
        mutableStateOf(NoopPrefs.of(context).getBoolean("workoutKeepScreenOn", false))
    }
    // Live Sessions (beta) — gates the Today "Start session" entry. Unlike its section-mates this is a
    // BETA feature flag, default ON (`live_sessions_beta`, see LiveSessionPrefs); off hides the entry.
    var liveSessionsBeta by remember { mutableStateOf(LiveSessionPrefs.enabled(context)) }

    ScreenScaffold(
        title = null,
        topPadding = 8.dp,
    ) {
        // Read the revision counter so every profile write recomposes this subtree
        // (SharedPreferences is not observable; `mutate` bumps `rev` after each write).
        @Suppress("UNUSED_VARIABLE") val tick = rev

        if (shows(ClassicSettingsCard.Advanced)) {
        Column(verticalArrangement = Arrangement.spacedBy(Metrics.screenRowSpacing)) {
        SettingsCard(
            icon = Icons.Filled.CloudSync,
            title = uiString(R.string.nav_self_hosted_push),
            blurb = uiString(R.string.push_settings_row_detail),
        ) {
            NoopButton(
                text = uiString(R.string.nav_self_hosted_push),
                leadingIcon = Icons.Filled.CloudSync,
                kind = NoopButtonKind.Secondary,
                fullWidth = true,
                onClick = onOpenSelfHostedPush,
            )
        }

        // --- Diagnostics (every model) --- the raw-sensor CSV export is split out of the 5/MG card so it
        // stays available on a WHOOP 4.0 too (#22): a 4.0 owner still needs it to share decoded streams.
        SettingsCard(
            icon = Icons.Filled.Science,
            title = uiString(R.string.l10n_settings_screen_diagnostics_3af2279f),
            blurb = uiString(R.string.fsp6_help_diag_blurb),
        ) {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                if (com.noop.core.CoreDailyRows.coreReads(context)) {
                    Text(uiString(R.string.sleep_stager_method), style = NoopType.subhead,
                         color = Palette.textPrimary)
                    com.noop.ui.forge.Segmented(
                        com.noop.ble.PuffinExperiment.SLEEP_METHODS, sleepStagerMethod,
                        label = { it.uppercase(java.util.Locale.ROOT) }, onSelect = { method ->
                            sleepStagerMethod = method
                            vm.setSleepStagerMethod(method)
                        })
                    Text(uiString(R.string.sleep_stager_method_detail), style = NoopType.caption,
                         color = Palette.textTertiary)
                } else {
                    // --- Sleep staging (V2) — the DEFAULT engine after the 44-subject benchmark; toggle off to
                    //     fall back to V1. Every model. (V7 Pillar 3b) ---
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(16.dp),
                    ) {
                        Text(
                            uiString(R.string.l10n_settings_screen_sleep_staging_v2_a4176770),
                            style = NoopType.subhead,
                            color = Palette.textPrimary,
                            modifier = Modifier.weight(1f),
                        )
                        Switch(
                            checked = sleepStagerMethod != "v1",
                            onCheckedChange = {
                                sleepStagerMethod = if (it) "v2" else "v1"
                                vm.setSleepStagerMethod(sleepStagerMethod)
                            },
                            colors = SwitchDefaults.colors(
                                checkedThumbColor = Palette.surfaceBase,
                                checkedTrackColor = Palette.accent,
                                uncheckedThumbColor = Palette.textSecondary,
                                uncheckedTrackColor = Palette.surfaceInset,
                                uncheckedBorderColor = Palette.hairline,
                            ),
                            modifier = Modifier.semantics {
                                contentDescription = uiString(R.string.l10n_settings_screen_sleep_staging_v2_3a007e4a)
                            },
                        )
                    }
                    Text(
                        uiString(R.string.l10n_settings_screen_a_transparent_cardiorespiratory_recipe_that_recovers_eebe00c2),
                        style = NoopType.caption,
                        color = Palette.textTertiary,
                    )
                }

                // --- Motion-aware wake refinement (#364 follow-up) — OFF by default. ---
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(16.dp),
                ) {
                    Text(
                        uiString(R.string.l10n_settings_screen_motion_aware_wake_refinement_67a91e47),
                        style = NoopType.subhead,
                        color = Palette.textPrimary,
                        modifier = Modifier.weight(1f),
                    )
                    Switch(
                        checked = motionAwareWake,
                        onCheckedChange = {
                            motionAwareWake = it
                            puffinExperiment.motionAwareWake = it
                        },
                        colors = SwitchDefaults.colors(
                            checkedThumbColor = Palette.surfaceBase,
                            checkedTrackColor = Palette.accent,
                            uncheckedThumbColor = Palette.textSecondary,
                            uncheckedTrackColor = Palette.surfaceInset,
                            uncheckedBorderColor = Palette.hairline,
                        ),
                        modifier = Modifier.semantics {
                            contentDescription = uiString(R.string.l10n_settings_screen_motion_aware_wake_refinement_67a91e47)
                        },
                    )
                }
                Text(
                    uiString(R.string.l10n_settings_screen_reviews_each_scored_wake_block_for_537924ea),
                    style = NoopType.caption,
                    color = Palette.textTertiary,
                )

                // --- #103/queue-11a: Blood Oxygen strap estimate — OFF by default. ---
                // Device-conditional (see IntelligenceEngine.nightlySpo2CeilingMean / .nightlySpo2CandidateMean):
                // a WHOOP 5/MG strap computes a nightly SpO₂ candidate at byte @82 of the V18Aux stream
                // (cross-device evidence split, corr +0.99 on 8 nights but 2 nights moved opposite); an
                // Oura ring's own decoded 0x6F SpO2 runs high on the wire, so this instead surfaces the
                // ceiling@100 mean (each sample capped at 100% before averaging), which has matched the
                // Oura app's own displayed value on every full night checked so far (n=3, 2026-08-22).
                // Neither is a validated calibration; both ship behind this one default-off toggle,
                // labelled "estimate" in the UI, never fed into a downstream gate (recovery, illness).
                // Mirrors the iOS toggle.
                SettingsRowDivider()
                var spo2CandidateDisplay by remember { mutableStateOf(NoopPrefs.spo2CandidateDisplay(context)) }
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(16.dp),
                ) {
                    Text(
                        stringResource(R.string.settings_spo2_title),
                        style = NoopType.subhead,
                        color = Palette.textPrimary,
                        modifier = Modifier.weight(1f),
                    )
                    Switch(
                        checked = spo2CandidateDisplay,
                        onCheckedChange = {
                            spo2CandidateDisplay = it
                            vm.setSpo2CandidateDisplay(it)
                        },
                        colors = SwitchDefaults.colors(
                            checkedThumbColor = Palette.surfaceBase,
                            checkedTrackColor = Palette.accent,
                            uncheckedThumbColor = Palette.textSecondary,
                            uncheckedTrackColor = Palette.surfaceInset,
                            uncheckedBorderColor = Palette.hairline,
                        ),
                    )
                }
                Text(
                    uiString(R.string.settings_spo2_estimate_blurb),
                    style = NoopType.caption,
                    color = Palette.textTertiary,
                )

                // --- #463: Personal daytime-stress baseline — OFF by default. ---
                // Scores today's intraday stress timeline against a PERSONAL cross-day rolling baseline
                // (Oura-style) instead of the day's own calm hours. The validated r≈0.6 HR-only margin is
                // single-subject so far, so it ships behind a default-off toggle per the derived-biosignal
                // rule. Display-only: never fed into recovery/illness. Mirrors the iOS toggle.
                SettingsRowDivider()
                var stressPersonalBaseline by remember { mutableStateOf(NoopPrefs.stressPersonalBaseline(context)) }
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(16.dp),
                ) {
                    Text(
                        stringResource(R.string.settings_stress_title),
                        style = NoopType.subhead,
                        color = Palette.textPrimary,
                        modifier = Modifier.weight(1f),
                    )
                    Switch(
                        checked = stressPersonalBaseline,
                        onCheckedChange = {
                            stressPersonalBaseline = it
                            NoopPrefs.setStressPersonalBaseline(context, it)
                        },
                        colors = SwitchDefaults.colors(
                            checkedThumbColor = Palette.surfaceBase,
                            checkedTrackColor = Palette.accent,
                            uncheckedThumbColor = Palette.textSecondary,
                            uncheckedTrackColor = Palette.surfaceInset,
                            uncheckedBorderColor = Palette.hairline,
                        ),
                    )
                }

                Text(
                    uiString(R.string.settings_stress_personal_blurb),
                    style = NoopType.caption,
                    color = Palette.textTertiary,
                )

                // Diagnostics: dump the decoded per-sample sensor streams (last 24h) to one long-format
                // CSV so power users / external devs can prototype sleep/activity/VBT algorithms on real
                // data without a BLE stream (#308/#276/#322). On-device only; plain text, no BLE hex.
                NoopButton(
                    text = uiString(R.string.l10n_settings_screen_export_raw_sensor_data_csv_a171b81e),
                    leadingIcon = Icons.Filled.Upload,
                    kind = NoopButtonKind.Secondary,
                    fullWidth = true,
                    onClick = { scope.launch { RawSensorExport.export(context, vm.repo, vm.activeStrapId) } },
                )
                Text(
                    uiString(R.string.l10n_settings_screen_saves_the_last_24h_of_decoded_f7026f47),
                    style = NoopType.caption,
                    color = Palette.textTertiary,
                )

                // Haptic clock (#460): buzz the current time on the strap as a sequence of buzzes. No-ops
                // safely when disconnected, so it stays enabled regardless of connection (matches the
                // "Share strap log" row above, which also doesn't gate on a live strap). 12/24h follows the
                // phone's own clock setting.
                NoopButton(
                    text = uiString(R.string.l10n_settings_screen_buzz_the_time_on_your_strap_06fc879d),
                    leadingIcon = Icons.Filled.Vibration,
                    kind = NoopButtonKind.Secondary,
                    fullWidth = true,
                    onClick = {
                        // #1821: buzzTimeNow's doc asked for "a Settings toggle" to supply this.
                        // Now there is one, so the pulses read the clock the user chose.
                        vm.ble.buzzTimeNow(is24h = ClockPrefs.uses24Hour(context))
                    },
                )
                Text(
                    uiString(R.string.l10n_settings_screen_feel_the_current_time_as_a_8ca41db1),
                    style = NoopType.caption,
                    color = Palette.textTertiary,
                )
            }
        }

        // --- Trends report (#436) — shareable offline PDF over a date range. Self-contained
        // card (its own NoopCard + range picker + CTA), so it drops in without a SettingsSection wrapper.
        TrendsReportExportSection(vm)
        } // end Advanced disclosure content Column
        }

        if (shows(ClassicSettingsCard.HealthWellness)) {
        // --- Health & wellness (v5 opt-in toggles) ---
        SettingsCard(
            icon = Icons.Filled.Science,
            title = uiString(R.string.l10n_settings_screen_health_wellness_93475778),
            blurb = uiString(R.string.settings_wellness_blurb),
        ) {
            Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
                SettingsToggleRow(
                    title = uiString(R.string.l10n_settings_screen_illness_heads_up_97e10035),
                    detail = uiString(R.string.settings_illness_detail),
                    checked = illnessWatch,
                    onCheckedChange = {
                        illnessWatch = it
                        vm.setIllnessWatchEnabled(it)
                    },
                )
                SettingsRowDivider()
                // #801 — not offered on a male profile (it would just sit at "Learning your pattern"). Hidden
                // when off for a male profile so it can't be enabled here; still shown when already on so it
                // can be turned off — mirroring HealthScreen's cycle opt-in gate (cycleOptInApplies). The
                // sister surfaces (Health opt-in, the card's off-control) were sex-gated in v7.3.2; this
                // Settings toggle was the one surface that was missed, so a male profile could enable it here.
                if (cycleTracking || cycleOptInApplies(profile.sex)) {
                    // #hide-cycle — the master "not for me" opt-out. Offered to eligible profiles (and any
                    // profile that already has it on) so the card can be hidden entirely by choice, never by
                    // age. Turning it off hides the card AND stops tracking; it stays reversible right here.
                    // Twin of the iOS Automations "Show cycle awareness" toggle.
                    SettingsToggleRow(
                        title = uiString(R.string.l10n_settings_screen_show_cycle_awareness_59709019),
                        detail = uiString(R.string.fsp3_hi_show_help),
                        checked = !cycleHidden,
                        onCheckedChange = { show ->
                            cycleHidden = !show
                            vm.setCycleAwarenessHidden(!show)
                            if (!show) cycleTracking = false // vm also clears the pref; keep local state in step
                        },
                    )
                    SettingsRowDivider()
                    if (!cycleHidden) {
                        SettingsToggleRow(
                            title = uiString(R.string.l10n_settings_screen_cycle_awareness_ffb94783),
                            detail = uiString(R.string.settings_cycle_detail),
                            checked = cycleTracking,
                            onCheckedChange = {
                                cycleTracking = it
                                vm.setCycleTrackingEnabled(it)
                            },
                        )
                        SettingsRowDivider()
                    }
                }
                SettingsToggleRow(
                    title = uiString(R.string.l10n_settings_screen_hydration_tracking_579a2b32),
                    detail = uiString(R.string.settings_hydration_detail),
                    checked = hydrationTracking,
                    onCheckedChange = {
                        hydrationTracking = it
                        NoopPrefs.setHydrationTracking(context, it)
                    },
                )
                SettingsRowDivider()
                SettingsToggleRow(
                    title = uiString(R.string.l10n_settings_screen_auto_detect_workouts_bed4cf2a),
                    detail = uiString(R.string.settings_autodetect_detail),
                    checked = autoDetectWorkouts,
                    onCheckedChange = {
                        autoDetectWorkouts = it
                        NoopPrefs.setAutoDetectWorkouts(context, it)
                    },
                )
                SettingsRowDivider()
                SettingsToggleRow(
                    title = uiString(R.string.l10n_journal_reminder_journal_reminder_0fdc0d9c),
                    detail = uiString(R.string.l10n_journal_reminder_show_a_today_card_reminding_you_to_log_your_journal_8228bc77),
                    checked = journalReminder,
                    onCheckedChange = {
                        journalReminder = it
                        NoopPrefs.setJournalReminderEnabled(context, it)
                    },
                )
                SettingsRowDivider()
                SettingsToggleRow(
                    title = uiString(R.string.l10n_settings_screen_keep_screen_on_during_a_workout_42d27284),
                    detail = uiString(R.string.settings_keep_screen_detail),
                    checked = workoutKeepScreenOn,
                    onCheckedChange = {
                        workoutKeepScreenOn = it
                        NoopPrefs.of(context).edit().putBoolean("workoutKeepScreenOn", it).apply()
                    },
                )
                SettingsRowDivider()
                // BETA + default ON (the one exception to this section's off-by-default rule): the flag
                // gates the Today entry so anyone can wave the beta away here with one flip.
                SettingsToggleRow(
                    title = uiString(R.string.l10n_settings_screen_live_sessions_beta_2ca3a97f),
                    detail = StudioText.t("Silence-first strap coaching during workouts."),
                    checked = liveSessionsBeta,
                    onCheckedChange = {
                        liveSessionsBeta = it
                        LiveSessionPrefs.setEnabled(context, it)
                    },
                )
                SettingsRowDivider()
                SettingsToggleRow(
                    title = uiString(R.string.l10n_settings_screen_rhythm_experimental_12d357da),
                    detail = uiString(R.string.settings_rhythm_detail),
                    checked = rhythmEnabled,
                    onCheckedChange = {
                        // Enabling here just un-gates the experimental item; the screen itself still shows
                        // its consent clickwrap on first open (and re-prompts on a version bump). Disabling
                        // clears the flag so the screen returns to its gate.
                        rhythmEnabled = it
                        if (it) {
                            NoopPrefs.of(context).edit().putBoolean(RhythmConsent.KEY_ENABLED, true).apply()
                        } else {
                            NoopPrefs.of(context).edit().putBoolean(RhythmConsent.KEY_ENABLED, false).apply()
                        }
                    },
                )
                SettingsRowDivider()
                SettingsToggleRow(
                    title = uiString(R.string.l10n_settings_screen_share_on_device_signals_with_the_b3fd747e),
                    detail = uiString(R.string.settings_coach_signals_detail),
                    checked = coachSignals,
                    onCheckedChange = {
                        coachSignals = it
                        NoopPrefs.setCoachSignals(context, it)
                    },
                )
            }
        }

        }
        if (shows(ClassicSettingsCard.Charge)) {
        // --- Charge (Recovery) advanced ---
        // A manual reset for the personal Charge baseline. If a bad first week poisons it — worn while
        // sick, or the first few nights read high (a common cold-start artefact) — the baseline anchors
        // off and holds your Charge wrong for a couple of weeks while the rolling average catches up.
        // Recalibrate re-learns it from tonight onward. Writes now-seconds to BOTH noop.hrvBaselineEpoch
        // and noop.recoveryBaselineEpoch (so HRV plus resting HR / respiration / skin temp re-anchor);
        // foldHistory drops every night before that epoch and re-seeds. Mirrors the iOS/Mac button.
        SettingsCard(
            icon = Icons.Filled.Favorite,
            title = uiString(R.string.l10n_settings_screen_charge_d4e1aee4),
            blurb = uiString(R.string.settings_recovery_blurb),
        ) {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(uiString(R.string.l10n_settings_screen_recalibrate_charge_baseline_52a05a26), style = NoopType.subhead, color = Palette.textPrimary)
                    Text(
                        uiString(R.string.l10n_settings_screen_restarts_the_roughly_4_night_build_84f9f8d0),
                        style = NoopType.footnote,
                        color = Palette.textTertiary,
                    )
                }
                NoopButton(
                    text = uiString(R.string.l10n_settings_screen_recalibrate_charge_baseline_52a05a26),
                    leadingIcon = Icons.Filled.Autorenew,
                    kind = NoopButtonKind.Secondary,
                    fullWidth = true,
                    modifier = Modifier.semantics { contentDescription = uiString(R.string.l10n_settings_screen_recalibrate_charge_baseline_52a05a26) },
                    onClick = { showRecalibrateConfirm = true },
                )
            }
        }

        if (showRecalibrateConfirm) {
            AlertDialog(
                onDismissRequest = { showRecalibrateConfirm = false },
                containerColor = Palette.surfaceOverlay,
                title = { Text(uiString(R.string.l10n_settings_screen_recalibrate_your_charge_baseline_018e3846), style = NoopType.title2, color = Palette.textPrimary) },
                text = {
                    Text(
                        uiString(R.string.l10n_settings_screen_this_restarts_the_roughly_4_night_c610a93d),
                        style = NoopType.subhead,
                        color = Palette.textSecondary,
                    )
                },
                confirmButton = {
                    TextButton(
                        onClick = {
                            // Re-anchor EVERY baseline that feeds Charge — HRV plus resting HR /
                            // respiration / skin temp — by writing now-seconds to BOTH shared epoch keys
                            // (the EXACT same keys the iOS/Mac button + Baselines.foldHistory use), via
                            // the single cross-platform source of truth. Stored as whole epoch SECONDS in
                            // a Long (SharedPreferences has no putDouble; the readers do getLong→toDouble),
                            // matching the "epoch SECONDS" the keys document. No stored day is deleted.
                            val nowSeconds = System.currentTimeMillis() / 1000L
                            val editor = NoopPrefs.of(context).edit()
                            Baselines.recalibrateRecoveryBaselines(editor, nowSeconds)
                            editor.apply()
                            showRecalibrateConfirm = false
                            // Nudge an immediate re-analyze so the change is felt now; the standing
                            // 15-min analyze loop also re-runs foldHistory regardless. No-ops cleanly
                            // when the strap isn't connected.
                            vm.syncNow()
                            Toast.makeText(
                                context,
                                uiString(R.string.settings_recovery_baseline_reset_toast),
                                Toast.LENGTH_LONG,
                            ).show()
                        },
                    ) { Text(uiString(R.string.l10n_settings_screen_recalibrate_aaa989ea), style = NoopType.body, color = Palette.accent) }
                },
                dismissButton = {
                    TextButton(onClick = { showRecalibrateConfirm = false }) {
                        Text(uiString(R.string.l10n_settings_screen_cancel_77dfd213), style = NoopType.body, color = Palette.textSecondary)
                    }
                },
            )
        }

        }

    }
}

/**
 * The two launcher-icon aliases declared in AndroidManifest.xml. Exactly one is ever enabled — the
 * enabled one is the app's home-screen entry point and supplies the launcher icon.
 */
private const val ALIAS_DEFAULT = "com.noop.IconDefault" // machined titanium
private const val ALIAS_NAVY = "com.noop.IconNavy"       // blued / dark-blue titanium

/**
 * Fork (DX23876): the groups of cards [SettingsScreen] shows on the Forge Settings pages, in screen order. The
 * General, Strap, Test Centre, Backup and About cards only the retired classic shell showed went on 2026-12-09.
 */
enum class ClassicSettingsCard { Advanced, HealthWellness, Charge }

/**
 * Persist the chosen launcher icon and flip the manifest aliases so exactly one is enabled:
 * [navy] true enables `.IconNavy` and disables `.IconDefault`, false does the inverse. We use
 * DONT_KILL_APP so the toggle doesn't tear down our own process. The home launcher may briefly hide
 * and redraw the icon (or take a few seconds) while it re-reads the component state — that's expected
 * and is the only user-visible side effect.
 */
internal fun setAppIcon(context: Context, navy: Boolean) {
    NoopPrefs.setAppIconNavy(context, navy)
    val pm = context.packageManager
    pm.setComponentEnabledSetting(
        ComponentName(context, ALIAS_NAVY),
        if (navy) PackageManager.COMPONENT_ENABLED_STATE_ENABLED
        else PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
        PackageManager.DONT_KILL_APP,
    )
    pm.setComponentEnabledSetting(
        ComponentName(context, ALIAS_DEFAULT),
        if (navy) PackageManager.COMPONENT_ENABLED_STATE_DISABLED
        else PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
        PackageManager.DONT_KILL_APP,
    )
}

