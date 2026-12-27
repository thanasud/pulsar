package com.noop.ui.forge

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Bedtime
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.noop.core.CoreSessionEcho
import kotlin.math.abs
import kotlin.math.roundToInt

/*
 * Fork (DX23876): the night after a workout (iOS `SessionEchoCardView`, `ForgeTrainingView.morningRow`). Every figure
 * and sentence comes from the core.
 *
 * Analysis migration required: no.
 */

/** Null while the core has nothing to show for the workout that began at [startTs]. */
@Composable
internal fun rememberSessionEcho(startTs: Long?, revision: Int = 0): CoreSessionEcho.Card? {
    val context = LocalContext.current
    val card by produceState<CoreSessionEcho.Card?>(null, startTs, revision) {
        value = startTs?.let { core(context) { CoreSessionEcho.card(it) } }
    }
    return card
}

/** The card's contents without a card of their own, for a sheet that draws dividers instead. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun SessionEchoContent(card: CoreSessionEcho.Card) {
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(card.title, style = Forge.type.headline, color = Forge.colors.text, modifier = Modifier.semantics { heading() })
        card.waiting?.let { EchoNote(it) }
        if (card.figures.isNotEmpty()) FlowRow(horizontalArrangement = Arrangement.spacedBy(32.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            card.figures.forEach { f ->
                Column(Modifier.semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(f.name, style = Forge.type.caption, color = Forge.colors.textSecondary)
                    Text(f.value, style = Forge.type.headline, color = Forge.colors.text)
                    Text(f.place, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.text)
                    Text(f.usual, style = Forge.type.caption, color = Forge.colors.textSecondary)
                }
            }
        }
        card.caution?.let { EchoNote(it) }
        card.pattern?.let { pattern ->
            HorizontalDivider(color = Forge.colors.divider)
            if (card.rows.isEmpty()) EchoNote(pattern) else {
                EchoNights(card)
                Text(pattern, style = Forge.type.subhead, color = Forge.colors.text)
            }
        }
    }
}

@Composable
private fun EchoNote(text: String) { Text(text, style = Forge.type.subhead, color = Forge.colors.textSecondary) }

/** Two rows of nights, one dot each, on one axis of beats around the usual; this workout's own night as a ring. */
@Composable
private fun EchoNights(card: CoreSessionEcho.Card) {
    // Both rows share one scale and the usual stays in the middle.
    val reach = maxOf(4.0, card.rows.flatMap { it.offsets + listOfNotNull(it.own) }.maxOfOrNull { abs(it) } ?: 4.0)
    val accent = strengthAccent(); val quiet = Forge.colors.textSecondary
    val axis = Forge.colors.textTertiary; val ink = Forge.colors.text
    // The sentence under the picture says what it shows.
    Column(Modifier.fillMaxWidth().clearAndSetSemantics {}, verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(card.axis, style = Forge.type.subhead, color = ink)
        card.rows.forEachIndexed { index, row ->
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(row.name, style = Forge.type.caption, color = quiet)
                Canvas(Modifier.fillMaxWidth().height(30.dp)) {
                    val inset = 7.dp.toPx(); val width = size.width - inset * 2; val middle = size.height / 2
                    fun x(beats: Double) = inset + width * ((beats + reach) / (2 * reach)).toFloat()
                    drawLine(axis.copy(alpha = 0.5f), Offset(x(0.0), 0f), Offset(x(0.0), size.height), 1.dp.toPx())
                    val tint = if (index == 0) accent else quiet
                    row.offsets.forEachIndexed { i, v ->
                        // Three heights, so nights with the same pulse stay apart.
                        drawCircle(tint.copy(alpha = 0.55f), 3.dp.toPx(), Offset(x(v), middle + (i % 3 - 1) * 7.dp.toPx()))
                    }
                    if (row.offsets.isNotEmpty()) {
                        drawRoundRect(tint, Offset(x(row.offsets.average()) - 1.5.dp.toPx(), 1.dp.toPx()),
                            Size(3.dp.toPx(), size.height - 2.dp.toPx()), CornerRadius(1.5.dp.toPx()))
                    }
                    row.own?.let { drawCircle(ink, 6.dp.toPx(), Offset(x(it), middle), style = Stroke(2.dp.toPx())) }
                }
            }
        }
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            listOf("−${reach.roundToInt()} bpm", "0", "+${reach.roundToInt()} bpm").forEach {
                Text(it, style = Forge.type.caption, color = axis)
            }
        }
        if (card.rows.any { it.own != null }) Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(12.dp).border(2.dp, ink, CircleShape))
            Text(card.thisNight, style = Forge.type.caption, color = quiet)
        }
    }
}

/** One row the morning after a workout; the workout's own page has the whole card. */
@Composable
internal fun SessionEchoMorningRow(morning: CoreSessionEcho.Morning, onOpen: () -> Unit) {
    ForgeCard(Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = onOpen)) {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Rounded.Bedtime, contentDescription = null, tint = strengthAccent(), modifier = Modifier.size(24.dp))
            Column(Modifier.weight(1f)) {
                Text(morning.title, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.text)
                Text(morning.line, style = Forge.type.caption, color = Forge.colors.textSecondary)
            }
            Icon(Icons.Rounded.ChevronRight, contentDescription = null, tint = Forge.colors.textTertiary, modifier = Modifier.size(20.dp))
        }
    }
}
