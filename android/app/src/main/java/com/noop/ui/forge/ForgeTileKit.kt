package com.noop.ui.forge

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

// Fork (DX23876), owner 2026-12-07: the parts every Today widget is built from, as iOS's `ForgeTileKit`. One head, one
// empty state. Since the calm-chrome round (owner 2026-12-14) only the score rings glow. Each part carries no data rule.

/** How strongly a tile's mark glows: not at all since the calm-chrome round (iOS `ForgeGlow`). */
internal object ForgeGlow {
    @Suppress("UNUSED_PARAMETER")
    fun alpha(dark: Boolean): Float = 0f
}

/** A widget's head, as iOS's `ForgeTileHeader`: its symbol in its colour, its name, an optional short figure and the
 *  chevron that says the card opens its page. */
@Composable
internal fun ForgeTileHeader(title: String, icon: ImageVector?, tint: Color, trailing: String? = null, chevron: Boolean = true) {
    val colors = Forge.colors
    Row(verticalAlignment = Alignment.CenterVertically) {
        if (icon != null) {
            Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(18.dp))
            Spacer(Modifier.width(ForgeMetrics.space2))
        }
        Text(title, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = colors.text, maxLines = 2,
             modifier = Modifier.weight(1f))
        trailing?.let {
            Text(it, style = Forge.type.caption.copy(fontWeight = FontWeight.Medium), color = colors.textSecondary, maxLines = 1)
        }
        if (chevron) Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, contentDescription = null, tint = colors.textTertiary)
    }
}

/** A ring drawn as the head rings are, as iOS's `ForgeGlowRing`: a quiet track, the share in the widget's colour with a
 *  soft glow under it, round ends. Anything placed inside sits at its centre. */
@Composable
internal fun ForgeGlowRing(fraction: Double, tint: Color, size: Dp, lineWidth: Dp = 5.dp,
                           center: @Composable BoxScope.() -> Unit = {}) {
    val dark = Forge.colors.dark
    val share = fraction.coerceIn(0.0, 1.0).toFloat()
    Box(Modifier.size(size).clearAndSetSemantics { }, contentAlignment = Alignment.Center) {
        Canvas(Modifier.fillMaxSize()) {
            val w = lineWidth.toPx()
            val inset = w / 2 + w // room for the glow
            val arcSize = Size(this.size.width - inset * 2, this.size.height - inset * 2)
            val topLeft = Offset(inset, inset)
            drawArc(tint.copy(alpha = 0.16f), 0f, 360f, false, topLeft, arcSize, style = Stroke(w))
            if (share > 0f) {
                // The glow: the same arc wider and faint under the line.
                drawArc(tint.copy(alpha = ForgeGlow.alpha(dark) * 0.45f), -90f, 360f * share, false, topLeft, arcSize,
                        style = Stroke(w * 2.6f, cap = StrokeCap.Round))
                drawArc(Brush.sweepGradient(listOf(tint.copy(alpha = 0.65f), tint)), -90f, 360f * share, false, topLeft,
                        arcSize, style = Stroke(w, cap = StrokeCap.Round))
            }
        }
        center()
    }
}

/** A share as a bar, as iOS's `ForgeGlowBar`: a quiet track, the filled part brightening to its end, which glows. */
@Composable
internal fun ForgeGlowBar(fraction: Double, tint: Color, height: Dp = 6.dp) {
    val dark = Forge.colors.dark
    val share = fraction.coerceIn(0.0, 1.0).toFloat()
    Box(Modifier.fillMaxWidth().height(height + 6.dp).clearAndSetSemantics { }, contentAlignment = Alignment.CenterStart) {
        Box(Modifier.fillMaxWidth().height(height).background(tint.copy(alpha = 0.14f), CircleShape))
        if (share > 0f) {
            Box(Modifier.fillMaxWidth(share).height(height)
                    .drawBehind {
                        drawRoundRect(tint.copy(alpha = ForgeGlow.alpha(dark) * 0.5f), topLeft = Offset(-2f, -3f),
                                      size = Size(this.size.width + 4f, this.size.height + 6f),
                                      cornerRadius = androidx.compose.ui.geometry.CornerRadius(this.size.height))
                    }
                    .background(Brush.horizontalGradient(listOf(tint.copy(alpha = 0.55f), tint)), CircleShape))
        }
    }
}

/** One day of a week strip (iOS `ForgeWeekDay`). */
internal data class ForgeWeekDay(val key: String, val letter: String, val state: State, val isToday: Boolean) {
    enum class State { Done, Planned, Open }
}

/** A week as seven short columns, as iOS's `ForgeWeekStrip`: done glows in the colour, planned is ringed in it. */
@Composable
internal fun ForgeWeekStrip(days: List<ForgeWeekDay>, tint: Color) {
    val colors = Forge.colors
    val shape = RoundedCornerShape(6.dp)
    Row(Modifier.fillMaxWidth().clearAndSetSemantics { }, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        days.forEach { day ->
            Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally,
                   verticalArrangement = Arrangement.spacedBy(6.dp)) {
                val pill = Modifier.fillMaxWidth().height(22.dp)
                when (day.state) {
                    ForgeWeekDay.State.Done -> Box(pill
                        .drawBehind {
                            drawRoundRect(tint.copy(alpha = ForgeGlow.alpha(colors.dark) * 0.5f), topLeft = Offset(-3f, -3f),
                                          size = Size(size.width + 6f, size.height + 6f),
                                          cornerRadius = androidx.compose.ui.geometry.CornerRadius(8.dp.toPx()))
                        }
                        .background(Brush.verticalGradient(listOf(tint, tint.copy(alpha = 0.7f))), shape))
                    ForgeWeekDay.State.Planned -> Box(pill.background(tint.copy(alpha = 0.10f), shape)
                        .drawBehind {
                            drawRoundRect(tint, cornerRadius = androidx.compose.ui.geometry.CornerRadius(6.dp.toPx()),
                                          style = Stroke(1.5.dp.toPx(),
                                                         pathEffect = PathEffect.dashPathEffect(floatArrayOf(3.dp.toPx(), 3.dp.toPx()))))
                        })
                    ForgeWeekDay.State.Open -> Box(pill.background(colors.textSecondary.copy(alpha = 0.10f), shape))
                }
                Text(day.letter, style = Forge.type.caption.copy(fontWeight = if (day.isToday) FontWeight.Bold else FontWeight.Normal),
                     color = if (day.isToday) colors.text else colors.textSecondary)
            }
        }
    }
}

/** What an empty widget says, as iOS's `ForgeTileEmpty`: its symbol on a soft disc of its colour and one line. */
@Composable
internal fun ForgeTileEmpty(icon: ImageVector?, text: String, tint: Color) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        // No symbol where the tile's header already shows the same one right above (unslop round 2026-12-18, as iOS).
        if (icon != null) {
            // In the measure's colour without a disc (calm-chrome round, 2026-12-14, as iOS).
            Box(Modifier.size(width = 24.dp, height = 36.dp), contentAlignment = Alignment.Center) {
                Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(18.dp))
            }
            Spacer(Modifier.width(ForgeMetrics.space3))
        }
        Text(text, style = Forge.type.caption, color = Forge.colors.textSecondary, modifier = Modifier.weight(1f))
    }
}

/** A small coloured word for a state, as iOS's `ForgeStateChip`: its colour washed behind it. */
@Composable
internal fun ForgeStateChip(text: String, tint: Color, icon: ImageVector? = null) {
    // Never cut at a large font scale (review 2026-12-17): the word wraps in a rounded box instead.
    Row(Modifier.background(tint.copy(alpha = 0.16f), androidx.compose.foundation.shape.RoundedCornerShape(10.dp))
            .padding(horizontal = 8.dp, vertical = 4.dp),
        verticalAlignment = Alignment.CenterVertically) {
        if (icon != null) {
            Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(12.dp))
            Spacer(Modifier.width(4.dp))
        }
        Text(text, style = Forge.type.caption.copy(fontWeight = FontWeight.SemiBold), color = tint)
    }
}

/** A category's mark: its symbol in its colour, in a column as wide as the old square so rows still line up (iOS
 *  `categoryMark`). The coloured square behind it went in the calm-chrome round (owner 2026-12-14). */
@Composable
internal fun ForgeCategoryMark(icon: ImageVector, tint: Color, size: Dp = 36.dp) {
    Box(Modifier.size(width = size * 0.8f, height = size), contentAlignment = Alignment.Center) {
        Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(size * 0.55f))
    }
}
