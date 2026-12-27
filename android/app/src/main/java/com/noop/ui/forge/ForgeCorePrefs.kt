package com.noop.ui.forge

import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import com.noop.core.CorePrefs
import com.noop.ui.NoopPrefs
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

/**
 * The core's settings ([CorePrefs]) as Compose state, so that no page waits for the core while it draws or in a tap.
 *
 * A page opens on what was read last in this process and reads again behind it. A change shows at once and is written
 * on the store's own lane, one after another and outside the page, so a value picked just before leaving is still kept.
 * When the core refuses one, the stored values come back on screen. Used from the main thread only.
 */
@Stable
internal object ForgeCorePrefs {
    private val values = mutableStateMapOf<String, Any>()

    /** False until the settings were read once: until then a page is loading, and no default may stand in for them. */
    var loaded by mutableStateOf(false)
        private set

    private val lane = Dispatchers.IO.limitedParallelism(1)
    private val writes = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var pending = 0
    /** A write was refused, or a read came back while one was open: read again once the last one is done. */
    private var stale = false

    fun int(key: String, default: Int): Int = (values[key] as? Number)?.toInt() ?: default
    fun bool(key: String, default: Boolean): Boolean = values[key] as? Boolean ?: default
    fun string(key: String): String? = (values[key] as? String)?.ifEmpty { null }
    fun ints(key: String): Set<Int> = (values[key] as? List<*>)?.mapNotNull { (it as? Number)?.toInt() }?.toSet() ?: emptySet()

    suspend fun refresh(context: Context) {
        val app = context.applicationContext
        val read = withContext(lane) { stored(app) }
        if (pending > 0) { stale = true; return }
        if (read != null) {
            values.keys.filter { it !in read }.forEach { values.remove(it) }
            values.putAll(read)
        }
        loaded = true
    }

    /** Shows [value] now and stores it behind the page. */
    fun write(context: Context, key: String, value: Any) {
        val app = context.applicationContext
        values[key] = value
        pending++
        writes.launch {
            val done = withContext(lane) { CorePrefs.write(app, key, value) }
            pending--
            if (!done) stale = true
            if (pending == 0 && stale) { stale = false; refresh(app) }
        }
    }

    /** What the core holds, with the app's own copy first for the two keys the logger reads from it; blocking. */
    private fun stored(context: Context): Map<String, Any>? {
        val json = CorePrefs.readOrNull(context) ?: return null
        val out = HashMap<String, Any>()
        json.keys().forEach { key -> plain(json.opt(key))?.let { out[key] = it } }
        val prefs = NoopPrefs.of(context)
        listOf(CorePrefs.EFFORT_SCALE, CorePrefs.WEIGHT_UNIT).forEach { key -> prefs.getString(key, null)?.let { out[key] = it } }
        return out
    }

    private fun plain(value: Any?): Any? = when (value) {
        null, JSONObject.NULL -> null
        is JSONArray -> (0 until value.length()).mapNotNull { plain(value.opt(it)) }
        else -> value
    }
}

/**
 * What a tap writes, off the main thread, one after another in the order of the taps, and outside the page, so a
 * change made just before leaving is still written. [after] runs back on the main thread and may move a page's state.
 */
internal object ForgeWrites {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val lane = Dispatchers.IO.limitedParallelism(1)

    fun run(after: () -> Unit = {}, block: () -> Unit) {
        scope.launch {
            withContext(lane) {
                runCatching(block).onFailure { android.util.Log.w("ForgeWrites", "A change was not written", it) }
            }
            after()
        }
    }
}

/** The core's settings for a page: read again when it opens and whenever [key] changes. */
@Composable
internal fun rememberCorePrefs(key: Any? = Unit): ForgeCorePrefs {
    val context = LocalContext.current
    LaunchedEffect(key) { ForgeCorePrefs.refresh(context) }
    return ForgeCorePrefs
}
