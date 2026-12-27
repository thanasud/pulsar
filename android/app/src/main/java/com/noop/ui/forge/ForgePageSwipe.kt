package com.noop.ui.forge

import androidx.compose.animation.core.animate
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.runtime.Composable
import androidx.compose.runtime.MutableFloatState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.changedToUpIgnoreConsumed
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.unit.dp
import com.noop.ui.rememberPoseStill
import kotlinx.coroutines.launch
import kotlin.math.abs

/** How far a finger has to travel sideways, in dp, before it means another page; iOS's `PageSwipe.distance`. */
internal const val PAGE_SWIPE_DISTANCE = 50f

/** How much more sideways than up or down it has to go, so a slanted scroll stays a scroll. */
internal const val PAGE_SWIPE_SIDEWAYS = 1.5f

/**
 * The page a finished drag of [dx], [dy] dp asks for: one page on or back, never two and never around the end. Null
 * when the drag was no page turn or there is no page that way. The gesture's own rule, as iOS's `PageSwipe.target`;
 * both are pinned by the same cases.
 */
internal fun pageAfterSwipe(page: Int, count: Int, dx: Float, dy: Float): Int? {
    if (abs(dx) < PAGE_SWIPE_DISTANCE || abs(dx) < abs(dy) * PAGE_SWIPE_SIDEWAYS) return null
    // Dragging to the left brings the page on the right.
    return (if (dx < 0) page + 1 else page - 1).takeIf { it in 0 until count }
}

/**
 * Turns the pages beside a page picker by a sideways swipe (#128). Goes OUTSIDE the vertical scroll, so everything on
 * the page sees a touch first: a scroll, a horizontal row, a chart or a slider that takes the drag keeps it, and this
 * one lets go. [shift] is the few dp with which the swiped page arrives, read only while drawing.
 */
@Composable
internal fun Modifier.pageSwipe(page: Int, count: Int, enabled: Boolean, shift: MutableFloatState, onPage: (Int) -> Unit): Modifier {
    val current by rememberUpdatedState(page)
    val turn by rememberUpdatedState(onPage)
    val still by rememberUpdatedState(rememberPoseStill())
    val haptics = LocalHapticFeedback.current
    val scope = rememberCoroutineScope()
    if (!enabled) return this
    return pointerInput(count) {
        awaitEachGesture {
            val down = awaitFirstDown(requireUnconsumed = false)
            // Later than the touch slop the page's own rows wait for, so theirs is decided first.
            val slop = viewConfiguration.touchSlop * 1.5f
            var moved = Offset.Zero
            var ours = false
            while (true) {
                val event = awaitPointerEvent()
                val change = event.changes.firstOrNull { it.id == down.id } ?: return@awaitEachGesture
                // Two fingers, or somebody on the page took the drag.
                if (event.changes.size > 1 || (!ours && change.isConsumed)) return@awaitEachGesture
                moved = change.position - down.position
                if (!ours) {
                    if (abs(moved.y) > slop && abs(moved.x) < abs(moved.y) * PAGE_SWIPE_SIDEWAYS) return@awaitEachGesture
                    ours = abs(moved.x) > slop && abs(moved.x) >= abs(moved.y) * PAGE_SWIPE_SIDEWAYS
                }
                val up = change.changedToUpIgnoreConsumed()
                // From here the card under the finger is no longer pressed and the page no longer scrolls.
                if (ours) change.consume()
                if (up) break
            }
            if (!ours) return@awaitEachGesture
            val next = pageAfterSwipe(current, count, moved.x.toDp().value, moved.y.toDp().value) ?: return@awaitEachGesture
            haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
            turn(next)
            if (!still) {
                val from = (if (moved.x < 0) 48.dp else (-48).dp).toPx()
                shift.floatValue = from
                scope.launch { animate(from, 0f) { value, _ -> shift.floatValue = value } }
            }
        }
    }
}
