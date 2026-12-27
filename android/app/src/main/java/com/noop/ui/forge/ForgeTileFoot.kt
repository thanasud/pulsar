package com.noop.ui.forge

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.noop.core.CoreEnergyDetail
import com.noop.ui.Palette

/**
 * Fork (DX23876), calm round 2026-12-23: the small picture at the foot of a Today tile, in the place of the thirty-day
 * line: what the figure over it is measured against. iOS's twin is `ForgeTileFoot.swift`; both draw the same shapes
 * from the same values.
 */
internal sealed interface ForgeTileFoot {
    /** The day against its goal, 0 to 1. Only for a tile that has a goal. */
    data class Share(val share: Double) : ForgeTileFoot
    /** The day's burn in its parts, against a usual day where one is known. */
    data class Energy(val parts: ForgeEnergyParts) : ForgeTileFoot
    /** A session's time in the heart-rate zones, percent per zone, light to hard. */
    data class Zones(val percents: List<Double>) : ForgeTileFoot
    /** Seven days, oldest first, with the goal as a line where there is one. */
    data class Days(val values: List<Double?>, val goal: Double?) : ForgeTileFoot
}

/** The parts of a day's burn, in the order every energy picture draws them. */
internal data class ForgeEnergyParts(val resting: Double, val everyday: Double, val active: Double, val usual: Double?) {
    val total: Double get() = resting + everyday + active
    /** What the whole width stands for: a usual day, or today once it has passed one. */
    val scale: Double get() = maxOf(total, usual ?: 0.0)

    companion object {
        /** Null until the day has both parts; a bar of one part would claim the other is nothing. */
        fun of(s: CoreEnergyDetail.Summary?): ForgeEnergyParts? {
            val resting = s?.basal ?: return null
            val active = s.active ?: return null
            if (resting + active <= 0) return null
            return ForgeEnergyParts(resting, maxOf(0.0, s.everyday ?: 0.0), active, s.usualTotal?.takeIf { it > 0 })
        }
    }
}

/** The picture at the height the tile keeps for its line. */
@Composable
internal fun ForgeTileFootView(foot: ForgeTileFoot, tint: Color, height: Dp) {
    Box(Modifier.fillMaxWidth().height(height), contentAlignment = Alignment.BottomCenter) {
        when (foot) {
            is ForgeTileFoot.Share -> ForgeShareBar(foot.share, tint, 6.dp)
            is ForgeTileFoot.Energy -> ForgeEnergyBar(foot.parts, 8.dp)
            is ForgeTileFoot.Zones -> ForgeZoneStrip(foot.percents, 6.dp)
            is ForgeTileFoot.Days -> ForgeSmallDayBars(foot.values, foot.goal, tint, height)
        }
    }
}

/** The quiet track every bar lies on, iOS's `ForgeColor.fill`. */
@Composable
private fun trackColor(): Color = Color(0xFF767680).copy(alpha = if (Forge.colors.dark) 0.26f else 0.13f)

/** A flat bar filled to a share of its width. */
@Composable
internal fun ForgeShareBar(share: Double, tint: Color, height: Dp = 8.dp) {
    val track = trackColor()
    Canvas(Modifier.fillMaxWidth().height(height)) {
        val r = CornerRadius(size.height / 2)
        val part = (if (share.isFinite()) share else 0.0).coerceIn(0.0, 1.0).toFloat()
        drawRoundRect(track, Offset.Zero, size, r)
        if (part > 0) drawRoundRect(tint, Offset.Zero, Size(maxOf(size.height, size.width * part), size.height), r)
    }
}

/**
 * Resting, everyday and active burn end to end. The whole width is a usual day, so how far the day has come is seen
 * from the bar alone; past a usual day the bar is full and a mark shows where that day ended.
 */
@Composable
internal fun ForgeEnergyBar(parts: ForgeEnergyParts, height: Dp = 10.dp) {
    val track = trackColor()
    val mark = Forge.colors.text
    val tints = listOf(ForgeTokens.StrandPalette.forgeEnergyResting.resolve(),
                       ForgeTokens.StrandPalette.forgeEnergyEveryday.resolve(),
                       ForgeTokens.StrandPalette.forgeEnergyActive.resolve())
    Canvas(Modifier.fillMaxWidth().height(height)) {
        val r = CornerRadius(size.height / 2)
        val scale = maxOf(parts.scale, 1.0)
        fun x(kcal: Double) = (size.width * kcal / scale).toFloat()
        drawRoundRect(track, Offset.Zero, size, r)
        val filled = Path().apply { addRoundRect(RoundRect(Rect(0f, 0f, x(parts.total), size.height), r)) }
        clipPath(filled) {
            var from = 0f
            listOf(parts.resting, parts.everyday, parts.active).forEachIndexed { i, kcal ->
                drawRect(tints[i], Offset(from, 0f), Size(x(kcal), size.height))
                from += x(kcal)
            }
        }
        parts.usual?.takeIf { parts.total > it }?.let {
            val over = 3.dp.toPx()
            drawRect(mark, Offset(x(it) - 1.dp.toPx(), -over), Size(2.dp.toPx(), size.height + 2 * over))
        }
    }
}

/** A session's zones as one strip, without names: the full card carries those. */
@Composable
internal fun ForgeZoneStrip(percents: List<Double>, height: Dp = 6.dp) {
    val shown = percents.withIndex().filter { it.value > 0 }.map { Palette.hrZoneColor(it.index + 1) to it.value }
    Canvas(Modifier.fillMaxWidth().height(height)) {
        if (shown.isEmpty()) return@Canvas
        val gap = 2.dp.toPx()
        val width = size.width - gap * (shown.size - 1)
        val total = shown.sumOf { it.second }
        var from = 0f
        shown.forEach { (tint, percent) ->
            val w = maxOf(gap, (width * percent / total).toFloat())
            drawRoundRect(tint, Offset(from, 0f), Size(w, size.height), CornerRadius(size.height / 2))
            from += w + gap
        }
    }
}

/** Seven small bars, today solid, with a dashed goal line. A day without a value keeps its place as a flat mark. */
@Composable
private fun ForgeSmallDayBars(values: List<Double?>, goal: Double?, tint: Color, height: Dp) {
    val track = trackColor()
    val rule = Forge.colors.textSecondary
    Canvas(Modifier.fillMaxWidth().height(height)) {
        val gap = 5.dp.toPx()
        val w = (size.width - gap * (values.size - 1)) / maxOf(values.size, 1)
        val top = maxOf(values.maxOfOrNull { it ?: 0.0 } ?: 0.0, goal ?: 0.0)
        val flat = 2.dp.toPx()
        values.forEachIndexed { i, value ->
            val h = if (top > 0) maxOf(flat, (size.height * (value ?: 0.0) / top).toFloat()) else flat
            drawRoundRect(if ((value ?: 0.0) > 0) tint.copy(alpha = if (i == values.lastIndex) 1f else 0.45f) else track,
                          Offset(i * (w + gap), size.height - h), Size(w, h), CornerRadius(2.dp.toPx()))
        }
        if (goal != null && goal > 0 && top > 0) goalRule(rule, goal / top)
    }
}

/** The dashed line a goal is drawn as, at [share] of the height. */
internal fun DrawScope.goalRule(color: Color, share: Double) {
    val y = (size.height * (1 - share)).toFloat().coerceAtLeast(0.5f)
    drawLine(color, Offset(0f, y), Offset(size.width, y), 1.dp.toPx(),
             pathEffect = PathEffect.dashPathEffect(floatArrayOf(4.dp.toPx(), 3.dp.toPx())))
}
