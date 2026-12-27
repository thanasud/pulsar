package com.noop.ui.forge

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Bedtime
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.noop.R
import com.noop.core.CoreRead
import androidx.compose.foundation.Canvas
import androidx.compose.material.icons.rounded.KingBed
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.style.TextAlign
import com.noop.core.CoreForgeDisplay
import com.noop.core.CoreSleepGlance
import com.noop.core.StudioText
import com.noop.data.DailyMetric
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * Fork (DX23876), Forge parity 2026-11: Today's "Last night" card in the new design, as iOS's `ForgeLastNightWidget`:
 * the newest night of the last three days, its hours asleep large with small units, how they compare with the usual, the
 * night as a staircase of its stages between bedtime and wake, and what each stage came to. Tapping opens the Sleep tab.
 *
 * [days] are the day rows the Sleep page reads its usual from (`NightSummaryFacts`), so the card and the page it opens
 * compare the night with one and the same figure.
 */
@Composable
internal fun TodayLastNightForge(days: List<DailyMetric>, onOpen: () -> Unit, compact: TileSize? = null) {
    val colors = Forge.colors
    val nightKey = lastNightKey()
    val night = rememberLastNight(nightKey)
    val m = night?.minutes.orEmpty()
    val deep = m["deep"] ?: 0.0
    val light = m["light"] ?: 0.0
    val rem = m["rem"] ?: 0.0
    val awake = m["wake"] ?: 0.0
    val asleep = Math.round(deep + light + rem).toInt()
    val againstUsual = rememberSleepGlance(night, days)?.line
    if (compact != null) {
        // Shrunk to its one leading figure, as iOS's `ForgeLastNightWidget(compact:)`: the hours, and over
        // two columns the span of the night and the comparison under them.
        ForgeCardTile(Icons.Rounded.Bedtime, stringResource(R.string.forge_w_last_night),
                      if (asleep > 0) "${asleep / 60}:${"%02d".format(asleep % 60)}" else null, "h",
                      if (compact == TileSize.Medium && night != null)
                          listOfNotNull("${clockOf(night.startTs)} – ${clockOf(night.endTs)}", againstUsual).joinToString(" · ")
                      else null,
                      colors.rest, onOpen = onOpen)
        return
    }
    ForgeCard(Modifier.fillMaxWidth().clickable(onClick = onOpen)) {
        ForgeTileHeader(stringResource(R.string.forge_w_last_night), Icons.Rounded.Bedtime, colors.rest)
        Spacer(Modifier.height(ForgeMetrics.space3))
        if (night == null && !ForgeTabCache.isRead(nightKey)) {
            // Before the first read: quiet bars where the hours and the stages will be, never "no night" (W2-7).
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                ForgeLoadingBar(140.dp, 28.dp); ForgeLoadingBar(220.dp, 8.dp); ForgeLoadingBar(180.dp, 10.dp)
            }
        } else if (night == null || asleep <= 0) {
            ForgeTileEmpty(Icons.Rounded.Bedtime, stringResource(R.string.forge_ln_none), colors.rest)
        } else {
            DurationFigure(asleep)
            againstUsual?.let { Text(it, style = Forge.type.subhead, color = colors.textSecondary) }
            Spacer(Modifier.height(ForgeMetrics.space3))
            if (night.stages.size > 1) StageStairs(night)
            else StageStrip(listOf(deep to colors.sleepDeep, light to colors.sleepLight, rem to colors.sleepRem, awake to colors.sleepAwake))
            // Bedtime and wake stand at the picture's own ends, so they are its axis and not a second line.
            Row(Modifier.fillMaxWidth().padding(top = 6.dp)) {
                Text(clockOf(night.startTs), style = Forge.type.captionNumber, color = colors.textSecondary)
                Spacer(Modifier.weight(1f))
                Text(clockOf(night.endTs), style = Forge.type.captionNumber, color = colors.textSecondary)
            }
            Spacer(Modifier.height(ForgeMetrics.space3))
            Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                StageLegend(stringResource(R.string.forge_stage_deep), deep, colors.sleepDeep)
                StageLegend(stringResource(R.string.forge_stage_light), light, colors.sleepLight)
                StageLegend(stringResource(R.string.forge_stage_rem), rem, colors.sleepRem)
            }
        }
    }
}

/**
 * Seven nights as bars over an hour axis, with a line where the usual night lies and the week's average as the figure,
 * as iOS's `ForgeSleepWeekWidget`. Tapping opens the Sleep tab.
 */
@Composable
internal fun TodaySleepWeekForge(days: List<DailyMetric>, onOpen: () -> Unit) {
    val colors = Forge.colors
    val nightKey = lastNightKey()
    val glance = rememberSleepGlance(rememberLastNight(nightKey), days)
    val average = glance?.averageMinutes
    ForgeCard(Modifier.fillMaxWidth().clickable(onClick = onOpen)) {
        ForgeTileHeader(StudioText.t("Sleep duration"), Icons.Rounded.KingBed, colors.rest)
        Spacer(Modifier.height(ForgeMetrics.space3))
        if (glance != null && average != null) {
            DurationFigure(average)
            Text(listOfNotNull(stringResource(R.string.forge_strip_week_average), glance.usualText).joinToString(" · "),
                 style = Forge.type.subhead, color = colors.textSecondary)
            Spacer(Modifier.height(ForgeMetrics.space3))
            SleepWeekBars(glance)
        } else if (glance == null || !ForgeTabCache.isRead(nightKey)) {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                ForgeLoadingBar(140.dp, 28.dp); ForgeLoadingBar(220.dp, 10.dp)
            }
        } else {
            ForgeTileEmpty(Icons.Rounded.KingBed, stringResource(R.string.forge_ln_none), colors.rest)
        }
    }
}

/** The place the last night is kept under, by the logical day. */
private fun lastNightKey() = "today.w.lastNight.${com.noop.ui.logicalDayNow()}"

/** The newest night of the last three days; opens on the night it held when Today was last shown, and reads again behind it. */
@Composable
private fun rememberLastNight(key: String): CoreRead.Night? {
    val context = LocalContext.current
    val coreRevision by com.noop.core.CoreShadow.dataRevision.collectAsState()
    val night by produceCachedState<CoreRead.Night?>(key, null, coreRevision) {
        withContext(Dispatchers.IO) {
            CoreRead.open(context)
            val now = System.currentTimeMillis() / 1000
            CoreRead.nights(now - 3 * 86_400, now + 86_400).maxByOrNull { it.endTs }
        }
    }
    return night
}

@Composable
private fun rememberSleepGlance(night: CoreRead.Night?, days: List<DailyMetric>): CoreSleepGlance? {
    val glance by produceState<CoreSleepGlance?>(null, night, days) {
        value = withContext(Dispatchers.IO) {
            val m = night?.minutes.orEmpty()
            val asleep = Math.round((m["deep"] ?: 0.0) + (m["light"] ?: 0.0) + (m["rem"] ?: 0.0)).toInt()
            val wake = night?.let {
                java.time.Instant.ofEpochSecond(it.endTs).atZone(java.time.ZoneId.systemDefault()).toLocalDate().toString()
            }
            CoreSleepGlance.read(asleep.takeIf { it > 0 }, wake, days, com.noop.ui.logicalDayNow().toString())
        }
    }
    return glance
}

/** A length with its figures large and their units small beside them, as iOS's `ForgeDurationFigure`. */
@Composable
private fun DurationFigure(minutes: Int) {
    val colors = Forge.colors
    val figure = Forge.type.title1.copy(fontSize = 28.sp, fontWeight = FontWeight.Normal)
    val unit = Forge.type.footnote.copy(fontWeight = FontWeight.Medium)
    Row(verticalAlignment = Alignment.Bottom) {
        Text((minutes / 60).toString(), style = figure, color = colors.text)
        Text(stringResource(R.string.forge_goals_u_h), style = unit, color = colors.textSecondary,
             modifier = Modifier.padding(start = 4.dp, bottom = 4.dp))
        Text((minutes % 60).toString(), style = figure, color = colors.text, modifier = Modifier.padding(start = 8.dp))
        Text(stringResource(R.string.forge_goals_u_min), style = unit, color = colors.textSecondary,
             modifier = Modifier.padding(start = 4.dp, bottom = 4.dp))
    }
}

/**
 * The night as steps, as iOS's `ForgeStageStairs`: awake on top, then REM, light and deep, each stretch in the colour its
 * legend dot has. The core smooths the stretches as the Sleep page does, so both show the same night.
 */
@Composable
private fun StageStairs(night: CoreRead.Night) {
    val colors = Forge.colors
    val raw = remember(night) {
        night.stages.sortedBy { it.start }.map { CoreForgeDisplay.StageRun(it.stage, it.start.toDouble(), it.end.toDouble()) }
    }
    val runs by produceState(raw, raw) {
        value = withContext(Dispatchers.IO) { CoreForgeDisplay.smoothStages(raw) } ?: raw
    }
    val lanes = mapOf("awake" to (0 to colors.sleepAwake), "wake" to (0 to colors.sleepAwake), "rem" to (1 to colors.sleepRem),
                      "light" to (2 to colors.sleepLight), "deep" to (3 to colors.sleepDeep))
    val line = colors.divider
    Canvas(Modifier.fillMaxWidth().height(56.dp)) {
        val start = runs.firstOrNull()?.start ?: return@Canvas
        val span = runs.maxOf { it.end } - start
        if (span <= 0) return@Canvas
        val lane = size.height / 4
        for (i in 1..3) drawRect(line, Offset(0f, lane * i), Size(size.width, 0.5.dp.toPx()))
        runs.forEach { run ->
            val (index, color) = lanes[run.stage] ?: return@forEach
            val x = ((run.start - start) / span * size.width).toFloat()
            val width = maxOf(2.dp.toPx(), ((run.end - run.start) / span * size.width).toFloat())
            val corner = minOf(3.dp.toPx(), width / 2)
            drawRoundRect(color, Offset(x, lane * index + 2.dp.toPx()), Size(width, lane - 4.dp.toPx()), CornerRadius(corner, corner))
        }
    }
}

/** The week's bars from zero, the hour axis at the left, the usual as a dashed line, the newest night solid. */
@Composable
private fun SleepWeekBars(glance: CoreSleepGlance) {
    val colors = Forge.colors
    val top = glance.axisHours
    val last = glance.week.lastOrNull { it.minutes != null }?.day
    val letters = remember { DateTimeFormatter.ofPattern("EEEEE", Locale.getDefault()) }
    val names = remember { DateTimeFormatter.ofPattern("EEEE", Locale.getDefault()) }
    fun day(key: String, format: DateTimeFormatter) = runCatching { LocalDate.parse(key).format(format) }.getOrDefault("")
    val spoken = glance.week.mapNotNull { n -> n.text?.let { "${day(n.day, names)} $it" } }.joinToString(", ")
    val description = stringResource(R.string.l10n_health_screen_item_label_item_detail_5985e927, StudioText.t("Sleep duration"), spoken)
    Row(Modifier.fillMaxWidth().clearAndSetSemantics { contentDescription = description }) {
        Column(Modifier.height(96.dp).padding(end = 8.dp), verticalArrangement = Arrangement.SpaceBetween,
               horizontalAlignment = Alignment.End) {
            listOf(top, top / 2, 0).forEach {
                Text(StudioText.t("%lld h", it), style = Forge.type.caption, color = colors.textTertiary)
            }
        }
        Column(Modifier.weight(1f)) {
            // Half a caption line of air at both ends, so each hour stands beside its own line.
            Canvas(Modifier.fillMaxWidth().height(96.dp).padding(vertical = 8.dp)) {
                for (i in 0..2) drawRect(colors.divider, Offset(0f, size.height * i / 2), Size(size.width, 0.5.dp.toPx()))
                val slot = size.width / glance.week.size.coerceAtLeast(1)
                val width = slot * 0.58f
                glance.week.forEachIndexed { i, n ->
                    val minutes = n.minutes ?: return@forEachIndexed
                    val h = (minutes / 60f / top * size.height).coerceIn(2f, size.height)
                    drawRoundRect(colors.rest.copy(alpha = if (n.day == last) 1f else 0.45f),
                                  Offset(i * slot + (slot - width) / 2, size.height - h), Size(width, h),
                                  CornerRadius(4.dp.toPx(), 4.dp.toPx()))
                }
                glance.usualMinutes?.let { usual ->
                    val y = size.height - usual / 60f / top * size.height
                    drawLine(colors.textSecondary, Offset(0f, y), Offset(size.width, y), 1.dp.toPx(),
                             pathEffect = PathEffect.dashPathEffect(floatArrayOf(3.dp.toPx(), 3.dp.toPx())))
                }
            }
            Row(Modifier.fillMaxWidth()) {
                glance.week.forEach { n ->
                    Text(day(n.day, letters), style = Forge.type.caption, textAlign = TextAlign.Center,
                         color = if (n.day == last) colors.text else colors.textTertiary, modifier = Modifier.weight(1f))
                }
            }
        }
    }
}

@Composable
private fun clockOf(ts: Long): String =
    java.time.Instant.ofEpochSecond(ts).atZone(java.time.ZoneId.systemDefault()).format(rememberClockFormatter())

/** The stages side by side in proportion, as iOS's `ForgeStageStrip`: 8 dp tall, 2 dp apart, at least 3 dp each. */
@Composable
private fun StageStrip(parts: List<Pair<Double, Color>>) {
    val total = parts.sumOf { it.first }.coerceAtLeast(1.0)
    BoxWithConstraints(Modifier.fillMaxWidth().height(8.dp)) {
        val usable = maxWidth - 6.dp
        Row(horizontalArrangement = Arrangement.spacedBy(2.dp)) {
            parts.filter { it.first > 0 }.forEach { (minutes, color) ->
                Box(Modifier.width(maxOf(3.dp, usable * (minutes / total).toFloat())).height(8.dp)
                        .background(color, RoundedCornerShape(3.dp)))
            }
        }
    }
}

@Composable
private fun StageLegend(name: String, minutes: Double, color: Color) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(8.dp).background(color, CircleShape))
        Text(stringResource(R.string.forge_pair_words, name, TodayTimeline.hoursMinutes(minutes)), style = Forge.type.captionNumber, color = Forge.colors.textSecondary,
             modifier = Modifier.padding(start = 4.dp))
    }
}
