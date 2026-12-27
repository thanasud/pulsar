package com.noop.ui.forge

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.spring
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.offset
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ArrowDownward
import androidx.compose.material.icons.rounded.ArrowUpward
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.res.stringResource
import com.noop.R
import androidx.compose.ui.unit.sp
import com.noop.core.SwiftCore
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.time.LocalDate
import java.time.LocalTime
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.time.format.TextStyle
import java.util.Locale

// Analysis migration required: no. Presentation of the core's `sleep.debtHistory` and `sleep.bedtimeRegularity`
// (iOS `ForgeSleepDebtView`, `ForgeBedtimeRegularityCard`); nothing is computed here.

/** Where the core leaves a clock time or a date for the reader's own format (`CoreSleepReadouts.slot`). */
private const val SLOT = "\u0001"

private fun JSONObject.str(key: String): String? = if (!has(key) || isNull(key)) null else optString(key)

internal object CoreSleepReadouts {
    data class DebtPoint(val day: String, val debtMin: Double, val segment: Int)
    data class Figure(val title: String, val value: String?, val words: String, val day: String?)
    data class DebtHistory(
        val title: String, val spans: List<String>, val state: String, val headline: String, val headlineUnit: String?,
        val lead: String, val points: List<DebtPoint>, val emptyChart: String, val gapsNote: String?,
        val chartLabel: String, val chartValue: String, val figures: List<Figure>, val footnote: String,
    )

    /** The spans the page offers, in nights, as iOS (14 nights, 30 nights, 3 months). */
    val spanNights = listOf(14, 30, 90)

    fun debtHistory(span: Int): DebtHistory? {
        val o = SwiftCore.call("sleep.debtHistory", JSONObject().put("span", span).toString())
            ?.let { runCatching { JSONObject(it) }.getOrNull() } ?: return null
        val spans = o.optJSONArray("spans") ?: return null
        val pts = o.optJSONArray("points")
        val figs = o.optJSONArray("figures")
        return DebtHistory(
            o.optString("title"), (0 until spans.length()).map { spans.getString(it) }, o.optString("state"),
            o.optString("headline"), o.str("headlineUnit"), o.optString("lead"),
            (0 until (pts?.length() ?: 0)).map { pts!!.getJSONObject(it) }
                .map { DebtPoint(it.optString("day"), it.optDouble("debtMin"), it.optInt("segment")) },
            o.optString("emptyChart"), o.str("gapsNote"), o.optString("chartLabel"), o.optString("chartValue"),
            (0 until (figs?.length() ?: 0)).map { figs!!.getJSONObject(it) }
                .map { Figure(it.optString("title"), it.str("value"), it.optString("words"), it.str("day")) },
            o.optString("footnote"),
        )
    }

    data class BedtimeNight(val day: String, val offsetMin: Int?, val steady: Boolean)
    data class Bedtime(
        val title: String, val usual: String?, val usualMinute: Int?, val waiting: String?, val toGo: String?,
        val week: List<BedtimeNight>, val steadyBand: Int, val weekLabel: String, val weekValue: String,
        val stretchTitle: String, val stretchWords: String, val stretchValue: String, val earlier: String, val later: String,
    )

    fun bedtime(): Bedtime? {
        val o = SwiftCore.call("sleep.bedtimeRegularity", "{}")?.let { runCatching { JSONObject(it) }.getOrNull() }
            ?: return null
        val w = o.optJSONArray("week") ?: return null
        return Bedtime(
            o.optString("title"), o.str("usual"), if (o.isNull("usualMinute") || !o.has("usualMinute")) null else o.optInt("usualMinute"),
            o.str("waiting"), o.str("toGo"),
            (0 until w.length()).map { w.getJSONObject(it) }.map {
                BedtimeNight(it.optString("day"), if (it.isNull("offsetMin") || !it.has("offsetMin")) null else it.optInt("offsetMin"),
                             it.optBoolean("steady"))
            },
            o.optInt("steadyBand", 30), o.optString("weekLabel"), o.optString("weekValue"), o.optString("stretchTitle"),
            o.optString("stretchWords"), o.optString("stretchValue"), o.optString("earlier"), o.optString("later"),
        )
    }
}

/**
 * The sleep-debt page, opened from the Sleep page's debt card (iOS `ForgeSleepDebtView`): the estimate night by night
 * over a chosen span as a calm line, with what the span says in four figures. The newest point is the card's own figure.
 */
@Composable
internal fun ForgeSleepDebtPage(onBack: () -> Unit) {
    var spanIndex by rememberSaveable { mutableIntStateOf(0) }
    val revision by com.noop.core.CoreShadow.dataRevision.collectAsState()
    // Opens on the span's last history (`ForgeTabCache`) instead of a spinner, and keeps the shown span on screen
    // while another span is read.
    val history by produceState(ForgeTabCache.get<CoreSleepReadouts.DebtHistory>("sleep.debt.$spanIndex"), spanIndex, revision) {
        value = withContext(Dispatchers.IO) {
            runCatching { CoreSleepReadouts.debtHistory(CoreSleepReadouts.spanNights[spanIndex]) }.getOrNull()
        }.also { ForgeTabCache.put("sleep.debt.$spanIndex", it) }
    }
    SettingsColumn {
        PageTitle(history?.title, onBack)
        val h = history
        if (h == null) {
            Box(Modifier.fillMaxWidth().heightIn(min = 200.dp), contentAlignment = Alignment.Center) {
                CircularProgressIndicator(color = Forge.colors.rest)
            }
            return@SettingsColumn
        }
        DebtHeadline(h)
        ForgeSegmented(h.spans, spanIndex, Modifier.fillMaxWidth()) { spanIndex = it }
        DebtChartCard(h)
        DebtFigures(h)
        Text(h.footnote, style = Forge.type.caption, color = Forge.colors.textSecondary,
             modifier = Modifier.padding(horizontal = 4.dp))
    }
}

@Composable
private fun DebtHeadline(h: CoreSleepReadouts.DebtHistory) {
    Column(Modifier.padding(horizontal = 4.dp).semantics(mergeDescendants = true) {},
           verticalArrangement = Arrangement.spacedBy(4.dp)) {
        when (h.state) {
            "debt" -> {
                Row(verticalAlignment = Alignment.Bottom) {
                    Text(h.headline, style = Forge.type.heroNumber.copy(fontSize = 46.sp), color = Forge.colors.text)
                    Spacer(Modifier.width(4.dp))
                    Text(h.headlineUnit.orEmpty(), style = Forge.type.title2.copy(fontWeight = FontWeight.Medium),
                         color = Forge.colors.textSecondary, modifier = Modifier.padding(bottom = 8.dp))
                }
                Text(h.lead, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.rest)
            }
            "none" -> {
                Text(h.headline, style = Forge.type.title1.copy(fontFamily = roundedFamily, fontWeight = FontWeight.SemiBold),
                     color = Forge.colors.text)
                Text(h.lead, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.rest)
            }
            else -> {
                Text(h.headline, style = Forge.type.title1.copy(fontFamily = roundedFamily, fontWeight = FontWeight.SemiBold),
                     color = Forge.colors.text)
                Text(h.lead, style = Forge.type.body, color = Forge.colors.textSecondary)
            }
        }
    }
}

@Composable
private fun DebtChartCard(h: CoreSleepReadouts.DebtHistory) {
    val rest = Forge.colors.rest
    val grid = Forge.colors.divider
    val axisStyle = Forge.type.caption
    val axisColor = Forge.colors.textSecondary
    val locale = Locale.getDefault()
    ForgeCard(Modifier.fillMaxWidth()) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            if (h.points.isEmpty()) {
                Text(h.emptyChart, style = Forge.type.body, color = Forge.colors.textSecondary,
                     modifier = Modifier.heightIn(min = 120.dp))
                return@Column
            }
            val dates = h.points.map { LocalDate.parse(it.day) }
            val first = dates.first()
            val last = dates.last()
            val spanDays = (last.toEpochDay() - first.toEpochDay()).coerceAtLeast(1)
            // iOS: a domain to 1.15 times the peak and about three round hour marks on it (Swift Charts' automatic).
            val top = (h.points.maxOf { it.debtMin } / 60.0).coerceAtLeast(1.0) * 1.15
            val stepMin = listOf(15, 30, 60, 90, 120, 180, 240, 360, 480, 720).firstOrNull { top * 60 / it <= 3.5 } ?: 1440
            val ticks = generateSequence(0) { it + stepMin }.takeWhile { it <= top * 60 }.toList()
            val segmentSizes = h.points.groupingBy { it.segment }.eachCount()
            Row {
                // Round hour marks on the left, each at its own height, worded as iOS's ("1:30 h").
                Box(Modifier.height(180.dp).width(44.dp)) {
                    ticks.forEach { m ->
                        val frac = (m / 60.0 / top).toFloat()
                        Text(com.noop.core.StudioText.t("%@ h", stringResource(R.string.forge_axis_hm, m / 60, m % 60)), style = axisStyle, color = axisColor, maxLines = 1,
                             modifier = Modifier.align(Alignment.BottomStart).offset(y = (-180 * frac + 7).dp))
                    }
                }
                Spacer(Modifier.width(6.dp))
                Canvas(Modifier.weight(1f).height(180.dp).clearAndSetSemantics {
                    contentDescription = h.chartLabel; stateDescription = h.chartValue
                }) {
                    fun x(d: LocalDate) = ((d.toEpochDay() - first.toEpochDay()).toFloat() / spanDays) * size.width
                    fun y(min: Double) = size.height - (min / 60.0 / top).toFloat() * size.height
                    ticks.forEach { m ->
                        val gy = y(m.toDouble())
                        drawLine(grid, Offset(0f, gy), Offset(size.width, gy), 1f)
                    }
                    // One line and wash per run of consecutive nights: a gap is never bridged.
                    h.points.indices.groupBy { h.points[it].segment }.values.forEach { idx ->
                        val line = monotonePath(idx.map { Offset(x(dates[it]), y(h.points[it].debtMin)) })
                        if (idx.size > 1) {
                            val wash = Path().apply {
                                addPath(line)
                                lineTo(x(dates[idx.last()]), size.height); lineTo(x(dates[idx.first()]), size.height); close()
                            }
                            drawPath(wash, Brush.verticalGradient(listOf(rest.copy(alpha = 0.22f), rest.copy(alpha = 0f))))
                            drawPath(line, rest, style = Stroke(2.5.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round))
                        }
                    }
                    h.points.forEachIndexed { i, p ->
                        val newest = i == h.points.lastIndex
                        if (newest || segmentSizes[p.segment] == 1) {
                            drawCircle(rest, radius = if (newest) 4.5.dp.toPx() else 2.8.dp.toPx(),
                                       center = Offset(x(dates[i]), y(p.debtMin)))
                        }
                    }
                }
            }
            // Four dates along the bottom, day and short month in the language's own order ("30. Nov.").
            val fmt = DateTimeFormatter.ofPattern(android.text.format.DateFormat.getBestDateTimePattern(locale, "dMMM"), locale)
            Row(Modifier.fillMaxWidth().padding(start = 50.dp), horizontalArrangement = Arrangement.SpaceBetween) {
                (0..3).map { first.plusDays(spanDays * it / 3) }.forEach { d ->
                    Text(d.format(fmt), style = axisStyle, color = axisColor)
                }
            }
            h.gapsNote?.let { Text(it, style = Forge.type.caption, color = Forge.colors.textSecondary) }
        }
    }
}

@Composable
private fun DebtFigures(h: CoreSleepReadouts.DebtHistory) {
    val dateFmt = remember {
        val locale = Locale.getDefault()
        DateTimeFormatter.ofPattern(android.text.format.DateFormat.getBestDateTimePattern(locale, "EEEEdMMMM"), locale)
    }
    ForgeCard(Modifier.fillMaxWidth(), contentPadding = 0.dp) {
        Column {
            h.figures.forEachIndexed { i, f ->
                if (i > 0) HorizontalDivider(Modifier.padding(start = 16.dp), color = Forge.colors.divider)
                val words = f.day?.let { d -> f.words.replace(SLOT, runCatching { LocalDate.parse(d).format(dateFmt) }.getOrDefault(d)) }
                    ?: f.words
                Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp).semantics(mergeDescendants = true) {},
                    verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(f.title, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.text)
                        Text(words, style = Forge.type.caption, color = Forge.colors.textSecondary)
                    }
                    f.value?.let {
                        Spacer(Modifier.width(8.dp))
                        Text(it, style = Forge.type.title2.copy(fontFamily = roundedFamily, fontWeight = FontWeight.SemiBold),
                             color = Forge.colors.text, maxLines = 1)
                    }
                }
            }
        }
    }
}

/**
 * How steady the bedtime is (iOS `ForgeBedtimeRegularityCard`): each of the last seven nights as a bar from the usual
 * time of falling asleep (earlier up, later down, the steady half hour either side shaded), and the longest run of
 * steady nights in the last 30.
 */
@Composable
internal fun ForgeBedtimeRegularityCard() {
    val revision by com.noop.core.CoreShadow.dataRevision.collectAsState()
    // Opens on the card the tab showed last (`ForgeTabCache`), so it draws at once and does not push the page down.
    val bedtime by produceState(ForgeTabCache.get<CoreSleepReadouts.Bedtime>("sleep.bedtime"), revision) {
        value = withContext(Dispatchers.IO) { runCatching { CoreSleepReadouts.bedtime() }.getOrNull() }
            .also { ForgeTabCache.put("sleep.bedtime", it) }
    }
    val b = bedtime ?: return
    val locale = Locale.getDefault()
    ForgeCard(Modifier.fillMaxWidth()) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(b.title, style = Forge.type.headline, color = Forge.colors.text, modifier = Modifier.semantics { heading() })
            if (b.usual == null || b.usualMinute == null) {
                Column(Modifier.semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(b.waiting.orEmpty(), style = Forge.type.body, color = Forge.colors.textSecondary)
                    Text(b.toGo.orEmpty(), style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.rest)
                }
                return@Column
            }
            val clock = LocalTime.of(b.usualMinute / 60, b.usualMinute % 60)
                .format(DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT).withLocale(locale))
            Text(b.usual.replace(SLOT, clock), style = Forge.type.body, color = Forge.colors.textSecondary)
            BedtimeWeekBars(b)
            HorizontalDivider(color = Forge.colors.divider)
            Row(Modifier.semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(b.stretchTitle, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.text)
                    Text(b.stretchWords, style = Forge.type.caption, color = Forge.colors.textSecondary)
                }
                Spacer(Modifier.width(8.dp))
                Text(b.stretchValue, style = Forge.type.title2.copy(fontFamily = roundedFamily, fontWeight = FontWeight.SemiBold),
                     color = Forge.colors.text, maxLines = 1)
            }
        }
    }
}

/** Seven nights as bars from the usual onset; a night without a record is a small dot on the line. */
@Composable
private fun BedtimeWeekBars(b: CoreSleepReadouts.Bedtime) {
    val rest = Forge.colors.rest
    val line = Forge.colors.divider
    val dot = Forge.colors.textTertiary
    val grow = remember { Animatable(0.1f) }
    LaunchedEffect(Unit) { grow.animateTo(1f, spring(dampingRatio = 0.88f, stiffness = 120f)) }
    val locale = Locale.getDefault()
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Canvas(Modifier.fillMaxWidth().height(96.dp).clearAndSetSemantics {
            contentDescription = b.weekLabel; stateDescription = b.weekValue
        }) {
            val half = size.height / 2
            val band = b.steadyBand.toFloat()
            // Scaled to the week's widest night, never tighter than an hour either side, as iOS.
            val reach = maxOf(b.week.mapNotNull { it.offsetMin?.let { o -> kotlin.math.abs(o).toFloat() } }.maxOrNull() ?: 0f, 60f)
            val bandHalf = (half * band / reach).coerceAtLeast(2f)
            drawRoundRect(rest.copy(alpha = 0.14f), Offset(0f, half - bandHalf), Size(size.width, bandHalf * 2),
                          CornerRadius(4.dp.toPx(), 4.dp.toPx()))
            drawLine(line, Offset(0f, half), Offset(size.width, half), 1.dp.toPx())
            val slot = size.width / b.week.size.coerceAtLeast(1)
            val barWidth = minOf(18.dp.toPx(), slot * 0.5f)
            b.week.forEachIndexed { i, n ->
                val cx = slot * i + slot / 2
                val off = n.offsetMin
                if (off == null) {
                    drawCircle(dot, 2.dp.toPx(), Offset(cx, half))
                } else {
                    val length = (half * minOf(kotlin.math.abs(off).toFloat(), reach) / reach).coerceAtLeast(4.dp.toPx()) * grow.value
                    val topY = if (off > 0) half else half - length
                    drawRoundRect(rest.copy(alpha = if (n.steady) 1f else 0.5f), Offset(cx - barWidth / 2, topY),
                                  Size(barWidth, length), CornerRadius(barWidth / 2, barWidth / 2))
                }
            }
        }
        Row(Modifier.fillMaxWidth()) {
            b.week.forEach { n ->
                val letter = runCatching { LocalDate.parse(n.day).dayOfWeek.getDisplayName(TextStyle.NARROW, locale) }.getOrDefault("")
                Text(letter, style = Forge.type.caption.copy(fontWeight = FontWeight.Medium), color = Forge.colors.textSecondary,
                     modifier = Modifier.weight(1f), textAlign = androidx.compose.ui.text.style.TextAlign.Center)
            }
        }
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Rounded.ArrowUpward, null, tint = Forge.colors.textTertiary, modifier = Modifier.size(12.dp))
            Text(b.earlier, style = Forge.type.caption, color = Forge.colors.textTertiary)
            Spacer(Modifier.weight(1f))
            Icon(Icons.Rounded.ArrowDownward, null, tint = Forge.colors.textTertiary, modifier = Modifier.size(12.dp))
            Text(b.later, style = Forge.type.caption, color = Forge.colors.textTertiary)
        }
    }
}

/**
 * A monotone cubic through [points] (Fritsch and Carlson), as Swift Charts draws `.monotone`: smooth, and never above or
 * below its neighbours between two nights.
 */
internal fun monotonePath(points: List<Offset>): Path {
    val path = Path()
    if (points.isEmpty()) return path
    path.moveTo(points[0].x, points[0].y)
    if (points.size == 1) return path
    val n = points.size
    val d = DoubleArray(n - 1) { i ->
        val dx = (points[i + 1].x - points[i].x).toDouble()
        if (dx == 0.0) 0.0 else (points[i + 1].y - points[i].y) / dx
    }
    val m = DoubleArray(n) { i ->
        when (i) {
            0 -> d[0]
            n - 1 -> d[n - 2]
            else -> if (d[i - 1] * d[i] <= 0) 0.0 else (d[i - 1] + d[i]) / 2
        }
    }
    for (i in 0 until n - 1) {
        if (d[i] == 0.0) { m[i] = 0.0; m[i + 1] = 0.0; continue }
        val a = m[i] / d[i]; val b = m[i + 1] / d[i]
        val h = a * a + b * b
        if (h > 9) { val t = 3 / kotlin.math.sqrt(h); m[i] = t * a * d[i]; m[i + 1] = t * b * d[i] }
    }
    for (i in 0 until n - 1) {
        val p0 = points[i]; val p1 = points[i + 1]
        val dx = (p1.x - p0.x) / 3f
        path.cubicTo(p0.x + dx, (p0.y + m[i] * dx).toFloat(), p1.x - dx, (p1.y - m[i + 1] * dx).toFloat(), p1.x, p1.y)
    }
    return path
}
