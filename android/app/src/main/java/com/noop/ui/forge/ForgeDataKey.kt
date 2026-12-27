package com.noop.ui.forge

import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import com.noop.core.CoreRevisions
import com.noop.core.CoreShadow

/**
 * A reload key for a screen that reads only the named kinds of data (`DataRevisions.Kind` names: sleep, workouts,
 * strength, soreness, daily, body, food, energy, series, journal, profile). It changes when one of those kinds
 * changed in the store, or on any change the store cannot count ([CoreShadow.outsideRevision]); a sync that only
 * banked heart rate and re-scored the days leaves a strength screen alone. Apple's twin is `Repository.reloadKey`.
 *
 * Before the first counter read, or without the core, it is the single counter every screen used before.
 */
@Composable
internal fun rememberDataKey(vararg kinds: String): Any {
    val counters by CoreRevisions.kinds.collectAsState()
    val outside by CoreShadow.outsideRevision.collectAsState()
    if (counters.isEmpty()) {
        val any by CoreShadow.dataRevision.collectAsState()
        return any
    }
    return listOf(outside) + kinds.map { counters[it] ?: 0 }
}
