package com.noop.core

import android.content.Context
import com.noop.ui.ProfileStore
import org.json.JSONArray
import org.json.JSONObject

/**
 * Fork (DX23876), Training Studio on Android (owner order 2026-12-11, `docs/fork/android/STUDIO-PARITY.md`): the bridge
 * to the core's `CoreStudio`, which runs the one shared `StudioController` the iPhone runs. Every `studio.*` op takes
 * the profile and the goal settings the controller's data host reads, and answers JSON; a plan travels as the shared
 * `StudioPlan` Codable, so Kotlin hands back exactly the object it was given. Blocking; call off the main thread.
 */
object CoreStudio {
    /** Calls a `studio.*` op with [args] plus the host settings; null when the core is missing or answered an error. */
    fun call(context: Context, op: String, args: JSONObject = JSONObject()): JSONObject? {
        if (!SwiftCore.available) return null
        CoreUserInputs.ensure(context)
        val profile = ProfileStore.from(context)
        args.put("age", profile.age).put("dobMillis", profile.dateOfBirthMillis).put("sex", profile.sex)
            .withGoalProfile(profile).withGoalHostSettings(context)
        val json = SwiftCore.call(op, args.toString()) ?: return null
        val out = runCatching { JSONObject(json) }.getOrNull() ?: return null
        return if (out.has("error")) null else out
    }

    /** The controller's state (`studio.state`): active plan, drafts, profile, limits. */
    fun state(context: Context): JSONObject? = call(context, "studio.state")

    /** The Training tab's load (`studio.load`): exercises, plans, drafts, AgeLess start. */
    fun load(context: Context): JSONObject? = call(context, "studio.load")

    fun saveDraft(context: Context, plan: JSONObject): Boolean =
        call(context, "studio.saveDraft", JSONObject().put("plan", plan))?.optBoolean("saved") == true

    fun activate(context: Context, plan: JSONObject): JSONObject? = call(context, "studio.activate", JSONObject().put("plan", plan))
    fun update(context: Context, plan: JSONObject): JSONObject? = call(context, "studio.update", JSONObject().put("plan", plan))
    fun rest(context: Context, plan: JSONObject): JSONObject? = call(context, "studio.rest", JSONObject().put("plan", plan))
    fun discard(context: Context, plan: JSONObject): JSONObject? = call(context, "studio.discard", JSONObject().put("plan", plan))

    /** True once after the plan's rows changed, so the shell plans its session reminders again. */
    fun remindersChanged(context: Context): Boolean =
        call(context, "studio.remindersChanged")?.optBoolean("changed") == true

    // JSON helpers shared by the Studio screens.
    fun JSONArray?.objects(): List<JSONObject> =
        if (this == null) emptyList() else (0 until length()).mapNotNull { optJSONObject(it) }
    fun JSONArray?.strings(): List<String> =
        if (this == null) emptyList() else (0 until length()).map { optString(it) }
    fun JSONObject.str(key: String): String? = if (has(key) && !isNull(key)) optString(key) else null
    fun JSONObject.dbl(key: String): Double? = if (has(key) && !isNull(key)) optDouble(key) else null
    fun JSONObject.int(key: String): Int? = if (has(key) && !isNull(key)) optInt(key) else null
    fun JSONObject.bool(key: String): Boolean? = if (has(key) && !isNull(key)) optBoolean(key) else null
}

/**
 * The catalogue's words on Android (core `l10n.format`): the iPhone's `String(localized:)` keys, filled with values the
 * way Apple fills them, in the language the core loaded. Kotlin never writes a second translation of a Studio text.
 * Cached per key and values; the cache empties when the language changes ([reset]).
 */
object StudioText {
    /** A value for a format key: Int for `%lld`/`%d`, Double for `%f`, String for `%@`. */
    sealed class Arg {
        data class I(val v: Long) : Arg()
        data class D(val v: Double) : Arg()
        data class S(val v: String) : Arg()
    }

    private val cache = HashMap<String, String>()

    @Synchronized fun reset() = cache.clear()

    /** One text: [key] as iOS writes it, [args] as Kotlin values (Int, Long, Double, String). */
    @Synchronized fun t(key: String, vararg args: Any): String {
        val wire = args.map(::arg)
        val id = key + "\u0000" + wire.joinToString("\u0000")
        cache[id]?.let { return it }
        val item = JSONObject().put("key", key).put("args", JSONArray(wire.map(::json)))
        val text = if (SwiftCore.available) runCatching {
            SwiftCore.call("l10n.format", JSONObject().put("items", JSONArray().put(item)).toString())
                ?.let { JSONObject(it).optJSONArray("texts")?.optString(0) }
        }.getOrNull() else null
        // Without the core the key is the English text; its places are still filled, never shown as "%lld". Not kept, so
        // the translation appears as soon as the core answers.
        val out = text ?: return filled(key, args)
        cache[id] = out
        return out
    }

    private val PLACE = Regex("%(?:(\\d+)\\$)?(?:@|lld|ld|d|[+]?\\.?\\d*f)|%%")

    /** [key] with its places filled in order, or by their number (`%2$@`), as `String(format:)` does. */
    internal fun filled(key: String, args: Array<out Any>): String {
        var next = 0
        return PLACE.replace(key) { m ->
            if (m.value == "%%") return@replace if (args.isEmpty()) "%%" else "%"
            val value = args.getOrNull(m.groupValues[1].toIntOrNull()?.minus(1) ?: next++) ?: return@replace m.value
            if (value is Number && m.value.endsWith("f")) {
                String.format(java.util.Locale.ROOT, m.value.replace(Regex("\\d+\\$"), ""), value.toDouble())
            } else value.toString()
        }
    }

    private fun arg(value: Any): Arg = when (value) {
        is Int -> Arg.I(value.toLong())
        is Long -> Arg.I(value)
        is Double -> Arg.D(value)
        is Float -> Arg.D(value.toDouble())
        else -> Arg.S(value.toString())
    }

    private fun json(arg: Arg): JSONObject = when (arg) {
        is Arg.I -> JSONObject().put("i", arg.v)
        is Arg.D -> JSONObject().put("d", arg.v)
        is Arg.S -> JSONObject().put("s", arg.v)
    }
}
