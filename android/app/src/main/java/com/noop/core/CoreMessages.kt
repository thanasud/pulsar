package com.noop.core

import org.json.JSONObject

/**
 * Fork (DX23876), messages page step A: the app's one message list, as the shared core keeps it (`CoreMessages` in
 * NoopCore over `AppMessageInbox` and `AppMessageText`, the types the iPhone's `UpdateStore` uses). Kotlin stores the
 * list's JSON and draws it; the words, the episode id, the lifetimes and the budget kind all come from the core.
 * Pure (no database), so a call is cheap. Analysis migration required: no.
 */
object CoreMessages {
    /** One row of the page. [priority] is "urgent", "important", "progress" or "info"; [destination] a route key. */
    data class Row(
        val id: String, val kind: String, val title: String, val body: String, val topic: String,
        val priority: String, val destination: String?, val read: Boolean, val updatedAt: Long,
        /** "new", "week" or "older" (`AppMessageGroup`), and whether the coach wrote it. */
        val group: String = "new", val coach: Boolean = false,
        /** A letter (`AppMessageKind.isLetter`): it opens as a page (`CoachLetterPage`). */
        val letter: Boolean = false,
        /** A tip's place in the app (`HelpTarget`), where tapping it leads. */
        val helpTarget: String? = null,
    )

    /** A letter laid out by the core (`CoachLetter`), the same on both phones. */
    data class Letter(
        val id: String, val from: String, val date: String, val openLabel: String, val title: String,
        val paragraphs: List<String>, val figures: List<Figure>, val signature: String,
        /** The evening letter's journal question, its answer once given, and the button words. */
        val question: String? = null, val answer: Boolean? = null, val yes: String = "", val no: String = "",
        /** The letter's kind (`AppMessageKind` raw value), for "Doesn't fit". */
        val kind: String = "",
        /** The year letter's page, drawn in place of the paragraphs; null for every other letter. */
        val year: YearPage? = null,
    )

    /** The year letter as its page lays it out (Swift `YearLetterPage`): every word and figure is the core's. */
    data class YearPage(
        val year: String, val heading: String, val tiles: List<YearTile>, val sections: List<YearSection>,
        val change: YearChange?, val goals: List<YearFact>, val basis: String,
    )
    data class YearTile(val label: String, val value: String)
    data class YearFact(val label: String, val value: String, val detail: String?)
    /** One month: its letter and its height as a share of the scale, null for a gap. */
    data class YearBar(val label: String, val share: Float?, val highest: Boolean)
    /** [axis] holds the scale's marks from the top to nought, [spoken] the months in words. */
    data class YearChart(val caption: String, val bars: List<YearBar>, val axis: List<String>, val spoken: String)
    data class YearSection(val id: String, val title: String, val chart: YearChart?, val facts: List<YearFact>)
    data class YearChange(val title: String, val measure: String, val fromMonth: String, val from: String,
                          val toMonth: String, val to: String, val unit: String)

    private fun JSONObject.objects(key: String): List<JSONObject> =
        optJSONArray(key)?.let { a -> (0 until a.length()).mapNotNull { a.optJSONObject(it) } } ?: emptyList()

    private fun yearPage(o: JSONObject): YearPage {
        fun facts(from: JSONObject, key: String) = from.objects(key).map {
            YearFact(it.optString("label"), it.optString("value"), if (it.isNull("detail")) null else it.optString("detail"))
        }
        return YearPage(
            o.optString("year"), o.optString("heading"),
            o.objects("tiles").map { YearTile(it.optString("label"), it.optString("value")) },
            o.objects("sections").map { s ->
                YearSection(s.optString("id"), s.optString("title"), s.optJSONObject("chart")?.let { c ->
                    YearChart(c.optString("caption"), c.objects("bars").map { b ->
                        YearBar(b.optString("label"), if (b.isNull("share")) null else b.optDouble("share").toFloat(),
                                b.optBoolean("highest"))
                    }, c.optJSONArray("axis").jsonStrings(), c.optString("spoken"))
                }, facts(s, "facts"))
            },
            o.optJSONObject("change")?.let {
                YearChange(it.optString("title"), it.optString("measure"), it.optString("fromMonth"), it.optString("from"),
                           it.optString("toMonth"), it.optString("to"), it.optString("unit"))
            },
            facts(o, "goals"), o.optString("basis"),
        )
    }
    data class Figure(val label: String, val valueText: String, val share: Float, val beforeShare: Float?, val changeText: String?)

    /** What adding a message answers: the new list, its id and words, and the budget kind for `notify.decide`. */
    data class Posted(val inbox: String, val id: String, val isNew: Boolean, val title: String, val body: String,
                      val notifyKind: String?, val topic: String = "")

    data class Listed(val inbox: String, val rows: List<Row>, val unread: Int)

    private fun call(op: String, args: JSONObject): JSONObject? {
        if (!SwiftCore.available) return null
        val json = SwiftCore.call(op, args.toString()) ?: return null
        return runCatching { JSONObject(json) }.getOrNull()?.takeIf { !it.has("error") }
    }

    private fun nowSec() = System.currentTimeMillis() / 1000

    /**
     * Adds [kind] to [inbox], or refreshes today's message of that kind. The strap kinds take their words from the
     * core and [numbers] (`pct`, `hours`, `left`, `needed`, `ageSeconds`); other kinds pass [title] and [body].
     */
    fun post(inbox: String?, kind: String, numbers: Map<String, Number> = emptyMap(), id: String? = null,
             title: String? = null, body: String? = null, now: Long = nowSec()): Posted? {
        val a = JSONObject().put("inbox", inbox ?: "").put("kind", kind).put("now", now)
            .put("numbers", JSONObject().apply { numbers.forEach { (k, v) -> put(k, v.toDouble()) } })
        id?.let { a.put("id", it) }
        title?.let { a.put("title", it) }
        body?.let { a.put("body", it) }
        val o = call("messages.post", a) ?: return null
        return Posted(o.optString("inbox"), o.optString("id"), o.optBoolean("isNew"), o.optString("title"),
                      o.optString("body"), if (o.isNull("notifyKind")) null else o.optString("notifyKind"),
                      o.optString("topic"))
    }

    /** What the page shows, newest first, with the expired ones gone from the returned list. */
    fun list(inbox: String?, now: Long = nowSec()): Listed? {
        val o = call("messages.list", JSONObject().put("inbox", inbox ?: "").put("now", now)) ?: return null
        val arr = o.optJSONArray("messages")
        val rows = (0 until (arr?.length() ?: 0)).mapNotNull { i ->
            val r = arr?.optJSONObject(i) ?: return@mapNotNull null
            Row(r.optString("id"), r.optString("kind"), r.optString("title"), r.optString("body"), r.optString("topic"),
                r.optString("priority"), if (r.isNull("destination")) null else r.optString("destination"),
                r.optBoolean("read"), r.optLong("updatedAt"), r.optString("group", "new"), r.optBoolean("coach"),
                r.optBoolean("letter"), if (r.isNull("helpTarget") || !r.has("helpTarget")) null else r.optString("helpTarget"))
        }
        return Listed(o.optString("inbox"), rows, o.optInt("unread"))
    }

    private fun mark(op: String, inbox: String?, extra: JSONObject.() -> Unit): String? =
        call(op, JSONObject().put("inbox", inbox ?: "").put("now", nowSec()).apply(extra))?.optString("inbox")

    fun read(inbox: String?, id: String): String? = mark("messages.read", inbox) { put("id", id) }
    fun readAll(inbox: String?): String? = mark("messages.readAll", inbox) {}
    fun dismiss(inbox: String?, id: String): String? = mark("messages.dismiss", inbox) { put("id", id) }
    fun remove(inbox: String?, kind: String): String? = mark("messages.remove", inbox) { put("kind", kind) }
    fun removeAnswered(inbox: String?, id: String, action: String): String? =
        mark("messages.removeAnswered", inbox) { put("id", id); put("action", action) }

    /** The letter [id] laid out for its page, or null when it is not a letter or not in [inbox]. */
    fun letter(inbox: String?, id: String, coachName: String): Letter? {
        val o = call("messages.letter", JSONObject().put("inbox", inbox ?: "").put("id", id).put("coachName", coachName)
            .put("now", nowSec())) ?: return null
        fun opt(k: String) = if (!o.has(k) || o.isNull(k)) null else o.optString(k)
        val ps = o.optJSONArray("paragraphs")
        val fs = o.optJSONArray("figures")
        return Letter(
            id, o.optString("from"), o.optString("date"), o.optString("openLabel"), o.optString("title"),
            ps.jsonStrings(),
            (0 until (fs?.length() ?: 0)).mapNotNull { i ->
                fs?.optJSONObject(i)?.let { f ->
                    Figure(f.optString("label"), f.optString("valueText"), f.optDouble("share").toFloat(),
                           if (f.isNull("beforeShare") || !f.has("beforeShare")) null else f.optDouble("beforeShare").toFloat(),
                           if (f.isNull("changeText") || !f.has("changeText")) null else f.optString("changeText"))
                }
            },
            o.optString("signature"),
            question = opt("question"), answer = if (o.has("answer") && !o.isNull("answer")) o.optBoolean("answer") else null,
            yes = o.optString("yes"), no = o.optString("no"), kind = o.optString("kind"),
            year = o.optJSONObject("year")?.let { yearPage(it) },
        ).takeIf { opt("title") != null }
    }

    /** Yes or no on an evening letter's question: the new list and the journal row and day to save it to. */
    data class Answered(val inbox: String, val journalId: String, val day: String)

    fun answerQuestion(inbox: String?, id: String, yes: Boolean): Answered? {
        val o = call("messages.answerQuestion", JSONObject().put("inbox", inbox ?: "").put("id", id).put("answer", yes)
            .put("now", nowSec())) ?: return null
        if (!o.has("journalId")) return null
        return Answered(o.optString("inbox"), o.optString("journalId"), o.optString("day"))
    }

    /** The unread letter to open by itself now ("popup" mode), marked so it opens only once; null when none. */
    fun popupLetter(inbox: String?, mode: String): Pair<String, String>? {
        val o = call("messages.popupLetter", JSONObject().put("inbox", inbox ?: "").put("mode", mode).put("now", nowSec()))
            ?: return null
        val id = if (o.isNull("id") || !o.has("id")) return null else o.optString("id")
        return o.optString("inbox") to id
    }

    /** Today's morning letter, which the morning talk card carries since it no longer opens by itself. */
    fun morningLetter(inbox: String?): String? {
        val o = call("messages.morningLetter", JSONObject().put("inbox", inbox ?: "")) ?: return null
        return if (o.isNull("id") || !o.has("id")) null else o.optString("id")
    }

    /** Where a tapped notification leads (`NotificationRoute.Page`), a tip's own place, and whether the message it
     *  announced still stands in the list and came from the coach. */
    data class Route(val page: String, val helpTarget: String?, val inList: Boolean, val coach: Boolean)

    fun route(inbox: String?, tap: com.noop.notif.NotificationOpen.Tap, letterMode: String): Route? {
        val a = JSONObject().put("inbox", inbox ?: "").put("letters", letterMode)
        tap.kind?.let { a.put("kind", it) }
        tap.messageId?.let { a.put("id", it) }
        tap.voice?.let { a.put("voice", it) }
        tap.identifier?.let { a.put("identifier", it) }
        val o = call("messages.route", a) ?: return null
        return Route(o.optString("page"), if (o.isNull("helpTarget") || !o.has("helpTarget")) null else o.optString("helpTarget"),
                     o.optBoolean("inList"), o.optBoolean("coach"))
    }

    /** Stores the coach's own words for a letter (`AppMessage.letter`). */
    fun setLetterText(inbox: String?, id: String, text: String): String? =
        mark("messages.setLetter", inbox) { put("id", id); put("text", text) }

    /** How letters reach the wearer (`CoachLetterMode`): "popup", "inbox" or "off"; same key as the iPhone. */
    const val LETTER_MODE_KEY = "messages.letters.mode"

    /** How letters arrive (`popup`, `inbox`, `off`), where the picker on the messages page stores it. */
    fun letterMode(context: android.content.Context): String =
        com.noop.ui.NoopPrefs.of(context).getString(LETTER_MODE_KEY, "popup") ?: "popup"

    /** The page's topics (`AppMessageTopics.all`), each with a switch for its notifications. */
    val topics = listOf("strap", "sleep", "body", "activity", "goals", "data", "coach")

    /** The key a topic's switch is kept under, the same on both phones (`AppMessageTopics.offKey`). */
    fun topicOffKey(topic: String) = "messages.topicOff.$topic"
}
