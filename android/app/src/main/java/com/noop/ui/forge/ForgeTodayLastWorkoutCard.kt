package com.noop.ui.forge

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.DirectionsRun
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.noop.R
import com.noop.core.StudioText
import com.noop.data.WorkoutRow
import com.noop.ui.Palette
import com.noop.ui.parseZonePercents
import com.noop.ui.sportIcon
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit
import java.util.Locale
import kotlin.math.roundToInt

/**
 * The wide latest-workout card, as iOS's `ForgeLastWorkoutCard`: how long it was as the one figure, its Effort at the
 * right, the sport's symbol with the session's name, when it was, and where the pulse was in the zone bar. The newest
 * session of the last 60 days; before any, one line saying where workouts come from.
 */
@Composable
internal fun LatestWorkoutCard(workouts: List<WorkoutRow>, read: Boolean, onOpen: (WorkoutRow?) -> Unit) {
    val colors = Forge.colors
    val now = System.currentTimeMillis() / 1000
    val row = workouts.filter { it.endTs >= now - 60 * 86_400 }.maxByOrNull { it.endTs }
    val effortFormat = rememberEffortFormat()
    ForgeCard(Modifier.fillMaxWidth().clickable(role = Role.Button) { onOpen(row) }) {
        ForgeTileHeader(stringResource(R.string.forge_lw_title), Icons.Rounded.DirectionsRun, colors.effort)
        Spacer(Modifier.height(ForgeMetrics.space3))
        if (row == null) {
            if (read) ForgeTileEmpty(null, stringResource(R.string.forge_lw_none), colors.effort)
            else ForgeLinesLoading()
            return@ForgeCard
        }
        val start = Instant.ofEpochSecond(row.startTs).atZone(ZoneId.systemDefault())
        val minutes = (row.durationS ?: (row.endTs - row.startTs).coerceAtLeast(0).toDouble()) / 60
        Row {
            Text(sessionLength(minutes), style = Forge.type.title1.copy(fontSize = 28.sp, fontWeight = FontWeight.Normal),
                 color = colors.text, modifier = Modifier.weight(1f).alignByBaseline())
            row.strain?.let { e ->
                Text(stringResource(R.string.forge_effort), style = Forge.type.caption, color = colors.textSecondary,
                     modifier = Modifier.alignByBaseline())
                Spacer(Modifier.width(ForgeMetrics.space1))
                Text(effortFormat(e), style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = colors.text,
                     modifier = Modifier.alignByBaseline())
            }
        }
        Spacer(Modifier.height(ForgeMetrics.space1))
        Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(sportIcon(row.sport), contentDescription = null, tint = forgeSportTint(row.sport), modifier = Modifier.size(18.dp))
            Spacer(Modifier.width(6.dp))
            Text(rememberSessionName(row), style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = colors.text,
                 maxLines = 2)
        }
        Text(workoutDay(start.toLocalDate()) + " " + start.format(rememberClockFormatter()), style = Forge.type.caption,
             color = colors.textSecondary)
        parseZonePercents(row.zonesJSON)?.let { zones ->
            Spacer(Modifier.height(ForgeMetrics.space3))
            ForgeZoneBar(zones, minutes)
        }
    }
}

/** "56 min", "1 h 12 min": the length with its units, so it never reads as a time of day. */
private fun sessionLength(minutes: Double): String {
    val total = minutes.roundToInt()
    return when {
        total < 60 -> StudioText.t("%lld min", total)
        total % 60 == 0 -> StudioText.t("%lld h", total / 60)
        else -> StudioText.t("%lld h %lld min", total / 60, total % 60)
    }
}

/** "Today", "Yesterday", the weekday within a week, then the date (iOS `workoutDayText`). */
private fun workoutDay(day: LocalDate): String {
    val today = LocalDate.now()
    val locale = Locale.getDefault()
    return when (val ago = ChronoUnit.DAYS.between(day, today)) {
        0L -> StudioText.t("Today")
        1L -> StudioText.t("Yesterday")
        else -> day.format(DateTimeFormatter.ofPattern(
            if (ago in 2..6) "EEE" else android.text.format.DateFormat.getBestDateTimePattern(locale, "dMMM"), locale))
    }
}

/**
 * Heart-rate zones of a session as one bar over the full width, from the zone shares the session stored, and the zone it
 * stayed in longest in words (iOS `ForgeZoneBar`). The other zones are on the workout's page and read out here.
 */
@Composable
internal fun ForgeZoneBar(percents: List<Double>, minutes: Double) {
    val colors = Forge.colors
    // A zone the session never reached has no part.
    val parts = percents.mapIndexed { i, share -> (i + 1) to share }.filter { it.second > 0 }
    val longest = parts.maxByOrNull { it.second } ?: return
    // Shares are of the whole session, so time under the first zone stays out.
    fun time(share: Double) = (minutes * share / 100).roundToInt()
    val spoken = StudioText.t("Heart rate zones") + ": " + parts.joinToString(", ") { (zone, share) ->
        zoneWord(zone) + " " + StudioText.t("%lld min", time(share))
    }
    Column(Modifier.fillMaxWidth().clearAndSetSemantics { contentDescription = spoken },
           verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(Modifier.fillMaxWidth().height(7.dp), horizontalArrangement = Arrangement.spacedBy(3.dp)) {
            val all = parts.sumOf { it.second }
            parts.forEach { (zone, share) ->
                // A sliver keeps a visible width.
                Box(Modifier.weight((share / all).toFloat().coerceAtLeast(0.013f)).height(7.dp)
                        .background(Palette.hrZoneColor(zone), CircleShape))
            }
        }
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(7.dp).background(Palette.hrZoneColor(longest.first), CircleShape))
            Spacer(Modifier.width(6.dp))
            Text(StudioText.t("Longest zone: %@, %lld min", zoneWord(longest.first), time(longest.second)),
                 style = Forge.type.caption, color = colors.textSecondary)
        }
    }
}

/** A zone's name, as iOS's `LiveHeartRateStyle.zoneName`. */
internal fun zoneWord(zone: Int): String = StudioText.t(when (zone) {
    1 -> "Recovery"
    2 -> "Fat burn"
    3 -> "Aerobic"
    4 -> "Threshold"
    else -> "Maximum"
})
