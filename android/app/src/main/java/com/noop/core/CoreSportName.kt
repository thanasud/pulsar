package com.noop.core

import android.os.Looper
import androidx.compose.runtime.mutableIntStateOf
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap

/**
 * A sport in the wearer's language (`workout.sportName`), from the iPhone's catalogue keys through the shared core,
 * so "Strength Training" reads "Krafttraining" here as it does there. Display only: filters, groupings and stored
 * names keep the English [com.noop.ui.WorkoutEditing.displaySport]. Remembered per language and sport, since a list
 * asks for the same few sports on every row.
 */
object CoreSportName {
    private val cache = ConcurrentHashMap<String, String>()

    /** The names the core did not answer: they show in English rather than staying blank. */
    private val unanswered = ConcurrentHashMap.newKeySet<String>()

    /** What a screen asked for and is not known yet, by cache key. Main thread only. */
    private val wanted = LinkedHashMap<String, String>()
    private var reading = false
    private val scope by lazy { CoroutineScope(SupervisorJob() + Dispatchers.Main) }

    /** Moves when names arrived, so whoever showed a blank place draws it again. */
    private val arrived = mutableIntStateOf(0)

    private fun key(sport: String) = Locale.getDefault().toLanguageTag() + "|" + sport

    /** The name, asked of the core when it is not known yet: blocking, off the main thread. */
    fun name(sport: String): String {
        val key = key(sport)
        cache[key]?.let { return it }
        val fallback = com.noop.ui.WorkoutEditing.displaySport(sport)
        if (!SwiftCore.available) return fallback
        val json = SwiftCore.call("workout.sportName", JSONObject().put("sport", sport).toString()) ?: return fallback
        val name = runCatching { JSONObject(json).getString("name") }.getOrNull()?.takeIf { it.isNotEmpty() } ?: return fallback
        cache[key] = name
        return name
    }

    /**
     * The name for a screen, which never waits: the known one, or an empty text while it is read, and the screen
     * draws again once it is there. Never the English name first, since that would change under the reader's eyes.
     */
    fun shown(sport: String): String {
        val key = key(sport)
        cache[key]?.let { return it }
        if (!SwiftCore.available || key in unanswered) return com.noop.ui.WorkoutEditing.displaySport(sport)
        if (Looper.myLooper() != Looper.getMainLooper()) return name(sport)
        arrived.intValue
        wanted[key] = sport
        if (!reading) {
            reading = true
            // Posted, so everything one pass of the screen asks for is read together and drawn again once.
            scope.launch {
                while (wanted.isNotEmpty()) {
                    val batch = wanted.toMap()
                    withContext(Dispatchers.IO) { batch.values.forEach { runCatching { name(it) } } }
                    batch.keys.forEach { if (!cache.containsKey(it)) unanswered.add(it); wanted.remove(it) }
                    arrived.intValue++
                }
                reading = false
            }
        }
        return ""
    }

    /** Forgets every name, after the app's language changed. */
    fun forget() { cache.clear(); unanswered.clear() }

    /** The name as far as it is known now, else the English one: for comparing what was typed, not for showing. */
    fun known(sport: String): String = cache[key(sport)] ?: com.noop.ui.WorkoutEditing.displaySport(sport)
}
