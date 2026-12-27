package com.noop.ui

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Bedtime
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Coffee
import androidx.compose.material.icons.rounded.DirectionsWalk
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.GridView
import androidx.compose.material.icons.rounded.LocalHospital
import androidx.compose.material.icons.rounded.Medication
import androidx.compose.material.icons.rounded.People
import androidx.compose.material.icons.rounded.Psychology
import androidx.compose.material.icons.rounded.Restaurant
import androidx.compose.material.icons.rounded.WaterDrop
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.rotate as rotateDraw
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.noop.ui.forge.ForgeIconColors
import com.noop.ui.forge.ForgeTokens
import com.noop.ui.forge.MenuHue
import com.noop.ui.forge.MenuTopic

// The journal's look on Android (journal plan 2026-12-07), as the iPhone's JournalStyle and the parts of
// JournalDayCard: the card with its optional wash, the section label, the ring of what is answered, the no and yes
// switch, the drawn faces of the feeling scales and the journal's colours. Analysis migration required: no.

/** The radii of the journal's cards and tiles (`JournalStyle`). */
internal object JournalShape {
    val cardRadius = 22.dp
    val tileRadius = 16.dp
}

/** One section of the journal in its host's card, with an optional wash of the section's colour from the top. */
@Composable
internal fun JournalCard(modifier: Modifier = Modifier, wash: Color? = null, content: @Composable () -> Unit) {
    val shape = RoundedCornerShape(JournalShape.cardRadius)
    Box(modifier.fillMaxWidth().clip(shape).background(Palette.surfaceRaised)
        .then(if (wash != null) Modifier.background(Brush.verticalGradient(
            0f to wash.copy(alpha = 0.22f), 0.7f to wash.copy(alpha = 0f))) else Modifier)
        .padding(16.dp)) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) { content() }
    }
}

/**
 * A section header in sentence case (iOS `JournalOverline`), its symbol in [symbolTint]: a category's menu hue
 * ([JournalTint.menuSymbol]) or, by default, the secondary text colour.
 */
@Composable
internal fun JournalOverline(text: String, symbol: ImageVector? = null, modifier: Modifier = Modifier,
                             symbolTint: Color = Palette.textSecondary) {
    Row(modifier.semantics(mergeDescendants = true) { heading() }, horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically) {
        if (symbol != null) Icon(symbol, contentDescription = null, tint = symbolTint, modifier = Modifier.size(14.dp))
        Text(text, style = NoopType.subhead.copy(fontWeight = FontWeight.SemiBold), color = Palette.textSecondary)
    }
}

/** How much of the day is answered, as a glowing ring in the journal's colour. */
@Composable
internal fun JournalProgressRing(answered: Int, asked: Int, description: String) {
    val fraction by animateFloatAsState(if (asked > 0) (answered.toFloat() / asked).coerceAtMost(1f) else 0f,
        tween(500))
    val done = asked > 0 && answered >= asked
    val track = Palette.surfaceInset
    val amber = Palette.metricAmber
    val effort = Palette.effortColor
    Box(Modifier.size(52.dp).semantics(mergeDescendants = true) { contentDescription = description },
        contentAlignment = Alignment.Center) {
        Canvas(Modifier.size(52.dp)) {
            val stroke = 5.dp.toPx()
            val inset = stroke / 2
            val arc = Size(size.width - stroke, size.height - stroke)
            drawArc(track, 0f, 360f, false, Offset(inset, inset), arc, style = Stroke(stroke))
            if (fraction > 0f) {
                rotateDraw(-90f) {
                    // The arc in its sweep of amber and Effort, on the track and within it.
                    drawArc(Brush.sweepGradient(listOf(amber, effort, amber)), 0f, 360f * fraction, false,
                        Offset(inset, inset), arc, style = Stroke(stroke, cap = StrokeCap.Round))
                }
            }
        }
        if (done) {
            Icon(Icons.Rounded.Check, contentDescription = null, tint = effort, modifier = Modifier.size(22.dp))
        } else {
            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                Text(answered.toString(), style = NoopType.headline, color = Palette.textPrimary)
                Text(buildString { append('/'); append(asked) }, style = NoopType.footnote, color = Palette.textTertiary)
            }
        }
    }
}

/** The three answers a row's switch can hold. */
internal enum class JournalChoice { No, Open, Yes }

/**
 * No and yes side by side, the chosen one raised: what a tap does is always in view. Tapping the chosen side again
 * takes the answer back (the host decides). A suggestion shows its proposed answer with a dashed edge until it is
 * confirmed.
 */
@Composable
internal fun JournalAnswerSwitch(state: JournalChoice, suggested: Boolean, tint: Color, enabled: Boolean,
                                 noLabel: String, yesLabel: String, pick: (JournalChoice) -> Unit) {
    // Dark cards take a dark well, as on iOS; a light card takes a faint ink well instead of a grey slab.
    val well = if (Palette.surfaceRaised.luminance() < 0.5f) Color.Black.copy(alpha = 0.22f)
               else Palette.textPrimary.copy(alpha = 0.06f)
    Row(Modifier.clip(RoundedCornerShape(12.dp)).background(well).padding(2.dp)) {
        listOf(JournalChoice.No to noLabel, JournalChoice.Yes to yesLabel).forEach { (choice, label) ->
            val on = state == choice
            val shape = RoundedCornerShape(10.dp)
            val fill = when {
                !on -> Color.Transparent
                choice == JournalChoice.Yes -> tint.copy(alpha = 0.22f)
                else -> Palette.surfaceInset
            }
            Box(Modifier.size(width = 44.dp, height = 36.dp).clip(shape).background(fill)
                    .then(if (on && suggested) Modifier.dashedBorder(tint.copy(alpha = 0.8f), 10.dp) else Modifier)
                    .clickable(enabled = enabled) { pick(choice) }
                    .semantics { contentDescription = label; selected = on },
                contentAlignment = Alignment.Center) {
                Icon(if (choice == JournalChoice.Yes) Icons.Rounded.Check else Icons.Rounded.Close, contentDescription = null,
                    tint = when {
                        !on -> Palette.textSecondary
                        choice == JournalChoice.Yes -> tint
                        else -> Palette.textPrimary
                    },
                    modifier = Modifier.size(if (on) 18.dp else 16.dp))
            }
        }
    }
}

/** A dashed rounded edge, for a proposed answer or a detail still to fill in. */
internal fun Modifier.dashedBorder(color: Color, radius: Dp, width: Dp = 1.2.dp, dash: Float = 4f, gap: Float = 3f): Modifier =
    this.drawBehind {
        val w = width.toPx()
        drawRoundRect(color, topLeft = Offset(w / 2, w / 2), size = Size(size.width - w, size.height - w),
            cornerRadius = CornerRadius(radius.toPx()),
            style = Stroke(w, pathEffect = PathEffect.dashPathEffect(floatArrayOf(dash.dp.toPx(), gap.dp.toPx()))))
    }

/** The glyph for one step of a feeling scale: a yellow smiley for the feelings, the battery for energy. */
@Composable
internal fun JournalScaleGlyph(scale: String, step: Int, color: Color) {
    val i = (step - 1).coerceIn(0, 4)
    if (scale == "energy") {
        JournalBattery(level = i / 4f, color = color)
        return
    }
    // The good end is the high step, except on the scales whose low end is the good one.
    JournalSmiley(mood = if (scale in JournalTint.lowIsGood) 4 - i else i, tense = scale == "tension")
}

/** A battery on its side, as on the iPhone: an outlined body, its cap and a fill from empty (0) to full (1). */
@Composable
private fun JournalBattery(level: Float, color: Color) {
    Canvas(Modifier.size(width = 26.dp, height = 22.dp)) {
        val line = 1.6.dp.toPx()
        val capWidth = 2.dp.toPx()
        val bodyHeight = 11.dp.toPx()
        val top = (size.height - bodyHeight) / 2
        val bodyWidth = size.width - capWidth - 1.dp.toPx()
        val radius = CornerRadius(3.dp.toPx())
        drawRoundRect(color, Offset(line / 2, top + line / 2), Size(bodyWidth - line, bodyHeight - line), radius,
            style = Stroke(line))
        drawRoundRect(color, Offset(bodyWidth + 1.dp.toPx() - line / 2, top + bodyHeight * 0.32f),
            Size(capWidth, bodyHeight * 0.36f), CornerRadius(1.dp.toPx()))
        if (level > 0f) {
            val pad = line + 1.2.dp.toPx()
            drawRoundRect(color, Offset(pad, top + pad), Size((bodyWidth - 2 * pad) * level, bodyHeight - 2 * pad),
                CornerRadius(1.5.dp.toPx()))
        }
    }
}

/**
 * A yellow smiley for the feeling scales, as on the iPhone (owner 2026-12-12: the line faces were hard to tell apart).
 * Five clearly different faces from the worst step (0) to the best (4): sad brows and a deep frown, a frown, a straight
 * mouth, a smile, and a wide open grin with laughing eyes. The tense end of the tension scale bites its teeth instead.
 */
@Composable
internal fun JournalSmiley(mood: Int, tense: Boolean, size: Dp = 28.dp) {
    val m = mood.coerceIn(0, 4)
    val yellow = Palette.signalYellow
    val ink = ForgeTokens.StrandPalette.inkOnBright.let { Color(if (Palette.isLight) it.light else it.dark) }
    Canvas(Modifier.size(size)) {
        val r = this.size.minDimension / 2
        val c = Offset(this.size.width / 2, this.size.height / 2)
        fun pt(x: Float, y: Float) = Offset(c.x + x * r, c.y + y * r)
        val line = Stroke(r * 2 * 0.075f, cap = StrokeCap.Round, join = StrokeJoin.Round)
        drawCircle(yellow, r, c)
        if (m < 4) {
            for (dx in listOf(-0.34f, 0.34f)) {
                drawOval(ink, topLeft = pt(dx - 0.085f, -0.32f), size = Size(r * 0.17f, r * 0.24f))
            }
        }
        val path = Path()
        when (m) {
            0 -> {
                // Brows: sad ones rise to the middle, a tense face's fall to it.
                val inner = if (tense) -0.42f else -0.62f
                val outer = if (tense) -0.6f else -0.44f
                path.moveTo(pt(-0.56f, outer).x, pt(-0.56f, outer).y); path.lineTo(pt(-0.18f, inner).x, pt(-0.18f, inner).y)
                path.moveTo(pt(0.56f, outer).x, pt(0.56f, outer).y); path.lineTo(pt(0.18f, inner).x, pt(0.18f, inner).y)
                if (tense) {
                    // Teeth set: a zigzag mouth.
                    path.moveTo(pt(-0.44f, 0.42f).x, pt(-0.44f, 0.42f).y)
                    for (k in 0..5) {
                        val p = pt(-0.30f + k * 0.148f, if (k % 2 == 0) 0.30f else 0.42f)
                        path.lineTo(p.x, p.y)
                    }
                } else {
                    path.moveTo(pt(-0.42f, 0.52f).x, pt(-0.42f, 0.52f).y)
                    path.quadraticBezierTo(pt(0f, 0.08f).x, pt(0f, 0.08f).y, pt(0.42f, 0.52f).x, pt(0.42f, 0.52f).y)
                }
            }
            1 -> {
                path.moveTo(pt(-0.36f, 0.46f).x, pt(-0.36f, 0.46f).y)
                path.quadraticBezierTo(pt(0f, 0.26f).x, pt(0f, 0.26f).y, pt(0.36f, 0.46f).x, pt(0.36f, 0.46f).y)
            }
            2 -> {
                path.moveTo(pt(-0.34f, 0.38f).x, pt(-0.34f, 0.38f).y); path.lineTo(pt(0.34f, 0.38f).x, pt(0.34f, 0.38f).y)
            }
            3 -> {
                path.moveTo(pt(-0.42f, 0.24f).x, pt(-0.42f, 0.24f).y)
                path.quadraticBezierTo(pt(0f, 0.66f).x, pt(0f, 0.66f).y, pt(0.42f, 0.24f).x, pt(0.42f, 0.24f).y)
            }
            else -> {
                for (x in listOf(-0.34f, 0.34f)) {
                    path.moveTo(pt(x - 0.15f, -0.16f).x, pt(x - 0.15f, -0.16f).y)
                    path.quadraticBezierTo(pt(x, -0.46f).x, pt(x, -0.46f).y, pt(x + 0.15f, -0.16f).x, pt(x + 0.15f, -0.16f).y)
                }
                val grin = Path().apply {
                    moveTo(pt(-0.48f, 0.12f).x, pt(-0.48f, 0.12f).y)
                    lineTo(pt(0.48f, 0.12f).x, pt(0.48f, 0.12f).y)
                    quadraticBezierTo(pt(0f, 0.9f).x, pt(0f, 0.9f).y, pt(-0.48f, 0.12f).x, pt(-0.48f, 0.12f).y)
                    close()
                }
                drawPath(grin, ink)
            }
        }
        drawPath(path, ink, style = line)
    }
}

/** The journal's colours: one per feeling step and one per category, so each section has its own. */
internal object JournalTint {
    /** Scales whose low end is the good one: their steps run reversed, so the good end sits on the right. */
    val lowIsGood = setOf("tension", "muscle_soreness", "tiredness")

    /** The colour of one step, from a hard day (rose) over the middle to a good one (green); reversed for [lowIsGood]. */
    fun step(scale: String, value: Int): Color {
        val ramp = listOf(Palette.metricRose, Palette.metricAmber, Palette.restColor, Palette.metricCyan, Palette.chargeColor)
        val i = (value - 1).coerceIn(0, 4)
        return if (scale in lowIsGood) ramp[4 - i] else ramp[i]
    }

    /** The heart colour of the body category (iOS `cardioColor` in the new design). */
    private val heart: Color
        get() = ForgeTokens.StrandPalette.liquidHeart.let { Color(if (Palette.isLight) it.light else it.dark) }

    fun category(category: String): Color = when (category) {
        "drinks" -> Palette.metricAmber
        "food" -> Palette.effortColor
        "supplements" -> Palette.metricCyan
        "medication", "cycle" -> Palette.metricRose
        "sleepEvening" -> Palette.restColor
        "movement" -> Palette.chargeColor
        "body" -> heart
        "mind" -> Palette.metricPurple
        "life" -> Palette.stressColor
        else -> Palette.accent
    }

    /**
     * The section's menu hue (the menu-colour rule of 2026-12-18, [com.noop.ui.forge.MenuTopic]): its topic, with an
     * explicit hue where the journal already carries that colour, so no two sections share one.
     */
    fun menuHue(category: String): MenuHue = when (category) {
        "drinks" -> MenuTopic.water.hue
        "food" -> MenuTopic.food.hue
        "supplements" -> MenuHue.cyan            // food green is Food's
        "medication" -> MenuTopic.neutral.hue
        "sleepEvening" -> MenuTopic.sleep.hue
        "movement" -> MenuTopic.training.hue
        "body" -> MenuTopic.body.hue
        "mind" -> MenuTopic.mind.hue
        "life" -> MenuHue.yellow                 // no topic of its own; coach purple is the experiments row's
        "cycle" -> MenuHue.red                   // body pink is Body's; the period red
        else -> MenuHue.blue                     // no topic of its own; a free hue
    }

    /**
     * A section's or an entry's symbol colour: the section's menu hue (the neutral grey for an entry without a
     * section), or the secondary text with colours off. An entry row draws it as the tile under its symbol.
     */
    @Composable
    fun menuSymbol(category: String?): Color =
        if (!ForgeIconColors.enabled) Palette.textSecondary
        else (category?.let(::menuHue) ?: MenuTopic.neutral.hue).token.let { Color(if (Palette.isLight) it.light else it.dark) }

    fun symbol(category: String): ImageVector = when (category) {
        "drinks" -> Icons.Rounded.Coffee
        "food" -> Icons.Rounded.Restaurant
        "supplements" -> Icons.Rounded.Medication
        "medication" -> Icons.Rounded.LocalHospital
        "sleepEvening" -> Icons.Rounded.Bedtime
        "movement" -> Icons.Rounded.DirectionsWalk
        "body" -> Icons.Rounded.Favorite
        "mind" -> Icons.Rounded.Psychology
        "life" -> Icons.Rounded.People
        "cycle" -> Icons.Rounded.WaterDrop
        else -> Icons.Rounded.GridView
    }
}

/** A capsule button: the hint's actions, the footer's links, the batch actions. */
@Composable
internal fun JournalCapsule(label: String, fill: Color, modifier: Modifier = Modifier, icon: ImageVector? = null,
                            textColor: Color = Palette.textPrimary, minHeight: Dp = 36.dp, onClick: () -> Unit) {
    Row(modifier.clip(RoundedCornerShape(50)).background(fill).clickable(onClick = onClick)
            .padding(horizontal = 14.dp).heightIn(min = minHeight),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        if (icon != null) Icon(icon, contentDescription = null, tint = textColor, modifier = Modifier.size(16.dp))
        Text(label, style = NoopType.subhead, fontWeight = FontWeight.SemiBold, color = textColor)
    }
}


/** A rounded edge in one colour, for a chosen step. */
internal fun Modifier.journalEdge(color: Color, radius: Dp): Modifier =
    this.then(Modifier.border(1.dp, color, RoundedCornerShape(radius)))
