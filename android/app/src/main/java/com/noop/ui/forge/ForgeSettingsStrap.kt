package com.noop.ui.forge

import android.content.Context
import android.content.SharedPreferences
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.DeviceHub
import androidx.compose.material.icons.rounded.RestartAlt
import androidx.compose.material.icons.rounded.TouchApp
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.noop.R
import com.noop.ble.BackgroundHealth
import com.noop.ble.PuffinExperiment
import com.noop.testcentre.TestCentre
import com.noop.testcentre.TestDomain
import com.noop.ui.AppViewModel
import com.noop.ui.watchActive
import com.noop.ui.ProfileStore
import com.noop.ui.StrandTone
import com.noop.ui.batteryTone
import com.noop.ui.rememberRequestAdvertise
import com.noop.ui.rememberRequestScan
import com.noop.ui.strapTone
import kotlin.math.roundToInt
import kotlinx.coroutines.launch

// Settings package 2 (Strap and devices): the grouped Strap page, its connection page, heart-rate sharing, Battery
// and Recording, and Devices and data sources, built from the shared Forge Settings rows after iOS
// `ForgeStrapSettingsView`, `SettingsView.strapCard`, `stepsCard`, `HeartRateSharingView`,
// `ContinuousHrvSettingsCard`, `PowerSavingView` and `ForgeDevicesSourcesView`.

/** The five states a strap link can be in, as the Strap card words them (iOS `strapStatusTitle` and detail). */
internal enum class StrapLinkState { Streaming, Idle, LiveOnly, Connected, Disconnected }

/** The state behind the Strap card's pill, decided from the same three facts `strapStatusTitle` reads. */
internal fun strapLinkState(encryptedBond: Boolean, bonded: Boolean, connected: Boolean): StrapLinkState = when {
    encryptedBond && connected -> StrapLinkState.Streaming
    encryptedBond -> StrapLinkState.Idle
    bonded && connected -> StrapLinkState.LiveOnly
    connected -> StrapLinkState.Connected
    else -> StrapLinkState.Disconnected
}

internal fun strapLinkTitleRes(state: StrapLinkState): Int = when (state) {
    StrapLinkState.Streaming -> R.string.fsp2_status_streaming
    StrapLinkState.Idle -> R.string.fsp2_status_idle
    StrapLinkState.LiveOnly -> R.string.fsp2_status_live_only
    StrapLinkState.Connected -> R.string.fsp2_status_connected
    StrapLinkState.Disconnected -> R.string.fsp2_status_disconnected
}

/** The sentence under the pills: searching first, then one for each way a link can stand (iOS `strapStatusDetail`). */
internal fun strapLinkDetailRes(encryptedBond: Boolean, bonded: Boolean, connected: Boolean, scanning: Boolean): Int = when {
    scanning -> R.string.fsp2_detail_searching
    encryptedBond && connected -> R.string.fsp2_detail_paired
    bonded && connected -> R.string.fsp2_detail_live_only
    connected -> R.string.fsp2_detail_finishing
    bonded -> R.string.fsp2_detail_previous
    else -> R.string.fsp2_detail_none
}

internal fun strapConfidenceRes(confidence: Double): Int = when {
    confidence < 0.34 -> R.string.fsp2_confidence_low
    confidence < 0.67 -> R.string.fsp2_confidence_medium
    else -> R.string.fsp2_confidence_high
}

private fun StrandTone.badge(): ForgeBadgeTone = when (this) {
    StrandTone.Positive -> ForgeBadgeTone.Good
    StrandTone.Neutral, StrandTone.Accent -> ForgeBadgeTone.Neutral
    StrandTone.Critical -> ForgeBadgeTone.Critical
    else -> ForgeBadgeTone.Attention
}

/**
 * The Strap page as iOS `ForgeStrapSettingsView` draws it: the connection card and its switches, Continuous HRV and
 * Power saving on the page itself, then Strap Actions and Devices, then heart-rate sharing.
 */
@Composable
internal fun StrapSettingsPage(viewModel: AppViewModel, onOpenPage: (ForgeSettingsPage) -> Unit,
                               onOpenSub: (ForgeSettingsSub) -> Unit) {
    // As iOS's `ForgeStrapSettingsView`: "Sync now" first, the connection card with its switches, then Continuous HRV and Power
    // saving (no own Battery & Recording row), then Strap Actions and Devices, then heart-rate sharing last.
    com.noop.ui.forge.ForgeHostedClassic { com.noop.ui.SyncStatusSection(viewModel) }
    StrapConnectionSettings(viewModel, onOpenSub, withHeartRateSharing = false)
    BatteryRecordingSettings(viewModel)
    ForgeCard(Modifier.fillMaxWidth(), radius = ForgeMetrics.groupedRadius, contentPadding = 0.dp) {
        HubRow(Icons.Rounded.TouchApp, MenuTopic.device.color(), stringResource(ForgeSettingsPage.StrapActions.titleRes),
               stringResource(ForgeSettingsPage.StrapActions.subtitleRes)) { onOpenPage(ForgeSettingsPage.StrapActions) }
        HubDivider()
        // device blue is Strap actions'; the neighbouring cyan
        HubRow(Icons.Rounded.DeviceHub, MenuHue.cyan.color(), stringResource(R.string.nav_devices),
               stringResource(R.string.fsp2_devices_detail)) { onOpenSub(ForgeSettingsSub.Devices) }
    }
    HeartRateSharingLink(onOpenSub)
}

/** A full-width action in the card, filled in the accent for the main one and quiet for the other. */
@Composable
private fun RowScope.StrapAction(text: String, primary: Boolean, enabled: Boolean = true, onClick: () -> Unit) {
    val colors = Forge.colors
    Box(Modifier.weight(1f).heightIn(min = 44.dp).alpha(if (enabled) 1f else 0.45f)
            .background(if (primary) colors.accent else colors.inset, RoundedCornerShape(12.dp))
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick).padding(horizontal = 12.dp),
        contentAlignment = Alignment.Center) {
        Text(text, style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold), maxLines = 1, textAlign = TextAlign.Center,
             color = if (primary) Color.White else colors.accent)
    }
}

/**
 * The connection page behind the Strap page (iOS `SettingsPage.strap`): the Strap card, the steps card and the
 * way to heart-rate sharing. The Android-only controls that keep the link alive sit in their own card below.
 */
@Composable
internal fun StrapConnectionSettings(viewModel: AppViewModel, onOpen: (ForgeSettingsSub) -> Unit,
                                     withHeartRateSharing: Boolean = true) {
    val context = LocalContext.current
    val live = rememberLive(viewModel) { it.steady() }
    val advertisingNameProbe by viewModel.advertisingNameProbe.collectAsStateWithLifecycle()
    val requestScan = rememberRequestScan { viewModel.connect() }
    val colors = Forge.colors

    val state = strapLinkState(live.encryptedBond, live.bonded, live.connected)
    // No header: "Strap" under the Strap page head would only repeat it (iOS hides it the same way).
    // No footer either: iOS's strap card has none.
    SettingsCard(title = null, blurb = null) {
        Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
            Row(horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space2), verticalAlignment = Alignment.CenterVertically) {
                ForgeBadgePill(stringResource(strapLinkTitleRes(state)),
                               strapTone(live.encryptedBond, live.bonded, live.connected).badge())
                // The one strap battery status (iOS `StrapBatteryPill`): live, the level in its band; otherwise the last
                // level with when it was read, in a quiet tone, so yesterday's number never reads like a current one.
                rememberStrapBatteryStatus(viewModel)?.let { st ->
                    st.pill?.takeIf { st.active }?.let { pill ->
                        ForgeBadgePill(pill, when {
                            !st.isLive -> ForgeBadgeTone.Neutral
                            st.tone == "positive" -> ForgeBadgeTone.Good
                            else -> ForgeBadgeTone.Attention
                        })
                    }
                }
            }
            Text(stringResource(strapLinkDetailRes(live.encryptedBond, live.bonded, live.connected, live.scanning)),
                 style = Forge.type.subhead, color = colors.textSecondary)
            Row(horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
                StrapAction(stringResource(if (live.scanning) R.string.cx_searching else R.string.cx_re_scan), primary = true,
                            enabled = !live.scanning) { requestScan() }
                StrapAction(stringResource(R.string.l10n_settings_screen_disconnect_ed28e068), primary = false,
                            enabled = live.connected || live.bonded) { viewModel.disconnect() }
            }
        }
        RowDivider()
        LinkRow(stringResource(R.string.forge_strap_health),
                com.noop.core.StudioText.t("Last night, skin contact, clock and battery")) { onOpen(ForgeSettingsSub.StrapHealth) }
        RowDivider()
        LinkRow(stringResource(R.string.fsp2_diag_title), stringResource(R.string.fsp2_diag_detail)) {
            onOpen(ForgeSettingsSub.TestCentre)
        }
        RestartStrapRow(viewModel, live)
        // Rename the strap's Bluetooth name. A WHOOP 4.0 does it from here, connected; a 5/MG carries the experimental
        // rename and the read-only check (#2338), the controls behind Test Centre › Connection.
        if (live.connected && !live.whoop5Detected) {
            RowDivider()
            var draft by remember(live.advertisingName) { mutableStateOf(live.advertisingName ?: "") }
            Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2), modifier = Modifier.padding(vertical = ForgeMetrics.space1)) {
                Text(stringResource(R.string.l10n_settings_screen_strap_name_350de547), style = Forge.type.body, color = colors.text)
                Text(stringResource(R.string.fsp2_name_current, live.advertisingName ?: "—"), style = Forge.type.footnote,
                     color = colors.textSecondary)
                OutlinedTextField(value = draft, onValueChange = { draft = it.take(24) }, singleLine = true,
                                  placeholder = { Text(stringResource(R.string.fsp2_name_field), style = Forge.type.body, color = colors.textTertiary) },
                                  modifier = Modifier.fillMaxWidth(), colors = forgeFieldColors(),
                                  shape = RoundedCornerShape(10.dp))
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
                    StrapAction(stringResource(R.string.l10n_settings_screen_rename_d3f4cb89), primary = true,
                                enabled = live.bonded && draft.isNotBlank()) { viewModel.ble.renameStrap(draft) }
                }
                live.renameStatus?.let { Text(it, style = Forge.type.footnote, color = colors.textSecondary) }
                Text(stringResource(R.string.fsp2_name_note), style = Forge.type.footnote, color = colors.textSecondary)
            }
        }
        // Always there on a 5.0/MG, so the wearer reads that renaming is not supported; only the controls need the
        // Connection test.
        if (live.connected && live.whoop5Detected) {
            RowDivider()
            val unlocked = TestCentre.from(context).active(TestDomain.CONNECTION)
            var draft5 by remember(live.advertisingName) { mutableStateOf(live.advertisingName ?: "") }
            Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2), modifier = Modifier.padding(vertical = ForgeMetrics.space1)) {
                Text(stringResource(R.string.l10n_settings_screen_strap_name_350de547), style = Forge.type.body, color = colors.text)
                Text(stringResource(if (unlocked) R.string.l10n_settings_screen_experimental_on_a_whoop_5_0_711d5341
                                    else R.string.l10n_settings_screen_renaming_is_not_supported_on_a_02f7af2c),
                     style = Forge.type.footnote, color = colors.textSecondary)
                if (unlocked) {
                    OutlinedTextField(value = draft5, onValueChange = { draft5 = it.take(24) }, singleLine = true,
                                      placeholder = { Text(stringResource(R.string.l10n_settings_screen_whoop_a3650379), style = Forge.type.body, color = colors.textTertiary) },
                                      modifier = Modifier.fillMaxWidth(), colors = forgeFieldColors(),
                                      shape = RoundedCornerShape(10.dp))
                    Row(horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
                        StrapAction(stringResource(R.string.l10n_settings_screen_rename_d3f4cb89), primary = true,
                                    enabled = live.bonded && draft5.isNotBlank()) { viewModel.ble.renameStrap(draft5) }
                        // Read-only (GET_ADVERTISING_NAME): nothing is written, it shows whether the rename did anything.
                        StrapAction(stringResource(R.string.l10n_settings_screen_check_current_name_read_only_acb2f01a), primary = false,
                                    enabled = live.bonded) { viewModel.ble.probeAdvertisingName() }
                    }
                    (live.renameStatus ?: advertisingNameProbe)?.let { Text(it, style = Forge.type.footnote, color = colors.textSecondary) }
                }
            }
        }
    }

    // Directly under the strap, as iOS's `strapGroups`.
    var screenOn by remember { mutableStateOf(com.noop.ui.SyncKeepScreenOn.isOn(context)) }
    SettingsCard(title = null, blurb = com.noop.core.StudioText.t("Only while a sync runs and NOOP is open. Uses a little more battery.")) {
        ToggleRow(com.noop.core.StudioText.t("Keep screen on while syncing"), null, screenOn) {
            screenOn = it
            com.noop.ui.SyncKeepScreenOn.set(context, it)
        }
    }
    KeepConnectedCard(viewModel)
    // The steps live with the data sources, as on iOS (`SettingsView.stepsSection`).
    if (withHeartRateSharing) HeartRateSharingLink(onOpen)
}

/**
 * Restarting the strap, always in sight (iOS `StrapRestartRow`). Where it cannot work, the row says why instead of
 * missing: a WHOOP 4.0 has no command for it, and without a link nothing reaches the strap.
 */
@Composable
private fun RestartStrapRow(viewModel: AppViewModel, live: com.noop.ble.LiveState) {
    val isWhoop by viewModel.activeIsWhoop.collectAsStateWithLifecycle()
    if (!isWhoop) return
    var asking by remember { mutableStateOf(false) }
    val linked = live.connected && live.bonded
    RowDivider()
    LinkRow(com.noop.core.StudioText.t("Restart strap"), com.noop.core.StudioText.t(when {
        !linked -> "Connect your strap first."
        !live.whoop5Detected -> "A WHOOP 4.0 can't be restarted from the app."
        else -> "Disconnects for about 30 seconds, then reconnects on its own. Your recorded data is kept."
    }), enabled = linked && live.whoop5Detected, trailingIcon = Icons.Rounded.RestartAlt) { asking = true }
    if (asking) com.noop.ui.RestartStrapDialog("WHOOP", onConfirm = { asking = false; viewModel.rebootStrap() },
                                               onDismiss = { asking = false })
}

/** The way to heart-rate sharing, the last group of the Strap page as on iOS. */
@Composable
private fun HeartRateSharingLink(onOpen: (ForgeSettingsSub) -> Unit) {
    SettingsCard(title = stringResource(R.string.fsp2_hrs_title), blurb = stringResource(R.string.fsp2_hrs_blurb)) {
        LinkRow(stringResource(R.string.fsp2_hrs_title), null) { onOpen(ForgeSettingsSub.HeartRateSharing) }
    }
}

/**
 * The controls that keep the link to the strap alive on Android: the foreground service, the two sync-speed
 * experiments and the battery-optimisation prompt. iOS has no use for them. Same preferences and view-model calls as the classic Strap card.
 */
@Composable
private fun KeepConnectedCard(viewModel: AppViewModel) {
    val context = LocalContext.current
    var background by remember { mutableStateOf(com.noop.ui.NoopPrefs.backgroundConnection(context)) }
    var fastHistory by remember { mutableStateOf(com.noop.ui.NoopPrefs.fastHistorySync(context)) }
    var fastLink by remember { mutableStateOf(com.noop.ui.NoopPrefs.fastLinkPhy(context)) }
    // One group per switch, as iOS lists them (`strapGroups`): the switch on the card, what it does as the footer under
    // it. The first group carries the header; the overnight prompts stay on the background switch's card.
    SettingsCard(title = stringResource(R.string.fsp2_keep_title),
                 blurb = stringResource(R.string.l10n_settings_screen_keeps_streaming_from_your_strap_with_d31b4af9)) {
        ToggleRow(stringResource(R.string.l10n_settings_screen_keep_connected_in_the_background_44499d45),
                  null, background) {
            background = it
            viewModel.setBackgroundConnection(it)
        }
        // "Keep NOOP alive overnight" (#386): a one-way prompt, shown only where it can change the outcome (a ROM
        // known to kill background work, background connection on, the exemption not yet granted), and gone once
        // granted. Android lets an app ask for this exemption and never hand it back, so it is an action, not a switch.
        val aggressiveVendor = remember { BackgroundHealth.isAggressiveVendor() }
        if (background && aggressiveVendor) {
            val owner = LocalLifecycleOwner.current
            var exempt by remember { mutableStateOf(BackgroundHealth.isBatteryExempt(context)) }
            DisposableEffect(owner) {
                val observer = LifecycleEventObserver { _, event ->
                    if (event == Lifecycle.Event.ON_RESUME) exempt = BackgroundHealth.isBatteryExempt(context)
                }
                owner.lifecycle.addObserver(observer)
                onDispose { owner.lifecycle.removeObserver(observer) }
            }
            val autostart = remember { BackgroundHealth.oemAutostartIntent(context) }
            if (!exempt) {
                RowDivider()
                LinkRow(stringResource(R.string.l10n_settings_screen_keep_noop_alive_overnight_e43b2fba),
                        stringResource(R.string.keep_alive_needed_vendor, android.os.Build.MANUFACTURER)) {
                    // Exactly one system dialog per tap; the vendor's auto-start screen stays a separate row.
                    runCatching { context.startActivity(BackgroundHealth.batteryExemptionIntent(context)) }.onFailure {
                        runCatching { context.startActivity(BackgroundHealth.appBatterySettingsIntent(context)) }
                    }
                }
                if (autostart != null) {
                    RowDivider()
                    LinkRow(stringResource(R.string.l10n_settings_screen_some_phones_also_need_auto_start_79b7147b), null) {
                        runCatching { context.startActivity(autostart) }
                    }
                }
            }
        }
    }
    SettingsCard(title = null, blurb = stringResource(R.string.fast_history_sync_desc)) {
        ToggleRow(stringResource(R.string.fast_history_sync), null, fastHistory) {
            fastHistory = it
            viewModel.setFastHistorySync(it)
        }
    }
    SettingsCard(title = null, blurb = stringResource(R.string.fast_link_phy_desc)) {
        ToggleRow(stringResource(R.string.fast_link_phy), null, fastLink) {
            fastLink = it
            viewModel.setFastLinkPhy(it)
        }
    }
}

/** Step correction and the step estimate (iOS `stepsCard`): only needed when the step count looks wrong. */
@Composable
internal fun StepsCard(onOpen: (ForgeSettingsSub) -> Unit) {
    val context = LocalContext.current
    val profile = remember { ProfileStore.from(context) }
    var revision by remember { mutableIntStateOf(0) }
    @Suppress("UNUSED_EXPRESSION") revision
    val summary = when {
        profile.stepsManualCoefficient > 0 -> stringResource(R.string.fsp2_step_manual)
        profile.stepsCalibrationCoefficient > 0 ->
            stringResource(R.string.fsp2_step_auto, stringResource(strapConfidenceRes(profile.stepsCalibrationConfidence)))
        else -> stringResource(R.string.fsp2_step_none)
    }
    // One group per setting (iOS `stepsGroups`): the page's note leads the first footer.
    SettingsCard(title = stringResource(R.string.fsp2_steps_title),
                 blurb = stringResource(R.string.fsp2_steps_blurb) + "\n\n" + stringResource(R.string.fsp2_step_correction_note)) {
        SettingRow(stringResource(R.string.fsp2_step_correction)) {
            Stepper("%.1f".format(profile.stepTicksPerStep),
                    onMinus = { profile.stepTicksPerStep = ProfileStore.steppedStepScale(profile.stepTicksPerStep, up = false); revision++ },
                    onPlus = { profile.stepTicksPerStep = ProfileStore.steppedStepScale(profile.stepTicksPerStep, up = true); revision++ })
        }
    }
    SettingsCard(title = null, blurb = stringResource(R.string.fsp2_step_estimate_note)) {
        LinkRow(stringResource(R.string.fsp2_step_estimate), summary) { onOpen(ForgeSettingsSub.StepsCalibration) }
    }
}

/**
 * Heart rate sharing (iOS `HeartRateSharingView`): this phone as a Bluetooth heart-rate sensor, and the 5/MG strap
 * sending its own. The strap card states what the strap says, never what the switch says. Unverified without a strap:
 * the Bluetooth side has not run on a device.
 */
@Composable
internal fun HeartRateSharingSettings(viewModel: AppViewModel) {
    val context = LocalContext.current
    val live by viewModel.live.collectAsStateWithLifecycle()
    val colors = Forge.colors
    val sharing by viewModel.hrBroadcast.collectAsStateWithLifecycle()
    val advertising by viewModel.hrBroadcastAdvertising.collectAsStateWithLifecycle()
    val readers by viewModel.hrBroadcastSubscribers.collectAsStateWithLifecycle()
    val note by viewModel.hrBroadcastStatus.collectAsStateWithLifecycle()
    val requestAdvertise = rememberRequestAdvertise(onGranted = { viewModel.setHrBroadcast(true) })
    // A watch does not stream a heart rate all day, so the copy says what sharing needs (iOS does the same).
    val watch = viewModel.watchActive()

    val experiment = remember { PuffinExperiment.from(context) }
    var strapOn by remember { mutableStateOf(experiment.broadcastHr) }
    DisposableEffect(Unit) {
        val prefs = context.getSharedPreferences(PuffinExperiment.PREFS, Context.MODE_PRIVATE)
        val listener = SharedPreferences.OnSharedPreferenceChangeListener { _, key ->
            if (key == null || key == PuffinExperiment.KEY_BROADCAST_HR) strapOn = experiment.broadcastHr
        }
        prefs.registerOnSharedPreferenceChangeListener(listener)
        onDispose { prefs.unregisterOnSharedPreferenceChangeListener(listener) }
    }
    val selectedModel = remember {
        context.getSharedPreferences(com.noop.ui.NoopPrefs.NAME, Context.MODE_PRIVATE).getString("noop.selectedWhoopModel", null)
    }
    // The same gate Settings uses for 5/MG-only controls: only that family broadcasts from the strap.
    val strapCanBroadcast = selectedModel == com.noop.ble.WhoopModel.WHOOP5_MG.name || live.whoop5Detected
    // Ask the strap what it is doing, here and when the bond lands. A read changes no setting.
    LaunchedEffect(live.bonded, live.connected, strapCanBroadcast) {
        if (strapCanBroadcast && live.connected && live.bonded) viewModel.ble.readStrapSharingState()
    }

    SettingsCard(title = stringResource(R.string.fsp2_hrs_phone_title),
                 blurb = stringResource(if (watch) R.string.watch_hrs_phone_blurb else R.string.fsp2_hrs_phone_blurb)) {
        ToggleRow(stringResource(R.string.fsp2_hrs_phone_title), null, sharing) { on ->
            // Turning on asks for Bluetooth advertising first; the view model flips on once it is granted.
            if (on) requestAdvertise() else viewModel.setHrBroadcast(false)
        }
        if (sharing) {
            val warning = ForgeTokens.Color.systemOrange.resolve()
            when {
                note != null -> Text(note!!, style = Forge.type.footnote, color = warning)
                !advertising -> Text(stringResource(R.string.fsp2_hrs_starting), style = Forge.type.footnote, color = colors.textSecondary)
                readers == 1 -> Text(stringResource(R.string.fsp2_hrs_one_device), style = Forge.type.footnote, color = colors.textSecondary)
                readers > 1 -> Text(stringResource(R.string.fsp2_hrs_n_devices, readers), style = Forge.type.footnote, color = colors.textSecondary)
                live.heartRate != null -> Text(stringResource(R.string.fsp2_hrs_waiting, live.heartRate!!), style = Forge.type.footnote,
                                               color = colors.textTertiary)
                else -> Text(stringResource(if (watch) R.string.watch_hrs_no_hr else R.string.fsp2_hrs_no_hr), style = Forge.type.footnote, color = colors.textTertiary)
            }
            // #573: leaving the broadcast on keeps the radio advertising, which drains the battery faster.
            Text(stringResource(R.string.l10n_data_sources_screen_broadcast_hr_is_on_your_strap_0ad5368a),
                 style = Forge.type.caption, color = warning)
        }
    }
    if (strapCanBroadcast) {
        val strapSharing by viewModel.ble.strapSharingOn.collectAsStateWithLifecycle()
        SettingsCard(title = stringResource(R.string.fsp2_hrs_strap_title), blurb = stringResource(R.string.fsp2_hrs_strap_blurb)) {
            ToggleRow(stringResource(R.string.fsp2_hrs_strap_title), stringResource(R.string.fsp2_hrs_strap_note), strapOn) { on ->
                strapOn = on
                experiment.broadcastHr = on
                viewModel.ble.setBroadcastHr(on)
            }
            // What the STRAP says: the flag lives on the strap and survives a reinstall or an off that never reached it.
            Text(stringResource(when (strapSharing) {
                true -> R.string.strap_sharing_status_on
                false -> R.string.strap_sharing_status_off
                null -> R.string.strap_sharing_status_unknown
            }), style = Forge.type.footnote,
                 color = if (strapSharing == true) ForgeTokens.Color.systemOrange.resolve() else colors.textTertiary)
            // Hidden only once the strap itself says it is not sharing; while that is unknown, a stranded strap needs it.
            if (strapSharing != false) {
                Row { StrapAction(stringResource(R.string.strap_sharing_stop_button), primary = false) { viewModel.ble.stopStrapSharingOnStrap() } }
                Text(stringResource(R.string.strap_sharing_stop_caption), style = Forge.type.footnote, color = colors.textSecondary)
            }
        }
    }
}

/**
 * Battery and Recording (iOS `PowerSavingView`): Continuous HRV with its nights-only refinement, then Power saving.
 * Same preferences and view-model calls as the classic Strap and Power saving screens.
 */
@Composable
internal fun BatteryRecordingSettings(viewModel: AppViewModel) {
    val context = LocalContext.current
    var continuous by remember { mutableStateOf(com.noop.ui.NoopPrefs.continuousHrv(context)) }
    var nightsOnly by remember { mutableStateOf(com.noop.ui.NoopPrefs.continuousHrvOvernight(context)) }
    // iOS `forgeGroup`: the switch and its Nights-only option alone on the card, what they do as the footer under it
    // (the paragraphs in the order of the rows; Android's own background-link note last).
    val chrvFooter = listOfNotNull(
        stringResource(R.string.fsp2_chrv_blurb),
        if (continuous) stringResource(R.string.fsp2_chrv_nights_note) else null,
        stringResource(R.string.fsp2_chrv_needs_background), // Android keeps the stream on the background link, so the switch does nothing without it.
    ).joinToString("\n\n")
    SettingsCard(title = null, blurb = chrvFooter) {
        ToggleRow(stringResource(R.string.fsp2_chrv_title), null, continuous) {
            continuous = it
            viewModel.setContinuousHrv(it)
        }
        if (continuous) {
            RowDivider()
            ToggleRow(stringResource(R.string.fsp2_chrv_nights), null, nightsOnly) {
                nightsOnly = it
                viewModel.setContinuousHrvOvernight(it)
            }
        }
    }

    var powerSaving by remember { mutableStateOf(com.noop.ui.NoopPrefs.powerSaving(context)) }
    var pct by remember { mutableIntStateOf(com.noop.ui.NoopPrefs.powerSavingBatteryPct(context)) }
    var pauseHrv by remember { mutableStateOf(com.noop.ui.NoopPrefs.pauseHrvOnPowerSave(context)) }
    var lowRefresh by remember { mutableStateOf(com.noop.ui.NoopPrefs.lowRefresh(context)) }
    val colors = Forge.colors
    // iOS `powerSavingGroup`: the master switch and its sub-options on one card, the page's note and then each
    // explanation, in the order of the rows, as the footer under it.
    val powerFooter = listOfNotNull(
        stringResource(R.string.fsw8_power_footer), // One paragraph; the page's note and the mode's note said "nothing is lost" twice.
        if (powerSaving) stringResource(R.string.power_saving_hrv_pause_desc) else null,
        if (powerSaving) stringResource(R.string.power_saving_low_refresh_desc) else null,
    ).joinToString("\n\n")
    SettingsCard(title = null, blurb = powerFooter) {
        ToggleRow(stringResource(R.string.power_saving_mode), null, powerSaving) {
            powerSaving = it
            viewModel.setPowerSaving(it)
        }
        // The master gates the rest: the threshold, the HRV pause and low refresh only show, and only apply, while it is on.
        if (powerSaving) {
            RowDivider()
            SettingRow(stringResource(R.string.power_saving_kick_in)) {
                Text(stringResource(R.string.power_saving_pct, pct), style = Forge.type.body, color = colors.accent)
            }
            // 10 to 35 in steps of 5: the four stops between the ends.
            Slider(value = pct.toFloat(), onValueChange = { pct = it.roundToInt() },
                   onValueChangeFinished = { viewModel.setPowerSavingBatteryPct(pct) },
                   valueRange = 10f..35f, steps = 4,
                   colors = SliderDefaults.colors(thumbColor = colors.accent, activeTrackColor = colors.accent,
                                                  inactiveTrackColor = colors.inset))
            RowDivider()
            ToggleRow(stringResource(R.string.power_saving_hrv_pause), null, pauseHrv) {
                pauseHrv = it
                viewModel.setPauseHrvOnPowerSave(it)
            }
            RowDivider()
            ToggleRow(stringResource(R.string.power_saving_low_refresh), null, lowRefresh) {
                lowRefresh = it
                viewModel.setLowRefresh(it)
            }
        }
    }
}
