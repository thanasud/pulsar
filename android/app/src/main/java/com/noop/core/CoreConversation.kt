package com.noop.core

import android.content.Context
import org.json.JSONObject

/**
 * Fork (DX23876), plan "lebendig": the conversation ledger from the shared core (Swift `CoreConversation`), the one
 * book every voice asks before it speaks on its own, and the page "How much should Forge say?" over it
 * (`conversation.voices`, worded by the shared `ConversationVoicesText`). Blocking; call off the main thread.
 */
object CoreConversation {
    data class Preferences(val level: String, val pausedUntil: Long?, val voicesOff: List<String>,
                           val voicesRarer: List<String>)

    /**
     * One voice on the page; [state] is `on`, `rarer`, `off` or `alwaysOn`, [last] when it last spoke, worded.
     * [offersRarer] false: its switch offers only on and off (`NotificationVoice.offersRarer`).
     */
    data class Voice(val kind: String, val name: String, val line: String, val state: String, val stateTitle: String,
                     val lastDay: String?, val last: String?, val offersRarer: Boolean = true)

    /** The page: the dial ([level] `quiet`, `important` or `companion`), a running pause and every voice. */
    data class Page(val level: String, val pausedUntil: Long?, val paused: String?, val voices: List<Voice>)

    fun preferences(): Preferences? {
        if (!SwiftCore.available) return null
        val o = SwiftCore.call("conversation.preferences", "{}")?.let { runCatching { JSONObject(it) }.getOrNull() }
            ?: return null
        fun list(name: String) = o.optJSONArray(name)?.let { a -> (0 until a.length()).map { a.getString(it) } } ?: emptyList()
        return Preferences(o.optString("level", "companion"), o.optLongOrNull("pausedUntil"), list("voicesOff"),
                           list("voicesRarer"))
    }

    /** Sets one stored choice (`level`, `pausedUntil`, `voice.off.<kind>`, ...); a null [value] removes it. */
    fun setPreference(key: String, value: String?): Boolean {
        if (!SwiftCore.available) return false
        val args = JSONObject().put("key", key).put("value", value ?: JSONObject.NULL)
        return SwiftCore.call("conversation.setPreference", args.toString()) != null
    }

    fun setLevel(level: String): Boolean = setPreference("level", level)

    /** The voices page in the wearer's language, or null without the core. */
    fun voices(context: Context): Page? {
        if (!SwiftCore.available) return null
        val json = SwiftCore.call("conversation.voices",
                                  JSONObject().put("lang", CoreShadow.languageTag(context)).toString()) ?: return null
        return parse(json)
    }

    /** Sets one voice's switch (`on`, `rarer`, `off`); an urgent voice is left alone by the core. */
    fun setVoice(kind: String, state: String): Boolean {
        if (!SwiftCore.available) return false
        val answer = SwiftCore.call("conversation.setVoice", JSONObject().put("kind", kind).put("state", state).toString())
        return answer?.let { runCatching { JSONObject(it).optBoolean("ok") }.getOrNull() } == true
    }

    /** [on]: rests everything but urgent things for the core's pause length; otherwise ends the pause. */
    fun pause(on: Boolean): Boolean {
        if (!SwiftCore.available) return false
        return SwiftCore.call("conversation.pause", JSONObject().put("on", on).toString()) != null
    }

    internal fun parse(json: String): Page? {
        val o = runCatching { JSONObject(json) }.getOrNull() ?: return null
        val voices = o.optJSONArray("voices")?.let { a ->
            (0 until a.length()).map { i ->
                val v = a.getJSONObject(i)
                Voice(v.getString("kind"), v.optString("name"), v.optString("line"), v.optString("state"),
                      v.optString("stateTitle"), v.optStringOrNull("lastDay"), v.optStringOrNull("last"),
                      v.optBoolean("offersRarer", true))
            }
        } ?: emptyList()
        return Page(o.optString("level", "companion"), o.optLongOrNull("pausedUntil"), o.optStringOrNull("paused"), voices)
    }

    private fun JSONObject.optStringOrNull(name: String): String? =
        if (has(name) && !isNull(name)) optString(name).takeIf { it.isNotEmpty() } else null

    private fun JSONObject.optLongOrNull(name: String): Long? = if (has(name) && !isNull(name)) optLong(name) else null
}
