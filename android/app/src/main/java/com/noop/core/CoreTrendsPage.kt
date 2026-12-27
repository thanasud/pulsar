package com.noop.core

import org.json.JSONArray
import org.json.JSONObject

/**
 * The Trends page for one range from the shared core (`trends.page`, the Swift `TrendsPageModel` the iPhone and the Mac
 * draw): every figure, sentence and spoken line, read in one pass and worded there. Kotlin only draws it. Blocking; call
 * off the main thread. Analysis migration required: no.
 */
object CoreTrendsPage {
    /** A measure's page: its catalogue key and source. */
    data class Link(val key: String, val source: String)
    /** One point of the chart (a day, a week or a month); a score is null where nothing is stored. */
    data class Point(val day: String, val charge: Double?, val effort: Double?, val rest: Double?, val `when`: String, val read: String)
    data class Tick(val index: Int, val label: String)
    data class Marker(val index: Int, val endIndex: Int, val label: String, val named: Boolean)
    data class Average(val link: Link, val name: String, val value: String, val change: String?, val basis: String)
    data class Week(val gap: Double, val zone: String, val read: String)
    data class Zone(val zone: String, val label: String, val count: Int)
    data class Change(val link: Link, val title: String, val now: String, val sentence: String, val history: List<Double?>,
                      val reference: Double, val spoken: String)
    data class Measure(val link: Link, val title: String, val before: String?, val now: String, val basis: String)
    data class Slow(val link: Link, val title: String, val value: String, val `when`: String, val sentence: String,
                    val months: List<Double?>, val spoken: String)
    data class Bar(val label: String, val value: Double?, val text: String, val marked: Boolean)
    data class Weekdays(val name: String, val sentence: String, val days: List<Bar>, val spoken: String)

    /** The headings and labels around the figures, in the app's language, so composing the page never asks the core. */
    data class Words(val overTime: String, val balance: String, val dayBefore: String, val balanceWaits: String,
                     val weeks: String, val whatChanged: String, val allMeasures: String, val expanded: String, val collapsed: String,
                     val longTerm: String, val patterns: String, val byWeekday: String, val changed: List<String?>)

    data class Page(
        val headline: String, val headlineNote: String, val range: String,
        val points: List<Point>, val ticks: List<Tick>, val markers: List<Marker>, val averaging: String?, val scaleNote: String?,
        val averages: List<Average>, val chartTitle: String, val chartSpoken: String,
        val importIndex: Int?, val importDay: String?,
        val nextMorning: String, val nextMorningBasis: String?, val offersDayBefore: Boolean,
        val balance: List<Week>, val zones: List<Zone>, val balanceNote: String, val balanceBand: Double, val balanceSpoken: String,
        val changes: List<Change>, val noChange: String?, val measures: List<Measure>,
        val slow: List<Slow>, val hrvNights: List<Pair<String, Double>>, val weekdays: List<Weekdays>, val words: Words,
    )

    /** What the page depends on besides the stored data. [span] is null for all history. */
    data class Question(val span: Int?, val today: String, val dayBefore: Boolean, val firstWeekday: Int, val imperial: Boolean,
                        val fahrenheit: Boolean, val effortScale: String)

    /** Null when the core is not in this build or could not answer. */
    fun read(q: Question): Page? {
        val args = JSONObject().put("today", q.today).put("dayBefore", q.dayBefore).put("firstWeekday", q.firstWeekday)
            .put("imperial", q.imperial).put("fahrenheit", q.fahrenheit).put("effortScale", q.effortScale)
        if (q.span != null) args.put("span", q.span)
        val o = CoreMath.call("trends.page", args) ?: return null
        return runCatching { parse(o, ::words) }.getOrNull()
    }

    private fun words(averages: List<Average>, weeks: Int) = Words(
        overTime = StudioText.t("Over time"), balance = StudioText.t("Balance"),
        dayBefore = StudioText.t("Show Effort from the day before"),
        balanceWaits = StudioText.t("Once 28 days have a Charge, your weekly balance shows here."),
        weeks = if (weeks == 1) StudioText.t("1 week") else StudioText.t("%lld weeks", weeks),
        whatChanged = StudioText.t("What changed"), allMeasures = StudioText.t("All measures"),
        expanded = StudioText.t("Expanded"), collapsed = StudioText.t("Collapsed"),
        longTerm = StudioText.t("Long-term"), patterns = StudioText.t("Patterns"), byWeekday = StudioText.t("Average by weekday"),
        changed = averages.map { a -> a.change?.let { StudioText.t("Change: %@", it) } },
    )

    internal fun parse(o: JSONObject, words: (List<Average>, Int) -> Words): Page? {
        if (o.has("error")) return null
        val averages = o.optJSONArray("averages").jsonObjects().map {
            Average(it.link(), it.getString("name"), it.getString("value"), it.text("change"), it.getString("basis"))
        }
        val balance = o.optJSONArray("balance").jsonObjects().map { Week(it.getDouble("gap"), it.getString("zone"), it.getString("read")) }
        return Page(
            headline = o.getString("headline"), headlineNote = o.optString("headlineNote"), range = o.getString("range"),
            points = o.optJSONArray("points").jsonObjects().map {
                Point(it.getString("day"), it.number("charge"), it.number("effort"), it.number("rest"), it.getString("when"), it.getString("read"))
            },
            ticks = o.optJSONArray("ticks").jsonObjects().map { Tick(it.getInt("index"), it.getString("label")) },
            markers = o.optJSONArray("markers").jsonObjects().map {
                Marker(it.getInt("index"), it.getInt("endIndex"), it.getString("label"), it.getBoolean("named"))
            },
            averaging = o.text("averaging"), scaleNote = o.text("scaleNote"), averages = averages,
            chartTitle = o.getString("chartTitle"), chartSpoken = o.getString("chartSpoken"),
            importIndex = o.number("importIndex")?.toInt(), importDay = o.text("importDay"),
            nextMorning = o.getString("nextMorning"), nextMorningBasis = o.text("nextMorningBasis"),
            offersDayBefore = o.getBoolean("offersDayBefore"),
            balance = balance,
            zones = o.optJSONArray("zones").jsonObjects().map { Zone(it.getString("zone"), it.getString("label"), it.getInt("count")) },
            balanceNote = o.getString("balanceNote"), balanceBand = o.getDouble("balanceBand"), balanceSpoken = o.getString("balanceSpoken"),
            changes = o.optJSONArray("changes").jsonObjects().map {
                Change(it.link(), it.getString("title"), it.getString("now"), it.getString("sentence"),
                       it.optJSONArray("history").numbers(), it.getDouble("reference"), it.getString("spoken"))
            },
            noChange = o.text("noChange"),
            measures = o.optJSONArray("measures").jsonObjects().map {
                Measure(it.link(), it.getString("title"), it.text("before"), it.getString("now"), it.getString("basis"))
            },
            slow = o.optJSONArray("slow").jsonObjects().map {
                Slow(it.link(), it.getString("title"), it.getString("value"), it.getString("when"), it.getString("sentence"),
                     it.optJSONArray("months").numbers(), it.getString("spoken"))
            },
            hrvNights = o.optJSONArray("hrvNights").jsonObjects().map { it.getString("day") to it.getDouble("value") },
            weekdays = o.optJSONArray("weekdays").jsonObjects().map { w ->
                Weekdays(w.getString("name"), w.getString("sentence"), w.optJSONArray("days").jsonObjects().map {
                    Bar(it.getString("label"), it.number("value"), it.getString("text"), it.getBoolean("marked"))
                }, w.getString("spoken"))
            },
            words = words(averages, balance.size),
        )
    }

    private fun JSONObject.link() = getJSONObject("link").let { Link(it.getString("key"), it.getString("source")) }
    /** Swift leaves an absent value out of its answer or writes null; both read as none. */
    private fun JSONObject.text(key: String): String? = if (isNull(key)) null else getString(key)
    private fun JSONObject.number(key: String): Double? = if (isNull(key)) null else getDouble(key)
    private fun JSONArray?.numbers(): List<Double?> =
        if (this == null) emptyList() else (0 until length()).map { if (isNull(it)) null else getDouble(it) }
}
