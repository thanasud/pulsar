package com.noop.ui.forge

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.noop.core.CoreHrvWeek
import com.noop.core.StudioText
import com.noop.ui.NoopCard
import com.noop.ui.logicalDayNow
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.roundToInt

/**
 * The week's HRV on the HRV page (iOS `HRVWeekCard`): one line saying where the week's average sits against the wearer's
 * usual, and that average over four weeks with the usual range behind it, on its own ms scale. Reading and words are
 * the core's ([CoreHrvWeek]). Draws nothing until the core has answered. The hosted HRV page gives it the classic card;
 * Trends draws it on its own ([onForgePage]).
 */
@Composable
internal fun ForgeHrvWeekCard(nights: List<Pair<String, Double>>, tint: Color, onForgePage: Boolean = false) {
    val today = logicalDayNow().toString()
    val reading by produceState<CoreHrvWeek.Reading?>(null, nights, today) {
        value = withContext(Dispatchers.Default) { CoreHrvWeek.read(nights, today) }
    }
    val r = reading ?: return
    if (onForgePage) ForgeCard(Modifier.fillMaxWidth()) { WeekReading(r, tint) } else NoopCard { WeekReading(r, tint) }
}

@Composable
private fun WeekReading(r: CoreHrvWeek.Reading, tint: Color) {
    val colors = Forge.colors
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
        Text(r.line, style = Forge.type.headline, color = colors.text, modifier = Modifier.semantics { heading() })
        val low = r.lowMs
        val high = r.highMs
        if (low != null && high != null) {
            if (r.trail.size > 1) WeekBandChart(r.trail, low, high, tint, r.line)
            Row(Modifier.clearAndSetSemantics { }, horizontalArrangement = Arrangement.spacedBy(16.dp),
                verticalAlignment = Alignment.CenterVertically) {
                Key(StudioText.t("Your usual range")) {
                    Box(Modifier.width(16.dp).height(10.dp).background(colors.charge.copy(alpha = 0.25f), RoundedCornerShape(3.dp)))
                }
                Key(StudioText.t("7-day average")) { Box(Modifier.width(16.dp).height(2.dp).background(tint)) }
            }
        }
        r.detail?.let { Text(it, style = Forge.type.footnote, color = colors.textSecondary) }
    }
}

@Composable
private fun Key(text: String, mark: @Composable () -> Unit) {
    Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
        mark()
        Text(text, style = Forge.type.footnote, color = Forge.colors.textTertiary)
    }
}

/** The averages by date over the band; a stretch without enough nights leaves a gap in the line. */
@Composable
private fun WeekBandChart(trail: List<Pair<String, Double>>, low: Double, high: Double, tint: Color, description: String) {
    val points = trail.mapNotNull { (day, ms) -> runCatching { LocalDate.parse(day) }.getOrNull()?.let { it to ms } }
    if (points.size < 2) return
    val values = points.map { it.second } + listOf(low, high)
    val pad = maxOf((values.max() - values.min()) * 0.15, 1.0)
    val floor = values.min() - pad
    val ceiling = values.max() + pad
    val band = Forge.colors.charge.copy(alpha = 0.12f)
    val label = Forge.colors.textTertiary
    val dates = DateTimeFormatter.ofPattern(
        android.text.format.DateFormat.getBestDateTimePattern(Locale.getDefault(), "dMMM"), Locale.getDefault())
    Canvas(Modifier.fillMaxWidth().height(120.dp).clearAndSetSemantics { contentDescription = description }) {
        val left = 44.dp.toPx()
        val bottom = 18.dp.toPx()
        val plot = size.height - bottom
        val first = points.first().first.toEpochDay()
        val span = (points.last().first.toEpochDay() - first).coerceAtLeast(1)
        fun x(day: LocalDate) = left + (size.width - left - 4.dp.toPx()) * (day.toEpochDay() - first) / span
        fun y(ms: Double) = (plot * (1 - (ms - floor) / (ceiling - floor))).toFloat()
        drawRect(band, Offset(left, y(high)), Size(size.width - left, y(low) - y(high)))
        val line = Path()
        points.forEachIndexed { i, (day, ms) ->
            val joined = i > 0 && day.toEpochDay() - points[i - 1].first.toEpochDay() == 1L
            if (joined) line.lineTo(x(day), y(ms)) else line.moveTo(x(day), y(ms))
        }
        drawPath(line, tint, style = Stroke(2.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round))
        drawCircle(tint, 3.5.dp.toPx(), Offset(x(points.last().first), y(points.last().second)))
        val paint = android.graphics.Paint().apply { color = label.toArgb(); textSize = 11.sp.toPx(); isAntiAlias = true }
        val canvas = drawContext.canvas.nativeCanvas
        // The range's own edges are the scale: they are the two figures the line is read against.
        val highY = y(high) + 4.dp.toPx()
        canvas.drawText("${high.roundToInt()} ms", 0f, highY, paint)
        canvas.drawText("${low.roundToInt()} ms", 0f, maxOf(y(low) + 4.dp.toPx(), highY + 12.sp.toPx()), paint)
        canvas.drawText(dates.format(points.first().first), left, size.height - 2.dp.toPx(), paint)
        paint.textAlign = android.graphics.Paint.Align.RIGHT
        canvas.drawText(dates.format(points.last().first), size.width, size.height - 2.dp.toPx(), paint)
    }
}
