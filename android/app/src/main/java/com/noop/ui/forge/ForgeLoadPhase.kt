package com.noop.ui.forge

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.noop.R

/**
 * Whether a figure on screen is still being read, was read and is empty, or has a value (W2-7, 2026-12-18). iOS's
 * `LoadPhase` (StrandDesign), with the same three cases and the same rule.
 *
 * Loading is not empty. A tile whose read had not come back yet said "No data yet" and a moment later showed its
 * figure, so the first picture after a cold start was a page of tiles claiming there was nothing. Only [Empty] may say
 * so in words; [Loading] draws calm bars in the shapes of the figure and its line ([ForgeLoadingBar]), never a spinner.
 */
internal enum class ForgeLoadPhase {
    /** The first read has not finished: nothing is known yet. */
    Loading,
    /** The read finished and found nothing to show. */
    Empty,
    /** There is a figure to show (read now, or the last known one kept while a new read runs). */
    Ready;

    companion object {
        /** A value shows whenever there is one; without one, "empty" only once a read has actually finished. */
        fun of(read: Boolean, hasValue: Boolean): ForgeLoadPhase = when {
            hasValue -> Ready
            read -> Empty
            else -> Loading
        }
    }
}

/**
 * Whether the tiles under it are still waiting for their first read. A page provides it around its tiles, so every tile
 * kind ([ForgeTodayTile], [MetricTile]) answers the same question without a parameter threaded through each one.
 */
internal val LocalForgeLoading = compositionLocalOf { false }

/** A calm stand-in for a figure or a line still being read: a soft rounded bar in the inset colour, no motion. */
@Composable
internal fun ForgeLoadingBar(width: Dp, height: Dp, modifier: Modifier = Modifier) {
    // No semantics of its own: the tile around it says "loading" once, rather than each bar.
    Box(modifier.size(width, height).background(Forge.colors.inset, CircleShape))
}

/** The lines of one card still being read, spoken once as loading: for a card whose title already stands. */
@Composable
internal fun ForgeLinesLoading(lines: Int = 2, modifier: Modifier = Modifier) {
    val loading = stringResource(R.string.forge_a_loading)
    Column(modifier.fillMaxWidth().clearAndSetSemantics { contentDescription = loading },
           verticalArrangement = Arrangement.spacedBy(12.dp)) {
        repeat(lines) { ForgeLoadingBar(if (it % 2 == 0) 240.dp else 180.dp, 12.dp) }
    }
}

/**
 * The cards of a page still being read, for a page whose shape only its answer knows: a heading and two lines per card,
 * spoken once as loading. Shown until the read came back, whatever it found: a read that failed is not loading.
 */
@Composable
internal fun ForgePageLoading(cards: Int = 2) {
    val loading = stringResource(R.string.forge_a_loading)
    Column(Modifier.fillMaxWidth().clearAndSetSemantics { contentDescription = loading },
           verticalArrangement = Arrangement.spacedBy(ForgeMetrics.gap)) {
        repeat(cards) {
            ForgeCard(Modifier.fillMaxWidth(), radius = ForgeMetrics.groupedRadius, contentPadding = ForgeMetrics.space4) {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    ForgeLoadingBar(150.dp, 18.dp)
                    ForgeLoadingBar(260.dp, 12.dp)
                    ForgeLoadingBar(200.dp, 12.dp)
                }
            }
        }
    }
}
