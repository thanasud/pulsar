package com.noop.ui.forge

import androidx.compose.foundation.Canvas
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
import androidx.compose.foundation.layout.width
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.noop.core.CoreTile
import com.noop.R
import com.noop.ui.KeyMetric
import com.noop.ui.StressBand

/**
 * Fork (DX23876), Forge parity 2026-11: a Today tile drawn as iOS's `TodayMetricTile` in the new design draws it: the
 * tinted icon plate and the name on one line that shrinks rather than wraps, the figure at regular weight with its unit,
 * the change as a caption beside the figure (on the caption line in three columns), the quiet caption, and the trend's space
 * kept even without a trend, so every tile of a row has the same layout. The surface fills the whole slot, so a row
 * of tiles is as tall as its tallest. Analysis migration required: no.
 */
@Composable
internal fun ForgeTodayTile(icon: ImageVector, tint: Color, label: String, value: String?, unit: String, caption: String?,
                            noData: String, dense: Boolean, modifier: Modifier = Modifier, delta: String? = null,
                            deltaTone: String? = null, trend: List<Double>? = null,
                            overlay: (@Composable () -> Unit)? = null,
                            /**
                             * Drawn where the sparkline would be, for a tile that brings its own chart: the
                             * row-wide form draws a dated one, and a bare curve cannot say when it was.
                             */
                            below: (@Composable () -> Unit)? = null,
                            /**
                             * A taller curve than the tile's own, for the row-wide form (2026-11-18): the
                             * same series, given the room to be read rather than glanced at. Null keeps the
                             * tile's height.
                             */
                            sparkHeightOverride: androidx.compose.ui.unit.Dp? = null,
                            /** The small picture at the foot in the line's place: a goal bar, the day's burn, a session's zones. */
                            foot: ForgeTileFoot? = null,
                            /** The goal as the tile writes it ("8.000"): beside the figure, or in three columns under it. */
                            goalText: String? = null) {
    val colors = Forge.colors
    val goalWithUnit = goalText?.let { listOf(it, unit).filter { part -> part.isNotEmpty() }.joinToString(" ") }
    val shownUnit = if (dense || goalWithUnit == null) unit else "/ $goalWithUnit"
    // Loading is not empty (`ForgeLoadPhase`, W2-7): before the page's first read a tile without a value draws calm
    // bars where its figure and line will be, and "No data yet" waits until the read finished with nothing.
    val phase = ForgeLoadPhase.of(read = !LocalForgeLoading.current, hasValue = value != null)
    // iOS `largeFigure`: without its line the figure sits at the foot of the tile, set larger.
    val figureOnly = LocalNumbersOnly.current && below == null
    val sparkHeight = sparkHeightOverride ?: if (dense) 22.dp else 28.dp
    Box(modifier.heightIn(min = ForgeTokens.NoopMetrics.tileHeight.dp)) {
        ForgeCard(Modifier.fillMaxWidth().fillMaxHeight(), radius = ForgeMetrics.groupedRadius, contentPadding = 0.dp, wash = tint) {
            Column(Modifier.fillMaxWidth().then(if (figureOnly || (foot != null && value != null)) Modifier.fillMaxHeight() else Modifier)
                       .padding(horizontal = if (dense) 12.dp else 14.dp, vertical = if (dense) 11.dp else 12.dp),
                   verticalArrangement = if (figureOnly) Arrangement.spacedBy(if (dense) 5.dp else 6.dp, Alignment.Top)
                                         else Arrangement.spacedBy(if (dense) 5.dp else 6.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    // The symbol alone in the measure's colour, no tinted disc (calm-chrome round, 2026-12-14, as iOS).
                    Box(Modifier.width(if (dense) 18.dp else 20.dp), contentAlignment = Alignment.Center) {
                        Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(if (dense) 15.dp else 17.dp))
                    }
                    Spacer(Modifier.width(if (dense) 6.dp else 8.dp))
                    ShrinkText(label, (if (dense) Forge.type.caption else Forge.type.footnote).copy(fontWeight = FontWeight.SemiBold),
                               colors.textSecondary, minScale = 0.72f, modifier = Modifier.weight(1f))
                }
                if (figureOnly) Spacer(Modifier.weight(1f))
                if (phase == ForgeLoadPhase.Loading) {
                    val loadingLabel = stringResource(R.string.forge_a_loading)
                    // The figure's slot at the figure's height, then the line's, so the tile keeps its neighbours' height.
                    val figure = if (figureOnly) (if (dense) 28.dp else 34.dp) else if (dense) 20.dp else 22.dp
                    Column(Modifier.semantics { contentDescription = loadingLabel },
                           verticalArrangement = Arrangement.spacedBy(if (dense) 5.dp else 6.dp)) {
                        ForgeLoadingBar(figure * 2.2f, figure * 0.78f, Modifier.padding(vertical = figure * 0.11f))
                        if (!figureOnly) ForgeLoadingBar(if (dense) 56.dp else 72.dp, if (dense) 9.dp else 10.dp)
                    }
                    if (below == null && !figureOnly && trend != null) Spacer(Modifier.height(sparkHeight))
                } else {
                    Row(verticalAlignment = Alignment.Bottom) {
                        // Calm round (2026-12-18, as iOS): smaller figures at regular weight.
                        val number = Forge.type.bodyNumber.copy(fontSize = if (figureOnly) (if (dense) 28.sp else 34.sp)
                                                                          else if (dense) 20.sp else 22.sp,
                                                                fontWeight = FontWeight.Normal, color = colors.text)
                        Row(Modifier.weight(1f), verticalAlignment = Alignment.Bottom) {
                            // An empty tile keeps the figure's line, so it stays as tall as its neighbours.
                            ShrinkText(value ?: " ", number, colors.text, minScale = 0.58f, modifier = Modifier.weight(1f, fill = false))
                            if (value != null && shownUnit.isNotEmpty()) {
                                Text(" " + shownUnit, style = Forge.type.caption, color = colors.textSecondary, maxLines = 1,
                                     modifier = Modifier.padding(bottom = 3.dp))
                            }
                        }
                        if (delta != null && value != null && !dense) DeltaText(delta, Modifier.padding(bottom = 3.dp))
                    }
                    val line = if (value == null) caption ?: noData
                               else if (dense && goalWithUnit != null) com.noop.core.StudioText.t("of %@", goalWithUnit) else caption
                    if (dense && delta != null && value != null) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            DeltaText(delta)
                            if (line != null) { Spacer(Modifier.width(5.dp)); ShrinkText(line, Forge.type.footnote, colors.textSecondary, 0.7f, Modifier.weight(1f), maxLines = 2) }
                        }
                    } else if (line != null) {
                        // Two lines, as iOS's caption: a German line wraps in a small tile instead of being cut short.
                        ShrinkText(line, Forge.type.footnote, colors.textSecondary, 0.7f, Modifier.fillMaxWidth(), maxLines = 2)
                    }
                    if (below != null) below()
                    else if (foot != null && value != null && !figureOnly) {
                        // At the foot of the tile, however tall its row is, as the iPhone's.
                        Spacer(Modifier.weight(1f))
                        ForgeTileFootView(foot, tint, sparkHeight)
                    }
                    else if (figureOnly) Unit
                    // A thin line in the Today page's accent; the symbol above keeps the measure's colour (calm round).
                    else if (trend != null && trend.size > 1) KeyTileSpark(trend, forgeTabTint(ForgeTab.Today), sparkHeight,
                                                                            lineWidth = 1.5.dp)
                    else if (trend != null) Spacer(Modifier.height(sparkHeight))
                }
            }
        }
        overlay?.invoke()
    }
}

/**
 * The change as a quiet caption in the secondary text colour, no tinted capsule (calm round, 2026-12-18, as iOS). The
 * tone stays in the call for the screens that still colour it; the tile no longer does.
 */
@Composable
private fun DeltaText(text: String, modifier: Modifier = Modifier) {
    Text(text, style = Forge.type.caption, color = Forge.colors.textSecondary, maxLines = 1, softWrap = false,
         modifier = modifier)
}

/**
 * [maxLines] lines (one by default) that shrink down to [minScale] of their size before they are cut, as SwiftUI's
 * `lineLimit` with `minimumScaleFactor`.
 */
@Composable
internal fun ShrinkText(text: String, style: TextStyle, color: Color, minScale: Float, modifier: Modifier = Modifier,
                       maxLines: Int = 1) {
    var scale by remember(text, style) { mutableFloatStateOf(1f) }
    Text(text, style = style.copy(fontSize = style.fontSize * scale), color = color, maxLines = maxLines,
         softWrap = maxLines > 1, overflow = TextOverflow.Ellipsis,
         modifier = modifier, onTextLayout = { if (it.hasVisualOverflow && scale > minScale) scale = maxOf(minScale, scale * 0.92f) })
}

/** The shared catalog key a Today measure goes by (`MeasureTileReading`). */
internal fun KeyMetric.catalogKey(): String = when (this) {
    KeyMetric.RESTING_HR -> "rhr"
    KeyMetric.BLOOD_OXYGEN -> "spo2"
    KeyMetric.RESPIRATORY -> "resp_rate"
    KeyMetric.SKIN_TEMP -> "skin_temp"
    KeyMetric.CALORIES -> "active_kcal"
    else -> raw
}

/**
 * Stress as the word a tile shows, from the ONE band the Stress screen itself reads ([StressBand.forScore]).
 *
 * "2,2" alone said nothing without the scale beside it, so every surface prints the word. The thresholds are
 * the screen's, not a second copy beside them: a tile and the page it opens must not be able to call one
 * afternoon Medium and High.
 */
@Composable
internal fun stressWord(score: Double): String = stringResource(when (StressBand.forScore(score)) {
    StressBand.Low -> R.string.forge_vt_low
    StressBand.Medium -> R.string.forge_vt_medium
    StressBand.High -> R.string.forge_vt_high
})

/** The change and its tone for a tile's values, from the shared core. Null while it loads or without a week. */
@Composable
internal fun rememberTileDelta(key: String, values: List<Double>?): CoreTile.Delta? {
    val v = values.orEmpty()
    val state = androidx.compose.runtime.produceState<CoreTile.Delta?>(null, key, v) {
        value = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) { runCatching { CoreTile.delta(key, v) }.getOrNull() }
    }
    return state.value
}
