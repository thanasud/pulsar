package com.noop.ui.forge

import android.text.format.DateFormat
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Air
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.noop.R
import com.noop.core.StudioText
import com.noop.data.MoodStore
import com.noop.ui.AppViewModel
import com.noop.ui.Sparkline
import com.noop.ui.UnitFormatter
import com.noop.ui.UnitPrefs
import com.noop.ui.logicalDayNow
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.util.Locale

/**
 * Fork (DX23876), 2026-12-23: iOS's `ForgeHealthEverydayTiles`, the daily body and mind measures on the Health tab
 * itself: weight, stress, mood, and breathing as an invitation. Each figure says which day it is from, so a stale value
 * never passes for today's.
 */
@Composable
internal fun ForgeHealthEverydayTiles(viewModel: AppViewModel, onWeight: () -> Unit, onStress: () -> Unit,
                                      onMood: () -> Unit, onBreathe: () -> Unit) {
    val units = UnitPrefs.system(LocalContext.current)
    val strap = viewModel.activeStrapId
    val weight = everydaySeries(viewModel, "weight", "noop-weight", 120)
    val stress = everydaySeries(viewModel, "stress", "my-whoop", 60)
    val mood = everydaySeries(viewModel, MoodStore.MOOD_KEY, MoodStore.MOOD_DEVICE_ID, 60)
    fun read(key: String) = ForgeTabCache.isRead(cacheKey(key, strap))
    Column(Modifier.padding(top = ForgeMetrics.space2), verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
        Text(StudioText.t("Body and mind"), style = Forge.type.headline.copy(fontWeight = FontWeight.Bold),
             color = Forge.sceneInk.text, modifier = Modifier.semantics { heading() })
        Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min), horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
            val tile = Modifier.weight(1f).fillMaxHeight()
            EverydayTile(StudioText.t("Weight"), weight, UnitFormatter.massUnit(units), read("weight"), tile, onWeight) {
                UnitFormatter.massValue(it, units)
            }
            EverydayTile(StudioText.t("Stress"), stress, "/3", read("stress"), tile, onStress) { it }
        }
        Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min), horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
            val tile = Modifier.weight(1f).fillMaxHeight()
            EverydayTile(StudioText.t("Mood"), mood, "/5", read(MoodStore.MOOD_KEY), tile, onMood,
                         empty = StudioText.t("Log it with +")) { it }
            BreatheTile(tile, onBreathe)
        }
    }
}

private fun cacheKey(key: String, strap: String) = "health.everyday.$key.$strap"

/** One measure's days, oldest first; what was read last stays on screen while a refresh reads again. */
@Composable
private fun everydaySeries(viewModel: AppViewModel, key: String, source: String, days: Long): List<Pair<String, Double>> {
    val revision by com.noop.core.CoreShadow.dataRevision.collectAsState()
    val strap = viewModel.activeStrapId
    val points by produceCachedState(cacheKey(key, strap), emptyList<Pair<String, Double>>(), key, revision) {
        withContext(Dispatchers.IO) {
            val today = LocalDate.now()
            runCatching {
                viewModel.repo.resolvedSeries(key, source, today.minusDays(days).toString(), today.toString(),
                                              strapDeviceId = strap).points.map { it.day to it.value }
            }.getOrDefault(emptyList())
        }
    }
    return points
}

/** A measure as iOS's `ForgeMetricTile`: its name, the figure with its unit, a month as a line, the day it is from. */
@Composable
private fun EverydayTile(label: String, points: List<Pair<String, Double>>, unit: String, read: Boolean, modifier: Modifier,
                         onClick: () -> Unit, empty: String? = null, shown: (Double) -> Double) {
    val colors = Forge.colors
    val last = points.lastOrNull()
    ForgeCard(modifier.clickable(role = Role.Button, onClick = onClick), contentPadding = 14.dp) {
        Text(label, style = Forge.type.subhead, color = colors.textSecondary)
        Spacer(Modifier.height(ForgeMetrics.space1))
        if (last == null && !read) {
            val loading = stringResource(R.string.forge_a_loading)
            ForgeLoadingBar(64.dp, 26.dp, Modifier.padding(vertical = 4.dp).semantics { contentDescription = loading })
        } else Text(buildAnnotatedString {
            append(last?.let { String.format(Locale.getDefault(), "%.1f", shown(it.second)) } ?: "–")
            if (last != null) withStyle(Forge.type.footnote.toSpanStyle().copy(color = colors.textSecondary)) { append(" $unit") }
        }, style = Forge.type.heroNumber.copy(fontSize = 22.sp), color = colors.text, maxLines = 1)
        Spacer(Modifier.height(ForgeMetrics.space2))
        val line = points.takeLast(30).map { it.second }
        if (line.size > 1) Sparkline(line, color = forgeTabTint(ForgeTab.Health), area = ForgeDesign.preview,
                                     endDot = ForgeDesign.preview, lineWidth = 1.5.dp)
        val note = last?.let { dayNote(it.first) } ?: empty.takeIf { read }
        if (note != null) Text(note, style = Forge.type.caption, color = colors.textSecondary,
                               modifier = Modifier.padding(top = ForgeMetrics.space1))
    }
}

/** Breathing has no figure to show, so its tile is an invitation with the length of a session. */
@Composable
private fun BreatheTile(modifier: Modifier, onClick: () -> Unit) {
    val colors = Forge.colors
    ForgeCard(modifier.clickable(role = Role.Button, onClick = onClick), contentPadding = 14.dp) {
        Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2), horizontalAlignment = Alignment.Start) {
            Text(StudioText.t("Breathe"), style = Forge.type.subhead, color = colors.textSecondary)
            Icon(Icons.Rounded.Air, contentDescription = null, tint = ForgeTokens.Color.systemTeal.resolve(), modifier = Modifier.size(32.dp))
            Text(StudioText.t("One calm minute"), style = Forge.type.caption, color = colors.textSecondary)
        }
    }
}

/** "Today", "Yesterday" or the date a figure is from. */
@Composable
private fun dayNote(key: String): String {
    val day = runCatching { LocalDate.parse(key) }.getOrNull() ?: return key
    val today = logicalDayNow()
    return when (day) {
        today -> StudioText.t("Today")
        today.minusDays(1) -> StudioText.t("Yesterday")
        else -> {
            val locale = Locale.getDefault()
            day.format(DateTimeFormatter.ofPattern(DateFormat.getBestDateTimePattern(locale, "dMMM"), locale))
        }
    }
}
