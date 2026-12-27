package com.noop.ui.forge

import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.MonitorHeart
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import android.widget.Toast
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Info
import androidx.compose.material.icons.rounded.IosShare
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.noop.R
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.noop.ble.PuffinExperiment
import com.noop.ui.AppViewModel
import com.noop.ui.uiString
import com.noop.core.CoreEcg
import com.noop.core.CoreRead
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.text.DateFormat
import java.util.Date
import kotlin.math.roundToInt

/**
 * Fork (DX23876), Android parity plan 2.3: WHOOP MG ECGs after `EcgReadingListView` and `EcgReadingDetailView`: take one,
 * the list, and a reading with the strap's result, its strip on ECG paper, rhythm, the time between beats, the average
 * beat and its intervals. The limits and intended use stay one tap away behind the info button, as on iOS.
 */
@Composable
internal fun ForgeEcgPage(viewModel: AppViewModel, onBack: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var readings by remember { mutableStateOf<List<CoreEcg.Reading>?>(null) }
    var open by remember { mutableStateOf<CoreEcg.Reading?>(null) }
    var info by remember { mutableStateOf(false) }
    var deleting by remember { mutableStateOf<CoreEcg.Reading?>(null) }
    var reload by remember { mutableStateOf(0) }
    // A reading still running (the page was left by a rotation or a tab) is shown again at once.
    var capture by remember { mutableStateOf(viewModel.ble.ecgReading.active) }
    val enabled = remember { PuffinExperiment.from(context).ecgEnabled }
    var read by remember { mutableStateOf(false) }
    LaunchedEffect(reload) {
        withContext(Dispatchers.IO) { CoreRead.open(context); CoreEcg.readings() }?.let { readings = it }
        read = true
    }
    androidx.activity.compose.BackHandler(enabled = open != null) { open = null }
    val infoButton: @Composable () -> Unit = {
        IconButton(onClick = { info = true }) {
            Icon(Icons.Rounded.Info, contentDescription = stringResource(R.string.forge_ecg_limits), tint = Forge.colors.accent)
        }
    }
    val current = open
    if (capture) {
        ForgeEcgCapturePage(viewModel, onSaved = { reload++ }, onClose = { capture = false }, infoButton)
    } else if (current != null) {
        EcgDetail(current, readings.orEmpty(), onBack = { open = null }, infoButton)
    } else {
        SettingsColumn {
            PageTitle(stringResource(R.string.forge_ecg_page_title), onBack, trailing = infoButton)
            if (enabled) {
                ForgeCard(Modifier.fillMaxWidth().clip(RoundedCornerShape(ForgeMetrics.groupedRadius)).clickable { capture = true },
                          radius = ForgeMetrics.groupedRadius, contentPadding = ForgeMetrics.space4) {
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space3, Alignment.CenterHorizontally),
                        verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Rounded.MonitorHeart, contentDescription = null, tint = Forge.colors.accent)
                        Text(stringResource(R.string.forge_ecg_take), style = Forge.type.headline, color = Forge.colors.accent)
                    }
                }
            }
            val list = readings ?: run { if (!read) ForgePageLoading(cards = 1); return@SettingsColumn }
            EcgSection(stringResource(R.string.forge_ecg_whoop_mg)) {
                if (list.isEmpty()) {
                    EcgCard {
                        Text(stringResource(R.string.forge_ecg_empty), style = Forge.type.body, color = Forge.colors.textSecondary)
                        Text(stringResource(R.string.forge_ecg_needs), style = Forge.type.footnote, color = Forge.colors.textTertiary)
                    }
                } else {
                    EcgReadingRows(list, onOpen = { open = it }, onDelete = { deleting = it })
                }
            }
        }
    }
    deleting?.let { r ->
        AlertDialog(
            onDismissRequest = { deleting = null },
            title = { Text(r.title) },
            text = { Text(dateTime(r.startTs)) },
            confirmButton = {
                TextButton(onClick = {
                    deleting = null
                    scope.launch {
                        val left = withContext(Dispatchers.IO) { CoreEcg.delete(r.id) }
                        if (left != null) readings = left
                        else Toast.makeText(context, uiString(R.string.forge_ecg_delete_failed), Toast.LENGTH_LONG).show()
                    }
                }) { Text(stringResource(R.string.forge_ecg_delete), color = ForgeTokens.Color.systemRed.resolve()) }
            },
            dismissButton = { TextButton(onClick = { deleting = null }) { Text(stringResource(R.string.forge_bp_cancel)) } },
        )
    }
    if (info) EcgLimitsDialog { info = false }
}

/** The saved readings as iOS lists them; a long press deletes, as the swipe does there. */
@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
@Composable
private fun EcgReadingRows(list: List<CoreEcg.Reading>, onOpen: (CoreEcg.Reading) -> Unit, onDelete: ((CoreEcg.Reading) -> Unit)? = null) {
    val deleteLabel = stringResource(R.string.forge_ecg_delete)
    EcgCard {
        list.forEachIndexed { i, r ->
            Row(Modifier.fillMaxWidth()
                    .combinedClickable(onClick = { onOpen(r) }, onLongClickLabel = if (onDelete != null) deleteLabel else null,
                                       onLongClick = onDelete?.let { delete -> { delete(r) } })
                    .padding(vertical = ForgeMetrics.space3),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
                MiniTrace(r.excerpt, toneColor(r.tone))
                Column(Modifier.weight(1f)) {
                    Text(r.title, style = Forge.type.body, color = Forge.colors.text)
                    Text(dateTime(r.startTs), style = Forge.type.caption, color = Forge.colors.textSecondary)
                }
                r.averageHr?.let { Text(stringResource(R.string.forge_ecg_bpm, it), style = Forge.type.body, color = Forge.colors.textSecondary) }
                Icon(Icons.Rounded.ChevronRight, contentDescription = null, tint = Forge.colors.textTertiary)
            }
            if (i < list.lastIndex) RowDivider()
        }
    }
}

/** A section as on the iOS pages: its small heading above the card, not inside it. */
@Composable
private fun EcgSection(title: String, content: @Composable () -> Unit) {
    Column(Modifier.padding(top = ForgeMetrics.space2), verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
        Text(title, style = Forge.type.overline, color = Forge.colors.textSecondary)
        content()
    }
}

@Composable
private fun EcgCard(content: @Composable ColumnScope.() -> Unit) =
    ForgeCard(Modifier.fillMaxWidth(), radius = ForgeMetrics.groupedRadius, contentPadding = ForgeMetrics.space4) { content() }

/** The recording on its own, opened from the device menu as on iOS. */
@Composable
internal fun ForgeEcgCaptureDialog(viewModel: AppViewModel, onClose: () -> Unit) {
    var info by remember { mutableStateOf(false) }
    // Back is the page's: while a reading runs it must not close out of sight.
    Dialog(onDismissRequest = {}, properties = DialogProperties(usePlatformDefaultWidth = false, dismissOnClickOutside = false)) {
        ForgeTheme {
            Box(Modifier.fillMaxSize().background(Forge.colors.canvas)) {
                ForgeEcgCapturePage(viewModel, onSaved = {}, onClose = onClose) {
                    IconButton(onClick = { info = true }) {
                        Icon(Icons.Rounded.Info, contentDescription = stringResource(R.string.forge_ecg_limits), tint = Forge.colors.accent)
                    }
                }
            }
            if (info) EcgLimitsDialog { info = false }
        }
    }
}

@Composable
private fun EcgLimitsDialog(onDismiss: () -> Unit) {
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.forge_ecg_limits)) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
                Text(stringResource(R.string.forge_ecg_experimental), style = Forge.type.caption,
                     color = ForgeTokens.Color.systemOrange.resolve())
                EcgPoints()
            }
        },
        confirmButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.forge_ecg_done)) } },
    )
}

/** What a person confirms once before the first reading, and can read again behind the info button. */
@Composable
internal fun EcgPoints() {
    Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space4)) {
        ECG_POINTS.forEach { (title, text) ->
            Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space1)) {
                Text(stringResource(title), style = Forge.type.headline, color = Forge.colors.text)
                Text(stringResource(text), style = Forge.type.footnote, color = Forge.colors.textSecondary)
            }
        }
    }
}

private val ECG_POINTS = listOf(
    R.string.forge_ecg_point0_title to R.string.forge_ecg_point0_text, R.string.forge_ecg_point1_title to R.string.forge_ecg_point1_text,
    R.string.forge_ecg_point2_title to R.string.forge_ecg_point2_text, R.string.forge_ecg_point3_title to R.string.forge_ecg_point3_text,
    R.string.forge_ecg_point4_title to R.string.forge_ecg_point4_text, R.string.forge_ecg_point5_title to R.string.forge_ecg_point5_text,
    R.string.forge_ecg_point6_title to R.string.forge_ecg_point6_text, R.string.forge_ecg_point7_title to R.string.forge_ecg_point7_text,
)

@Composable
internal fun rememberEcgDetail(id: String): CoreEcg.Detail? {
    var detail by remember(id) { mutableStateOf<CoreEcg.Detail?>(null) }
    LaunchedEffect(id) { detail = withContext(Dispatchers.IO) { CoreEcg.reading(id) } }
    return detail
}

@Composable
private fun EcgDetail(reading: CoreEcg.Reading, all: List<CoreEcg.Reading>, onBack: () -> Unit, infoButton: @Composable () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val detail = rememberEcgDetail(reading.id)
    var choosing by remember { mutableStateOf(false) }
    var other by remember { mutableStateOf<CoreEcg.Reading?>(null) }
    val compared = other
    if (compared != null) {
        androidx.activity.compose.BackHandler { other = null }
        EcgComparisonPage(reading, compared, onBack = { other = null }, infoButton)
        return
    }
    if (choosing) {
        androidx.activity.compose.BackHandler { choosing = false }
        SettingsColumn {
            PageTitle(stringResource(R.string.forge_ecg_choose), onBack = { choosing = false }, trailing = infoButton)
            EcgReadingRows(all.filter { it.id != reading.id }, onOpen = { other = it })
        }
        return
    }
    SettingsColumn {
        PageTitle(stringResource(R.string.forge_ecg_reading), onBack) {
            Row {
                IconButton(enabled = detail != null, onClick = {
                    val d = detail ?: return@IconButton
                    scope.launch {
                        val file = withContext(Dispatchers.IO) { EcgReport.write(context, d, dateTime(d.reading.startTs)) }
                        if (file != null) EcgReport.share(context, file)
                    }
                }) { Icon(Icons.Rounded.IosShare, contentDescription = stringResource(R.string.forge_ecg_share_pdf), tint = Forge.colors.accent) }
                infoButton()
            }
        }
        EcgResultHeader(reading)
        val d = detail ?: return@SettingsColumn
        EcgPrintout(d.trace, d.analysis?.beats.orEmpty())
        Text(stringResource(R.string.forge_ecg_scale), style = Forge.type.caption, color = Forge.colors.textTertiary)
        EcgMeasurements(d.analysis)
        if (all.size > 1) {
            Box(Modifier.fillMaxWidth().clip(RoundedCornerShape(ForgeMetrics.groupedRadius)).background(Forge.colors.inset)
                    .clickable { choosing = true }.padding(ForgeMetrics.space4), contentAlignment = Alignment.Center) {
                Text(stringResource(R.string.forge_ecg_compare), style = Forge.type.body, color = Forge.colors.accent)
            }
        }
        val facts = listOfNotNull(
            stringResource(R.string.forge_ecg_wrist) to
                stringResource(if (reading.wrist == "right") R.string.forge_ecg_right else R.string.forge_ecg_left),
            stringResource(R.string.forge_ecg_result_code) to reading.resultCode.toString(),
            reading.quality?.let { stringResource(R.string.forge_ecg_quality) to stringResource(R.string.forge_ecg_quality_of, it) },
            if (reading.missingSegments > 0) stringResource(R.string.forge_ecg_lost) to reading.missingSegments.toString() else null,
            if (reading.interruptions > 0) stringResource(R.string.forge_ecg_contact) to reading.interruptions.toString() else null,
            if (reading.status == "inconclusive") stringResource(R.string.forge_ecg_status) to stringResource(R.string.forge_ecg_inconclusive_retry) else null)
        EcgCard {
            facts.forEachIndexed { i, (label, value) ->
                if (i > 0) RowDivider()
                Fact(label, value)
            }
        }
    }
}

/** Two saved readings: both average beats on one scale, then the numbers side by side. */
@Composable
private fun EcgComparisonPage(reading: CoreEcg.Reading, other: CoreEcg.Reading, onBack: () -> Unit, infoButton: @Composable () -> Unit) {
    var result by remember(reading.id, other.id) { mutableStateOf<CoreEcg.Comparison?>(null) }
    var read by remember(reading.id, other.id) { mutableStateOf(false) }
    LaunchedEffect(reading.id, other.id) {
        result = withContext(Dispatchers.IO) { CoreEcg.compare(reading.id, other.id) }
        read = true
    }
    SettingsColumn {
        PageTitle(stringResource(R.string.forge_ecg_compare_title), onBack, trailing = infoButton)
        val r = result ?: run { if (!read) ForgePageLoading(); return@SettingsColumn }
        val second = ForgeTokens.Color.systemOrange.resolve()
        Column {
            Text(stringResource(R.string.forge_ecg_this, dateTime(reading.startTs)), style = Forge.type.footnote, color = Forge.colors.accent)
            Text(stringResource(R.string.forge_ecg_other, dateTime(other.startTs)), style = Forge.type.footnote, color = second)
        }
        val a = r.first.analysis
        val b = r.second.analysis
        if (a != null && b != null && a.template.isNotEmpty() && b.template.isNotEmpty()) {
            AverageBeat(a, b.template, Forge.colors.accent, second)
        }
        EcgCard {
            ComparisonRow("" to "", stringResource(R.string.forge_ecg_first_short), stringResource(R.string.forge_ecg_second_short),
                          stringResource(R.string.forge_ecg_diff))
            r.rows.forEach { row ->
                RowDivider()
                ComparisonRow(measureName(row.measure), row.first?.toString() ?: "–", row.second?.toString() ?: "–",
                              row.difference?.let { if (it > 0) "+$it" else it.toString() } ?: "–")
            }
        }
        Text(stringResource(R.string.forge_ecg_compare_note), style = Forge.type.footnote, color = Forge.colors.textTertiary)
    }
}

@Composable
private fun measureName(measure: String): Pair<String, String> = when (measure) {
    "heartRate" -> stringResource(R.string.forge_ecg_hr) to "bpm"
    "pr" -> stringResource(R.string.forge_ecg_pr) to "ms"
    "qrs" -> stringResource(R.string.forge_ecg_qrs) to "ms"
    "qt" -> stringResource(R.string.forge_ecg_qt) to "ms"
    "qtc" -> stringResource(R.string.forge_ecg_qtc) to "ms"
    "rWave" -> stringResource(R.string.forge_ecg_rwave) to "µV"
    else -> "RMSSD" to "ms"
}

@Composable
private fun ComparisonRow(label: Pair<String, String>, first: String, second: String, difference: String) {
    Row(Modifier.fillMaxWidth().padding(vertical = ForgeMetrics.space2), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            if (label.first.isNotEmpty()) Text(label.first, style = Forge.type.body, color = Forge.colors.text)
            if (label.second.isNotEmpty()) Text(label.second, style = Forge.type.caption, color = Forge.colors.textTertiary)
        }
        listOf(first, second, difference).forEachIndexed { i, it ->
            Text(it, style = if (label.first.isEmpty()) Forge.type.caption else Forge.type.body, maxLines = 1,
                 color = if (i == 2 || label.first.isEmpty()) Forge.colors.textSecondary else Forge.colors.text,
                 textAlign = androidx.compose.ui.text.style.TextAlign.End, modifier = Modifier.width(62.dp))
        }
    }
}

@Composable
internal fun EcgResultHeader(reading: CoreEcg.Reading) {
    EcgCard {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
            Icon(Icons.Rounded.MonitorHeart, contentDescription = null, tint = toneColor(reading.tone))
            Text(reading.title, style = Forge.type.headline, color = toneColor(reading.tone))
        }
        Text(dateTime(reading.startTs), style = Forge.type.caption, color = Forge.colors.textSecondary)
        reading.unreadable.forEach { Text(it, style = Forge.type.footnote, color = Forge.colors.textSecondary) }
        Box(Modifier.padding(top = ForgeMetrics.space2)) {
            EcgStats(Triple(stringResource(R.string.forge_ecg_hr), reading.averageHr?.toString() ?: "–", "bpm"),
                     Triple(stringResource(R.string.forge_ecg_hrv), reading.variability?.toString() ?: "–", "ms"),
                     Triple(stringResource(R.string.forge_ecg_length), reading.seconds.toString(), "s"))
        }
    }
}

@Composable
internal fun EcgStats(vararg stats: Triple<String, String, String>) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space4)) {
        stats.forEach { (label, value, unit) -> Box(Modifier.weight(1f)) { Stat(label, value, unit) } }
    }
}

/** iOS `EcgMeasurementsSection`. */
@Composable
internal fun EcgMeasurements(a: CoreEcg.Analysis?) {
    if (a == null) {
        Text(stringResource(R.string.forge_ecg_too_few), style = Forge.type.subhead, color = Forge.colors.textSecondary)
        return
    }
    EcgSection(stringResource(R.string.forge_ecg_rhythm)) { EcgCard {
        EcgStats(Triple(stringResource(R.string.forge_ecg_average), a.meanHeartRate.roundToInt().toString(), "bpm"),
                 Triple(stringResource(R.string.forge_ecg_lowest), a.minHeartRate.roundToInt().toString(), "bpm"),
                 Triple(stringResource(R.string.forge_ecg_highest), a.maxHeartRate.roundToInt().toString(), "bpm"))
        Box(Modifier.padding(vertical = ForgeMetrics.space2)) { RowDivider() }
        Text(if (a.irregularBeats == 0) stringResource(R.string.forge_ecg_no_irregular)
             else stringResource(R.string.forge_ecg_irregular, a.irregularBeats),
             style = Forge.type.subhead, color = Forge.colors.textSecondary)
    } }
    if (a.intervals.size > 1) {
        EcgSection(stringResource(R.string.forge_ecg_between)) { EcgCard {
            IntervalChart(a)
            Text(stringResource(R.string.forge_ecg_between_note), style = Forge.type.caption, color = Forge.colors.textTertiary)
        } }
    }
    EcgSection(stringResource(R.string.forge_ecg_variability)) { EcgCard {
        EcgStats(Triple("RMSSD", a.rmssdMs?.roundToInt()?.toString() ?: "–", "ms"),
                 Triple("SDNN", a.sdnnMs?.roundToInt()?.toString() ?: "–", "ms"),
                 Triple("pNN50", a.pnn50?.roundToInt()?.toString() ?: "–", "%"))
    } }
    if (a.template.isNotEmpty()) {
        EcgSection(stringResource(R.string.forge_ecg_avg_beat)) {
            AverageBeat(a)
            Text(stringResource(R.string.forge_ecg_from_beats, a.beatsAveraged, a.beatsDetected), style = Forge.type.caption,
                 color = Forge.colors.textTertiary)
        }
        EcgSection(stringResource(R.string.forge_ecg_intervals)) { EcgCard {
            Interval(stringResource(R.string.forge_ecg_pr), a.prMs, stringResource(R.string.forge_ecg_pr_typ))
            RowDivider()
            Interval(stringResource(R.string.forge_ecg_qrs), a.qrsMs, stringResource(R.string.forge_ecg_qrs_typ))
            RowDivider()
            Interval(stringResource(R.string.forge_ecg_qt), a.qtMs, null)
            RowDivider()
            Interval(stringResource(R.string.forge_ecg_qtc), a.qtcFridericiaMs, stringResource(R.string.forge_ecg_qtc_typ))
        } }
        Text(stringResource(R.string.forge_ecg_experimental_note), style = Forge.type.footnote, color = Forge.colors.textTertiary)
    }
}

@Composable
private fun Stat(label: String, value: String, unit: String) {
    Column {
        Text(label, style = Forge.type.overline, color = Forge.colors.textSecondary)
        Row(verticalAlignment = Alignment.Bottom) {
            Text(value, style = Forge.type.title2, color = Forge.colors.text)
            if (unit.isNotEmpty()) Text(stringResource(R.string.forge_join_space, "", unit), style = Forge.type.caption, color = Forge.colors.textTertiary, modifier = Modifier.padding(bottom = 3.dp))
        }
    }
}

@Composable
private fun Interval(label: String, ms: Double?, typical: String?) {
    Row(Modifier.fillMaxWidth().padding(vertical = ForgeMetrics.space2), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(label, style = Forge.type.body, color = Forge.colors.text)
            typical?.let { Text(it, style = Forge.type.caption, color = Forge.colors.textTertiary) }
        }
        if (ms != null) Text(stringResource(R.string.forge_ecg_ms, ms.roundToInt()), style = Forge.type.body, color = Forge.colors.text)
        else Text(stringResource(R.string.forge_ecg_not_measurable), style = Forge.type.caption, color = Forge.colors.textTertiary)
    }
}

@Composable
private fun Fact(label: String, value: String) {
    Row(Modifier.fillMaxWidth().padding(vertical = ForgeMetrics.space2)) {
        Text(label, style = Forge.type.body, color = Forge.colors.textSecondary, modifier = Modifier.weight(1f))
        Text(value, style = Forge.type.body, color = Forge.colors.text)
    }
}

/** ECG paper: 1 mm squares, 5 mm squares darker, at 25 mm/s and 10 mm/mV (`EcgPaper`). */
private fun DrawScope.paper(pxPerMm: Float, minor: Color, major: Color) {
    var i = 0
    var x = 0f
    while (x <= size.width) { drawLine(if (i % 5 == 0) major else minor, Offset(x, 0f), Offset(x, size.height)); x += pxPerMm; i++ }
    i = 0
    var y = 0f
    while (y <= size.height) { drawLine(if (i % 5 == 0) major else minor, Offset(0f, y), Offset(size.width, y)); y += pxPerMm; i++ }
}

private const val TARGET_DP_PER_MM = 3.5f

@Composable
private fun paperColors(): Pair<Color, Color> =
    ForgeTokens.Color.systemRed.resolve().let { it.copy(alpha = 0.12f) to it.copy(alpha = 0.28f) }

/** One stretch of the trace with its line at [baseline]; a null breaks it. */
private fun DrawScope.trace(samples: List<Int?>, originX: Float, baseline: Float, ppm: Float, ink: Color) {
    val path = Path()
    var pen = false
    samples.forEachIndexed { i, s ->
        if (s == null) { pen = false; return@forEachIndexed }
        val x = originX + i * ppm / 4
        val y = baseline - s / 1000f * 10 * ppm
        if (pen) path.lineTo(x, y) else path.moveTo(x, y)
        pen = true
    }
    drawPath(path, ink, style = Stroke(width = 1.25.dp.toPx()))
}

/** iOS `EcgLiveStrip`: the newest seconds that fit, entering at the right edge. */
@Composable
internal fun EcgLiveStrip(samples: List<Int>) {
    val ink = Forge.colors.text
    val (minor, major) = paperColors()
    Canvas(Modifier.fillMaxWidth().height((30 * TARGET_DP_PER_MM).dp).clip(RoundedCornerShape(ForgeMetrics.groupedRadius))
               .background(Forge.colors.surface)) {
        val ppm = TARGET_DP_PER_MM.dp.toPx()
        paper(ppm, minor, major)
        val shown = samples.takeLast((size.width / (ppm / 4)).toInt())
        trace(shown, size.width - shown.size * ppm / 4, size.height / 2, ppm, ink)
    }
}

/** iOS `EcgPrintout`: rows of whole seconds on one sheet of paper, every beat found marked under its row. */
@Composable
internal fun EcgPrintout(samples: List<Int?>, beats: List<Double>) {
    val ink = Forge.colors.text
    val accent = Forge.colors.accent
    val label = Forge.type.caption.copy(color = Forge.colors.textTertiary)
    val (minor, major) = paperColors()
    val measurer = androidx.compose.ui.text.rememberTextMeasurer()
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        val seconds = maxOf(2, (maxWidth.value / (TARGET_DP_PER_MM * 25)).roundToInt())
        val mm = maxWidth.value / (seconds * 25)
        val perRow = seconds * 100
        val rows = maxOf(1, (samples.size + perRow - 1) / perRow)
        Canvas(Modifier.fillMaxWidth().height((rows * 20 * mm).dp).clip(RoundedCornerShape(ForgeMetrics.groupedRadius))
                   .background(Forge.colors.surface)) {
            val ppm = mm.dp.toPx()
            val rowH = 20 * ppm
            paper(ppm, minor, major)
            for (row in 0 until rows) {
                val lo = row * perRow
                if (lo >= samples.size) break
                trace(samples.subList(lo, minOf(samples.size, lo + perRow)), 0f, row * rowH + rowH / 2, ppm, ink)
                chartLabel(measurer, "${row * seconds} s", Offset(4.dp.toPx(), row * rowH + 2.dp.toPx()), label)
            }
            beats.forEach { beat ->
                val row = (beat / perRow).toInt()
                val x = ((beat - row * perRow) * ppm / 4).toFloat()
                drawLine(accent, Offset(x, (row + 1) * rowH - 2 * ppm), Offset(x, (row + 1) * rowH - 0.5f * ppm), strokeWidth = 2.dp.toPx())
            }
        }
    }
}

/** iOS `EcgMiniTrace`. */
@Composable
private fun MiniTrace(values: List<Int>, tint: Color) {
    Canvas(Modifier.width(72.dp).height(38.dp).clip(RoundedCornerShape(8.dp)).background(tint.copy(alpha = 0.08f))) {
        val low = values.minOrNull() ?: return@Canvas
        val high = values.maxOrNull() ?: return@Canvas
        if (values.size < 2 || high <= low) return@Canvas
        val path = Path()
        values.forEachIndexed { i, v ->
            val x = size.width * i / (values.size - 1)
            val y = size.height * (1 - (v - low).toFloat() / (high - low))
            if (i == 0) path.moveTo(x, y) else path.lineTo(x, y)
        }
        drawPath(path, tint, style = Stroke(width = 1.2.dp.toPx()))
    }
}

/** iOS `EcgIntervalChart`: the time between beats over the reading, irregular ones in orange. */
@Composable
private fun IntervalChart(a: CoreEcg.Analysis) {
    val accent = Forge.colors.accent
    val orange = ForgeTokens.Color.systemOrange.resolve()
    val grid = Forge.colors.divider.copy(alpha = 0.5f)
    val label = Forge.type.caption.copy(color = Forge.colors.textTertiary)
    val measurer = androidx.compose.ui.text.rememberTextMeasurer()
    Canvas(Modifier.fillMaxWidth().height(170.dp)) {
        val left = 58.dp.toPx(); val bottom = 22.dp.toPx(); val top = 8.dp.toPx()
        val width = size.width - left - 8.dp.toPx(); val height = size.height - bottom - top
        val lo = a.intervalLowMs; val span = a.intervalHighMs - lo
        val end = maxOf(10.0, a.intervals.maxOf { it.seconds })
        fun x(s: Double) = left + (s / end * width).toFloat()
        fun y(ms: Double) = top + ((a.intervalHighMs - ms) / span * height).toFloat()
        listOf(lo, lo + span / 2, a.intervalHighMs).forEach { ms ->
            drawLine(grid, Offset(left, y(ms)), Offset(left + width, y(ms)))
            chartLabel(measurer, "${ms.roundToInt()} ms", Offset(0f, y(ms) - 8.dp.toPx()), label)
        }
        var s = 0
        while (s <= end) {
            chartLabel(measurer, "$s s", Offset(x(s.toDouble()) - 6.dp.toPx(), size.height - 18.dp.toPx()), label)
            s += 10
        }
        a.intervals.forEach { drawCircle(if (it.irregular) orange else accent, 3.dp.toPx(), Offset(x(it.seconds), y(it.ms))) }
    }
}

/** The median beat on enlarged paper, with P, Q, J and T marked where the intervals are measured. */
@Composable
private fun AverageBeat(a: CoreEcg.Analysis, other: List<Double>? = null, firstInk: Color? = null, otherInk: Color? = null) {
    val ink = firstInk ?: Forge.colors.text
    val accent = Forge.colors.accent
    val minor = ForgeTokens.Color.systemRed.resolve().copy(alpha = 0.12f)
    val major = ForgeTokens.Color.systemRed.resolve().copy(alpha = 0.28f)
    val all = a.template + other.orEmpty()
    val hi = (all.maxOrNull() ?: 0.0) / 1000; val lo = (all.minOrNull() ?: 0.0) / 1000
    val top = Math.ceil(maxOf(0.5, hi * 1.15) * 2) / 2; val bottom = Math.ceil(maxOf(0.5, -lo * 1.15) * 2) / 2
    val spanMm = a.template.size / 100f * 25
    val heightMm = ((top + bottom) * 10).toFloat()
    val label = Forge.type.caption.copy(color = accent)
    val measurer = androidx.compose.ui.text.rememberTextMeasurer()
    Canvas(Modifier.fillMaxWidth().aspectRatio(spanMm / heightMm).clip(RoundedCornerShape(ForgeMetrics.groupedRadius))
               .background(Forge.colors.surface)) {
        val ppm = size.width / spanMm
        paper(ppm, minor, major)
        val baseline = (top * 10 * ppm).toFloat()
        val pxPerSample = 25 * ppm / 100
        fun beat(values: List<Double>, color: Color) {
            val path = Path()
            values.forEachIndexed { i, v ->
                val x = i * pxPerSample; val y = baseline - (v / 1000 * 10 * ppm).toFloat()
                if (i == 0) path.moveTo(x, y) else path.lineTo(x, y)
            }
            drawPath(path, color, style = Stroke(width = 1.5.dp.toPx()))
        }
        if (other != null) beat(other, otherInk ?: ink)
        beat(a.template, ink)
        if (other != null) return@Canvas
        a.fiducialsMs.forEach { (name, ms) ->
            val x = ((a.templateRIndex + ms / 1000 * 100) * pxPerSample).toFloat()
            drawLine(accent, Offset(x, 18.dp.toPx()), Offset(x, size.height), strokeWidth = 1.dp.toPx(),
                     pathEffect = PathEffect.dashPathEffect(floatArrayOf(6f, 6f)))
            chartLabel(measurer, name, Offset(x - 4.dp.toPx(), 2.dp.toPx()), label)
        }
    }
}

@Composable
private fun toneColor(tone: String) = when (tone) {
    "positive" -> ForgeTokens.Color.systemGreen.resolve()
    "critical" -> ForgeTokens.Color.systemRed.resolve()
    "warning" -> ForgeTokens.Color.systemOrange.resolve()
    else -> Forge.colors.textSecondary
}

private fun dateTime(ts: Long): String =
    DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT).format(Date(ts * 1000))
