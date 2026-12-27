package com.noop.ui.forge

import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.ui.draw.clip
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.runtime.remember
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.WbTwilight
import androidx.compose.material.icons.rounded.CompareArrows
import androidx.compose.material.icons.rounded.ShowChart
import androidx.compose.material.icons.rounded.HourglassBottom
import androidx.compose.material.icons.rounded.Book
import androidx.compose.material.icons.rounded.Lightbulb
import androidx.compose.material.icons.rounded.Air
import androidx.compose.material.icons.rounded.Bolt
import androidx.compose.material.icons.rounded.WaterDrop
import androidx.compose.material.icons.rounded.Science
import androidx.compose.material.icons.rounded.LocalFireDepartment
import androidx.compose.material.icons.rounded.MonitorWeight
import androidx.compose.material.icons.rounded.GraphicEq
import androidx.compose.material.icons.rounded.MonitorHeart
import androidx.compose.material.icons.rounded.Alarm
import androidx.compose.material.icons.rounded.CalendarMonth
import androidx.compose.material.icons.rounded.BarChart
import androidx.compose.material.icons.rounded.FitnessCenter
import androidx.compose.material.icons.rounded.Bedtime
import androidx.compose.material.icons.rounded.DirectionsRun
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.GridView
import androidx.compose.material.icons.rounded.Psychology
import androidx.compose.material.icons.rounded.Accessibility
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.noop.R
import kotlin.math.roundToInt
import com.noop.core.CoreRead
import com.noop.data.DailyMetric
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.time.LocalDate
import java.time.format.TextStyle
import java.util.Locale

/*
 * Fork (DX23876), Forge parity 2026-11: "Your week in rings" and the live readings row of the Health tab in the new
 * design, rebuilt from iOS's `ForgeHealthView`. The focus areas and their pages left with the navigation round of
 * 2026-12-17: the tab's "All in Health" list names everything they held.
 */

/**
 * The last seven days' Charge, Effort and Rest as small nested rings under the name of the page they open, as iOS's
 * `weekInRings`: the week is the near end of Trends, so the card is its door rather than a second list row.
 */
@Composable
internal fun HealthWeekInRings(days: List<DailyMetric>, onOpen: () -> Unit) {
    val context = LocalContext.current
    val colors = Forge.colors
    val week = days.takeLast(7)
    val coreRevision by com.noop.core.CoreShadow.dataRevision.collectAsState()
    // The week's Rest as read last (`ForgeTabCache`), so the rings are whole on a return to the tab.
    val from = week.firstOrNull()?.day
    val rest by produceCachedState("health.weekRest.$from", emptyMap<String, Double>(), coreRevision) {
        if (from == null) emptyMap() else withContext(Dispatchers.IO) {
            CoreRead.open(context)
            CoreRead.series(CoreRead.Metric.Rest, from, week.last().day).associate { it.day to it.value }
        }
    }
    val locale = Locale.getDefault()
    ForgeCard(Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = onOpen)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
            Icon(Icons.Rounded.ShowChart, contentDescription = null, tint = colors.charge, modifier = Modifier.size(28.dp))
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(stringResource(R.string.nav_trends), style = Forge.type.headline, color = colors.text)
                Text(stringResource(R.string.forge_hh_trends_sub), style = Forge.type.caption, color = colors.textSecondary, maxLines = 2)
            }
            Icon(Icons.Rounded.ChevronRight, contentDescription = null, tint = colors.textTertiary, modifier = Modifier.size(18.dp))
        }
        if (week.isNotEmpty()) {
            Spacer(Modifier.height(14.dp))
            Column(Modifier.fillMaxWidth().background(colors.inset, RoundedCornerShape(14.dp)).padding(12.dp)
                       .clearAndSetSemantics { }, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(stringResource(R.string.forge_hh_last7), style = Forge.type.caption.copy(fontWeight = FontWeight.SemiBold),
                     color = colors.textSecondary)
                Row(Modifier.fillMaxWidth()) {
                    week.forEach { d ->
                        Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
                            MiniRings(d.recovery, d.strain, rest[d.day])
                            Spacer(Modifier.height(4.dp))
                            Text(runCatching { LocalDate.parse(d.day).dayOfWeek.getDisplayName(TextStyle.NARROW, locale) }.getOrDefault(""),
                                 style = Forge.type.caption, color = colors.textSecondary, textAlign = TextAlign.Center)
                        }
                    }
                }
            }
        }
    }
}

/**
 * "Live readings" as one slim row at the top of Health, as iOS's `ForgeLiveReadingsRow` (owner 2026-12-12): it shows
 * nothing live and streams nothing itself; the page behind it streams as before.
 */
@Composable
internal fun HealthLiveReadingsRow(onClick: () -> Unit) {
    val colors = Forge.colors
    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp)).background(forgeCardSurface(colors.surface))
            .clickable(role = Role.Button, onClick = onClick).padding(horizontal = 14.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(width = 24.dp, height = 30.dp), contentAlignment = Alignment.Center) {
            Icon(Icons.Rounded.MonitorHeart, contentDescription = null, tint = colors.food, modifier = Modifier.size(17.dp))
        }
        Spacer(Modifier.width(12.dp))
        Text(stringResource(R.string.forge_hh_live_readings), style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold),
             color = colors.text, modifier = Modifier.weight(1f))
        Icon(Icons.Rounded.ChevronRight, contentDescription = null, tint = colors.textSecondary, modifier = Modifier.size(18.dp))
    }
}

/** Charge outside, Effort in the middle, Rest inside, each a share of its own full ring. */
@Composable
private fun MiniRings(charge: Double?, effort: Double?, rest: Double?) {
    val colors = Forge.colors
    Canvas(Modifier.size(34.dp)) {
        val w = 3.dp.toPx()
        listOf(charge to colors.charge, effort to colors.effort, rest to colors.rest).forEachIndexed { i, (v, c) ->
            val inset = w / 2 + i * (w + 1.dp.toPx())
            val arc = Size(size.width - inset * 2, size.height - inset * 2)
            drawArc(c.copy(alpha = 0.18f), 0f, 360f, false, Offset(inset, inset), arc, style = Stroke(w))
            val f = ((v ?: 0.0) / 100).coerceIn(0.0, 1.0).toFloat()
            if (f > 0f) drawArc(c, -90f, 360f * f, false, Offset(inset, inset), arc, style = Stroke(w, cap = StrokeCap.Round))
        }
    }
}

/** Catalog measures (`MetricCatalog` keys) whose vital page (`VitalDetailScreen`) exists, to that page's key. */
internal val CATALOG_VITAL_PAGES = mapOf("hrv" to "hrv", "rhr" to "rhr", "resp_rate" to "resp", "skin_temp" to "skin",
    "spo2" to "spo2", "vo2max_est" to "vo2max_est", "steps" to "steps_est", "fitness_age" to "fitness_age",
    "vitality" to "vitality", "recovery" to "recovery", "strain" to "strain", "sleep_performance" to "rest",
    "active_kcal" to "active_kcal")

/** The Health tab tile (`VitalTilePrefs` keys) that shows a focus page's measure key. */
private val VITAL_TILE_FOR_MEASURE = mapOf("hrv" to "hrv", "rhr" to "rhr", "spo2" to "spo2", "resp_rate" to "resp", "skin_temp" to "skin")
