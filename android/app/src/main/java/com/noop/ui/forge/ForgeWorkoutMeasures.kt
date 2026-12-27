package com.noop.ui.forge

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.noop.core.ChartFigure
import com.noop.core.CoreStudio.objects
import com.noop.core.CoreStudio.str
import com.noop.core.CoreStudio.strings
import com.noop.core.StudioText
import org.json.JSONArray
import org.json.JSONObject

/*
 * Fork (DX23876): what sensors measured in a workout, on its page (iOS `WorkoutMeasuresViews.swift`): steady or fading,
 * power, running form, the same route before and the lengths of a swim. Words and numbers are the core's
 * (`measures.card`, `WorkoutMeasuresCard`).
 */

@Composable
internal fun WorkoutMeasuresCards(card: JSONObject) {
    ForgeCard(Modifier.fillMaxWidth()) {
        Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
            MeasuresHead(card.optString("headline"), card.str("detail"), card.optJSONArray("info").strings())
            card.optJSONObject("chart")?.let { MeasuredLine(it) }
            SensorFactGrid(card.optJSONArray("facts").objects())
            card.str("source")?.takeIf { it.isNotEmpty() }?.let {
                Text(it, style = Forge.type.footnote, color = Forge.colors.textTertiary)
            }
        }
    }
    card.optJSONObject("swim")?.let { PoolLengthsCard(it) }
    // With nothing else measured the route is the card itself.
    card.optJSONObject("route")?.takeIf { it.optString("headline") != card.optString("headline") }?.let { MeasuresSection(it) }
    card.optJSONObject("form")?.let { MeasuresSection(it) }
}

@Composable
private fun MeasuresSection(s: JSONObject) {
    ForgeCard(Modifier.fillMaxWidth()) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            MeasuresHead(s.optString("headline"), s.str("detail"), emptyList())
            SensorFactGrid(s.optJSONArray("facts").objects())
        }
    }
}

@Composable
private fun MeasuresHead(headline: String, detail: String?, info: List<String>) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(headline, Modifier.weight(1f).semantics { heading() }, style = Forge.type.headline, color = Forge.colors.text)
        if (info.isNotEmpty()) ExplainerInfoButton(headline, info.joinToString("\n\n")) {}
    }
    detail?.let { Text(it, style = Forge.type.subhead, color = Forge.colors.textSecondary) }
}

/** Labels with their values, two in a row; one below the other in the largest text sizes. */
@Composable
internal fun SensorFactGrid(facts: List<JSONObject>) {
    if (facts.isEmpty()) return
    val columns = if (LocalDensity.current.fontScale >= 1.5f) 1 else 2
    Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
        for (row in facts.chunked(columns)) {
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                for (fact in row) {
                    Column(Modifier.weight(1f).semantics(mergeDescendants = true) {}) {
                        Text(fact.optString("label"), style = Forge.type.footnote, color = Forge.colors.textSecondary)
                        Text(fact.optString("value"), color = Forge.colors.text,
                             style = Forge.type.title2.copy(fontWeight = FontWeight.Bold))
                    }
                }
                if (row.size < columns) androidx.compose.foundation.layout.Spacer(Modifier.weight(1f))
            }
        }
    }
}

/** The main value over the workout. A gap in the line is a gap in the measurement. */
@Composable
private fun MeasuredLine(chart: JSONObject) {
    val raw = chart.optJSONArray("points") ?: JSONArray()
    val points = remember(chart) { (0 until raw.length()).map { if (raw.isNull(it)) null else raw.optDouble(it) } }
    val values = points.filterNotNull()
    if (values.size < 2) return
    val high = values.max()
    val low = values.min()
    val colour = ForgeTokens.StrandPalette.effortColor.resolve()
    Column(Modifier.spokenChart(chart.optString("title"), values, ChartFigure.Number(unit = chart.optString("unit"))),
           verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(chart.optString("highest"), style = Forge.type.caption, color = Forge.colors.textTertiary)
        Canvas(Modifier.fillMaxWidth().height(90.dp)) {
            val span = maxOf(high - low, 1.0)
            val path = Path()
            var open = false
            points.forEachIndexed { i, value ->
                if (value == null) { open = false; return@forEachIndexed }
                val p = Offset(size.width * i / (points.size - 1), size.height * (1 - ((value - low) / span).toFloat()))
                if (open) path.lineTo(p.x, p.y) else { path.moveTo(p.x, p.y); open = true }
            }
            drawPath(path, colour, style = Stroke(2.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round))
        }
        Text(chart.optString("lowest"), style = Forge.type.caption, color = Forge.colors.textTertiary)
    }
}

/** The lengths of a swim. The first eight, the rest on request. */
@Composable
private fun PoolLengthsCard(swim: JSONObject) {
    var all by remember { mutableStateOf(false) }
    val lengths = swim.optJSONArray("lengths").objects()
    ForgeCard(Modifier.fillMaxWidth()) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(StudioText.t("Lengths"), Modifier.semantics { heading() }, style = Forge.type.headline, color = Forge.colors.text)
            SensorFactGrid(swim.optJSONArray("facts").objects())
            for (l in if (all) lengths else lengths.take(8)) {
                Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text(l.optInt("number").toString(), Modifier.widthIn(min = 24.dp), style = Forge.type.subhead,
                         color = Forge.colors.textTertiary)
                    Text(l.optString("style"), Modifier.weight(1f), style = Forge.type.subhead, color = Forge.colors.text)
                    l.str("strokes")?.let { Text(it, style = Forge.type.subhead, color = Forge.colors.textSecondary) }
                    Text(l.optString("time"), style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.text)
                }
            }
            if (lengths.size > 8) {
                TextButton(onClick = { all = !all }, Modifier.heightIn(min = 48.dp)) {
                    Text(if (all) StudioText.t("Show fewer") else StudioText.t("Show all lengths"))
                }
            }
        }
    }
}
