package com.noop.ui

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.dp
import androidx.health.connect.client.PermissionController
import com.noop.R
import com.noop.core.CoreBloodPressure
import com.noop.core.StudioText
import com.noop.ingest.BloodPressureHealthConnect
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.abs
import kotlin.math.roundToInt
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

private enum class BloodPressureSpan(val days: Long, val key: String) {
    MONTH(30, "30 days"), QUARTER(90, "90 days"), YEAR(365, "1 year"), ALL(0, "All");
    val from: String? get() = if (this == ALL) null else LocalDate.now().minusDays(days).toString()
}

/**
 * Blood pressure on the Health records page (iOS `BloodPressureCard`): both numbers of every reading over time on one
 * mmHg axis, and the switch that reads them from Health Connect. The numbers are shown, never judged here. [reloadSeq]
 * is the page's own reload; [onChanged] tells it that readings came, changed or went.
 */
@Composable
internal fun BloodPressureCard(deviceId: String, reloadSeq: Int, onChanged: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val available = remember { BloodPressureHealthConnect.isAvailable(context) }
    var on by remember { mutableStateOf(BloodPressureHealthConnect.isOn(context)) }
    var busy by remember { mutableStateOf(false) }
    var outcome by remember { mutableStateOf<BloodPressureHealthConnect.Outcome?>(null) }
    var span by remember { mutableStateOf<BloodPressureSpan?>(null) }
    var spanChosen by remember { mutableStateOf(false) }
    var any by remember { mutableStateOf(false) }
    var course by remember { mutableStateOf<CoreBloodPressure.Course?>(null) }

    suspend fun refresh() {
        val answer = withContext(Dispatchers.IO) { BloodPressureHealthConnect.refresh(context.applicationContext) }
        outcome = answer
        if (answer is BloodPressureHealthConnect.Outcome.Read && answer.changed) onChanged()
    }
    // The dialog's answer is not asked again: Health Connect itself says what NOOP may read.
    val permission = rememberLauncherForActivityResult(PermissionController.createRequestPermissionResultContract()) {
        scope.launch {
            BloodPressureHealthConnect.setOn(context, true)
            on = true
            refresh()
            busy = false
        }
    }
    LaunchedEffect(Unit) { if (on && available) refresh() }
    LaunchedEffect(reloadSeq, span, spanChosen) {
        withContext(Dispatchers.IO) {
            val all = CoreBloodPressure.course(deviceId) ?: return@withContext
            any = all.readings.isNotEmpty()
            // Until the wearer picks a span, the page opens on one that shows a course.
            val shown = if (spanChosen) span ?: BloodPressureSpan.ALL else {
                listOf(BloodPressureSpan.QUARTER, BloodPressureSpan.YEAR)
                    .firstOrNull { s -> all.readings.count { it.day >= (s.from ?: "") } > 1 } ?: BloodPressureSpan.ALL
            }
            span = shown
            course = if (shown == BloodPressureSpan.ALL) all else CoreBloodPressure.course(deviceId, shown.from)
        }
    }
    if (!any && !available) return

    NoopCard {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(StudioText.t("Blood pressure"), style = NoopType.headline, color = Palette.textPrimary)
            val shown = course
            if (any && shown != null) {
                var picked by remember(shown) { mutableStateOf<Int?>(null) }
                (picked?.let { shown.readings.getOrNull(it) } ?: shown.readings.lastOrNull())?.let { r ->
                    Column(Modifier.semantics(mergeDescendants = true) {}) {
                        Row(verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            Text(numbers(r),
                                 style = NoopType.number(24f), color = Palette.textPrimary)
                            Text(MMHG, style = NoopType.footnote, color = Palette.textSecondary)
                        }
                        Text(dateText(r.takenAt, FULL_DATE), style = NoopType.footnote, color = Palette.textSecondary)
                    }
                }
                SegmentedPillControl(items = BloodPressureSpan.entries.toList(), selection = span ?: BloodPressureSpan.ALL,
                                     label = { StudioText.t(it.key) }, onSelect = { spanChosen = true; span = it },
                                     adaptsToAvailableWidth = true)
                if (shown.readings.isEmpty()) {
                    Text(StudioText.t("No reading in this period."), style = NoopType.subhead, color = Palette.textSecondary)
                } else {
                    BloodPressureChart(shown, picked) { picked = it }
                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        Key(StudioText.t("Systolic"), Palette.metricRose)
                        Key(StudioText.t("Diastolic"), Palette.metricCyan)
                    }
                }
            }
            if (available) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Column(Modifier.weight(1f)) {
                        Text(stringResource(R.string.bp_read_health_connect), style = NoopType.subhead, color = Palette.textPrimary)
                        Text(StudioText.t("NOOP only reads the readings. Your own entries stay as they are."),
                             style = NoopType.footnote, color = Palette.textSecondary)
                    }
                    Switch(checked = on, enabled = !busy, onCheckedChange = { wanted ->
                        busy = true
                        if (wanted) permission.launch(BloodPressureHealthConnect.REQUEST) else {
                            on = false
                            outcome = null
                            scope.launch {
                                BloodPressureHealthConnect.setOn(context, false)
                                withContext(Dispatchers.IO) { CoreBloodPressure.removeImported() }
                                onChanged()
                                busy = false
                            }
                        }
                    })
                }
                val line = when (val o = outcome) {
                    is BloodPressureHealthConnect.Outcome.Read -> if (o.count == 0) stringResource(R.string.bp_no_reading) else null
                    BloodPressureHealthConnect.Outcome.NoAccess -> stringResource(R.string.bp_no_access)
                    BloodPressureHealthConnect.Outcome.Failed -> stringResource(R.string.bp_failed)
                    null -> null
                }
                if (on && line != null) Text(line, style = NoopType.footnote, color = Palette.textSecondary)
            }
        }
    }
}

private const val MMHG = "mmHg"
/** Date skeletons for `displayDatePattern`, not text. */
private const val FULL_DATE = "dMMMyyyy"
private const val SHORT_DATE = "dMMM"

@Composable
private fun Key(name: String, color: Color) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
        Box(Modifier.size(8.dp).background(color, CircleShape))
        Text(name, style = NoopType.footnote, color = Palette.textSecondary)
    }
}

private fun numbers(r: CoreBloodPressure.Reading): String =
    listOf(r.systolic, r.diastolic).joinToString(" / ") { it.roundToInt().toString() }

private fun dateText(epochSec: Long, skeleton: String): String =
    DateTimeFormatter.ofPattern(displayDatePattern(skeleton), Locale.getDefault())
        .format(Instant.ofEpochSecond(epochSec).atZone(ZoneId.systemDefault()))

/** Two lines over the days, the core's mmHg lines behind them, dates below. A tap picks the nearest reading. */
@Composable
private fun BloodPressureChart(course: CoreBloodPressure.Course, picked: Int?, onPick: (Int) -> Unit) {
    val measurer = rememberTextMeasurer()
    val style = NoopType.footnote.copy(color = Palette.textSecondary)
    val grid = Palette.hairline
    val rose = Palette.metricRose
    val cyan = Palette.metricCyan
    val first = course.readings.first().takenAt
    val length = (course.readings.last().takenAt - first).coerceAtLeast(1L)
    val low = course.ticks.first()
    val height = (course.ticks.last() - low).coerceAtLeast(1)
    val inset = 6.dp
    val axis = 34.dp
    // One reading stands in the middle; more spread from the first to the last.
    fun fraction(r: CoreBloodPressure.Reading) =
        if (course.readings.size == 1) 0.5f else ((r.takenAt - first).toFloat() / length)
    val latest = course.readings.last()
    val spoken = listOf(StudioText.t("Blood pressure"), dateText(latest.takenAt, FULL_DATE),
        numbers(latest), MMHG).joinToString(" ")
    Canvas(Modifier.fillMaxWidth().height(180.dp).semantics { contentDescription = spoken }
               .pointerInput(course) {
                   detectTapGestures { tap ->
                       val width = size.width - axis.toPx() - inset.toPx() * 2
                       val at = ((tap.x - inset.toPx()) / width).coerceIn(0f, 1f)
                       course.readings.indices.minByOrNull { abs(fraction(course.readings[it]) - at) }?.let(onPick)
                   }
               }) {
        val left = inset.toPx()
        val width = size.width - axis.toPx() - left * 2
        val top = 16.dp.toPx()
        val plot = size.height - top - 20.dp.toPx()
        fun x(r: CoreBloodPressure.Reading) = left + fraction(r) * width
        fun y(value: Double) = top + plot * (1f - ((value - low) / height).toFloat())
        val right = left * 2 + width
        val unit = measurer.measure(MMHG, style)
        drawText(unit, topLeft = Offset(size.width - unit.size.width, -2.dp.toPx()))
        course.ticks.forEach { tick ->
            drawLine(grid, Offset(0f, y(tick.toDouble())), Offset(right, y(tick.toDouble())), 1f)
            val mark = measurer.measure(tick.toString(), style)
            drawText(mark, topLeft = Offset(right + 4.dp.toPx(), y(tick.toDouble()) - mark.size.height / 2f))
        }
        picked?.let { course.readings.getOrNull(it) }?.let { r ->
            drawLine(grid, Offset(x(r), top), Offset(x(r), top + plot), 1.dp.toPx())
        }
        fun line(color: Color, value: (CoreBloodPressure.Reading) -> Double) {
            val path = Path()
            course.readings.forEachIndexed { i, r -> if (i == 0) path.moveTo(x(r), y(value(r))) else path.lineTo(x(r), y(value(r))) }
            drawPath(path, color, style = Stroke(2.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round))
            course.readings.forEachIndexed { i, r ->
                drawCircle(color, (if (i == picked) 4.5.dp else 3.dp).toPx(), Offset(x(r), y(value(r))))
            }
        }
        line(rose) { it.systolic }
        line(cyan) { it.diastolic }
        // The first and the last day, inside the plot's width; one day is named once.
        val from = measurer.measure(dateText(course.readings.first().takenAt, SHORT_DATE), style)
        val to = measurer.measure(dateText(latest.takenAt, SHORT_DATE), style)
        val base = size.height - from.size.height
        if (course.readings.first().day == latest.day) drawText(to, topLeft = Offset(left + width / 2 - to.size.width / 2f, base)) else {
            drawText(from, topLeft = Offset(left, base))
            drawText(to, topLeft = Offset(left + width - to.size.width, base))
        }
    }
}
