package com.noop.core

import android.content.Context
import org.json.JSONObject

/**
 * "What Forge learned about you" (plan "lebendig", step 3) from the Swift core (`CoreLearned.swift`): the lines the
 * wearer's answers taught the app, worded by the same `LearnedAboutYouText` as the iPhone, and the wearer's
 * "Not true" and "Forget". Blocking JNI calls; run them off the main thread.
 */
object CoreLearned {
    data class Line(val id: String, val source: String, val text: String, val note: String?, val actions: List<String>)
    data class Section(val source: String, val title: String, val lines: List<Line>)

    const val NOT_TRUE = "notTrue"
    const val FORGOTTEN = "forgotten"
    /** The action of a line holding the wearer's own verdict: taking it back (stored as [FORGOTTEN]). */
    const val UNDO = "undo"

    /** The page's sections, marked lines left out; null when the core could not answer. */
    fun lines(context: Context): List<Section>? =
        parse(SwiftCore.call("learned.lines", JSONObject().put("lang", CoreShadow.languageTag(context))
            // The owner's patterns switch lives in Kotlin's preferences, as for the Momentum feed.
            .put("patternsShown", context.getSharedPreferences(CorePatternSuggestions.PREFS, Context.MODE_PRIVATE)
                .getBoolean(CorePatternSuggestions.SHOW_KEY, false))
            .toString()))

    /** One behaviour's "What works" line (`JournalWhatWorksText.Line`): [verdict] is `clear`, `tendency`,
     *  `noDifference`, `unchanged` or `tooFew`. */
    data class WhatWorksLine(val id: String, val name: String, val verdict: String, val text: String, val note: String?)

    /** What works per behaviour the wearer logs, worded by the core as on the iPhone's journal; empty without it. */
    fun whatWorks(context: Context): List<WhatWorksLine> {
        val raw = SwiftCore.call("learned.whatWorks", JSONObject().put("lang", CoreShadow.languageTag(context)).toString())
        val rows = runCatching { JSONObject(raw ?: return emptyList()).optJSONArray("lines") }.getOrNull() ?: return emptyList()
        return (0 until rows.length()).mapNotNull { i ->
            val o = rows.optJSONObject(i) ?: return@mapNotNull null
            WhatWorksLine(o.optString("id"), o.optString("name"), o.optString("verdict"), o.optString("text"),
                          if (o.isNull("note") || !o.has("note")) null else o.optString("note"))
        }
    }

    /** The places an answer can feed (`AnswerEffects.Place`). */
    const val TRAINING_LOAD = "trainingLoad"
    const val SLEEP_COMPARISON = "sleepComparison"

    /** What yesterday's answer fed, for beside the figure: [note] alone for the session load, [text] and [note] for the
     *  felt nights against the measured ones. Both null when no answer fed it (wave 3, `learned.answerNote`). */
    data class AnswerNote(val text: String?, val note: String?)

    /** Yesterday's answer that fed the figure at [place] ([TRAINING_LOAD] or [SLEEP_COMPARISON]), worded by the core. */
    fun answerNote(place: String): AnswerNote {
        val raw = SwiftCore.call("learned.answerNote", JSONObject().put("place", place).toString())
        val o = runCatching { JSONObject(raw ?: "") }.getOrNull() ?: return AnswerNote(null, null)
        fun JSONObject.optStr(name: String): String? = if (isNull(name) || !has(name)) null else optString(name)
        return AnswerNote(o.optStr("text"), o.optStr("note"))
    }

    /** Marks a line at once ([NOT_TRUE] or [FORGOTTEN]); null takes the mark back, the undo. */
    fun mark(id: String, mark: String?): Boolean {
        val args = JSONObject().put("id", id).put("mark", mark ?: "")
        val raw = SwiftCore.call("learned.mark", args.toString())
        return runCatching { JSONObject(raw ?: "").optBoolean("ok") }.getOrDefault(false)
    }

    /** Ends the undo window: what a mark asks of a source with no lossless undo runs now (a coach memory fact goes). */
    fun commit(id: String? = null) {
        val args = JSONObject()
        if (id != null) args.put("id", id)
        SwiftCore.call("learned.commit", args.toString())
    }

    /** The core's answer as sections; null for a broken answer. */
    fun parse(raw: String?): List<Section>? {
        val o = runCatching { JSONObject(raw ?: return null) }.getOrNull() ?: return null
        val list = o.optJSONArray("sections") ?: return null
        fun JSONObject.optStr(name: String): String? = if (isNull(name) || !has(name)) null else optString(name)
        return (0 until list.length()).mapNotNull { i ->
            val s = list.optJSONObject(i) ?: return@mapNotNull null
            val rows = s.optJSONArray("lines") ?: return@mapNotNull null
            val lines = (0 until rows.length()).mapNotNull { j ->
                val l = rows.optJSONObject(j) ?: return@mapNotNull null
                val actions = l.optJSONArray("actions")
                Line(l.optString("id"), l.optString("source"), l.optString("text"), l.optStr("note"),
                     if (actions == null) emptyList() else (0 until actions.length()).map { actions.optString(it) })
            }
            Section(s.optString("source"), s.optString("title"), lines)
        }
    }
}
