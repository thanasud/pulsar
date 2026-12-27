package com.noop.ui.forge

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.selection.selectable
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.CallSplit
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.DeviceHub
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.Layers
import androidx.compose.material3.Icon
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.noop.R
import com.noop.core.CorePrefs
import com.noop.ui.AddDeviceWizard
import com.noop.ui.AppViewModel
import com.noop.ui.DevicesScreen
import com.noop.ui.FusedRecordRoute
import com.noop.ui.Palette
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

// Settings package 2: Devices and data sources (iOS `ForgeDevicesSourcesView`) and the Devices screen under the Strap
// page. Rows that open a page hand the route to the Settings stack in `ForgeSettings`.

/**
 * Devices and data sources: everything that feeds NOOP, and which source each of today's values uses. The iOS page
 * also lists Mi Band. Health Connect and the Mi Band import are cards of Data sources on Android, so they have no row
 * of their own here; Apple Health shows the history imported from a phone's health store.
 */
@Composable
internal fun DevicesSourcesSettings(watch: Boolean, onOpen: (ForgeSettingsSub) -> Unit,
                                    onPickWearable: (String) -> Unit = {}) {
    // Symbols in their menu topics (ForgeMenuHues); no hue twice on this page.
    ForgeCard(Modifier.fillMaxWidth(), radius = ForgeMetrics.groupedRadius, contentPadding = 0.dp) {
        HubRow(Icons.Rounded.DeviceHub, MenuTopic.device.color(), stringResource(R.string.nav_devices),
               stringResource(R.string.fsp2_dev_row_detail)) { onOpen(ForgeSettingsSub.Devices) }
    }
    // What brings history in sits under its own header, as on iOS.
    SettingsGroupHeader(com.noop.core.StudioText.t("Bring in history"))
    ForgeCard(Modifier.fillMaxWidth(), radius = ForgeMetrics.groupedRadius, contentPadding = 0.dp) {
        HubRow(Icons.Rounded.CallSplit, MenuTopic.water.color(), stringResource(R.string.fsp2_ds_title),
               stringResource(R.string.fsp2_ds_detail)) { onOpen(ForgeSettingsSub.DataSources) }
        HubDivider()
        // water teal is Data sources'; the health store's own heart in red
        HubRow(Icons.Rounded.Favorite, MenuHue.red.color(), stringResource(R.string.nav_apple_health),
               stringResource(R.string.fsp2_apple_health_detail)) { onOpen(ForgeSettingsSub.AppleHealth) }
        HubDivider()
        HubRow(Icons.Rounded.Layers, MenuTopic.coach.color(), stringResource(R.string.fsp2_values_title),
               stringResource(R.string.fsp2_values_detail)) { onOpen(ForgeSettingsSub.FusedRecord) }
    }
    WearableFromCard(onPickWearable)
    StepsFromCard(watch)
    // Step correction and the estimate under the source, as iOS's data sources page (`SettingsView(embedded: [.steps])`).
    StepsCard(onOpen)
}

/**
 * Which wearable NOOP reads from Health Connect in place of a strap (`HealthWearableSource` in the core): automatic
 * or one the last import found. Shown only when more than one wrote there. A pick reads that wearable's last months
 * again ([AppViewModel.pickWearable]). The iPhone twin is `ForgeDevicesSourcesView.wearablePicker`.
 */
@Composable
private fun WearableFromCard(onPick: (String) -> Unit) {
    val context = LocalContext.current
    var found by remember { mutableStateOf(emptyList<com.noop.core.WearableSourcePrefs.Candidate>()) }
    var chosen by remember { mutableStateOf(com.noop.core.WearableSourcePrefs.AUTOMATIC) }
    LaunchedEffect(Unit) {
        withContext(Dispatchers.IO) {
            found = com.noop.core.WearableSourcePrefs.candidates(context)
            chosen = com.noop.core.WearableSourcePrefs.preferred(context)
        }
    }
    if (found.size < 2) return
    SettingsCard(title = stringResource(R.string.wearable_source_title),
                 blurb = stringResource(R.string.wearable_source_blurb)) {
        val options = listOf(com.noop.core.WearableSourcePrefs.AUTOMATIC to stringResource(R.string.forge_steps_auto)) +
            found.map { it.key to it.name }
        options.forEach { (key, label) ->
            Row(Modifier.fillMaxWidth()
                    .selectable(selected = key == chosen, role = Role.RadioButton) {
                        if (chosen != key) { chosen = key; onPick(key) }
                    }
                    .padding(vertical = ForgeMetrics.space1),
                verticalAlignment = Alignment.CenterVertically) {
                Text(label, Modifier.weight(1f), color = Palette.textPrimary)
                if (key == chosen) Icon(Icons.Rounded.Check, null, tint = Palette.accent)
            }
        }
    }
}

/**
 * Where the daily steps come from: automatically (the strap's count, then the phone's), the strap alone, or Health
 * Connect alone. The one steps reader in the core follows `steps.source`, so every screen shows the same count.
 */
@Composable
private fun StepsFromCard(watch: Boolean) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var chosen by remember { mutableStateOf("automatic") }
    LaunchedEffect(Unit) {
        chosen = withContext(Dispatchers.IO) { CorePrefs.read(context).optString(CorePrefs.STEPS_SOURCE, "automatic") }
            .ifEmpty { "automatic" }
    }
    // No strap, no strap count: that choice is left out while a watch is the active device, as on iOS.
    SettingsCard(title = stringResource(R.string.forge_steps_from),
                 blurb = stringResource(if (watch) R.string.watch_steps_auto_note else R.string.forge_steps_auto_note)) {
        // In one row, as iOS's segmented "Steps from".
        val sources = listOfNotNull("automatic" to stringResource(R.string.forge_steps_auto),
                                    if (watch) null else "strap" to stringResource(R.string.forge_steps_strap),
                                    "phone" to stringResource(R.string.today_source_health_connect))
        ForgeSegmented(sources.map { it.second }, sources.indexOfFirst { it.first == chosen }.coerceAtLeast(0),
                       Modifier.fillMaxWidth().padding(vertical = ForgeMetrics.space1)) { i ->
            val key = sources[i].first
            if (chosen != key) {
                chosen = key
                scope.launch { withContext(Dispatchers.IO) { CorePrefs.setStepsSource(context, key) } }
            }
        }
    }
}

/**
 * The Devices screen under a Forge back bar. "Add device" opens the Forge pairing in place of the page, and every
 * other kind of device the classic wizard, as the More tab does.
 */
@Composable
internal fun DevicesSettingsPage(viewModel: AppViewModel, onBack: () -> Unit, title: String, onStrapHealth: () -> Unit,
                                 onTrainingSensors: () -> Unit) {
    var pairing by remember { mutableStateOf(false) }
    var classicWizard by remember { mutableStateOf(false) }
    if (pairing) {
        BackHandler { pairing = false }
        ForgePairing(viewModel, onClose = { pairing = false }, onOtherDevice = { pairing = false; classicWizard = true })
    } else {
        Hosted(title, onBack) { DevicesScreen(viewModel, onAddDevice = { pairing = true }, onTrainingSensors = onTrainingSensors,
                                               onStrapHealth = onStrapHealth) }
    }
    if (classicWizard) {
        // Heart-rate straps, gym equipment and rings keep the classic wizard; it runs on the same view model.
        Dialog(onDismissRequest = { classicWizard = false }, properties = DialogProperties(usePlatformDefaultWidth = false)) {
            Surface(Modifier.fillMaxSize(), color = Palette.surfaceBase) {
                AddDeviceWizard(viewModel = viewModel, onClose = { classicWizard = false })
            }
        }
    }
}

/** Which device each of today's values comes from, the fused record under a Forge back bar. */
@Composable
internal fun ValuesBySourcePage(viewModel: AppViewModel, onBack: () -> Unit, title: String) {
    Hosted(title, onBack) { FusedRecordRoute(viewModel) }
}
