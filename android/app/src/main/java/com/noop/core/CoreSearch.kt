package com.noop.core

import org.json.JSONArray
import org.json.JSONObject

/**
 * Fork (DX23876): the app's search as the shared core matches it (`search.hits`, the Swift `SearchWords` and its word
 * table, which the iPhone's search reads too). A row is its title in the app's language and its English search words; a
 * word typed in any offered language finds both.
 */
object CoreSearch {
    /** The positions of the [rows] that belong in the list for [query]; null when the core is not in this build. */
    fun hits(query: String, rows: List<List<String>>): Set<Int>? {
        val args = JSONObject().put("query", query).put("rows", JSONArray(rows.map { JSONArray(it) }))
        val hits = CoreMath.call("search.hits", args)?.optJSONArray("hits") ?: return null
        return (0 until hits.length()).mapTo(mutableSetOf()) { hits.getInt(it) }
    }
}
