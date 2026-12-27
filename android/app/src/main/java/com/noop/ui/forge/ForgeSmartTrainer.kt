package com.noop.ui.forge

import android.os.SystemClock
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Remove
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.noop.ble.SmartTrainerLink
import com.noop.ble.TrainingSensorHub
import com.noop.core.CoreStudio.int
import com.noop.core.CoreStudio.str
import com.noop.core.StudioText
import com.noop.ui.forge.studio.SessionCapsuleButton
import kotlinx.coroutines.delay
import org.json.JSONObject

/*
 * Fork (DX23876): holds a power on a smart trainer (iOS `SmartTrainerView.swift`). NOOP writes to the machine only after
 * Start, and Stop is always on the page while it does. Leaving the page or the app ends the control; `SmartTrainerLink`
 * sees to that, not this page. Nobody has tried this with a trainer yet: "New, please test".
 */

@Composable
internal fun SmartTrainerPage(sensor: TrainingSensorHub.Saved, onBack: () -> Unit) {
    BackHandler(onBack = onBack)
    val context = LocalContext.current
    val view = LocalView.current
    val hub by TrainingSensorHub.state.collectAsState()
    val control by SmartTrainerLink.page.collectAsState()
    val log by SmartTrainerLink.log.collectAsState()
    var watts by rememberSaveable { mutableIntStateOf(100) }
    // When plus or minus was last pressed, 0 before the first time.
    var pressedAt by remember { mutableLongStateOf(0) }
    DisposableEffect(sensor.address) {
        SmartTrainerLink.open(sensor.address)
        onDispose { SmartTrainerLink.close(sensor.address) }
    }
    val p = control ?: JSONObject()
    val active = p.optBoolean("active")
    val canStart = p.str("startBlocker") == null && control != null
    val range = p.optJSONObject("range")
    fun inRange(w: Int): Int = range?.let { w.coerceIn(it.optInt("minimum"), it.optInt("highest")) } ?: maxOf(0, w)
    LaunchedEffect(range?.toString()) { watts = if (pressedAt == 0L && range != null) range.optInt("start") else inRange(watts) }
    // Quick presses add up on this page's own number; once they pause it shows what the trainer was told.
    val held = if (active) p.int("targetWatts") else null
    LaunchedEffect(held, pressedAt) {
        held?.let { delay(maxOf(0L, pressedAt + 700 - SystemClock.elapsedRealtime())); watts = it }
    }
    // The screen stays on while a trainer is held, so that Stop stays one tap away.
    DisposableEffect(active) { view.keepScreenOn = active; onDispose { view.keepScreenOn = false } }

    Box(Modifier.fillMaxSize()) {
        SettingsColumn {
            PageTitle(StudioText.t("Smart trainer"), onBack)
            Text(StudioText.t("New, please test. No one has tried this with a real trainer yet. Start low and stay ready to stop."),
                 style = Forge.type.subhead, color = Forge.colors.textSecondary)
            SensorRadioNote(hub.radio, asked = true)
            TrainerStatus(sensor, p.optJSONObject("words") ?: JSONObject(), hub.links[sensor.address]?.page)
            if (canStart || active) {
                TrainerPower(watts, range) { by ->
                    pressedAt = SystemClock.elapsedRealtime()
                    watts = inRange(watts + by)
                    if (active) SmartTrainerLink.setTarget(watts)
                }
            }
            log?.takeIf { it.isNotBlank() && !active }?.let { text ->
                TextButton(onClick = { shareText(context, text) }, Modifier.heightIn(min = 48.dp)) { Text(StudioText.t("Share the log")) }
            }
            // Room for the bar below.
            Box(Modifier.heightIn(min = 96.dp))
        }
        if (canStart || active) TrainerBar(p.optString("phase"), active, watts, Modifier.align(Alignment.BottomCenter))
    }
}

@Composable
private fun TrainerStatus(sensor: TrainingSensorHub.Saved, words: JSONObject, page: JSONObject?) {
    ForgeCard(Modifier.fillMaxWidth()) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(sensor.name, style = Forge.type.footnote, color = Forge.colors.textSecondary)
            Text(words.optString("phase"), style = Forge.type.title1.copy(fontWeight = FontWeight.Bold), color = Forge.colors.text)
            for (line in listOf("startRefusal", "blocker", "refusal", "ended").mapNotNull { words.str(it) }.distinct()) {
                Text(line, style = Forge.type.subhead, color = Forge.colors.textSecondary)
            }
            val facts = page?.optJSONArray("facts")
            val power = (0 until (facts?.length() ?: 0)).mapNotNull { facts?.optJSONObject(it)?.str("value") }.firstOrNull { it.endsWith(" W") }
            power?.let { Text(StudioText.t("You: %@", it), style = Forge.type.subhead, color = Forge.colors.text) }
        }
    }
}

/** In steps of ten, or of what the trainer knows; each press sent once: a slider would send a stream of loads to the machine. */
@Composable
private fun TrainerPower(shown: Int, range: JSONObject?, onStep: (Int) -> Unit) {
    val press = range?.optInt("press")?.takeIf { it > 0 } ?: 10
    ForgeCard(Modifier.fillMaxWidth()) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(StudioText.t("Power to hold"), style = Forge.type.headline, color = Forge.colors.text)
            Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween, Alignment.CenterVertically) {
                WattStep(Icons.Rounded.Remove, StudioText.t("%lld W less", press)) { onStep(-press) }
                Text(StudioText.t("%lld W", shown), style = Forge.type.heroNumber.copy(fontSize = 40.sp, fontWeight = FontWeight.Bold), color = Forge.colors.text)
                WattStep(Icons.Rounded.Add, StudioText.t("%lld W more", press)) { onStep(press) }
            }
            range?.let {
                Text(StudioText.t("This trainer holds %lld to %lld W.", it.optInt("minimum"), it.optInt("maximum")),
                     style = Forge.type.footnote, color = Forge.colors.textTertiary)
            }
        }
    }
}

@Composable
private fun WattStep(icon: ImageVector, label: String, onClick: () -> Unit) {
    Box(Modifier.size(56.dp).clip(CircleShape).background(Forge.colors.inset).clickable(role = Role.Button, onClick = onClick)
            .semantics { contentDescription = label }, contentAlignment = Alignment.Center) {
        Icon(icon, null, tint = Forge.colors.text)
    }
}

/** Outside the scrolling part, so Stop is in reach wherever the page stands. */
@Composable
private fun TrainerBar(phase: String, active: Boolean, watts: Int, modifier: Modifier) {
    Row(modifier.fillMaxWidth().background(Forge.colors.surface).navigationBarsPadding().padding(16.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        if (active) {
            if (phase == "paused") SessionCapsuleButton(StudioText.t("Resume"), prominent = false, minHeight = 56.dp) { SmartTrainerLink.resume() }
            else SessionCapsuleButton(StudioText.t("Pause"), prominent = false, minHeight = 56.dp, enabled = phase == "holding") { SmartTrainerLink.pause() }
            Box(Modifier.weight(1f).heightIn(min = 56.dp).clip(CircleShape).background(ForgeTokens.StrandPalette.statusCritical.resolve())
                    .clickable(role = Role.Button) { SmartTrainerLink.stop() }, contentAlignment = Alignment.Center) {
                Text(StudioText.t("Stop"), style = Forge.type.headline, color = Forge.colors.onDark)
            }
        } else {
            SessionCapsuleButton(StudioText.t("Start at %lld W", watts), prominent = true, minHeight = 56.dp, modifier = Modifier.weight(1f)) {
                SmartTrainerLink.start(watts, SystemClock.elapsedRealtime() / 1000.0)
            }
        }
    }
}
