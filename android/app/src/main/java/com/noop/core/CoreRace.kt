package com.noop.core

import android.content.Context
import com.noop.core.CoreStudio.objects
import com.noop.core.CoreStudio.strings
import com.noop.ui.UnitPrefs
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL

/**
 * Fork (DX23876): the race page's bridge to the core (`studio.race.*`, `CoreRace` in NoopCoreJNI). The words, numbers
 * and rules are the shared ones the iPhone draws; Android adds its distance and temperature units and fetches the
 * weather addresses the core names.
 */
object CoreRace {
    /** One `studio.race.*` op off the main thread; null when the core answered an error. */
    suspend fun call(context: Context, op: String, args: JSONObject = JSONObject()): JSONObject? = withContext(Dispatchers.IO) {
        CoreStudio.call(context, "studio.race.$op", args.put("distanceUnit", UnitPrefs.distanceSystem(context).raw)
            .put("temperatureUnit", UnitPrefs.temperature(context).raw))
    }

    private val weather = Mutex()

    /**
     * Reads the weather that is due and stores it; true when something was asked. The core names addresses only after
     * the wearer's yes: Open-Meteo with a place rounded to about 10 km and dates. No cookie, no device model, nothing
     * about the wearer.
     */
    suspend fun refreshWeather(context: Context): Boolean {
        if (!weather.tryLock()) return false
        try {
            val jobs = call(context, "weatherDue")?.optJSONArray("jobs").objects()
            for (job in jobs) {
                val bodies = withContext(Dispatchers.IO) { job.optJSONArray("urls").strings().map(::body) }
                call(context, "weatherKeep", JSONObject().put("job", job).put("bodies", JSONArray(bodies.map { it ?: JSONObject.NULL })))
            }
            return jobs.isNotEmpty()
        } finally {
            weather.unlock()
        }
    }

    private fun body(address: String): String? = runCatching {
        val url = URL(address)
        if (url.protocol != "https") return null
        val conn = (url.openConnection() as HttpURLConnection).apply {
            connectTimeout = 15_000
            readTimeout = 15_000
            // Android's own User-Agent names the phone's model; this one does not.
            setRequestProperty("User-Agent", "NOOP")
        }
        try {
            if (conn.responseCode != 200) null else conn.inputStream.bufferedReader().use { it.readText() }
        } finally {
            conn.disconnect()
        }
    }.getOrNull()
}
