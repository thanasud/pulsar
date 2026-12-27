package com.noop.ui.forge

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier

/** [SettingsColumn] for a page whose cards keep growing with the history: a card is built when it scrolls into view. */
@Composable
internal fun SettingsLazyColumn(content: LazyListScope.() -> Unit) {
    // The bottom bar's inset scrolls with the content, as in [SettingsColumn].
    val bar = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
    LazyColumn(
        Modifier.fillMaxSize().statusBarsPadding(),
        contentPadding = PaddingValues(start = ForgeMetrics.screenPadding, end = ForgeMetrics.screenPadding,
                                       bottom = ForgeMetrics.space4 + bar),
        verticalArrangement = Arrangement.spacedBy(ForgeMetrics.gap),
        content = content,
    )
}

/**
 * Many rows inside one card of a scrolling page. The first [LONG_ROWS_STEP] are there at once, the rest follow a step
 * per frame, so a logbook of hundreds of entries does not hold up the page it stands on.
 */
@Composable
internal fun <T> ForgeLongRows(items: List<T>, row: @Composable (T) -> Unit) {
    val steps = remember(items) { items.chunked(LONG_ROWS_STEP) }
    steps.forEachIndexed { i, step -> LongRowsStep(i, step, row) }
}

@Composable
private fun <T> LongRowsStep(index: Int, items: List<T>, row: @Composable (T) -> Unit) {
    var ready by remember { mutableStateOf(index == 0) }
    LaunchedEffect(Unit) {
        repeat(index) { withFrameNanos { } }
        ready = true
    }
    if (ready) items.forEach { row(it) }
}

internal const val LONG_ROWS_STEP = 20
