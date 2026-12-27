package com.noop.core

import org.json.JSONObject

/**
 * What a new wearer is still waiting for, behind the first-week line on Today (`today.whatIsComing`, the Swift
 * `WhatIsComing`): each reading with its words and what it still needs. Blocking; call off the main thread.
 */
object CoreWhatIsComing {
    data class Row(val name: String, val detail: String, val status: String, val ready: Boolean)
    data class Page(val title: String, val footer: String, val rows: List<Row>)

    /** Null once everything is ready, or without a core. [sex] as the profile stores it. */
    fun read(sex: String): Page? {
        if (!SwiftCore.available) return null
        val o = SwiftCore.call("today.whatIsComing", JSONObject().put("sex", sex).toString())
            ?.let { runCatching { JSONObject(it) }.getOrNull() } ?: return null
        val rows = o.optJSONArray("rows") ?: return null
        if (rows.length() == 0) return null
        return Page(o.optString("title"), o.optString("footer"), (0 until rows.length()).map {
            val r = rows.getJSONObject(it)
            Row(r.optString("name"), r.optString("detail"), r.optString("status"), r.optBoolean("ready"))
        })
    }
}
