package com.noop.core

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import org.json.JSONObject

/**
 * The core store's change counters per kind of data (`DataRevisions` in WhoopStore, op `store.revisions`), so a
 * screen reloads on its own kinds instead of on every write. Same rule as Apple's `Repository.reloadKey`.
 *
 * Read on one background thread after every [CoreShadow] change; the screens never call the core for it. Empty
 * until the first read lands, or always when the core is absent: a key then falls back to the single counter.
 */
object CoreRevisions {
    private val state = MutableStateFlow<Map<String, Int>>(emptyMap())
    val kinds = state.asStateFlow()

    @OptIn(ExperimentalCoroutinesApi::class)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO.limitedParallelism(1))

    fun refresh() {
        if (!SwiftCore.available) return
        scope.launch {
            val json = runCatching { SwiftCore.call("store.revisions", "{}") }.getOrNull() ?: return@launch
            parse(json)?.let { if (it != state.value) state.value = it }
        }
    }

    internal fun parse(json: String): Map<String, Int>? = runCatching {
        val o = JSONObject(json)
        if (o.has("error")) return null
        o.keys().asSequence().associateWith { o.getInt(it) }
    }.getOrNull()
}
