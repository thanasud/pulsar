package com.noop.core

import android.content.Context
import org.json.JSONObject

/**
 * The owner's hidden pattern list (memory coach package 5) from the Swift core (`CoreHiddenPatterns.swift`): the finds
 * the weekly pass stored, worded by the same `HiddenPatternsText` as the iPhone, and the owner's answer to a find.
 * Blocking JNI calls; run them off the main thread.
 */
object CoreHiddenPatterns {
    data class Row(val id: String, val sentence: String, val detail: String, val state: String, val stateLabel: String,
                   val reaction: String?, val note: String?)
    data class Words(val title: String, val toggle: String, val toggleCaption: String, val intro: String,
                     val empty: String, val question: String, val knew: String, val new: String, val footnote: String,
                     val rows: List<Row>)

    fun words(context: Context): Words? =
        parse(SwiftCore.call("coach.patterns", JSONObject().put("lang", CoreShadow.languageTag(context)).toString()))

    fun react(id: String, knew: Boolean): Boolean {
        val raw = SwiftCore.call("coach.patterns.react",
                                 JSONObject().put("id", id).put("reaction", if (knew) "knew" else "new").toString())
        return runCatching { JSONObject(raw ?: "").optBoolean("ok") }.getOrDefault(false)
    }

    /** The core's answer as words; null for a broken answer. */
    fun parse(raw: String?): Words? {
        val o = runCatching { JSONObject(raw ?: return null) }.getOrNull() ?: return null
        val list = o.optJSONArray("rows") ?: return null
        fun JSONObject.optStr(name: String): String? = if (isNull(name) || !has(name)) null else optString(name)
        val rows = (0 until list.length()).mapNotNull { i ->
            val r = list.optJSONObject(i) ?: return@mapNotNull null
            Row(r.optString("id"), r.optString("sentence"), r.optString("detail"), r.optString("state"),
                r.optString("stateLabel"), r.optStr("reaction"), r.optStr("note"))
        }
        return Words(o.optString("title"), o.optString("toggle"), o.optString("toggleCaption"), o.optString("intro"),
                     o.optString("empty"), o.optString("question"), o.optString("knew"), o.optString("new"),
                     o.optString("footnote"), rows)
    }
}

/**
 * Suggestions and experiments (memory coach package 8) from the Swift core (`CoreHiddenPatterns.suggestions`): the card
 * worded by the same `PatternSuggestionsText` as the iPhone, the wearer's answers, and the letters due. The core stores
 * a "not for me" reason in the coach's memory and turns a kept journal factor into a weekly habit goal.
 * Blocking JNI calls; run them off the main thread.
 */
object CorePatternSuggestions {
    /** The owner's patterns switch, in the same preferences the pattern card keeps it. */
    const val PREFS = "noop_coach_patterns"
    const val SHOW_KEY = "coach.patterns.show"

    data class Item(val id: String, val state: String, val label: String, val finding: String, val proposal: String,
                    val progress: String?, val result: String?, val reason: String?, val actions: List<String>)
    data class Words(val title: String, val intro: String, val empty: String, val tryIt: String, val notNow: String,
                     val notForMe: String, val reasonPrompt: String, val reasonPlaceholder: String, val send: String,
                     val stop: String, val keep: String, val drop: String, val footnote: String, val items: List<Item>) {
        fun title(action: String): String = when (action) {
            "try" -> tryIt
            "notNow" -> notNow
            "notForMe" -> notForMe
            "stop" -> stop
            "keep" -> keep
            "drop" -> drop
            else -> action
        }
    }
    data class Letter(val kind: String, val id: String, val title: String, val body: String)

    fun words(context: Context): Words? =
        parse(SwiftCore.call("coach.suggestions", JSONObject().put("lang", CoreShadow.languageTag(context)).toString()))

    fun answer(id: String, action: String, reason: String? = null): Boolean {
        val args = JSONObject().put("id", id).put("action", action)
        if (reason != null) args.put("reason", reason)
        val raw = SwiftCore.call("coach.suggestions.answer", args.toString())
        return runCatching { JSONObject(raw ?: "").optString("ok") == "true" }.getOrDefault(false)
    }

    fun letters(context: Context): List<Letter> {
        val raw = SwiftCore.call("coach.suggestions.letters",
                                 JSONObject().put("lang", CoreShadow.languageTag(context)).toString()) ?: return emptyList()
        val list = runCatching { JSONObject(raw).optJSONArray("letters") }.getOrNull() ?: return emptyList()
        return (0 until list.length()).mapNotNull { i ->
            val o = list.optJSONObject(i) ?: return@mapNotNull null
            Letter(o.optString("kind"), o.optString("id"), o.optString("title"), o.optString("body"))
        }
    }

    /** The core's card as words; null for a broken answer. */
    fun parse(raw: String?): Words? {
        val o = runCatching { JSONObject(raw ?: return null) }.getOrNull() ?: return null
        val list = o.optJSONArray("items") ?: return null
        fun JSONObject.optStr(name: String): String? = if (isNull(name) || !has(name)) null else optString(name)
        val items = (0 until list.length()).mapNotNull { i ->
            val r = list.optJSONObject(i) ?: return@mapNotNull null
            val actions = r.optJSONArray("actions")
            Item(r.optString("id"), r.optString("state"), r.optString("label"), r.optString("finding"),
                 r.optString("proposal"), r.optStr("progress"), r.optStr("result"), r.optStr("reason"),
                 actions.jsonOptStrings())
        }
        return Words(o.optString("title"), o.optString("intro"), o.optString("empty"), o.optString("tryIt"),
                     o.optString("notNow"), o.optString("notForMe"), o.optString("reasonPrompt"),
                     o.optString("reasonPlaceholder"), o.optString("send"), o.optString("stop"), o.optString("keep"),
                     o.optString("drop"), o.optString("footnote"), items)
    }
}
