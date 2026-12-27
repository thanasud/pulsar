package com.noop.ui.forge

import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.State
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember

import java.util.concurrent.ConcurrentHashMap

/**
 * The last figures each Forge tab read from the core, kept for the life of the process.
 *
 * The tabs are chosen with a plain `when (tab)` in [ForgeRoot], so leaving a tab disposes its composition and
 * every `remember` with it. Coming back started from `null`: the rings read "—" and the tiles "No data yet"
 * until the reads finished, and those reads queue on the core's store behind the session's own work, which
 * took 10 s and more on a Pixel 9. A tab now opens on what it showed last and reads again behind it exactly as
 * before, so nothing is skipped and the figures still follow every sync.
 */
internal object ForgeTabCache {
    private val values = ConcurrentHashMap<String, Any>()
    /** The keys a [produceCachedState] read has answered in this process, observed by composition (W2-7). */
    private val read = androidx.compose.runtime.mutableStateMapOf<String, Boolean>()

    /**
     * Whether [key]'s read has come back at least once in this process: until then a figure it carries is loading,
     * not empty. Read in composition, so a page that asks recomposes when the answer turns true.
     */
    fun isRead(key: String): Boolean = read[key] == true

    /** Marks [key] read. Called on the main thread by [produceCachedState] once its producer answered. */
    fun markRead(key: String) { if (read[key] != true) read[key] = true }

    /** What a kept figure was read from: its own reload keys, the store's change counter and the moment. */
    private data class Reading(val keys: List<Any?>, val revision: Long, val atMs: Long)
    private val readings = ConcurrentHashMap<String, Reading>()

    /** Remembers that [key] was read with [keys] at store counter [revision], when it answered something. */
    fun noteReading(key: String, keys: List<Any?>, revision: Long, atMs: Long, answered: Boolean) {
        if (answered) readings[key] = Reading(keys, revision, atMs) else readings.remove(key)
    }

    /**
     * How long a tab opened again waits before it reads [key] once more (issue 119): what is left of
     * [REOPEN_WAIT_MS] while its reload keys and the store's counter are the ones it was read with, else nothing.
     * Going back and forth between two tabs then asks the core once instead of on every switch. It is a wait and not
     * a skip, because a figure may rest on something neither counts (a preference, raw heart rate still arriving).
     */
    fun waitBeforeReading(key: String, keys: List<Any?>, revision: Long, nowMs: Long): Long {
        val last = readings[key] ?: return 0
        if (last.revision != revision || last.keys != keys) return 0
        return (last.atMs + REOPEN_WAIT_MS - nowMs).coerceIn(0, REOPEN_WAIT_MS)
    }

    const val REOPEN_WAIT_MS = 10_000L

    /** The strap the kept figures were read for; null until the shell names one. */
    private var strap: String? = null

    /**
     * Ties what is kept to [id], the active strap: when it names another strap than the one the figures were read for,
     * everything kept and every "read" mark is forgotten, so no tab opens on another strap's figures (W2-7).
     */
    fun belongTo(id: String?) {
        if (id == strap) return
        if (strap != null) { values.clear(); read.clear(); readings.clear() }
        strap = id
    }

    /** Forgets the words [rememberCoreWords] keeps, after the app's language changed. */
    fun forgetWords() { values.keys.removeAll { it.startsWith(WORDS) } }

    /** The start of every key of words, which belong to the app's language and not to a strap. */
    const val WORDS = "words."

    @Suppress("UNCHECKED_CAST")
    fun <T : Any> get(key: String): T? = values[key] as T?

    /** Keeps [value] under [key] (a null forgets it) and hands it back, so a read can be wrapped in place. */
    fun <T : Any> put(key: String, value: T?): T? {
        if (value != null) values[key] = value else values.remove(key)
        return value
    }
}

/** What a cached figure is kept as, so a read that legitimately answered nothing is remembered too. */
private object CachedNone

/**
 * `produceState` that opens on what [cacheKey] held when the tab was last shown and stores what [producer] reads.
 *
 * `produceState` starts from its initial value every time the composition is created, and leaving a tab disposes
 * it, so the figures Today shows beside its cached day (the rings carried from the latest scored day, the tiles'
 * latest values and sparklines) went back to "—" and "No data yet" on every return until the core answered, which
 * queues behind everything else the core is doing. [cacheKey] must name everything the value depends on (the day,
 * the chosen metrics…); [keys] restart the read, as `produceState`'s keys.
 */
@Composable
@Suppress("UNCHECKED_CAST")
internal fun <T> produceCachedState(cacheKey: String, initialValue: T, vararg keys: Any?,
                                    producer: suspend () -> T): State<T> {
    val result = remember(cacheKey) {
        val hit = ForgeTabCache.get<Any>(cacheKey)
        mutableStateOf(if (hit == null) initialValue else if (hit === CachedNone) null as T else hit as T)
    }
    LaunchedEffect(cacheKey, *keys) {
        val on = keys.toList()
        val wait = ForgeTabCache.waitBeforeReading(cacheKey, on, com.noop.core.CoreShadow.dataRevision.value, monotonicMs())
        if (wait > 0) kotlinx.coroutines.delay(wait)
        // The counter before the read: a write while it runs makes the figure old at once, never fresh by mistake.
        val revision = com.noop.core.CoreShadow.dataRevision.value
        val value = producer()
        val answered = value != null && (value as? Collection<*>)?.isEmpty() != true && (value as? Map<*, *>)?.isEmpty() != true
        ForgeTabCache.noteReading(cacheKey, on, revision, monotonicMs(), answered)
        ForgeTabCache.put(cacheKey, (value as Any?) ?: CachedNone)
        result.value = value
        ForgeTabCache.markRead(cacheKey)
    }
    return result
}

private fun monotonicMs(): Long = System.nanoTime() / 1_000_000

/**
 * A set of words or choices the core hands out that change only with the app's language ([name] says which), read off
 * the main thread and kept for the process: a page or sheet opened again has them in its first frame. Null until the
 * first read came back; the caller then draws the place without words, never with English ones.
 */
@Composable
internal fun <T : Any> rememberCoreWords(name: String, read: () -> T?): T? {
    val context = androidx.compose.ui.platform.LocalContext.current
    val language = java.util.Locale.getDefault().toLanguageTag()
    val words = produceCachedState<T?>("${ForgeTabCache.WORDS}$name.$language", null) { core(context) { read() } }
    return words.value
}
