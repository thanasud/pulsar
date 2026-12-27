package com.noop.ui.forge

import android.graphics.Paint
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.detectDragGesturesAfterLongPress
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.noop.core.CoreTrendsPage
import kotlin.math.max
import kotlin.math.min

private val PLOT_HEIGHT = 188.dp

/** Reading a chart point by point: touch and hold, then drag, so a plain swipe still scrolls the page. */
private fun Modifier.trendsScrub(count: Int, inset: Dp, onSelect: (Int?) -> Unit): Modifier = composed {
    val haptics = LocalHapticFeedback.current
    val select by rememberUpdatedState(onSelect)
    pointerInput(count, inset) {
        fun at(x: Float) {
            val left = inset.toPx()
            if (count > 0 && size.width > left) select(((x - left) / (size.width - left) * count).toInt().coerceIn(0, count - 1))
        }
        detectDragGesturesAfterLongPress(
            onDragStart = { haptics.performHapticFeedback(HapticFeedbackType.LongPress); at(it.x) },
            onDrag = { change, _ -> at(change.position.x) },
            onDragEnd = { select(null) },
            onDragCancel = { select(null) },
        )
    }
}

/**
 * Recovery, Strain and Sleep as three lines on one axis from 0 to 100, with what happened marked in it (iOS
 * `TrendsThreadChart`). A day without a value breaks its line. A stretch (ill, travelling, no data) is a pale band, a
 * single day a dashed line; up to three carry their name above the plot, where the names cannot sit on a line.
 */
@Composable
internal fun TrendsThreadChart(page: CoreTrendsPage.Page, tints: List<Color>, selected: Int?, onSelect: (Int?) -> Unit) {
    val colors = Forge.colors
    val density = LocalDensity.current
    val textPx = with(density) { Forge.type.caption.fontSize.toPx() }
    // The room of the axis and of the two label rows grows with the font.
    val axis = with(density) { (Paint().apply { textSize = textPx }.measureText("100") + 8.dp.toPx()).toDp() }
    val row = with(density) { (textPx * 1.6f).toDp() }
    // Recovery last, so it lies on top where the lines cross.
    val lines = listOf<Pair<(CoreTrendsPage.Point) -> Double?, Color>>({ p: CoreTrendsPage.Point -> p.rest } to tints[2],
        { p: CoreTrendsPage.Point -> p.effort } to tints[1], { p: CoreTrendsPage.Point -> p.charge } to tints[0])
    val description = listOf(page.chartTitle, page.chartSpoken).joinToString(". ")
    Canvas(Modifier.fillMaxWidth().height(PLOT_HEIGHT + row * 2).trendsScrub(page.points.size, axis, onSelect)
               .clearAndSetSemantics { contentDescription = description }) {
        val left = axis.toPx()
        val top = row.toPx()
        val bottom = size.height - row.toPx()
        val slot = (size.width - left) / max(page.points.size, 1)
        fun x(i: Int) = left + slot * (i + 0.5f)
        fun y(v: Double) = bottom - (bottom - top) * (v.coerceIn(0.0, 100.0) / 100).toFloat()
        val paint = Paint().apply { isAntiAlias = true; textSize = textPx }
        fun write(text: String, x: Float, baseline: Float, ink: Color, align: Paint.Align) {
            paint.color = ink.toArgb()
            paint.textAlign = align
            drawContext.canvas.nativeCanvas.drawText(text, x, baseline, paint)
        }
        fun rule(x: Float, ink: Color, dash: FloatArray? = null) =
            drawLine(ink, Offset(x, top), Offset(x, bottom), 1.dp.toPx(), pathEffect = dash?.let { PathEffect.dashPathEffect(it) })

        for (tick in listOf(0, 25, 50, 75, 100)) {
            val at = y(tick.toDouble())
            drawLine(colors.divider, Offset(left, at), Offset(size.width, at), if (tick == 0) 1.dp.toPx() else 0.5.dp.toPx())
            write(tick.toString(), left - 6.dp.toPx(), at + textPx * 0.35f, colors.textTertiary, Paint.Align.RIGHT)
        }

        var labelEnd = Float.NEGATIVE_INFINITY
        page.markers.forEach { marker ->
            if (marker.endIndex > marker.index) {
                drawRect(colors.textTertiary.copy(alpha = 0.14f), Offset(x(marker.index) - slot / 2, top),
                         Size(slot * (marker.endIndex - marker.index + 1), bottom - top))
            } else if (marker.named) rule(x(marker.index), colors.textTertiary, floatArrayOf(2.dp.toPx(), 3.dp.toPx()))
            // What has no name is a short tick on the axis, as on the iPhone: a drink every weekend would fill the chart.
            else drawLine(colors.textSecondary, Offset(x(marker.index), bottom - 7.dp.toPx()), Offset(x(marker.index), bottom), 1.dp.toPx())
            if (!marker.named) return@forEach
            val half = paint.measureText(marker.label) / 2
            if (half * 2 > size.width - left) return@forEach
            val middle = ((x(marker.index) + x(marker.endIndex)) / 2).coerceIn(left + half, size.width - half)
            // Two events close together: the second keeps its mark, and reading its days names it.
            if (middle - half <= labelEnd) return@forEach
            write(marker.label, middle, top - 6.dp.toPx(), colors.textSecondary, Paint.Align.CENTER)
            labelEnd = middle + half + 8.dp.toPx()
        }
        page.importIndex?.let { rule(x(it), colors.textSecondary, floatArrayOf(4.dp.toPx(), 3.dp.toPx())) }

        lines.forEach { (value, tint) -> brokenLine(page.points.map(value), tint, 2.dp.toPx(), 2.dp.toPx()) { i, v -> Offset(x(i), y(v)) } }

        if (selected != null && selected in page.points.indices) {
            rule(x(selected), colors.textSecondary)
            lines.forEach { (value, tint) ->
                val v = value(page.points[selected]) ?: return@forEach
                drawCircle(colors.surface, 5.dp.toPx(), Offset(x(selected), y(v)))
                drawCircle(tint, 3.5.dp.toPx(), Offset(x(selected), y(v)))
            }
        }

        page.ticks.forEach { tick ->
            val half = paint.measureText(tick.label) / 2
            write(tick.label, x(tick.index).coerceIn(left + half, max(left + half, size.width - half)), size.height - 4.dp.toPx(),
                  colors.textTertiary, Paint.Align.CENTER)
        }
    }
}

/** A rounded line through the values that exist: a missing one breaks it, a value alone is a dot. */
private fun DrawScope.brokenLine(values: List<Double?>, tint: Color, width: Float, dot: Float, at: (Int, Double) -> Offset) {
    val run = ArrayList<Offset>()
    fun flush() {
        if (run.size == 1) drawCircle(tint, dot, run[0])
        else if (run.size > 1) drawPath(monotonePath(run.toList()), tint, style = Stroke(width, cap = StrokeCap.Round, join = StrokeJoin.Round))
        run.clear()
    }
    values.forEachIndexed { i, v -> if (v == null) flush() else run.add(at(i, v)) }
    flush()
}

/** The colour of a week's bar: Strain above Recovery, Recovery above Strain, or both alike. */
@Composable
internal fun balanceTint(zone: String): Color = when (zone) {
    "harder" -> Forge.colors.effort
    "easier" -> Forge.colors.charge
    else -> Forge.colors.textTertiary
}

/** The gap at the upper and lower edge of the balance chart; larger ones are drawn to the edge. */
private const val BALANCE_REACH = 60.0

/**
 * One bar per week around a zero line (iOS `TrendsBalanceChart`): up while Strain stood above Recovery against the
 * wearer's own last 90 days, down the other way, grey inside the band where both match.
 */
@Composable
internal fun TrendsBalanceChart(page: CoreTrendsPage.Page, selected: Int?, onSelect: (Int?) -> Unit) {
    val colors = Forge.colors
    val tints = page.balance.map { balanceTint(it.zone) }
    val description = listOf(page.words.balance, page.balanceSpoken).joinToString(". ")
    Canvas(Modifier.fillMaxWidth().height(PLOT_HEIGHT).trendsScrub(page.balance.size, 0.dp, onSelect)
               .clearAndSetSemantics { contentDescription = description }) {
        fun y(gap: Double) = (size.height / 2 * (1 - gap.coerceIn(-BALANCE_REACH, BALANCE_REACH) / BALANCE_REACH)).toFloat()
        drawRoundRect(colors.inset, Offset(0f, y(page.balanceBand)), Size(size.width, y(-page.balanceBand) - y(page.balanceBand)),
                      CornerRadius(4.dp.toPx()))
        drawLine(colors.divider, Offset(0f, y(0.0)), Offset(size.width, y(0.0)), 1.dp.toPx())
        val slot = size.width / max(page.balance.size, 1)
        val width = (slot * 0.62f).coerceIn(2.dp.toPx(), 18.dp.toPx())
        page.balance.forEachIndexed { i, week ->
            val top = min(y(week.gap), y(0.0))
            val height = max(2.dp.toPx(), max(y(week.gap), y(0.0)) - top)
            drawRoundRect(tints[i].copy(alpha = if (selected == null || selected == i) 1f else 0.4f),
                          Offset(slot * (i + 0.5f) - width / 2, top), Size(width, height), CornerRadius(min(3.dp.toPx(), width / 2)))
        }
    }
}

/**
 * A row's small line, the newest value dotted (iOS `TrendsRowLine`). [reference] is the value the row's sentence compares
 * with. A missing value breaks the line. Its words are the row's.
 */
@Composable
internal fun TrendsRowLine(values: List<Double?>, reference: Double?, modifier: Modifier = Modifier) {
    val colors = Forge.colors
    Canvas(modifier) {
        val known = values.filterNotNull() + listOfNotNull(reference)
        if (known.isEmpty() || values.size < 2) return@Canvas
        val low = known.min()
        val high = known.max()
        val edge = 3.dp.toPx()
        fun at(i: Int, v: Double) = Offset(
            edge + (size.width - edge * 2) * i / (values.size - 1),
            if (high > low) edge + (size.height - edge * 2) * ((high - v) / (high - low)).toFloat() else size.height / 2)
        if (reference != null) {
            val level = at(0, reference).y
            drawLine(colors.textTertiary, Offset(0f, level), Offset(size.width, level), 1.dp.toPx(),
                     pathEffect = PathEffect.dashPathEffect(floatArrayOf(2.dp.toPx(), 3.dp.toPx())))
        }
        brokenLine(values, colors.textSecondary, 1.5.dp.toPx(), 1.5.dp.toPx(), ::at)
        val last = values.indexOfLast { it != null }
        values.getOrNull(last)?.let { drawCircle(colors.text, 3.dp.toPx(), at(last, it)) }
    }
}
