package com.noop.ui.forge

import androidx.compose.runtime.Composable
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.noop.ble.LiveState
import com.noop.ui.AppViewModel

/**
 * One fact of the strap link for a page that draws more than a pulse. The link's state is published with every
 * heartbeat, so a page that collects it whole is composed again each second for a value it never shows; here the
 * caller is composed again only when what [read] returns has changed. [read] must rest on the state alone: the first
 * one is kept.
 */
@Composable
internal fun <T> rememberLive(viewModel: AppViewModel, read: (LiveState) -> T): T {
    val live = viewModel.live.collectAsStateWithLifecycle()
    val fact by remember(live) { derivedStateOf { read(live.value) } }
    return fact
}

/** The link without what changes at every beat, for a surface that reads several of the slower facts. */
internal fun LiveState.steady(): LiveState = copy(heartRate = null, rr = emptyList(), rrSeq = 0, rrRecent = emptyList())
