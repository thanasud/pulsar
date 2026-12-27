package com.noop.ui.forge

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.repeatable
import androidx.compose.animation.core.tween
import androidx.compose.animation.core.EaseInOut
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import com.noop.ui.rememberPoseStill

/**
 * Fork (DX23876), 2026-11-30: iOS's `CoachPicture`, the coach cards' picture: a symbol large on a disc in a given
 * colour, a faint halo behind it, one small motif on a badge at the upper right, the symbol floating briefly as the page opens. Drawn,
 * not a file, so it follows light and dark and every size. Still while motion is held (`rememberPoseStill`, as
 * iOS's `poseStill`). Decorative, so it says nothing to a screen reader.
 */
@Composable
internal fun ForgeCoachPicture(main: ImageVector, accent: ImageVector, tint: Color, modifier: Modifier = Modifier) {
    val still = rememberPoseStill()
    // A short float as the page opens, then still, as on iOS: endless, it redrew for as long as the page was open.
    val lift = remember { Animatable(0f) }
    LaunchedEffect(still) {
        if (still) lift.snapTo(0f)
        else lift.animateTo(1f, repeatable(3, tween(2400, easing = EaseInOut), RepeatMode.Reverse))
    }
    val surface = Forge.colors.surface
    BoxWithConstraints(modifier.clearAndSetSemantics { }, contentAlignment = Alignment.Center) {
        val side: Dp = if (maxWidth < maxHeight) maxWidth else maxHeight
        // A faint halo, not a glow: the symbols sit on colour, they do not shine.
        Canvas(Modifier.size(side)) {
            drawCircle(Brush.radialGradient(listOf(tint.copy(alpha = 0.16f), tint.copy(alpha = 0f)),
                                            center = center, radius = size.minDimension * 0.55f))
        }
        Box(Modifier.size(side * 0.78f).shadow(side * 0.05f, CircleShape, ambientColor = tint.copy(alpha = 0.22f),
                                                spotColor = tint.copy(alpha = 0.22f))
            .background(tint, CircleShape), contentAlignment = Alignment.Center) {
            Icon(main, null, tint = Color.White,
                 modifier = Modifier.size(side * 0.36f)
                     // Read while placing, not while composing, so a frame moves the symbol without building it again.
                     .offset { IntOffset(0, (1f - 3f * lift.value).dp.roundToPx()) })
        }
        Box(Modifier.offset(x = side * 0.33f, y = -side * 0.30f)
            .shadow(4.dp, CircleShape, ambientColor = tint.copy(alpha = 0.3f), spotColor = tint.copy(alpha = 0.3f))
            .background(surface, CircleShape).padding(side * 0.06f)) {
            Icon(accent, null, tint = tint, modifier = Modifier.size(side * 0.15f))
        }
    }
}

/** A page's picture beside its title (iOS `.pagePicture(_:accent:tint:)`): the symbol, its badge and the colour. */
internal data class PagePicture(val main: ImageVector, val accent: ImageVector, val tint: Color)

/** The three sizes a coach picture comes in (iOS `CoachPictureSize`). */
internal object CoachPictureSize {
    /** Tiles, routines, devices. */
    val small = 56.dp
    /** Page heads and banners. */
    val medium = 72.dp
    /** Coach cards and empty states. */
    val large = 96.dp
}
