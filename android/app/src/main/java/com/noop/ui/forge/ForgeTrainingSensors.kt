package com.noop.ui.forge

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.MoreVert
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.noop.ble.TrainingSensorHub
import com.noop.core.CoreSensors
import com.noop.core.CoreStudio.str
import com.noop.core.StudioText
import com.noop.ui.forge.studio.studioSymbol
import com.noop.ui.rememberRequestScan
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject

/*
 * Fork (DX23876): the sensors beside the strap (iOS `TrainingSensorsView.swift`): add, watch, remove. While this page is
 * open the added ones are connected, so a value that moves here is a value a workout will keep.
 */

@Composable
internal fun TrainingSensorsPage(title: String, onBack: () -> Unit, onTest: () -> Unit) {
    var trainer by androidx.compose.runtime.saveable.rememberSaveable { mutableStateOf<String?>(null) }
    val hub by TrainingSensorHub.state.collectAsState()
    hub.saved.firstOrNull { it.address == trainer }?.let { SmartTrainerPage(it) { trainer = null }; return }
    BackHandler(onBack = onBack)
    val kinds = rememberSensorKinds()
    val search = rememberRequestScan { TrainingSensorHub.search() }
    DisposableEffect(Unit) {
        TrainingSensorHub.need(TrainingSensorHub.Need.PAGE)
        onDispose { TrainingSensorHub.stopSearch(); TrainingSensorHub.done(TrainingSensorHub.Need.PAGE) }
    }
    SettingsColumn {
        PageTitle(title, onBack)
        Text(StudioText.t("What they measure is saved with every workout you start in NOOP."), style = Forge.type.subhead,
             color = Forge.colors.textSecondary)
        SensorRadioNote(hub.radio, asked = hub.searching)
        if (hub.saved.isNotEmpty()) {
            SettingsCard(title = StudioText.t("Your sensors"), blurb = null) {
                hub.saved.forEachIndexed { i, s ->
                    if (i > 0) RowDivider()
                    SavedSensorRow(s, hub.links[s.address], kinds[s.device]) { trainer = s.address }
                }
            }
        }
        SettingsCard(title = StudioText.t("Add a sensor"),
                     blurb = StudioText.t("Wake it up first: turn the pedals, walk a few steps or start the machine.")) {
            // A heart rate strap is paired under Devices, where its heart rate reaches every score.
            for (f in hub.found.filter { it.device != "heartRate" }) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    SensorRow(f.symbol, f.name, f.kind, null, Modifier.weight(1f))
                    val add = StudioText.t("Add %@", f.name)
                    TextButton(onClick = { TrainingSensorHub.add(f) }, Modifier.semantics { contentDescription = add }) {
                        Text(StudioText.t("Add"))
                    }
                }
                RowDivider()
            }
            SearchRow(hub.searching) { if (hub.searching) TrainingSensorHub.stopSearch() else search() }
        }
        HealthMeasuresSetting()
        SettingsCard(title = null, blurb = null) {
            LinkRow(StudioText.t("Test a sensor"), StudioText.t("A short test and a log you can share"), onClick = onTest)
        }
    }
}

@Composable
private fun SavedSensorRow(s: TrainingSensorHub.Saved, link: TrainingSensorHub.Link?, kind: JSONObject?, onTrainer: () -> Unit) {
    var menu by remember { mutableStateOf(false) }
    val state = if (link?.connected == true) link.page?.str("now") ?: StudioText.t("Connected") else StudioText.t("Waiting for the sensor")
    val opens = s.device == "trainer"
    Row(verticalAlignment = Alignment.CenterVertically) {
        SensorRow(kind?.optString("symbol"), s.name, kind?.optString("name").orEmpty(), state,
                  Modifier.weight(1f).then(if (opens) Modifier.clickable(role = Role.Button, onClick = onTrainer) else Modifier), opens)
        Box {
            val more = StudioText.t("More about %@", s.name)
            IconButton(onClick = { menu = true }, Modifier.semantics { contentDescription = more }) {
                Icon(Icons.Rounded.MoreVert, null, tint = Forge.colors.textSecondary)
            }
            DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                DropdownMenuItem(text = { Text(StudioText.t("Remove"), color = ForgeTokens.Color.systemRed.resolve()) },
                                 onClick = { menu = false; TrainingSensorHub.remove(s.address) })
            }
        }
    }
}

/** One sensor in a list: what it is and what it says now. */
@Composable
internal fun SensorRow(symbol: String?, name: String, kind: String, state: String?, modifier: Modifier = Modifier, opens: Boolean = false) {
    Row(modifier.heightIn(min = 48.dp).semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Icon(studioSymbol(symbol), null, tint = Forge.colors.textSecondary, modifier = Modifier.size(24.dp))
        Column(Modifier.weight(1f)) {
            Text(name, style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.text)
            Text(listOfNotNull(kind.takeIf { it != name && it.isNotEmpty() }, state).joinToString(" · "), style = Forge.type.footnote,
                 color = Forge.colors.textSecondary)
        }
        if (opens) Icon(Icons.Rounded.ChevronRight, null, tint = Forge.colors.textTertiary, modifier = Modifier.size(18.dp))
    }
}

@Composable
internal fun SearchRow(searching: Boolean, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(role = Role.Button, onClick = onClick),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        if (searching) CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp, color = Forge.colors.textSecondary)
        Text(if (searching) StudioText.t("Stop searching") else StudioText.t("Search"), style = Forge.type.body, color = Forge.colors.accent)
    }
}

/** Why nothing can be found, when that is Bluetooth itself. The permission is asked for by Search, so it is named after. */
@Composable
internal fun SensorRadioNote(radio: TrainingSensorHub.Radio, asked: Boolean) {
    val text = when (radio) {
        TrainingSensorHub.Radio.ON -> return
        TrainingSensorHub.Radio.OFF -> StudioText.t("Bluetooth is off. Turn it on to use sensors.")
        TrainingSensorHub.Radio.NOT_ALLOWED ->
            if (asked) StudioText.t("NOOP may not use Bluetooth. Allow it in the system settings.") else return
        TrainingSensorHub.Radio.MISSING -> StudioText.t("This device has no Bluetooth for sensors.")
    }
    MarkedNote(text, warning = true)
}

/** Every kind of sensor by its key: name, symbol and test guide from the core. */
@Composable
internal fun rememberSensorKinds(): Map<String, JSONObject> {
    val context = LocalContext.current
    var kinds by remember { mutableStateOf(emptyMap<String, JSONObject>()) }
    LaunchedEffect(Unit) {
        kinds = withContext(Dispatchers.IO) { CoreSensors.devices(context) }.associateBy { it.optString("device") }
    }
    return kinds
}
