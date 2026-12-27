package com.noop.core

import org.json.JSONObject

/**
 * "How accurate is Forge?" from the Swift core (`CoreAccuracy.swift`): the page the iPhone shows (`AccuracyView`),
 * worded by the same `AccuracyText` over the core's `AccuracyClaims`, so both phones state the same figures and lab
 * sets. A blocking JNI call; run it off the main thread.
 */
object CoreAccuracy {
    /** One entry: a title, the plain result, the lab sets it rests on, what it does not cover, a page it opens. */
    data class Row(val id: String, val title: String, val text: String, val basis: List<String>, val limit: String?,
                   val link: String?)
    /** [sources]: the lab sets the rows rest on, once each, every line naming the rows it stands behind. */
    data class Section(val id: String, val title: String, val note: String?, val rows: List<Row>,
                       val sources: List<String> = emptyList())
    data class Page(val title: String, val intro: String, val sections: List<Section>, val footer: String)

    /** The page, or null when this build has no core. */
    fun page(): Page? = parse(SwiftCore.call("accuracy.page", "{}"))

    /** The core's answer as a page; null for a broken answer. */
    fun parse(raw: String?): Page? {
        val o = runCatching { JSONObject(raw ?: return null) }.getOrNull() ?: return null
        val list = o.optJSONArray("sections") ?: return null
        fun JSONObject.optStr(name: String): String? = if (isNull(name) || !has(name)) null else optString(name)
        fun JSONObject.strings(name: String): List<String> =
            optJSONArray(name)?.let { a -> (0 until a.length()).map { a.optString(it) } } ?: emptyList()
        val sections = (0 until list.length()).mapNotNull { i ->
            val s = list.optJSONObject(i) ?: return@mapNotNull null
            val rows = s.optJSONArray("rows") ?: return@mapNotNull null
            Section(s.optString("id"), s.optString("title"), s.optStr("note"), (0 until rows.length()).mapNotNull { j ->
                val r = rows.optJSONObject(j) ?: return@mapNotNull null
                Row(r.optString("id"), r.optString("title"), r.optString("text"), r.strings("basis"),
                    r.optStr("limit"), r.optStr("link"))
            }, s.strings("sources"))
        }
        return Page(o.optString("title"), o.optString("intro"), sections, o.optString("footer"))
    }
}
