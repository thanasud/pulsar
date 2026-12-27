package com.noop.ui.forge.studio

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.noop.core.CoreStudio.dbl
import com.noop.core.CoreStudio.objects
import com.noop.core.CoreStudio.str
import com.noop.core.CoreStudio.strings
import com.noop.core.StudioText
import com.noop.ui.forge.ExplainerInfoButton
import com.noop.ui.forge.Forge
import com.noop.ui.forge.ForgeCard
import org.json.JSONObject
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.min
import kotlin.math.sin

/*
 * Fork (DX23876): what is still missing for the wearer's own race, on five axes (iOS `TrainingRadarCard.swift`).
 * Reusable: give it the core's `RadarCard` (`CoreSensors.radar` for a plan's next race, op `radar.card` for any).
 *
 * An axis without enough data stays empty and grey, never at zero. A need that is an assumption and a value that is
 * worked out say so in the list, not only in the picture.
 */
@Composable
fun TrainingRadarCard(card: JSONObject, modifier: Modifier = Modifier) {
    val axes = card.optJSONArray("axes").objects()
    ForgeCard(modifier.fillMaxWidth()) {
        Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(card.optString("headline"), Modifier.weight(1f).semantics { heading() }, style = Forge.type.title2, color = Forge.colors.text)
                    ExplainerInfoButton(StudioText.t("What your race asks for"), card.optJSONArray("info").strings().joinToString("\n\n")) {}
                }
                card.str("detail")?.let { Text(it, style = Forge.type.body, color = Forge.colors.textSecondary) }
            }
            // The list below says the same in words.
            Box(Modifier.fillMaxWidth().clearAndSetSemantics { }, contentAlignment = Alignment.Center) {
                RadarShape(axes, Modifier.widthIn(max = 260.dp).fillMaxWidth().aspectRatio(1.1f))
            }
            for (a in axes) RadarRow(a)
        }
    }
}

@Composable
private fun RadarRow(a: JSONObject) {
    val quiet = Forge.colors.textSecondary
    val dot = if (a.optBoolean("isFocus")) sessionAccent() else if (a.dbl("ratio") == null) quiet.copy(alpha = 0.3f) else quiet
    Column(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Box(Modifier.size(8.dp).background(dot, CircleShape))
            Text(a.optString("name"), Modifier.weight(1f), style = Forge.type.body, color = Forge.colors.text)
            a.str("value")?.let { Text(it, Modifier.weight(1f), style = Forge.type.body, color = Forge.colors.text, textAlign = TextAlign.End) }
        }
        val note = a.str("missing") ?: listOfNotNull(
            StudioText.t("Your value is an estimate").takeIf { a.optBoolean("estimate") },
            StudioText.t("What the race needs is an assumption").takeIf { a.optBoolean("assumedNeed") },
        ).joinToString(" · ").ifEmpty { null }
        note?.let { Text(it, style = Forge.type.caption, color = quiet) }
    }
}

/** Five spokes; the ring is what the race asks for. Two neighbours with a value are joined, an empty one leaves a gap. */
@Composable
private fun RadarShape(axes: List<JSONObject>, modifier: Modifier) {
    val quiet = Forge.colors.textSecondary
    val accent = sessionAccent()
    Canvas(modifier) {
        if (axes.size < 3) return@Canvas
        val center = Offset(size.width / 2, size.height * 0.53f)
        // 1.25 is the farthest a value is drawn, so nothing leaves the picture.
        val unit = min(size.width, size.height) / 2 / 1.3f
        fun point(i: Int, r: Double): Offset {
            val angle = 2 * PI * i / axes.size - PI / 2
            return Offset(center.x + (cos(angle) * unit * r).toFloat(), center.y + (sin(angle) * unit * r).toFloat())
        }
        fun shape(r: (Int) -> Double) = Path().apply {
            axes.indices.forEach { i -> point(i, r(i)).let { if (i == 0) moveTo(it.x, it.y) else lineTo(it.x, it.y) } }
            close()
        }
        axes.forEachIndexed { i, a ->
            val empty = a.dbl("ratio") == null
            drawLine(quiet.copy(alpha = if (empty) 0.15f else 0.3f), center, point(i, 1.0), 1.dp.toPx(),
                     pathEffect = if (empty) PathEffect.dashPathEffect(floatArrayOf(3.dp.toPx(), 3.dp.toPx())) else null)
        }
        drawPath(shape { 0.5 }, quiet.copy(alpha = 0.15f), style = Stroke(1.dp.toPx()))
        drawPath(shape { 1.0 }, quiet.copy(alpha = 0.6f), style = Stroke(1.5.dp.toPx()))
        fun joined(key: String, width: Float, colour: androidx.compose.ui.graphics.Color) {
            for (i in axes.indices) {
                val j = (i + 1) % axes.size
                val a = axes[i].dbl(key) ?: continue
                val b = axes[j].dbl(key) ?: continue
                drawLine(colour, point(i, a), point(j, b), width, cap = StrokeCap.Round)
            }
        }
        if (axes.all { it.dbl("ratio") != null }) drawPath(shape { axes[it].dbl("ratio") ?: 0.0 }, accent.copy(alpha = 0.14f))
        joined("before", 1.dp.toPx(), quiet)
        joined("ratio", 2.5.dp.toPx(), accent)
        axes.forEachIndexed { i, a ->
            a.dbl("ratio")?.let { drawCircle(accent, (if (a.optBoolean("isFocus")) 7 else 4).dp.toPx(), point(i, it)) }
        }
    }
}
