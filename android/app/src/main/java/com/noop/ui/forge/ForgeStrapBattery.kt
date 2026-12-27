package com.noop.ui.forge

import com.noop.core.ChartFigure
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.spring
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Battery5Bar
import androidx.compose.material.icons.rounded.Bolt
import androidx.compose.material.icons.rounded.Devices
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.noop.R
import com.noop.analytics.BatteryEstimator
import com.noop.ui.AppViewModel
import com.noop.ui.rememberPoseStill
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.util.Locale

/**
 * Fork (DX23876), 2026-11-30: the strap's battery page, as iOS `BatteryDetailView` in the new design. Since the
 * readouts round it leads with what is known: the last level the strap reported, when it was read and how the strap
 * is linked now, from the one status the core resolves (`battery.status`, iOS `StrapBatteryStatusReader`), the same
 * the strap settings' pill and the strap row at the head of Settings show. Disconnected, the page offers the search
 * itself rather than a refresh that cannot run. The Strap tile on Today opens it, as on iOS.
 *
 * Analysis migration required: no. A screen over values the app already reads.
 */
internal object CoreStrapBattery {
    data class Status(
        val active: Boolean, val link: String, val percent: Double?, val readAt: Long?, val isLive: Boolean,
        val charging: Boolean, val tone: String?, val linkText: String, val wristText: String?, val headline: String?,
        val runtime: String?, val summary: String, val pill: String?, val messageTitle: String?,
        val messageDetail: String?, val action: String?, val actionTitle: String?, val actionNote: String?,
        val title: String, val subtitle: String, val accessibility: String,
    )

    private const val TIME = "\u0001"
    private const val DAY = "\u0002"

    fun read(active: Boolean, connected: Boolean, searching: Boolean, livePercent: Double?, liveCharging: Boolean?,
             wrist: Boolean?, stored: Pair<Long, Double>?, hoursLeft: Double?): Status? {
        val args = org.json.JSONObject().put("active", active).put("connected", connected).put("searching", searching)
            .put("now", System.currentTimeMillis() / 1000)
        livePercent?.let { args.put("livePercent", it) }
        liveCharging?.let { args.put("liveCharging", it) }
        wrist?.let { args.put("wrist", it) }
        hoursLeft?.takeIf { it.isFinite() }?.let { args.put("hoursLeft", it) }
        stored?.let { args.put("stored", org.json.JSONObject().put("readAt", it.first).put("percent", it.second)) }
        val o = com.noop.core.SwiftCore.call("battery.status", args.toString())
            ?.let { runCatching { org.json.JSONObject(it) }.getOrNull() } ?: return null
        val readAt = if (o.isNull("readAt") || !o.has("readAt")) null else o.optLong("readAt")
        // The clock time and the day of the reading are this phone's to format.
        fun fill(text: String?): String? {
            if (text == null) return null
            if (readAt == null) return text
            val at = java.time.Instant.ofEpochSecond(readAt).atZone(java.time.ZoneId.systemDefault())
            val time = at.format(java.time.format.DateTimeFormatter.ofLocalizedTime(java.time.format.FormatStyle.SHORT))
            val day = at.format(java.time.format.DateTimeFormatter.ofPattern("d MMM"))
            return text.replace(TIME, time).replace(DAY, day)
        }
        fun org.json.JSONObject.s(k: String) = if (!has(k) || isNull(k)) null else optString(k)
        return Status(
            o.optBoolean("active"), o.optString("link"), if (o.isNull("percent") || !o.has("percent")) null else o.optDouble("percent"),
            readAt, o.optBoolean("isLive"), o.optBoolean("charging"), o.s("tone"), o.optString("linkText"), o.s("wristText"),
            fill(o.s("headline")), o.s("runtime"), fill(o.optString("summary")) ?: "", fill(o.s("pill")), o.s("messageTitle"),
            o.s("messageDetail"), o.s("action"), o.s("actionTitle"), o.s("actionNote"), o.optString("title"),
            o.optString("subtitle"), fill(o.optString("accessibility")) ?: "",
        )
    }
}

/**
 * The one strap battery status for whichever surface asks: the newest stored reading for the active strap, re-read
 * when the link or the level changes, and the live link, resolved by the core against one clock that ticks each
 * [tickSeconds].
 */
@Composable
internal fun rememberStrapBatteryStatus(viewModel: AppViewModel, hoursLeft: Double? = null,
                                        tickSeconds: Long = 60): CoreStrapBattery.Status? {
    val live = rememberLive(viewModel) { it.steady() }
    val activeIsWhoop by viewModel.activeIsWhoop.collectAsState()
    var storedRead by remember { mutableStateOf(false) }
    val stored by produceState<Pair<Long, Double>?>(null, live.connected, activeIsWhoop, live.batteryPct?.let { Math.round(it) }) {
        value = withContext(Dispatchers.IO) {
            runCatching { viewModel.repo.latestBattery(viewModel.activeStrapId)?.let { b -> b.soc?.let { b.ts to it } } }.getOrNull()
        }
        storedRead = true
    }
    val tick by produceState(0L) {
        while (true) { kotlinx.coroutines.delay(tickSeconds * 1000); value += 1 }
    }
    val status by produceState<CoreStrapBattery.Status?>(null, live.connected, live.scanning, live.batteryPct, live.charging,
                                                          live.wristThisLink, activeIsWhoop, stored, storedRead, hoursLeft, tick) {
        // Without the stored reading the core can only say that no level is known, which is not yet a fact.
        if (!storedRead && live.batteryPct == null) return@produceState
        value = withContext(Dispatchers.Default) {
            runCatching {
                CoreStrapBattery.read(activeIsWhoop, live.connected, live.scanning && !live.connected, live.batteryPct,
                                      live.charging, live.wristThisLink, stored, hoursLeft)
            }.getOrNull()
        }
    }
    return status
}

/** The level's band colour, the core's `tone`; grey without a level. */
@Composable
internal fun strapBatteryTint(status: CoreStrapBattery.Status?): Color = when (status?.tone) {
    "critical" -> ForgeTokens.StrandPalette.statusCritical.resolve()
    "warning" -> ForgeTokens.StrandPalette.statusWarning.resolve()
    "positive" -> ForgeTokens.StrandPalette.statusPositive.resolve()
    else -> Forge.colors.textTertiary
}

@Composable
internal fun ForgeStrapBatteryPage(viewModel: AppViewModel, onBack: () -> Unit, onDevices: () -> Unit) {
    val live = rememberLive(viewModel) { it.steady() }
    // As iOS: a fresh reading is asked for when the page opens on a connected strap, and again once it connects.
    LaunchedEffect(live.connected) { if (live.connected) viewModel.getBattery() }
    val samples = rememberBatterySamples(viewModel)
    val hours = rememberStrapHoursLeft(viewModel, samples)
    val status = rememberStrapBatteryStatus(viewModel, hours, tickSeconds = 5)
    val requestScan = com.noop.ui.rememberRequestScan { viewModel.connect() }
    val tint = strapBatteryTint(status)

    SettingsColumn {
        PageTitle(status?.title ?: stringResource(R.string.forge_bat_title), onBack)
        Text(status?.subtitle ?: stringResource(R.string.forge_bat_subtitle), style = Forge.type.subhead,
             color = Forge.sceneInk.secondary)
        // With the core loaded, no status yet means it is still being read.
        val st = status ?: run {
            if (com.noop.core.SwiftCore.available) ForgePageLoading(cards = 1)
            return@SettingsColumn
        }
        ForgeCard(Modifier.fillMaxWidth().clearAndSetSemantics { contentDescription = st.accessibility }) {
            Column(Modifier.fillMaxWidth().padding(vertical = 8.dp), horizontalAlignment = Alignment.CenterHorizontally,
                   verticalArrangement = Arrangement.spacedBy(16.dp)) {
                val pct = st.percent
                if (st.active && pct != null) {
                    BatteryGlyph(pct, st.charging, tint)
                    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        st.headline?.let { Text(it, style = Forge.type.headline, color = Forge.colors.text, textAlign = TextAlign.Center) }
                        st.runtime?.let { Text(it, style = Forge.type.subhead, color = Forge.colors.textSecondary, textAlign = TextAlign.Center) }
                    }
                } else {
                    Icon(Icons.Rounded.Battery5Bar, null, tint = Forge.colors.textTertiary, modifier = Modifier.size(32.dp))
                    st.messageTitle?.let { Text(it, style = Forge.type.headline, color = Forge.colors.text, textAlign = TextAlign.Center) }
                    st.messageDetail?.let { Text(it, style = Forge.type.subhead, color = Forge.colors.textSecondary, textAlign = TextAlign.Center) }
                }
                if (st.active) {
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        ForgeBadgePill(st.linkText, when (st.link) {
                            "connected" -> ForgeBadgeTone.Good
                                                        else -> ForgeBadgeTone.Neutral
                        })
                        st.wristText?.let { ForgeBadgePill(it, ForgeBadgeTone.Neutral) }
                    }
                }
            }
        }
        when (st.action) {
            "refresh" -> BatteryButton(st.actionTitle.orEmpty(), Icons.Rounded.Refresh, primary = true, enabled = true) {
                viewModel.getBattery()
            }
            "searching" -> Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                BatteryButton(st.actionTitle.orEmpty(), Icons.Rounded.Refresh, primary = true, enabled = false) {}
                st.actionNote?.let { Text(it, style = Forge.type.footnote, color = Forge.colors.textSecondary) }
            }
            "search" -> BatteryButton(st.actionTitle.orEmpty(), Icons.Rounded.Refresh, primary = true, enabled = true) {
                requestScan()
            }
        }
        if (st.active && samples.size > 1) BatteryHistory(samples, tint)
        val mv = live.batteryMv
        if (st.link == "connected" && st.active && mv != null) {
            ForgeCard(Modifier.fillMaxWidth()) {
                DetailRow(stringResource(R.string.forge_bat_voltage), String.format(Locale.getDefault(), "%.2f V", mv / 1000.0))
            }
        }
        BatteryButton(stringResource(R.string.forge_bat_devices), Icons.Rounded.Devices, primary = false,
                      enabled = true, onClick = onDevices)
    }
}

/** The persisted charge of the last fourteen days, which the runtime estimate rests on (iOS seeds its live buffer
 *  with the same window, `seedBatteryHistory`). */
@Composable
internal fun rememberBatterySamples(viewModel: AppViewModel): List<Pair<Long, Double>> {
    val live = rememberLive(viewModel) { it.steady() }
    val samples by produceState<List<Pair<Long, Double>>>(emptyList(), live.connected, live.batteryPct) {
        value = withContext(Dispatchers.IO) {
            runCatching {
                val now = System.currentTimeMillis() / 1000
                viewModel.repo.batterySamples(viewModel.activeStrapId, now - 14L * 86_400, now, limit = 2_000)
                    .mapNotNull { s -> s.soc?.let { s.ts to it } }.sortedBy { it.first }
            }.getOrDefault(emptyList())
        }
    }
    return samples
}

/** Hours of charge left from [samples], or null before an estimate can be trusted (#713). */
@Composable
internal fun rememberStrapHoursLeft(viewModel: AppViewModel, samples: List<Pair<Long, Double>>): Double? {
    val live = rememberLive(viewModel) { it.steady() }
    val rated = if (live.whoop5Detected) BatteryEstimator.ratedLifeHoursWhoop5 else BatteryEstimator.ratedLifeHoursWhoop4
    return remember(samples, rated) { BatteryEstimator.estimate(samples, rated)?.hoursRemaining }
}

/** "~9 days left" or "~20 h left"; null while charging or without an estimate. The battery page and the You page
 *  head both say it with this one rule, so the two cannot disagree. */
@Composable
internal fun runtimeLeftText(charging: Boolean, hours: Double?): String? = when {
    charging || hours == null || !hours.isFinite() || hours <= 0 -> null
    hours < 48 -> Math.round(hours).toInt().let { pluralStringResource(R.plurals.forge_bat_hours_left, it, it) }
    else -> Math.round(hours / 24).toInt().let { pluralStringResource(R.plurals.forge_bat_days_left, it, it) }
}

/** A battery drawn as one, filled to the charge in its level colour (iOS `StrapBatteryGlyph`). */
@Composable
private fun BatteryGlyph(pct: Double, charging: Boolean, tint: Color) {
    val fraction = (pct / 100.0).toFloat().coerceIn(0f, 1f)
    val still = rememberPoseStill()
    val shown = remember { Animatable(if (still) 1f else 0f) }
    LaunchedEffect(Unit) { if (!still) shown.animateTo(1f, spring(dampingRatio = 0.85f, stiffness = Spring.StiffnessVeryLow)) }
    val rim = tint.copy(alpha = 0.55f)
    Column(Modifier.padding(top = 8.dp).clearAndSetSemantics { }, horizontalAlignment = Alignment.CenterHorizontally,
           verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            Box(Modifier.width(168.dp).height(76.dp), contentAlignment = Alignment.CenterStart) {
                Canvas(Modifier.fillMaxSize()) {
                    val stroke = 3.dp.toPx()
                    drawRoundRect(rim, topLeft = Offset(stroke / 2, stroke / 2),
                                  size = androidx.compose.ui.geometry.Size(size.width - stroke, size.height - stroke),
                                  cornerRadius = androidx.compose.ui.geometry.CornerRadius(18.dp.toPx()),
                                  style = Stroke(stroke))
                }
                Box(Modifier.fillMaxSize().padding(7.dp), contentAlignment = Alignment.CenterStart) {
                    Box(Modifier.fillMaxHeight().fillMaxWidth((fraction * shown.value).coerceIn(0f, 1f))
                        .clip(RoundedCornerShape(12.dp))
                        .background(Brush.horizontalGradient(listOf(tint.copy(alpha = 0.75f), tint))))
                }
                if (charging) Icon(Icons.Rounded.Bolt, null, tint = Color.White,
                                   modifier = Modifier.align(Alignment.Center).size(32.dp))
            }
            Box(Modifier.width(7.dp).height(26.dp).background(rim, CircleShape))
        }
        Text(stringResource(R.string.forge_ed_pct, Math.round(pct).toInt()), style = Forge.type.title1.copy(fontSize = 40.sp, fontWeight = FontWeight.Bold),
             color = Forge.colors.text)
    }
}

/** The charge over the stored readings as an area in the level colour (iOS `BatteryHistoryCard`). */
@Composable
private fun BatteryHistory(samples: List<Pair<Long, Double>>, tint: Color) {
    val grid = Forge.colors.divider
    val label = Forge.colors.textTertiary
    ForgeCard(Modifier.fillMaxWidth()) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text(stringResource(R.string.forge_bat_history), style = Forge.type.headline, color = Forge.colors.text)
            Row(Modifier.fillMaxWidth().height(140.dp)) {
                Canvas(Modifier.weight(1f).fillMaxHeight()
                           .spokenChart(stringResource(R.string.forge_bat_history), samples.map { it.second }, ChartFigure.Percent)) {
                    val first = samples.first().first.toDouble()
                    val span = (samples.last().first - samples.first().first).coerceAtLeast(1).toDouble()
                    fun point(s: Pair<Long, Double>) = Offset(((s.first - first) / span * size.width).toFloat(),
                                                              (size.height * (1 - s.second / 100.0)).toFloat())
                    listOf(0f, 0.5f, 1f).forEach { y ->
                        drawLine(grid, Offset(0f, size.height * y), Offset(size.width, size.height * y), 1.dp.toPx())
                    }
                    val points = samples.map(::point)
                    val line = smoothPath(points)
                    val area = Path().apply {
                        addPath(line); lineTo(points.last().x, size.height); lineTo(points.first().x, size.height); close()
                    }
                    drawPath(area, Brush.verticalGradient(listOf(tint.copy(alpha = 0.35f), tint.copy(alpha = 0.02f))))
                    drawPath(line, tint, style = Stroke(2.5.dp.toPx(), cap = StrokeCap.Round))
                }
                Column(Modifier.fillMaxHeight().padding(start = 6.dp).clearAndSetSemantics { }, verticalArrangement = Arrangement.SpaceBetween) {
                    listOf(100, 50, 0).forEach { Text(stringResource(R.string.forge_ed_pct, it), style = Forge.type.caption, color = label) }
                }
            }
        }
    }
}

@Composable
private fun DetailRow(label: String, value: String) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Text(label, style = Forge.type.subhead, color = Forge.colors.textSecondary, modifier = Modifier.weight(1f))
        Text(value, style = Forge.type.subhead, color = Forge.colors.text)
    }
}

@Composable
private fun BatteryButton(title: String, icon: androidx.compose.ui.graphics.vector.ImageVector, primary: Boolean,
                          enabled: Boolean, onClick: () -> Unit) {
    val accent = Forge.colors.accent
    val fill = if (primary) (if (enabled) accent else Forge.colors.inset) else Color.Transparent
    val ink = if (primary) (if (enabled) Forge.colors.onAccent else Forge.colors.textTertiary) else accent
    Row(Modifier.fillMaxWidth().heightIn(min = 50.dp).clip(CircleShape).background(fill)
        .then(if (primary) Modifier else Modifier.border(1.5.dp, accent.copy(alpha = 0.5f), CircleShape))
        .clickable(enabled = enabled, role = Role.Button, onClick = onClick).padding(horizontal = 16.dp),
        horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
        Icon(icon, null, tint = ink, modifier = Modifier.size(18.dp))
        Text(title, style = Forge.type.headline, color = ink, modifier = Modifier.padding(start = 8.dp))
    }
}
