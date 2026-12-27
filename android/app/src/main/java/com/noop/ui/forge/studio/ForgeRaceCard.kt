package com.noop.ui.forge.studio

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.noop.core.CoreStudio.dbl
import com.noop.core.CoreStudio.objects
import com.noop.core.CoreStudio.str
import com.noop.core.StudioText
import com.noop.ui.forge.ExplainerInfoButton
import com.noop.ui.forge.Forge
import com.noop.ui.forge.ForgeCard
import com.noop.ui.forge.ForgeDisplaySize
import org.json.JSONArray
import org.json.JSONObject

/*
 * Fork (DX23876): iOS `RaceCardView.swift`. One card of the race page, always built the same way: title with its info
 * symbol, the big number, one short line, the picture (time band or course), the choices, the lines, one note and its
 * buttons.
 */

@Composable
internal fun RaceCard(card: JSONObject, onAction: (JSONObject) -> Unit, onChoice: (String) -> Unit) {
    ForgeCard(Modifier.fillMaxWidth(), contentPadding = 16.dp) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Heading(card)
            card.optJSONObject("band")?.let { RaceTimeBand(it) }
            card.optJSONObject("chart")?.let { RaceProfile(it) }
            val choices = card.optJSONArray("choices").objects()
            if (choices.isNotEmpty()) Choices(choices, onChoice)
            val lines = card.optJSONArray("lines").objects()
            if (lines.isNotEmpty()) Lines(lines, card.optInt("shown", 6))
            card.str("note")?.let { Text(it, style = Forge.type.body, color = Forge.colors.text) }
            for (action in card.optJSONArray("actions").objects()) {
                RaceButton(action.optString("title"), prominent = action.optBoolean("prominent")) { onAction(action) }
            }
            card.str("source")?.let { Text(it, style = Forge.type.caption, color = Forge.colors.textTertiary) }
        }
    }
}

@Composable
private fun Heading(card: JSONObject) {
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(card.optString("title"), Modifier.weight(1f).semantics { heading() }, style = Forge.type.title2, color = Forge.colors.text)
            card.str("info")?.let { ExplainerInfoButton(card.optString("title"), it) {} }
        }
        card.str("headline")?.let {
            Text(it, style = Forge.type.title1.copy(fontWeight = FontWeight.Bold, fontSize = ForgeDisplaySize.title), color = Forge.colors.text)
        }
        card.str("sub")?.let { Text(it, style = Forge.type.body, color = Forge.colors.textSecondary) }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun Choices(items: List<JSONObject>, onChoice: (String) -> Unit) {
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        for (c in items) {
            RaceTile(c.optString("title"), c.str("detail"), c.optBoolean("selected"), Modifier.weight(1f).widthIn(min = 90.dp)) {
                if (!c.optBoolean("selected")) onChoice(c.optString("id"))
            }
        }
    }
}

/** One of a few answers: a quiet tile, the chosen one with the accent's ring. */
@Composable
internal fun RaceTile(title: String, detail: String?, on: Boolean, modifier: Modifier = Modifier, onClick: () -> Unit) {
    val shape = RoundedCornerShape(10.dp)
    Column(modifier.heightIn(min = 52.dp).clip(shape).background(studioFill()).border(2.dp, if (on) builderAccent() else Color.Transparent, shape)
        .clickable(role = Role.RadioButton, onClick = onClick).semantics { selected = on }.padding(horizontal = 8.dp, vertical = 8.dp),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
        Text(title, style = Forge.type.subhead.copy(fontWeight = if (on) FontWeight.SemiBold else FontWeight.Medium), color = Forge.colors.text,
            textAlign = TextAlign.Center)
        if (!detail.isNullOrEmpty()) Text(detail, style = Forge.type.caption, color = Forge.colors.textSecondary, textAlign = TextAlign.Center)
    }
}

@Composable
private fun Lines(lines: List<JSONObject>, shown: Int) {
    var all by remember { mutableStateOf(false) }
    Column {
        val visible = if (all) lines else lines.take(shown)
        visible.forEachIndexed { i, line ->
            if (i > 0) BuilderDivider()
            RaceLineRow(line)
        }
        if (lines.size > shown) {
            Text(if (all) StudioText.t("Show less") else StudioText.t("Show all %lld", lines.size), color = builderAccent(),
                style = Forge.type.footnote.copy(fontWeight = FontWeight.SemiBold),
                modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(role = Role.Button) { all = !all }.padding(vertical = 14.dp))
        }
    }
}

/** One line: symbol, name over its detail, value at the end; a thin bar under it when the line carries a share. */
@Composable
private fun RaceLineRow(line: JSONObject) {
    val past = line.optBoolean("past")
    val current = line.optBoolean("current")
    Row(Modifier.fillMaxWidth().alpha(if (past) 0.55f else 1f).semantics(mergeDescendants = true) {}.padding(vertical = 10.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
        line.str("symbol")?.let {
            Icon(studioSymbol(if (past) "checkmark" else it), null, tint = if (current) builderAccent() else Forge.colors.textSecondary,
                modifier = Modifier.size(20.dp))
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(line.optString("title"), color = Forge.colors.text,
                style = if (current) Forge.type.body.copy(fontWeight = FontWeight.SemiBold) else Forge.type.body)
            line.str("detail")?.let { Text(it, style = Forge.type.caption, color = Forge.colors.textSecondary) }
            line.dbl("share")?.let { StudioMeterBar(it, Forge.colors.textSecondary, height = 4.dp) }
        }
        line.str("value")?.let { Text(it, style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.text) }
    }
}

@Composable
internal fun RaceButton(title: String, prominent: Boolean = false, onClick: () -> Unit) {
    Box(Modifier.fillMaxWidth().heightIn(min = 48.dp).clip(CircleShape).background(if (prominent) builderAccent() else studioFill())
        .clickable(role = Role.Button, onClick = onClick).padding(horizontal = 12.dp, vertical = 12.dp), contentAlignment = Alignment.Center) {
        Text(title, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), textAlign = TextAlign.Center,
            color = if (prominent) studioOnAccent() else Forge.colors.text)
    }
}

/** A triangle for the first mark and a diamond for the second, so they are told apart without colour. */
private fun DrawScope.mark(center: Offset, r: Float, diamond: Boolean, color: Color) {
    val path = Path().apply {
        moveTo(center.x, center.y - r)
        lineTo(center.x + r, if (diamond) center.y else center.y + r)
        if (diamond) lineTo(center.x, center.y + r)
        lineTo(center.x - r, if (diamond) center.y else center.y + r)
        close()
    }
    drawPath(path, color)
}

/** The finishing time as a band: the likely range, its middle, and today's time and the target marked on it. */
@Composable
private fun RaceTimeBand(band: JSONObject) {
    val marks = band.optJSONArray("marks").objects()
    val accent = builderAccent()
    val fill = studioFill()
    val ink = Forge.colors.text
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Canvas(Modifier.fillMaxWidth().height(20.dp)) {
            val h = 10.dp.toPx()
            val y = (size.height - h) / 2
            val low = band.optDouble("low", 0.0).toFloat() * size.width
            val high = band.optDouble("high", 1.0).toFloat() * size.width
            drawRoundRect(fill, Offset(0f, y), Size(size.width, h), CornerRadius(h / 2))
            drawRoundRect(accent.copy(alpha = 0.45f), Offset(low, y), Size(maxOf(high - low, h), h), CornerRadius(h / 2))
            drawCircle(accent, 8.dp.toPx(), Offset(band.optDouble("value", 0.5).toFloat() * size.width, size.height / 2))
            marks.forEachIndexed { i, m -> mark(Offset(m.optDouble("at", 0.5).toFloat() * size.width, size.height / 2), 6.dp.toPx(), i > 0, ink) }
        }
        marks.forEachIndexed { i, m ->
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                Canvas(Modifier.size(9.dp)) { mark(center, size.width / 2, i > 0, ink) }
                Text(m.optString("label"), style = Forge.type.caption, color = Forge.colors.textSecondary)
            }
        }
    }
}

/** The course's heights with its climbs in the accent and the aid stations as ticks. */
@Composable
private fun RaceProfile(chart: JSONObject) {
    val accent = builderAccent()
    val data = Forge.colors.textSecondary
    val ink = Forge.colors.text
    val points = chart.optJSONArray("points").objects().map { it.optDouble("x", 0.0).toFloat() to it.optDouble("y", 0.0).toFloat() }
    val climbs = chart.optJSONArray("climbs").objects().map { it.optDouble("from", 0.0).toFloat() to it.optDouble("to", 0.0).toFloat() }
    val stations = (chart.optJSONArray("stations") ?: JSONArray()).let { a -> (0 until a.length()).map { a.optDouble(it, 0.0).toFloat() } }
    val axis = @Composable { text: String -> Text(text, style = Forge.type.caption, color = Forge.colors.textSecondary) }
    Column(Modifier.clearAndSetSemantics { contentDescription = chart.optString("spoken") }, verticalArrangement = Arrangement.spacedBy(4.dp)) {
        chart.optJSONArray("yTicks").objects().lastOrNull()?.let { axis(it.optString("label")) }
        Canvas(Modifier.fillMaxWidth().height(130.dp)) {
            val places = points.map { (x, y) -> Offset(x * size.width, size.height * (1 - y * 0.9f) - 2.dp.toPx()) }
            val area = smoothArea(places, size.height)
            drawPath(area, Brush.verticalGradient(listOf(data.copy(alpha = 0.35f), data.copy(alpha = 0.08f))))
            for ((from, to) in climbs) {
                clipRect(left = from * size.width, right = maxOf(to * size.width, from * size.width + 2.dp.toPx())) {
                    drawPath(area, accent.copy(alpha = 0.55f))
                }
            }
            drawPath(smoothLine(places), ink, style = Stroke(2.dp.toPx(), cap = StrokeCap.Round))
            for (at in stations) {
                drawLine(ink, Offset(at * size.width, size.height - 12.dp.toPx()), Offset(at * size.width, size.height), 2.dp.toPx(), StrokeCap.Round)
            }
        }
        // Each label is followed by the room to the next one, the last by the room to the finish.
        Row(Modifier.fillMaxWidth()) {
            val ticks = chart.optJSONArray("xTicks").objects()
            ticks.forEachIndexed { i, tick ->
                axis(tick.optString("label"))
                val next = ticks.getOrNull(i + 1)?.optDouble("at", 1.0) ?: 1.0
                val room = (next - tick.optDouble("at", 0.0)).toFloat()
                if (room > 0.02f) Spacer(Modifier.weight(room))
            }
        }
    }
}
