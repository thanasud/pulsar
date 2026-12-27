package com.noop.ui.forge

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.OpenInNew
import androidx.compose.material.icons.rounded.BackHand
import androidx.compose.material.icons.rounded.Battery5Bar
import androidx.compose.material.icons.rounded.Bluetooth
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Error
import androidx.compose.material.icons.rounded.Info
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Schedule
import androidx.compose.material.icons.rounded.Sensors
import androidx.compose.material.icons.rounded.Warning
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.noop.BuildConfig
import com.noop.core.StudioText
import com.noop.ui.AppViewModel
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

/*
 * Fork (DX23876): Strap Health (iOS `StrapHealthView`): how the strap is doing, in one sentence and with at most one
 * thing to do, then last night as a strip and a line for skin contact, clock, battery and connection. The judgement and
 * every word are the core's (`strap.health`); this only draws them.
 *
 * Analysis migration required: no.
 */

/** The core's `StrapHealthPage`. */
internal data class StrapHealthPage(
    val tone: String, val headline: String, val detail: String, val step: Step?, val radio: String?, val night: Night?, val rows: List<Row>,
) {
    data class Step(val label: String, val action: String)
    data class Row(val id: String, val title: String, val value: String, val detail: String?, val tone: String)
    data class Part(val state: String, val share: Float)
    data class Key(val state: String, val label: String)
    data class Night(val title: String, val from: String, val to: String, val parts: List<Part>, val keys: List<Key>, val spoken: String)

    companion object {
        private fun JSONObject.text(k: String) = if (!has(k) || isNull(k)) null else optString(k)
        private fun <T> JSONArray?.rows(read: (JSONObject) -> T): List<T> =
            this?.let { a -> (0 until a.length()).map { read(a.getJSONObject(it)) } } ?: emptyList()

        fun parse(json: String?): StrapHealthPage? {
            if (json == null || json == "null") return null
            return runCatching {
                val o = JSONObject(json)
                StrapHealthPage(
                    tone = o.getString("tone"), headline = o.getString("headline"), detail = o.getString("detail"),
                    step = o.optJSONObject("step")?.let { Step(it.getString("label"), it.getString("action")) },
                    radio = o.text("radio"),
                    night = o.optJSONObject("night")?.let { n ->
                        Night(n.getString("title"), n.getString("from"), n.getString("to"),
                              n.optJSONArray("parts").rows { Part(it.getString("state"), it.getDouble("share").toFloat()) },
                              n.optJSONArray("keys").rows { Key(it.getString("state"), it.getString("label")) }, n.getString("spoken"))
                    },
                    rows = o.optJSONArray("rows").rows {
                        Row(it.getString("id"), it.getString("title"), it.getString("value"), it.text("detail"), it.getString("tone"))
                    },
                )
            }.getOrNull()
        }
    }
}

/** The page's reading, taken again every minute and whenever the link, Bluetooth or the battery changes. */
@Composable
private fun rememberStrapHealth(viewModel: AppViewModel): StrapHealthPage? {
    val context = LocalContext.current
    val live = rememberLive(viewModel) { it.steady() }
    val activeIsWhoop by viewModel.activeIsWhoop.collectAsState()
    val radio = com.noop.ui.rememberStrapRadio()
    val page by produceState<StrapHealthPage?>(null, live.connected, live.scanning, live.batteryPct, live.charging, live.wristThisLink,
                                               activeIsWhoop, radio) {
        while (true) {
            withContext(Dispatchers.IO) {
                runCatching {
                    com.noop.core.CoreRead.open(context)
                    val args = runCatching { JSONObject(viewModel.ble.strapLinkFactsJson()) }.getOrDefault(JSONObject())
                    val alarm = com.noop.core.CoreRhythm.notificationArgs(context)
                    for (key in listOf("alarmWakeMinute", "sleepNeedMinutes")) alarm.opt(key)?.let { args.put(key, it) }
                    args.put("nowSec", System.currentTimeMillis() / 1000).put("active", activeIsWhoop)
                        .put("searching", live.scanning && !live.connected).put("demo", BuildConfig.ENABLE_DEMO)
                        .put("demoKind", ForgeDemoStart.strapKind)
                        .put("host", if (android.os.Build.VERSION.SDK_INT < 31) "androidLocation" else "android")
                    live.batteryPct?.let { args.put("livePercent", it) }
                    live.charging?.let { args.put("liveCharging", it) }
                    live.wristThisLink?.let { args.put("wrist", it) }
                    viewModel.repo.latestBattery(viewModel.activeStrapId)?.let { b ->
                        b.soc?.let { args.put("stored", JSONObject().put("readAt", b.ts).put("percent", it)) }
                    }
                    StrapHealthPage.parse(com.noop.core.SwiftCore.call("strap.health", args.toString()))
                }.getOrNull()
            }?.let { value = it }
            delay(60_000)
        }
    }
    return page
}

@Composable
internal fun StrapHealthSettingsPage(viewModel: AppViewModel, title: String, onBack: () -> Unit, onDevices: () -> Unit) {
    BackHandler(onBack = onBack)
    val page = rememberStrapHealth(viewModel)
    val connect = com.noop.ui.rememberRequestScan { viewModel.connect() }
    SettingsColumn {
        PageTitle(title, onBack)
        Text(StudioText.t("What your strap reports about itself."), style = Forge.type.subhead, color = Forge.sceneInk.secondary)
        if (page == null) {
            if (com.noop.core.SwiftCore.available) ForgePageLoading(cards = 3)
        } else {
            Verdict(page, connect, onDevices)
            page.night?.let { NightCard(it) }
            if (page.rows.isNotEmpty()) {
                SettingsCard(title = null, blurb = null) {
                    page.rows.forEachIndexed { i, row ->
                        if (i > 0) RowDivider()
                        HealthRow(row)
                    }
                }
            }
        }
    }
}

@Composable
private fun Verdict(page: StrapHealthPage, connect: () -> Unit, onDevices: () -> Unit) {
    val uriHandler = LocalUriHandler.current
    val fixBluetooth = com.noop.ui.rememberStrapRadioFix(when (page.radio) {
        "off" -> com.noop.ble.StrapRadio.OFF
        "notAllowed" -> com.noop.ble.StrapRadio.NOT_ALLOWED
        else -> com.noop.ble.StrapRadio.UNKNOWN
    })
    ForgeCard(Modifier.fillMaxWidth()) {
        Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
            Row(horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
                Icon(toneIcon(page.tone), null, tint = toneColour(page.tone), modifier = Modifier.size(24.dp))
                Text(page.headline, style = Forge.type.title2.copy(fontWeight = FontWeight.Bold), color = Forge.colors.text,
                     modifier = Modifier.weight(1f).semantics { heading() })
            }
            Text(page.detail, style = Forge.type.body, color = Forge.colors.textSecondary)
            page.step?.let { step ->
                when (step.action) {
                    "connect" -> PillButton(Icons.Rounded.Refresh, step.label, onClick = connect)
                    "devices" -> PillButton(Icons.Rounded.Sensors, step.label, onClick = onDevices)
                    "bluetooth" -> PillButton(Icons.Rounded.Bluetooth, step.label, onClick = fixBluetooth)
                    "firmwareHelp" -> PillButton(Icons.AutoMirrored.Rounded.OpenInNew, step.label) { uriHandler.openUri(STRAP_ACCESS_HELP_URL) }
                }
            }
        }
    }
}

/** Last night from left to right: what the strap recorded, and where it did not. */
@Composable
private fun NightCard(night: StrapHealthPage.Night) {
    ForgeCard(Modifier.fillMaxWidth().clearAndSetSemantics { contentDescription = night.spoken }) {
        Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
            Text(night.title, style = Forge.type.headline, color = Forge.colors.text)
            Row(Modifier.fillMaxWidth().height(28.dp).clip(RoundedCornerShape(8.dp))) {
                night.parts.filter { it.share > 0f }.forEach { part ->
                    Box(Modifier.weight(part.share).fillMaxHeight().background(stateColour(part.state)))
                }
            }
            Row {
                Text(night.from, style = Forge.type.footnote, color = Forge.colors.textSecondary)
                Spacer(Modifier.weight(1f))
                Text(night.to, style = Forge.type.footnote, color = Forge.colors.textSecondary)
            }
            Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
                night.keys.forEach { key ->
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
                        Box(Modifier.size(12.dp).clip(RoundedCornerShape(3.dp)).background(stateColour(key.state)))
                        Text(key.label, style = Forge.type.subhead, color = Forge.colors.textSecondary)
                    }
                }
            }
        }
    }
}

@Composable
private fun HealthRow(row: StrapHealthPage.Row) {
    val icon = when (row.id) {
        "contact" -> Icons.Rounded.BackHand
        "clock" -> Icons.Rounded.Schedule
        "battery" -> Icons.Rounded.Battery5Bar
        else -> Icons.Rounded.Sensors
    }
    // The colour only marks what needs a look; the word says it, so it is never colour alone.
    val value = if (row.tone == "attention" || row.tone == "problem") toneColour(row.tone) else Forge.colors.text
    val strong = Forge.type.body.copy(fontWeight = FontWeight.SemiBold)
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).padding(vertical = ForgeMetrics.space2)
            .semantics(mergeDescendants = true) {},
        horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
        Icon(icon, null, tint = Forge.colors.textSecondary, modifier = Modifier.size(24.dp))
        Column(Modifier.weight(1f)) {
            Row(horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
                Text(row.title, style = strong, color = Forge.colors.text, modifier = Modifier.weight(1f))
                Text(row.value, style = strong, color = value, textAlign = TextAlign.End)
            }
            row.detail?.let { Text(it, style = Forge.type.footnote, color = Forge.colors.textSecondary) }
        }
    }
}

private fun toneIcon(tone: String): ImageVector = when (tone) {
    "good" -> Icons.Rounded.CheckCircle
    "attention" -> Icons.Rounded.Error
    "problem" -> Icons.Rounded.Warning
    else -> Icons.Rounded.Info
}

@Composable
private fun toneColour(tone: String): Color = when (tone) {
    "good" -> ForgeTokens.StrandPalette.statusPositive.resolve()
    "attention" -> ForgeTokens.StrandPalette.statusWarningForeground.resolve()
    "problem" -> ForgeTokens.StrandPalette.statusCritical.resolve()
    else -> Forge.colors.textSecondary
}

@Composable
private fun stateColour(state: String): Color = when (state) {
    "pulse" -> ForgeTokens.StrandPalette.statusPositive.resolve()
    "noPulse" -> ForgeTokens.StrandPalette.statusWarning.resolve()
    "offWrist" -> Forge.colors.textTertiary
    "empty" -> ForgeTokens.StrandPalette.statusCritical.resolve()
    else -> Forge.colors.inset
}
