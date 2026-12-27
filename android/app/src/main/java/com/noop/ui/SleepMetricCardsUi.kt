// Fork (DX23876), Android parity plan 2.3: restored from before E-3f for the Forge Sleep tab (the Night detail
// tiles); the stages hero is Forge Sleep's own breakdown now.
package com.noop.ui

import com.noop.core.StudioText
import com.noop.R
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.res.stringResource
import com.noop.analytics.SleepDebtLedger
import com.noop.data.SleepSession
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.roundToInt

// Sleep metric grid, debt ledger, stage comparison, trend cards + shared chart helpers.
// Extracted from SleepScreen.kt (behavioral no-op; pure UI code-motion).

/**
 * #today-hosted-cards: the "Night detail" metric grid rendered from the shared [SleepModel]. `internal` so
 * the Today host (TodayScreen) can render the SAME grid the Sleep tab does (a mirror, not a copy); lives
 * here so its [MetricGrid]/[SparkTile] siblings stay in-file. Twin of the iOS `NightDetailCard`. The Sleep
 * tab passes an [onMetricClick] to open per-metric detail; the Today host omits it (no detail sheet there),
 * so the tiles render read-only when hosted.
 */
@Composable
internal fun NightDetailHostCard(m: SleepModel, onMetricClick: (String) -> Unit = {}) {
    MetricGrid(m, onMetricClick = onMetricClick)
}

/** The same grid in the Forge look (Forge cards, type and colours), for the Forge Sleep tab. */
@Composable
internal fun ForgeNightDetailCard(m: SleepModel, onMetricClick: (String) -> Unit = {}) {
    MetricGrid(m, onMetricClick = onMetricClick, forge = true)
}

@Composable
private fun MetricGrid(m: SleepModel, onMetricClick: (String) -> Unit = {}, forge: Boolean = false) {
    val tiles = listOf<@Composable (Modifier) -> Unit>(
        { mod ->
            SparkTile(
                mod, forge = forge, label = stringResource(R.string.trends_rest),
                value = pctValue(m.performance.latest),
                caption = tileCaption(m.performance.latestDay, m.performance.latest, m.performance.typical, "%"),
                accent = m.performance.latest?.let { Palette.recoveryColor(it) } ?: Palette.textPrimary,
                spark = m.performance.series, sparkColor = Palette.restColor,
                onClick = { onMetricClick("performance") },
            )
        },
        { mod ->
            SparkTile(
                mod, forge = forge, label = stringResource(R.string.forge_sl_efficiency),
                value = pctValue(m.efficiency.latest),
                caption = tileCaption(m.efficiency.latestDay, m.efficiency.latest, m.efficiency.typical, "%"),
                accent = Palette.statusPositive,
                spark = m.efficiency.series, sparkColor = Palette.statusPositive,
                onClick = { onMetricClick("efficiency") },
            )
        },
        { mod ->
            SparkTile(
                mod, forge = forge, label = stringResource(R.string.l10n_sleep_screen_consistency_0ea7b95e),
                value = pctValue(m.consistency.latest),
                caption = tileCaption(m.consistency.latestDay, m.consistency.latest, m.consistency.typical, "%"),
                accent = m.consistency.latest?.let { Palette.recoveryColor(it) } ?: Palette.textPrimary,
                spark = m.consistency.series, sparkColor = Palette.metricCyan,
                onClick = { onMetricClick("consistency") },
            )
        },
        { mod ->
            SparkTile(
                mod, forge = forge, label = stringResource(R.string.l10n_sleep_screen_hours_vs_needed_500a0aca),
                value = pctValue(m.hoursVsNeeded.latest),
                caption = tileCaption(m.hoursVsNeeded.latestDay, m.hoursVsNeeded.latest, m.hoursVsNeeded.typical, "%"),
                accent = m.hoursVsNeeded.latest?.let { Palette.recoveryColor(minOf(100.0, it)) } ?: Palette.textPrimary,
                spark = m.hoursVsNeeded.series, sparkColor = Palette.restColor,
                onClick = { onMetricClick("hours_vs_needed") },
            )
        },
        { mod ->
            SparkTile(
                mod, forge = forge, label = stringResource(R.string.forge_sl_restorative),
                value = pctValue(m.restorative.latest),
                caption = tileCaption(m.restorative.latestDay, m.restorative.latest, m.restorative.typical, "%"),
                accent = Palette.sleepREM,
                spark = m.restorative.series, sparkColor = Palette.sleepREM,
                onClick = { onMetricClick("restorative") },
            )
        },
        { mod ->
            SparkTile(
                mod, forge = forge, label = stringResource(R.string.l10n_health_screen_respiratory_1cd8c175),
                value = m.respiratory.latest?.let { String.format(Locale.US, "%.1f", it) } ?: "—",
                caption = tileCaption(m.respiratory.latestDay, m.respiratory.latest, m.respiratory.typical, " rpm", decimals = 1),
                accent = Palette.metricPurple,
                spark = m.respiratory.series, sparkColor = Palette.metricPurple,
                onClick = { onMetricClick("respiratory") },
            )
        },
    )

    Column(verticalArrangement = Arrangement.spacedBy(Metrics.gap)) {
        if (forge) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.l10n_sleep_screen_night_detail_8f271bcf), style = com.noop.ui.forge.Forge.type.title2,
                     color = com.noop.ui.forge.Forge.colors.text, modifier = Modifier.weight(1f))
                Text(stringResource(R.string.forge_sl_vs_typical_short), style = com.noop.ui.forge.Forge.type.footnote,
                     color = com.noop.ui.forge.Forge.colors.textSecondary)
            }
        } else {
            SectionHeader(stringResource(R.string.l10n_sleep_screen_night_detail_8f271bcf), overline = stringResource(R.string.forge_sl_metrics), trailing = stringResource(R.string.forge_sl_vs_typical_short))
        }

        // Sleep Debt is the actionable summary for the section, so it leads at the full
        // two-column width. The remaining six peer metrics keep the established 2 × 3 grid.
        SparkTile(
            Modifier.fillMaxWidth(), forge = forge, label = stringResource(R.string.l10n_sleep_screen_sleep_debt_3aec7d9c),
            value = m.sleepDebt.latest?.let { durationText(it) } ?: "—",
            caption = debtCaption(m.sleepDebt.latest),
            accent = debtColor(m.sleepDebt.latest),
            spark = m.sleepDebt.series, sparkColor = Palette.metricRose,
            onClick = { onMetricClick("sleep_debt") },
        )

        // Two-up rows; IntrinsicSize.Max + fillMaxHeight keep row neighbors equal height even when
        // large font scales grow one tile past the tileHeight floor. No empty cells.
        tiles.chunked(2).forEach { rowTiles ->
            Row(
                modifier = Modifier.height(IntrinsicSize.Max),
                horizontalArrangement = Arrangement.spacedBy(Metrics.gap),
            ) {
                rowTiles.forEach { it(Modifier.weight(1f).fillMaxHeight()) }
            }
        }
    }
}

// MARK: - 2b. Sleep-debt ledger (actionable next-night target)

/**
 * A recency-weighted estimate of unmet current need, surfaced with the raw per-night deltas.
 * Meeting base need plus displayed debt clears it; extra sleep does not create a positive bank.
 * History stays capped at 14 counted nights and no-data nights remain skipped.
 * Mirrors the macOS SleepDebtLedgerCard section-for-section. `internal` and keyed on the shared
 * [SleepModel] so the Today host (TodayScreen) can render the SAME view the Sleep tab does (a mirror,
 * not a copy); the nap-credited ledger is read from `m.sleepDebtLedger`, never recomputed here. Twin of
 * the iOS `SleepDebtLedgerCard`. (#242) (#today-hosted-cards)
 */
@Composable
internal fun SleepDebtLedgerHostCard(m: SleepModel) {
    val ledger = m.sleepDebtLedger
    Column(verticalArrangement = Arrangement.spacedBy(Metrics.gap)) {
        SectionHeader(stringResource(R.string.l10n_sleep_screen_sleep_debt_ledger_8cc9a992), overline = stringResource(R.string.forge_sd_last14), trailing = stringResource(R.string.forge_sl_tonight_target))
        NoopCard(padding = Metrics.cardPadding, tint = Palette.restColor) {
            if (ledger.nightCount == 0) {
                Text(
                    uiString(R.string.l10n_sleep_screen_no_nights_with_sleep_data_yet_fa71b6b3),
                    style = NoopType.subhead,
                    color = Palette.textTertiary,
                )
            } else {
                Column(verticalArrangement = Arrangement.spacedBy(Metrics.space14)) {
                    // Headline: current debt or balanced.
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(
                            debtHeadline(ledger),
                            style = NoopType.tileValueLarge,
                            color = debtBalanceColor(ledger),
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f),
                        )
                        Text(
                            debtTag(ledger),
                            style = NoopType.captionNumber,
                            color = debtBalanceColor(ledger),
                        )
                    }
                    // Plain-English read.
                    Text(
                        debtRead(ledger),
                        style = NoopType.subhead,
                        color = Palette.textSecondary,
                    )
                    // Per-night diverging delta bars (surplus up, deficit down).
                    DebtDeltaBars(ledger)
                    SleepHairline()
                    SleepChartFooter(
                        listOf(
                            StudioText.t("Balance") to debtSigned(ledger.balanceMin),
                            StudioText.t("Per-night need") to durationText(ledger.needMin),
                            StudioText.t("Nights") to "${ledger.nightCount}",
                        ),
                    )
                }
            }
        }
    }
}

/**
 * The diverging per-night delta strip: each night a bar from the centre line — up (accent)
 * for a surplus, down (rose) for a deficit — scaled to the largest |delta|.
 */
@Composable
private fun DebtDeltaBars(ledger: SleepDebtLedger) {
    val deltas = ledger.nights.map { it.deltaMin }
    val scale = max(deltas.maxOfOrNull { abs(it) } ?: 1.0, 1.0)
    val accentColor = Palette.accent
    val deficitColor = Palette.metricRose
    val centreColor = Palette.hairline
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .height(56.dp)
            .semantics {
                contentDescription =
                    uiString(R.string.l10n_sleep_screen_per_night_sleep_balance_ledger_nightcount_f339d0ab, ledger.nightCount, debtSigned(ledger.balanceMin))
            }
            .drawBehind {
                val n = max(deltas.size, 1)
                val slot = size.width / n
                val barW = max(2f, slot * 0.6f)
                val midY = size.height / 2f
                // Centre (zero) line.
                drawLine(
                    color = centreColor,
                    start = Offset(0f, midY),
                    end = Offset(size.width, midY),
                    strokeWidth = 1f,
                )
                deltas.forEachIndexed { i, d ->
                    val frac = (abs(d) / scale).toFloat().coerceIn(0f, 1f)
                    val h = max(2f, frac * (midY - 2f))
                    val cx = slot * i + slot / 2f
                    // Surplus grows upward from the centre, deficit downward.
                    val top = if (d >= 0.0) midY - h else midY
                    drawRoundRect(
                        color = if (d >= 0.0) accentColor else deficitColor,
                        topLeft = Offset(cx - barW / 2f, top),
                        size = Size(barW, h),
                        cornerRadius = CornerRadius(2f, 2f),
                    )
                }
            },
    )
}

// MARK: - Stages (read-only latest-night host card)

/**
 * #today-hosted-cards: the "Stages vs typical" card — last night's Deep/REM/Light against the wearer's
 * personal per-stage means from the shared [SleepModel]. `internal` so the Today host (TodayScreen) can
 * render the SAME view the Sleep tab does (a mirror, not a copy); lives here so its StageRow/SleepHairline
 * siblings are in-file. Twin of the iOS `StagesVsTypicalCard`.
 */
@Composable
internal fun StagesVsTypicalHostCard(m: SleepModel) {
    val s = m.stages
    Column(verticalArrangement = Arrangement.spacedBy(Metrics.gap)) {
        SectionHeader(stringResource(R.string.l10n_sleep_screen_stages_vs_typical_28463f24), overline = stringResource(R.string.forge_sl_selected_night), trailing = stringResource(R.string.forge_sl_marker_mean))
        NoopCard(tint = Palette.restColor) {
            Column(verticalArrangement = Arrangement.spacedBy(Metrics.space14)) {
                StageRow(StudioText.t("Deep"), last = s.deep, typical = m.typicalDeepMin, color = Palette.sleepDeep)
                SleepHairline()
                StageRow("REM", last = s.rem, typical = m.typicalRemMin, color = Palette.sleepREM)
                SleepHairline()
                StageRow(StudioText.t("Light"), last = s.light, typical = m.typicalLightMin, color = Palette.sleepLight)
            }
        }
    }
}

@Composable
internal fun SleepHairline() {
    Box(modifier = Modifier.fillMaxWidth().height(Metrics.divider).background(Palette.hairline))
}

/** One stage bar: last-night minutes filled, with a vertical marker at the typical mean. */
@Composable
private fun StageRow(label: String, last: Double, typical: Double?, color: Color) {
    val scaleMax = max(last, typical ?: 0.0) * 1.18
    val scale = if (scaleMax > 0.0) scaleMax else 1.0
    val deltaText: String = run {
        if (typical == null || typical <= 0.0) {
            ""
        } else {
            val diff = last - typical
            val sign = if (diff >= 0) "+" else "−"
            "$sign${durationText(abs(diff))} vs typ"
        }
    }
    Column(verticalArrangement = Arrangement.spacedBy(Metrics.space6)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Overline(label, modifier = Modifier.weight(1f))
            Text(durationText(last), style = NoopType.captionNumber, color = Palette.textPrimary)
            if (deltaText.isNotEmpty()) {
                Text(
                    deltaText,
                    style = NoopType.footnote,
                    color = if (last >= (typical ?: last)) Palette.statusPositive else Palette.statusWarningForeground,
                    modifier = Modifier.padding(start = Metrics.space8),
                )
            }
        }
        // Track + last-night fill + typical marker.
        val fillFrac = (last / scale).coerceIn(0.0, 1.0).toFloat()
        val markerFrac = typical?.takeIf { it > 0.0 }?.let { (it / scale).coerceIn(0.0, 1.0).toFloat() }
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(Metrics.progressHeight)
                .clip(RoundedCornerShape(Metrics.cornerPill))
                .background(Palette.surfaceInset)
                .semantics { contentDescription = uiString(R.string.l10n_sleep_screen_label_minutes_vs_your_typical_bar_b8f6a482, label) }
                .drawBehind {
                    // last-night fill
                    if (fillFrac > 0f) {
                        drawRoundRectFill(color, fillFrac)
                    }
                    // typical marker
                    if (markerFrac != null) {
                        val x = (size.width * markerFrac).coerceIn(1f, size.width - 1f)
                        drawLine(
                            color = Palette.textPrimary,
                            start = Offset(x, 0f),
                            end = Offset(x, size.height),
                            strokeWidth = 2f,
                            cap = StrokeCap.Round,
                        )
                    }
                },
        )
    }
}

private fun DrawScope.drawRoundRectFill(color: Color, frac: Float) {
    val w = (size.width * frac).coerceAtLeast(size.height)
    val r = size.height / 2f
    drawRoundRect(
        color = color,
        size = Size(w, size.height),
        cornerRadius = CornerRadius(r, r),
    )
}

// MARK: - 4. 14-day asleep-hours trend

/**
 * #today-hosted-cards P1: the hosted "Asleep duration" card — the hours-asleep BarChart from [DurationTrend],
 * hours-only (no debt sub-chart, so no nap/session data needed), built from the pure [sleepDurationTrend].
 * `internal` so the Today host (TodayScreen) can render it; lives here so its SleepChartCard/BarChart siblings
 * are in-file. Twin of the iOS `AsleepDurationCard`.
 */
@Composable
internal fun AsleepDurationHostCard(hours: List<Double>, dates: List<String>) {
    val avg = hours.sleepAverageOrNull()
    Column(verticalArrangement = Arrangement.spacedBy(Metrics.gap)) {
        SectionHeader(stringResource(R.string.l10n_sleep_screen_asleep_duration_3638413f), overline = stringResource(R.string.nav_sleep), trailing = stringResource(R.string.forge_sp_last14))
        SleepChartCard(
            title = uiString(R.string.l10n_sleep_screen_hours_asleep_06f68993),
            subtitle = uiString(R.string.l10n_sleep_metric_cards_ui_per_night_trailing_14_days),
            trailing = avg?.let { stringResource(R.string.forge_sl_hours_avg, it) },
            tint = Palette.restColor,
            footer = {
                SleepChartFooter(
                    listOf(
                        "Avg" to (avg?.let { String.format(Locale.getDefault(), "%.1f h", it) } ?: "—"),
                        "Min" to (hours.minOrNull()?.let { String.format(Locale.getDefault(), "%.1f h", it) } ?: "—"),
                        "Max" to (hours.maxOrNull()?.let { String.format(Locale.getDefault(), "%.1f h", it) } ?: "—"),
                        StudioText.t("Nights") to "${hours.size}",
                    ),
                )
            },
        ) {
            if (hours.size >= 2) {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    BarChart(
                        values = hours,
                        modifier = Modifier.fillMaxWidth().height(Metrics.compactChartHeight)
                            .semantics { contentDescription = uiString(R.string.l10n_sleep_screen_sleep_hours_trend_chart_a6fbc46d) },
                        color = Palette.restColor,
                        selectionEnabled = true,
                        selectionLabels = dates.map(::shortDayLabel),
                        // #1662: hours with one decimal and the unit, matching the Avg/Min/Max row above.
                        formatValue = { String.format(Locale.getDefault(), "%.1f h", it) },
                    )
                    DateAxisRow(dates)
                }
            } else {
                TrendPlaceholder()
            }
        }
    }
}

@Composable
// internal (not private) so the Today hosted-cards duration card (#today-hosted-cards) can reuse it.
internal fun TrendPlaceholder() {
    Box(
        modifier = Modifier.fillMaxWidth(),
        contentAlignment = Alignment.Center,
    ) {
        InsetChartPlaceholder(message = uiString(R.string.forge_sl_not_enough))
    }
}

// internal (not private) so the Today hosted-cards duration card (#today-hosted-cards) can reuse it.
@Composable
internal fun DateAxisRow(days: List<String>) {
    if (days.isEmpty()) return
    val labels = listOf(
        days.firstOrNull(),
        days.getOrNull(days.lastIndex / 2),
        days.lastOrNull(),
    ).map { it?.let(::shortDayLabel).orEmpty() }
    Row(modifier = Modifier.fillMaxWidth()) {
        labels.forEach { label ->
            Text(
                text = label,
                style = NoopType.footnote,
                color = Palette.textTertiary,
                modifier = Modifier.weight(1f),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

// MARK: - SleepChartCard / SleepChartFooter (local — mirror the macOS SleepChartCard the screen used)

/**
 * The chart container the macOS screen leaned on: a NoopCard with a header (overline-
 * style title + subtitle + trailing read-out), the chart body, then a footer row of
 * label/value pairs. Kept local so the shared component set stays minimal.
 */
@Composable
internal fun SleepChartCard(
    title: String,
    subtitle: String,
    trailing: String?,
    footer: @Composable () -> Unit,
    tint: Color? = null,
    chart: @Composable () -> Unit,
) {
    NoopCard(padding = Metrics.cardPadding, tint = tint) {
        Column(verticalArrangement = Arrangement.spacedBy(Metrics.space14)) {
            Row(verticalAlignment = Alignment.Top) {
                Column(modifier = Modifier.weight(1f)) {
                    Text(title, style = NoopType.headline, color = Palette.textPrimary)
                    Text(subtitle, style = NoopType.footnote, color = Palette.textSecondary)
                }
                if (trailing != null) {
                    Text(trailing, style = NoopType.chartValue, color = Palette.textPrimary)
                }
            }
            chart()
            footer()
        }
    }
}

/** A footer strip of label/value pairs, evenly distributed. */
@Composable
private fun SleepChartFooter(items: List<Pair<String, String>>) {
    Row(modifier = Modifier.fillMaxWidth()) {
        items.forEach { (label, value) ->
            Column(modifier = Modifier.weight(1f)) {
                Overline(label, color = Palette.textTertiary)
                // Stage-breakdown values like "1h 23m (24%)" wrapped to a second line in a narrow column,
                // pushing the row taller and clipping against the card edge (#406). Hold them to one line.
                Text(
                    value,
                    style = NoopType.captionNumber,
                    color = Palette.textPrimary,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    softWrap = false,
                )
            }
        }
    }
}

// MARK: - SparkTile (min-height metric tile, stacked: value + caption over a full-width 30-day sparkline)

@Composable
private fun SparkTile(
    modifier: Modifier,
    forge: Boolean = false,
    label: String,
    value: String,
    caption: String?,
    accent: Color,
    spark: List<Double>,
    sparkColor: Color,
    onClick: (() -> Unit)? = null,
) {
    // liquidPress on the tappable tile: it settles inward on press (the pilot's card feel). The SAME
    // interactionSource drives the clickable + the press; indication = null so only the liquid settle shows.
    val interaction = remember { MutableInteractionSource() }
    // heightIn (not height): tileHeight is a floor, matching the Swift StatTile. At normal font scale the
    // tile keeps its 108dp footprint; at large font scales it grows instead of clipping the caption. (#squish)
    val clickMod = if (onClick != null) {
        modifier
            .heightIn(min = Metrics.tileHeight)
            .liquidPress(interaction)
            .clickable(interactionSource = interaction, indication = null, onClick = onClick)
    } else {
        modifier.heightIn(min = Metrics.tileHeight)
    }
    if (forge) {
        val fc = com.noop.ui.forge.Forge.colors
        com.noop.ui.forge.ForgeCard(clickMod, contentPadding = 14.dp) {
            Text(label, style = com.noop.ui.forge.Forge.type.subhead, color = fc.textSecondary, maxLines = 1)
            Text(value, style = com.noop.ui.forge.Forge.type.heroNumber, color = fc.text, maxLines = 1, overflow = TextOverflow.Ellipsis,
                 modifier = Modifier.padding(top = 4.dp))
            if (caption != null) {
                Text(caption, style = com.noop.ui.forge.Forge.type.footnote, color = accent, maxLines = 1,
                     overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 2.dp))
            }
            Spacer(Modifier.weight(1f))
            val tail = spark.takeLast(30)
            if (tail.size >= 2) {
                Sparkline(values = tail, color = sparkColor, area = true, endDot = true,
                          modifier = Modifier.fillMaxWidth().padding(top = 10.dp).height(Metrics.sparkHeight))
            }
        }
        return
    }
    NoopCard(modifier = clickMod, padding = Metrics.space14) {
        // fillMaxHeight so the weight-spacer can pin the sparkline to the card bottom once the
        // MetricGrid row bounds the height (Row height(IntrinsicSize.Max) + tile fillMaxHeight()).
        Column(modifier = Modifier.fillMaxWidth().fillMaxHeight()) {
            Overline(label)
            Text(
                value,
                style = NoopType.tileValue,
                color = accent,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (caption != null) {
                Text(
                    caption,
                    style = NoopType.footnote,
                    color = Palette.textTertiary,
                    // Full card width now, so the "-3% vs typical" caption fits; ellipsis stays as a
                    // safety net for extreme localized strings.
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.padding(top = Metrics.space2),
                )
            }
            Spacer(Modifier.weight(1f))
            val tail = spark.takeLast(30)
            if (tail.size >= 2) {
                // Full-width bottom spark. Outer height(sparkHeight) deliberately overrides Sparkline's
                // internal 28dp default down to the 22dp tile spark.
                Sparkline(
                    values = tail,
                    color = sparkColor,
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(top = Metrics.space8)
                        .height(Metrics.sparkHeight),
                )
            }
        }
    }
}

// MARK: - Model + derivation (faithful to SleepView.swift)

// MARK: - Model + derivation lives in SleepModels.kt, SleepNightSelection.kt, SleepModelLogic.kt, and SleepStageTimelineLogic.kt

// MARK: - Hours vs Needed card

/**
 * A standalone "Hours vs Needed" card: a gradient slept/needed bar, a stacked component bar
 * (Healthy Minimum / Strain buffer / Debt repayment) and a slept/needed/debt footer. The
 * trend arrow compares the last two nights' hours. (PR #260)
 */
@Composable
internal fun HoursVsNeededCard(m: SleepModel) {
    // trendHours.last() is the most-recent night's ASLEEP total (totalSleepMin / 60) over the
    // full history — the same asleep figure the tiles and the debt ledger read, never an in-bed
    // window. Falls back to the hero stages' asleep sum when no trend rows exist.
    val sleptH = m.trendHours.lastOrNull() ?: (m.stages.asleep / 60.0)
    val neededH = (m.trendNeedHours.lastOrNull() ?: 8.0)
    val debtH = m.trendDebtHours.lastOrNull() ?: 0.0
    // #691: show the TRUE percentage (e.g. 104% when you slept past your need) instead of a capped
    // "100%" that's indistinguishable from exactly meeting it. The progress-bar fill below stays
    // clamped to 1.0 (it can't overfill); only the displayed number is uncapped.
    val score = (sleptH / neededH * 100.0).coerceAtLeast(0.0)
    val trendArrow = if (m.trendHours.size >= 2) {
        val delta = m.trendHours.last() - m.trendHours[m.trendHours.lastIndex - 1]
        when {
            delta > 0.25 -> "↑"
            delta < -0.25 -> "↓"
            else -> "→"
        }
    } else "→"
    val arrowColor = when (trendArrow) {
        "↑" -> Palette.statusPositive
        "↓" -> Palette.statusCritical
        else -> Palette.textTertiary
    }

    NoopCard(padding = Metrics.cardPadding, tint = Palette.restColor) {
        Column(verticalArrangement = Arrangement.spacedBy(Metrics.space14)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Column(modifier = Modifier.weight(1f)) {
                    Overline(uiString(R.string.nav_sleep))
                    Text(uiString(R.string.l10n_sleep_screen_hours_vs_needed_500a0aca), style = NoopType.headline, color = Palette.textPrimary)
                }
                Text(trendArrow, style = NoopType.title2, color = arrowColor)
                Spacer(Modifier.width(Metrics.space6))
                Text(uiString(R.string.l10n_sleep_screen_score_roundtoint_a2d1cc99, score.roundToInt()), style = NoopType.chartValue, color = Palette.restColor)
            }

            // Gradient progress bar: slept / needed.
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(Metrics.progressHeight)
                    .clip(RoundedCornerShape(Metrics.cornerPill))
                    .background(Palette.surfaceInset)
                    .semantics { contentDescription = uiString(R.string.l10n_sleep_screen_hours_vs_needed_progress_bar_score_4baad051, score.roundToInt()) },
            ) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth((sleptH / neededH).coerceIn(0.0, 1.0).toFloat())
                        .height(Metrics.progressHeight)
                        .clip(RoundedCornerShape(Metrics.cornerPill))
                        .background(Brush.horizontalGradient(listOf(Palette.restDeep, Palette.restBright))),
                )
            }

            // Stacked component bar: Healthy Min / Strain buffer / Debt repayment.
            val healthyMin = 7.0
            val strainBuffer = (neededH - healthyMin).coerceAtLeast(0.0)
            val debtRepay = debtH.coerceAtLeast(0.0)
            val totalBar = (healthyMin + strainBuffer + debtRepay).coerceAtLeast(1.0)
            Row(modifier = Modifier.fillMaxWidth().height(Metrics.space8).clip(RoundedCornerShape(Metrics.cornerPill))) {
                Box(modifier = Modifier.weight((healthyMin / totalBar).toFloat()).fillMaxHeight().background(Palette.metricPurple))
                if (strainBuffer > 0) Box(modifier = Modifier.weight((strainBuffer / totalBar).toFloat()).fillMaxHeight().background(Palette.strain066))
                if (debtRepay > 0) Box(modifier = Modifier.weight((debtRepay / totalBar).toFloat()).fillMaxHeight().background(Palette.statusCritical))
            }
            Row(horizontalArrangement = Arrangement.spacedBy(Metrics.space14)) {
                SleepLegendDot(StudioText.t("Sleep need"), Palette.metricPurple)
                SleepLegendDot(StudioText.t("Strain"), Palette.strain066)
                SleepLegendDot(StudioText.t("Debt"), Palette.statusCritical)
            }

            SleepHairline()
            Row(modifier = Modifier.fillMaxWidth()) {
                listOf(
                    "Slept" to String.format(Locale.getDefault(), "%.1f h", sleptH),
                    StudioText.t("Needed") to String.format(Locale.getDefault(), "%.1f h", neededH),
                    StudioText.t("Debt") to if (debtH > 0.05) durationText(debtH * 60.0) else StudioText.t("None"),   // #691: h+m, not "0.6 h"
                ).forEach { (lbl, v) ->
                    Column(modifier = Modifier.weight(1f)) {
                        Overline(lbl, color = Palette.textTertiary)
                        Text(v, style = NoopType.captionNumber, color = Palette.textPrimary)
                    }
                }
            }
        }
    }
}

@Composable
private fun SleepLegendDot(label: String, color: Color) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Metrics.space4)) {
        Box(modifier = Modifier.size(Metrics.space6).clip(RoundedCornerShape(50)).background(color))
        Text(label, style = NoopType.footnote, color = Palette.textTertiary)
    }
}

// MARK: - Consistency host card (#today-hosted-cards)

/**
 * A SIMPLE standalone "Consistency" score card for the Today host — mirrors the [HoursVsNeededCard]
 * presentation (a NoopCard header with a trend arrow + big % + a sparkline). Renders `m.consistency`
 * (latest / typical / series) — the SAME shared SleepModel metric the Sleep tab's Night-detail tile reads (bedtime-onset spread, honouring
 * the imported-consistency preference, byte-identical to iOS `SleepModel.consistency`), so the number and the
 * sparkline can never diverge between the two surfaces.
 */
@Composable
internal fun ConsistencyHostCard(m: SleepModel) {
    val cons = m.consistency
    // Uncapped % (consistency is already 0–100); "—" when there is no latest night yet.
    val latest = cons.latest
    // Trend arrow off the last two nights of the consistency series (same idiom as HoursVsNeededCard).
    val trendArrow = if (cons.series.size >= 2) {
        val delta = cons.series.last() - cons.series[cons.series.lastIndex - 1]
        when {
            delta > 0.5 -> "↑"
            delta < -0.5 -> "↓"
            else -> "→"
        }
    } else "→"
    val arrowColor = when (trendArrow) {
        "↑" -> Palette.statusPositive
        "↓" -> Palette.statusCritical
        else -> Palette.textTertiary
    }
    // The simple host card summarizes the trend via the arrow + sparkline rather than a "vs typical"
    // caption (mirrors the Android HoursVsNeeded host presentation, which carries no caption literal).
    NoopCard(padding = Metrics.cardPadding, tint = Palette.restColor) {
        Column(verticalArrangement = Arrangement.spacedBy(Metrics.space14)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Column(modifier = Modifier.weight(1f)) {
                    Overline(uiString(R.string.nav_sleep))
                    Text(uiString(R.string.l10n_sleep_screen_consistency_0ea7b95e), style = NoopType.headline, color = Palette.textPrimary)
                }
                Text(trendArrow, style = NoopType.title2, color = arrowColor)
                Spacer(Modifier.width(Metrics.space6))
                Text(
                    if (latest != null) uiString(R.string.l10n_sleep_screen_score_roundtoint_a2d1cc99, latest.roundToInt()) else "—",
                    style = NoopType.chartValue,
                    color = Palette.restColor,
                )
            }
            // Sparkline of the consistency history, in metricCyan to match the Sleep-tab Night-detail tile.
            if (cons.series.size > 1) {
                Sparkline(values = cons.series.takeLast(30), color = Palette.metricCyan)
            }
        }
    }
}
