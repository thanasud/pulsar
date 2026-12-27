package com.noop.ui.forge

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.noop.ble.TrainingSensorHub
import com.noop.core.CoreStudio.objects
import com.noop.core.CoreStudio.str
import com.noop.core.CoreStudio.strings
import com.noop.core.StudioText
import com.noop.ui.forge.studio.SessionCapsuleButton
import com.noop.ui.rememberRequestScan
import org.json.JSONObject

/*
 * Fork (DX23876), Test Centre: tries one sensor, says what NOOP reads from it and makes a log to share (iOS
 * `SensorTestView.swift`). It only listens. The log holds what the sensor sent and the codes of failed steps, not its
 * name or address.
 */

private data class Chosen(val address: String, val name: String)

@Composable
internal fun SensorTestPage(title: String, onBack: () -> Unit) {
    BackHandler(onBack = onBack)
    val hub by TrainingSensorHub.state.collectAsState()
    val kinds = rememberSensorKinds()
    var device by remember { mutableStateOf("powerMeter") }
    var chosen by remember { mutableStateOf<Chosen?>(null) }
    val search = rememberRequestScan { TrainingSensorHub.search() }
    DisposableEffect(Unit) {
        TrainingSensorHub.need(TrainingSensorHub.Need.TEST)
        onDispose { TrainingSensorHub.stopSearch(); TrainingSensorHub.endTest(); TrainingSensorHub.done(TrainingSensorHub.Need.TEST) }
    }
    SettingsColumn {
        PageTitle(title, onBack)
        Text(StudioText.t("New, please test. No one has tried these sensors with NOOP yet, so your result helps."),
             style = Forge.type.subhead, color = Forge.colors.textSecondary)
        SensorRadioNote(hub.radio, asked = hub.searching)
        SettingsCard(title = null, blurb = null) {
            KindRow(kinds, device) { picked ->
                device = picked
                chosen?.let { TrainingSensorHub.test(it.address, it.name, picked) }
            }
        }
        SettingsCard(title = StudioText.t("How to test"), blurb = null) {
            kinds[device]?.optJSONArray("guide").strings().forEachIndexed { i, step ->
                val number = "${i + 1}."
                Row(Modifier.heightIn(min = 32.dp).semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text(number, style = Forge.type.subhead, color = Forge.colors.textTertiary)
                    Text(step, style = Forge.type.subhead, color = Forge.colors.text)
                }
            }
        }
        val picked = chosen
        if (picked == null) {
            SettingsCard(title = StudioText.t("Choose the sensor"), blurb = null) {
                fun take(address: String, name: String) {
                    TrainingSensorHub.stopSearch()
                    chosen = Chosen(address, name)
                    TrainingSensorHub.test(address, name, device)
                }
                // The added ones too: a search does not list them.
                for (s in hub.saved) {
                    SensorRow(kinds[s.device]?.optString("symbol"), s.name, kinds[s.device]?.optString("name").orEmpty(), null,
                              Modifier.clickable(role = Role.Button) { take(s.address, s.name) }, opens = true)
                    RowDivider()
                }
                for (f in hub.found) {
                    SensorRow(f.symbol, f.name, f.kind, null, Modifier.clickable(role = Role.Button) { take(f.address, f.name) }, opens = true)
                    RowDivider()
                }
                SearchRow(hub.searching) { if (hub.searching) TrainingSensorHub.stopSearch() else search() }
            }
        } else {
            hub.links[picked.address]?.page?.let { SensorResult(it) }
            TextButton(onClick = { TrainingSensorHub.endTest(); chosen = null }, Modifier.heightIn(min = 48.dp)) {
                Text(StudioText.t("Test another sensor"))
            }
        }
    }
}

@Composable
private fun KindRow(kinds: Map<String, JSONObject>, device: String, onPick: (String) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(role = Role.DropdownList) { open = true },
        verticalAlignment = Alignment.CenterVertically) {
        Text(StudioText.t("What do you want to test?"), Modifier.weight(1f), style = Forge.type.body, color = Forge.colors.text)
        Box {
            Text(kinds[device]?.optString("name").orEmpty(), style = Forge.type.body, color = Forge.colors.accent)
            DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
                for ((key, kind) in kinds) {
                    DropdownMenuItem(text = { Text(kind.optString("name")) }, onClick = { open = false; onPick(key) })
                }
            }
        }
    }
}

@Composable
private fun SensorResult(check: JSONObject) {
    val context = LocalContext.current
    ForgeCard(Modifier.fillMaxWidth()) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(check.optString("result"), Modifier.semantics { heading() }, style = Forge.type.headline, color = Forge.colors.text)
            check.str("detail")?.let { Text(it, style = Forge.type.subhead, color = Forge.colors.textSecondary) }
            SensorFactGrid(check.optJSONArray("facts").objects())
            for (problem in check.optJSONArray("problems").strings()) {
                Text(problem, style = Forge.type.footnote, color = Forge.colors.textSecondary)
            }
            SessionCapsuleButton(StudioText.t("Share the log"), prominent = true, minHeight = 48.dp) {
                shareText(context, check.optString("report"))
            }
            Text(StudioText.t("It holds what the sensor sent, not its name and nothing about you."), style = Forge.type.footnote,
                 color = Forge.colors.textTertiary)
        }
    }
}

/** The system's share sheet with a text; nothing leaves the phone before the wearer picks where. */
internal fun shareText(context: android.content.Context, text: String) {
    val send = android.content.Intent(android.content.Intent.ACTION_SEND).apply {
        type = "text/plain"
        putExtra(android.content.Intent.EXTRA_TEXT, text)
    }
    context.startActivity(android.content.Intent.createChooser(send, null))
}
