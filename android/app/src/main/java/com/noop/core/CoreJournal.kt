package com.noop.core

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

/**
 * Fork (DX23876), journal plan 2026-12-07: the journal from the shared core (`CoreJournal.swift` over `JournalBook`,
 * `JournalInsights`, `JournalCleanup`). This only turns the JSON into Kotlin values and back; every rule (the page,
 * prefills, effects, tidy-up, the morning sheet) is the core's, so a row answered here reads exactly as on the
 * iPhone. Blocking; call off the main thread.
 */
object CoreJournal {
    /** The felt sleep scale (`LivelyMoments.sleepScale`), which the morning sheet asks as "How did you sleep?". */
    const val SLEEP_SCALE = "sleep_quality_felt"
    data class Step(val value: Int, val emoji: String, val word: String)
    data class Preset(val id: String, val amount: Double, val name: String)
    data class Entry(
        val id: String, val custom: Boolean, val category: String, val categoryName: String, val kind: String,
        val captures: List<String>, val unit: String?, val unitName: String?, val presets: List<Preset>,
        val section: String, val askWhen: String, val symbol: String, val name: String, val isFeeling: Boolean,
        val steps: List<Step>, val active: Boolean, val archived: Boolean, val coachPrivate: Boolean,
        val autoMissingIsNo: Boolean, val autoSources: List<String>, val derived: Boolean, val sortIndex: Int,
        val mergedInto: String? = null,
        /** The step its amount is compared in, written with its unit ("200 mg", "10 min"), from the core. */
        val effectStep: String? = null,
        /** The unit for exactly one ("drink" beside "drinks"), from the core. */
        val unitNameOne: String? = null,
    ) {
        /** The unit word for [count]: the one form for exactly one. Twin of the Swift `Entry.unitName(count:)`. */
        fun unitName(count: Double): String? = if (count == 1.0) unitNameOne ?: unitName else unitName
        val mostlySame get() = section == "mostlySame"
    }
    data class Row(
        val id: String, val state: String, val answer: Boolean?, val amount: Double?, val unit: String?,
        val minuteOfDay: Int?, val durationMinutes: Double?, val scale: Int?, val count: Int, val basis: String?,
        val sources: List<String>, val askStillTrue: Boolean,
    )
    data class Group(val category: String, val name: String, val rows: List<Row>)
    data class Page(
        val day: String, val canEdit: Boolean, val dayCheck: List<Row>, val groups: List<Group>,
        val mostlySame: List<Row>, val answered: Int, val asked: Int, val entries: List<Entry>,
    ) {
        val byId: Map<String, Entry> by lazy { entries.associateBy { it.id } }
    }
    data class StackItem(val behaviourId: String, val amount: Double?, val unit: String?)
    data class Stack(val id: String, val name: String, val items: List<StackItem>, val sortIndex: Int, val updatedTs: Long)
    data class Hint(val kind: String, val behaviourId: String?, val count: Int?)
    data class Unsorted(val wording: String, val answers: Int, val lastDay: String)
    /** One intake of a day (a magnesium in the morning and another at night are two). */
    data class Intake(val id: String, val behaviourId: String, val amount: Double?, val unit: String?,
                      val minuteOfDay: Int?, val durationMinutes: Double?, val editable: Boolean)
    /** One wording an entry was asked as: who sorted it there, how often it was answered. */
    data class AskedAs(val wording: String, val origin: String, val answers: Int, val lastDay: String, val mergedFrom: String?)
    /** An entry worth adding (`JournalSuggestions.Suggestion`): from the coach with its sentence, or computed. */
    data class AddSuggestion(val behaviourId: String, val swapFor: String?, val reason: String?, val byCoach: Boolean) {
        fun json(): JSONObject = JSONObject().put("behaviourId", behaviourId).put("swapFor", swapFor ?: JSONObject.NULL)
            .put("reason", reason ?: JSONObject.NULL).put("byCoach", byCoach)
        companion object {
            fun from(o: JSONObject) = AddSuggestion(o.optString("behaviourId"),
                o.optString("swapFor").takeIf { !o.isNull("swapFor") && it.isNotEmpty() },
                o.optString("reason").takeIf { !o.isNull("reason") && it.isNotEmpty() }, o.optBoolean("byCoach"))
        }
    }
    data class Effect(
        val behaviourId: String, val outcome: String, val kind: String, val window: String, val lag: Int,
        val nWith: Int, val nWithout: Int, val delta: Double?, val adjustedDelta: Double?, val cohensD: Double?,
        val stage: String, val shown: Boolean, val meanWith: Double? = null, val meanWithout: Double? = null,
    ) {
        /** The figure a card shows: the adjusted difference when there is one (`JournalInsights.shownDelta`). */
        val shownDelta get() = adjustedDelta ?: delta
    }
    data class Cards(val helps: List<Effect>, val holdsBack: List<Effect>)
    data class Progress(val behaviourId: String, val nextStage: String, val daysNeeded: Int, val side: String)
    data class WeekTotal(val behaviourId: String, val days: Int, val amount: Double?, val unit: String?)
    data class Week(val from: String, val to: String, val daysAnswered: Int, val totals: List<WeekTotal>, val highlight: Effect?)
    data class Day(val day: String, val answer: Boolean?, val amount: Double?, val scale: Int?)
    data class OwnEntry(val name: String, val category: String, val captures: List<String>, val unit: String?,
                        val section: String, val askWhen: String)
    data class Suggestion(val wording: String, val action: String, val behaviourId: String?, val qualifier: String?,
                          val own: OwnEntry?, val raw: JSONObject)
    data class Dose(
        val behavior: String, val outcome: String, val perUnit: Double, val userSlope: Double?, val priorSlope: Double,
        val weight: Double, val nUser: Int, val priorDominated: Boolean, val contradictsPrior: Boolean,
        val confidence: String, val curve: List<Pair<Int, Double>>,
    )

    // MARK: - Plumbing

    private fun raw(op: String, args: JSONObject): String? {
        if (!SwiftCore.available) return null
        val text = SwiftCore.call(op, args.toString()) ?: return null
        return text.takeIf { it != "null" }
    }
    private fun obj(op: String, args: JSONObject): JSONObject? =
        raw(op, args)?.let { runCatching { JSONObject(it) }.getOrNull() }?.takeIf { !it.has("error") }
    private fun arr(op: String, args: JSONObject): JSONArray? =
        raw(op, args)?.let { runCatching { JSONArray(it) }.getOrNull() }
    private fun ok(op: String, args: JSONObject): Boolean = obj(op, args)?.optBoolean("ok") == true

    private fun JSONObject.text(key: String): String? = if (isNull(key) || !has(key)) null else optString(key)
    private fun JSONObject.number(key: String): Double? = if (isNull(key) || !has(key)) null else optDouble(key).takeIf { !it.isNaN() }
    private fun JSONObject.int(key: String): Int? = if (isNull(key) || !has(key)) null else optInt(key)
    private fun JSONObject.flag(key: String): Boolean? = if (isNull(key) || !has(key)) null else optBoolean(key)
    private fun JSONArray?.objects(): List<JSONObject> = if (this == null) emptyList() else (0 until length()).mapNotNull { optJSONObject(it) }
    private fun JSONArray?.strings(): List<String> = if (this == null) emptyList() else (0 until length()).map { optString(it) }

    /** The base every call carries: the app's language and today's journal day (after midnight before sleep is
     *  still the evening, as on the iPhone). */
    fun base(context: Context, day: String? = null): JSONObject = JSONObject()
        .put("lang", CoreShadow.languageTag(context))
        .put("today", com.noop.ui.journalToday())
        .apply { if (day != null) put("day", day) }

    private fun entry(o: JSONObject) = Entry(
        o.optString("id"), o.optBoolean("custom"), o.optString("category"), o.optString("categoryName"), o.optString("kind"),
        o.optJSONArray("captures").strings(), o.text("unit"), o.text("unitName"),
        o.optJSONArray("presets").objects().map { Preset(it.optString("id"), it.optDouble("amount"), it.optString("name")) },
        o.optString("section"), o.optString("askWhen"), o.optString("symbol"), o.optString("name"), o.optBoolean("isFeeling"),
        o.optJSONArray("steps").objects().map { Step(it.optInt("value"), it.optString("emoji"), it.optString("word")) },
        o.optBoolean("active"), o.optBoolean("archived"), o.optBoolean("coachPrivate"), o.optBoolean("autoMissingIsNo"),
        o.optJSONArray("autoSources").strings(), o.optBoolean("derived"), o.optInt("sortIndex"), o.text("mergedInto"),
        o.text("effectStep"), o.text("unitNameOne"),
    )
    private fun row(o: JSONObject) = Row(
        o.optString("id"), o.optString("state"), o.flag("answer"), o.number("amount"), o.text("unit"), o.int("minuteOfDay"),
        o.number("durationMinutes"), o.int("scale"), o.optInt("count"), o.text("basis"), o.optJSONArray("sources").strings(),
        o.optBoolean("askStillTrue"),
    )
    private fun effect(o: JSONObject) = Effect(
        o.optString("behaviourId"), o.optString("outcome"), o.optString("kind"), o.optString("window"), o.optInt("lag"),
        o.optInt("nWith"), o.optInt("nWithout"), o.number("delta"), o.number("adjustedDelta"), o.number("cohensD"),
        o.optString("stage"), o.optBoolean("shown"), o.number("meanWith"), o.number("meanWithout"),
    )
    private fun own(o: JSONObject) = OwnEntry(o.optString("name"), o.optString("category"), o.optJSONArray("captures").strings(),
        o.text("unit"), o.optString("section"), o.optString("askWhen"))
    private fun ownJson(e: OwnEntry) = JSONObject().put("name", e.name).put("category", e.category)
        .put("captures", JSONArray(e.captures)).put("unit", e.unit ?: JSONObject.NULL).put("section", e.section)
        .put("askWhen", e.askWhen)

    // MARK: - Reads

    fun page(context: Context, day: String): Page? = obj("journal.page", base(context, day))?.let { o ->
        Page(o.optString("day"), o.optBoolean("canEdit"), o.optJSONArray("dayCheck").objects().map(::row),
            o.optJSONArray("groups").objects().map { g -> Group(g.optString("category"), g.optString("name"), g.optJSONArray("rows").objects().map(::row)) },
            o.optJSONArray("mostlySame").objects().map(::row), o.optInt("answered"), o.optInt("asked"),
            o.optJSONArray("entries").objects().map(::entry)).also { p -> names = p.entries.associate { it.id to it.name } }
    }

    fun entries(context: Context): List<Entry> =
        arr("journal.entries", base(context)).objects().map(::entry).also { list -> names = list.associate { it.id to it.name } }

    /** The entries' names from the last read, for a label drawn where a blocking read cannot run (a goal's name). */
    @Volatile var names: Map<String, String> = emptyMap()
        private set

    /** A stored key or an old question text as (key, name): the entry it means today, named in the app's language. */
    fun label(context: Context, stored: String): Pair<String, String>? =
        stored.takeIf { it.isNotEmpty() }?.let { obj("journal.label", base(context).put("stored", it)) }
            ?.let { it.optString("key") to it.optString("name") }

    /** Every category as (id, name) in the journal's order. */
    fun categories(context: Context): List<Pair<String, String>> =
        arr("journal.categories", base(context)).objects().map { it.optString("id") to it.optString("name") }

    fun stacks(context: Context): List<Stack> = arr("journal.stacks", base(context)).objects().map { o ->
        Stack(o.optString("id"), o.optString("name"),
            o.optJSONArray("items").objects().map { StackItem(it.optString("behaviourId"), it.number("amount"), it.text("unit")) },
            o.optInt("sortIndex"), o.optLong("updatedTs"))
    }

    fun hints(context: Context, day: String): List<Hint> = arr("journal.hints", base(context, day)).objects().map {
        Hint(it.optString("kind"), it.text("behaviourId"), it.int("count"))
    }

    fun unsorted(context: Context): List<Unsorted> = arr("journal.unsorted", base(context)).objects().map {
        Unsorted(it.optString("wording"), it.optInt("answers"), it.optString("lastDay"))
    }

    /** The stored comparisons: the last 90 days, or all days when those hold nothing to show (as on the iPhone). */
    fun effects(context: Context): List<Effect> {
        val recent = arr("journal.effects", base(context).put("window", "90")).objects().map(::effect)
        return if (recent.any { it.shown }) recent else arr("journal.effects", base(context).put("window", "all")).objects().map(::effect)
    }

    fun cards(context: Context, feelings: Boolean, window: String): Cards? =
        obj("journal.cards", base(context).put("feelings", feelings).put("window", window))?.let { o ->
            Cards(o.optJSONArray("helps").objects().map(::effect), o.optJSONArray("holdsBack").objects().map(::effect))
        }

    fun progress(context: Context): List<Progress> = arr("journal.progress", base(context)).objects().map {
        Progress(it.optString("behaviourId"), it.optString("nextStage"), it.optInt("daysNeeded"), it.optString("side"))
    }

    fun week(context: Context): Week? = obj("journal.week", base(context))?.let { o ->
        Week(o.optString("from"), o.optString("to"), o.optInt("daysAnswered"),
            o.optJSONArray("totals").objects().map { WeekTotal(it.optString("behaviourId"), it.optInt("days"), it.number("amount"), it.text("unit")) },
            o.optJSONObject("highlight")?.let(::effect))
    }

    /** The day's intakes by entry id. */
    fun intakes(context: Context, day: String): Map<String, List<Intake>> {
        val o = obj("journal.intakes", base(context, day)) ?: return emptyMap()
        return o.keys().asSequence().associateWith { key ->
            o.optJSONArray(key).objects().map {
                Intake(it.optString("id"), it.optString("behaviourId"), it.number("amount"), it.text("unit"),
                    it.int("minuteOfDay"), it.number("durationMinutes"), it.optBoolean("editable", true))
            }
        }
    }

    /** Every entry's wordings, by entry id (after merges), most answered first. */
    fun askedAs(context: Context): Map<String, List<AskedAs>> {
        val o = obj("journal.askedAs", base(context)) ?: return emptyMap()
        return o.keys().asSequence().associateWith { key ->
            o.optJSONArray(key).objects().map {
                AskedAs(it.optString("wording"), it.optString("origin"), it.optInt("answers"), it.optString("lastDay"),
                    it.text("mergedFrom"))
            }
        }
    }

    /** The asked entries that tell least, first (the "over 15 questions" hint's list). */
    fun leastDifference(context: Context, day: String): List<String> = arr("journal.leastDifference", base(context, day)).strings()

    /** The entries the larger catalogue added, for "New in the catalogue". */
    fun newInCatalogue(context: Context): List<String> = arr("journal.newInCatalogue", base(context)).strings()

    fun history(context: Context, id: String): List<Day> = arr("journal.history", base(context).put("id", id)).objects().map {
        Day(it.optString("day"), it.flag("answer"), it.number("amount"), it.int("scale"))
    }

    /** Whether the morning sheet opens now; [shownOn] is the day it last opened. */
    fun morningDue(context: Context, shownOn: String?, hour: Int): Boolean =
        obj("journal.morningDue", base(context).put("hour", hour).apply { if (shownOn != null) put("shownOn", shownOn) })
            ?.optBoolean("due") == true

    /** How the wearer slept in the night that ended on [wakeDay] (1 poorly, 2 okay, 3 rested), wherever they said it. */
    fun sleepRating(context: Context, wakeDay: String): Int? =
        obj("journal.sleepRating", base(context, wakeDay))?.int("rating")

    /** Stores it, or takes it back with null. False when it was not stored. */
    fun saveSleepRating(context: Context, wakeDay: String, rating: Int?): Boolean =
        ok("journal.sleepRatingSave", base(context, wakeDay).apply { if (rating != null) put("rating", rating) })

    /** One answer per behaviour and day as `JournalEntry`-shaped rows keyed by behaviour id (for the experiment). */
    fun answers(context: Context, from: String, to: String): List<Triple<String, String, Boolean>> =
        arr("journal.answers", base(context).put("from", from).put("to", to)).objects().map {
            Triple(it.optString("day"), it.optString("question"), it.optBoolean("answeredYes"))
        }

    fun coachLines(context: Context, includePrivate: Boolean, limit: Int): List<String> =
        arr("journal.coachLines", base(context).put("includePrivate", includePrivate).put("limit", limit)).strings()

    fun dose(context: Context): List<Dose> = arr("journal.dose", base(context)).objects().map { o ->
        val curve = o.optJSONArray("curve")
        Dose(o.optString("behavior"), o.optString("outcome"), o.optDouble("perUnit"), o.number("userSlope"),
            o.optDouble("priorSlope"), o.optDouble("weight"), o.optInt("nUser"), o.optBoolean("priorDominated"),
            o.optBoolean("contradictsPrior"), o.optString("confidence"),
            if (curve == null) emptyList() else (0 until curve.length()).mapNotNull { i ->
                curve.optJSONArray(i)?.let { it.optDouble(0).toInt() to it.optDouble(1) }
            })
    }

    /** The days in a range on which the wearer answered anything in the journal by hand (Today's strip). Null when
     *  the core cannot be read, so the strip shows nothing rather than an empty week. With [filledIn] a single thing
     *  logged in passing (a coffee, a medication on the widget) does not count: that is no filled-in journal. */
    fun loggedDays(context: Context, from: String, to: String, filledIn: Boolean = false): Set<String>? {
        val events = arr("journal.events", base(context).put("from", from).put("to", to)) ?: return null
        return events.objects().filter {
            it.optString("source") == "manual" && !(filledIn && it.optString("behaviourId") != CoreQuickLog.MOOD &&
                (it.optString("externalId").startsWith(CAFFEINE_LOG_PREFIX) || it.optString("externalId").startsWith(QUICK_LOG_PREFIX)))
        }.map { it.optString("day") }.toSet()
    }

    // MARK: - Intakes logged outside the journal page (the caffeine card)

    /** Mirrors an intake logged on the caffeine card into the journal under a stable key, so caffeine counts once
     *  wherever it was logged and removing it there removes it here (`JournalBook.logIntake`). */
    fun logIntake(context: Context, key: String, id: String, atEpochSec: Long, amount: Double?, unit: String?): Boolean =
        ok("journal.logIntake", base(context).put("key", key).put("id", id).put("at", atEpochSec).apply {
            amount?.let { put("amount", it) }; unit?.let { put("unit", it) }
        })

    fun removeIntakes(context: Context, keys: List<String>): Boolean =
        keys.isEmpty() || ok("journal.removeIntakes", base(context).put("keys", JSONArray(keys)))

    /** One caffeine intake entered on the journal page: the event id, when, and how much. */
    data class JournalIntake(val eventId: String, val atEpochSec: Long, val mg: Double?)

    /** The journal's caffeine intakes since a time that the caffeine card does not already hold: timed, by the
     *  wearer, and not the mirror of an intake logged on the card (`CaffeineLogStore.journalOnly` on iOS). */
    fun caffeineIntakes(context: Context, sinceEpochSec: Long): List<JournalIntake> {
        val zone = java.time.ZoneId.systemDefault()
        val from = java.time.Instant.ofEpochSecond(sinceEpochSec).atZone(zone).toLocalDate().minusDays(1).toString()
        val to = java.time.LocalDate.now(zone).plusDays(1).toString()
        return arr("journal.events", base(context).put("from", from).put("to", to).put("id", "caffeine")).objects()
            .mapNotNull { o ->
                val ts = if (o.isNull("ts")) return@mapNotNull null else o.optLong("ts")
                val yes = when (val a = o.opt("answer")) { is Boolean -> a; is Number -> a.toInt() != 0; else -> false }
                if (!yes || o.optString("source") != "manual" || ts < sinceEpochSec) return@mapNotNull null
                if (o.optString("externalId").startsWith(CAFFEINE_LOG_PREFIX)) return@mapNotNull null
                JournalIntake(o.optString("id"), ts, o.number("amount"))
            }
    }

    /** The key prefix of an intake mirrored from the caffeine card, as on iOS. */
    const val CAFFEINE_LOG_PREFIX = "caffeine-log:"
    /** The key prefix of an entry logged with one tap (`QuickLog.log`). */
    private const val QUICK_LOG_PREFIX = "quick:"

    /**
     * Moves the old journal catalogue and the hand-logged caffeine intakes into the core once
     * (`JournalAdoption.run`, guarded by its own cursor, so calling it again changes nothing). The originals stay.
     */
    fun adoptLegacy(context: Context): Boolean {
        if (!SwiftCore.available) return false
        val catalog = JSONArray()
        for (item in runCatching { com.noop.ui.loadJournalCatalogItems(context) }.getOrDefault(emptyList())) {
            catalog.put(JSONObject().put("canonical", item.canonical)
                .put("displayName", item.displayName ?: JSONObject.NULL)
                .put("isNumeric", item.kind.isNumeric)
                .put("numericUnit", item.kind.unitLabel ?: JSONObject.NULL)
                .put("group", item.group.name.lowercase(java.util.Locale.ROOT))
                .put("hidden", item.hidden).put("custom", item.custom).put("aliases", JSONArray()))
        }
        val caffeine = JSONArray()
        for (i in runCatching { com.noop.ui.loadCaffeineIntakes(context) }.getOrDefault(emptyList())) {
            caffeine.put(JSONObject().put("id", i.id).put("at", i.atEpochSec).put("mg", i.mg ?: JSONObject.NULL)
                .put("externalId", JSONObject.NULL))
        }
        return obj("journal.adopt", base(context).put("catalog", catalog).put("caffeine", caffeine))?.has("error") == false
    }

    // MARK: - Writes

    fun answer(context: Context, day: String, id: String, yes: Boolean, amount: Double? = null, unit: String? = null,
               minute: Int? = null, duration: Double? = null, scale: Int? = null, origin: String = "new"): Boolean =
        ok("journal.answer", base(context, day).put("id", id).put("answer", yes).put("origin", origin).apply {
            amount?.let { put("amount", it) }; unit?.let { put("unit", it) }; minute?.let { put("minute", it) }
            duration?.let { put("duration", it) }; scale?.let { put("scale", it) }
        })

    fun addIntake(context: Context, day: String, id: String, amount: Double?, unit: String?, minute: Int?,
                  duration: Double? = null): Boolean =
        ok("journal.add", base(context, day).put("id", id).apply {
            amount?.let { put("amount", it) }; unit?.let { put("unit", it) }; minute?.let { put("minute", it) }
            duration?.let { put("duration", it) }
        })

    fun updateIntake(context: Context, id: String, amount: Double?, unit: String?, minute: Int?, duration: Double?): Boolean =
        ok("journal.updateIntake", base(context).put("id", id).apply {
            amount?.let { put("amount", it) }; unit?.let { put("unit", it) }; minute?.let { put("minute", it) }
            duration?.let { put("duration", it) }
        })

    fun removeIntake(context: Context, id: String): Boolean = ok("journal.removeIntake", base(context).put("id", id))

    /** Clears an answer of the day: every event of the wearer's for that entry. */
    fun clear(context: Context, day: String, id: String): Boolean {
        val events = arr("journal.events", base(context, day).put("from", day).put("to", day).put("id", id)).objects()
            .filter { it.optString("source") == "manual" }.map { it.optString("id") }
        return events.isEmpty() || ok("journal.remove", base(context, day).put("ids", JSONArray(events)))
    }

    fun confirmAll(context: Context, day: String) = obj("journal.confirmAll", base(context, day))
    fun restNo(context: Context, day: String) = obj("journal.restNo", base(context, day))

    fun setting(context: Context, id: String, fill: JSONObject.() -> Unit): Boolean =
        ok("journal.setting", base(context).put("id", id).apply(fill))

    fun create(context: Context, own: OwnEntry): String? = obj("journal.create", base(context).put("own", ownJson(own)))?.text("id")

    fun saveStack(context: Context, stack: Stack): Boolean = ok("journal.stackSave", base(context).put("stack", JSONObject()
        .put("id", stack.id).put("name", stack.name).put("sortIndex", stack.sortIndex).put("updatedTs", stack.updatedTs)
        .put("items", JSONArray(stack.items.map {
            JSONObject().put("behaviourId", it.behaviourId).put("amount", it.amount ?: JSONObject.NULL).put("unit", it.unit ?: JSONObject.NULL)
        }))))

    fun deleteStack(context: Context, id: String) = ok("journal.stackDelete", base(context).put("id", id))

    fun applyStack(context: Context, id: String, day: String, minute: Int?) =
        ok("journal.stackApply", base(context, day).put("id", id).apply { minute?.let { put("minute", it) } })

    fun decide(context: Context, wording: String, behaviourId: String?, qualifier: String? = null) =
        ok("journal.decide", base(context).put("wording", wording).apply {
            behaviourId?.let { put("behaviourId", it) }; qualifier?.let { put("qualifier", it) }
        })

    /** The tidy-up's batch: several wordings left out (no [behaviourId]) or put under one entry. */
    fun decideMany(context: Context, wordings: List<String>, behaviourId: String?, qualifier: String? = null) =
        ok("journal.decideMany", base(context).put("wordings", JSONArray(wordings)).apply {
            behaviourId?.let { put("behaviourId", it) }; qualifier?.let { put("qualifier", it) }
        })

    /** One new own entry for several wordings at once; their answers count there. */
    fun createFrom(context: Context, own: OwnEntry, wordings: List<String>): String? =
        obj("journal.createFrom", base(context).put("own", ownJson(own)).put("wordings", JSONArray(wordings)))?.text("id")

    /** Sends a wording back to Tidy up; its answers stay stored. */
    fun release(context: Context, wording: String) = ok("journal.release", base(context).put("wording", wording))

    /** [id] is archived and counts as [into]; [split] undoes it. */
    fun merge(context: Context, id: String, into: String) = ok("journal.merge", base(context).put("id", id).put("into", into))
    fun split(context: Context, id: String) = ok("journal.split", base(context).put("id", id))

    fun catalogueSeen(context: Context) = ok("journal.catalogueSeen", base(context))

    // MARK: - Add suggestions

    fun suggestDue(context: Context): Boolean = obj("journal.suggestDue", base(context))?.optBoolean("due") == true
    fun suggestComputed(context: Context): List<AddSuggestion> =
        arr("journal.suggestComputed", base(context)).objects().map(AddSuggestion::from)
    fun suggestMarkSet(context: Context) = ok("journal.suggestMarkSet", base(context))
    fun suggestAccept(context: Context, s: AddSuggestion) = ok("journal.suggestAccept", base(context).put("suggestion", s.json()))
    fun suggestDecline(context: Context, id: String) = ok("journal.suggestDecline", base(context).put("id", id))

    /** This week's suggestions from the coach's cheap model; null when there was no reply (nothing is stored then). */
    suspend fun coachSuggest(context: Context): List<AddSuggestion>? {
        if (!coachReady(context)) return null
        return obj("coach.journalSuggest", base(context))?.optJSONArray("suggestions").objects().map(AddSuggestion::from)
    }

    // MARK: - Coach (the shared coach makes the call: `journalCleanupSuggestions`, `journalAssistantEntry`)

    /** Whether the tidy-up and the assistant can ask the coach: on and configured, as on the iPhone. */
    suspend fun coachReady(context: Context): Boolean =
        SwiftCore.available && com.noop.ui.NoopPrefs.coachEnabled(context) && CoreCoach.configureFromStores(context)

    /** The coach's proposals for the unknown wordings; null when there was no usable answer. One model call. */
    suspend fun coachCleanup(context: Context, wordings: List<String>): List<Suggestion>? {
        if (!coachReady(context)) return null
        return obj("coach.journalCleanup", JSONObject().put("wordings", JSONArray(wordings)))
            ?.optJSONArray("suggestions").objects().map {
                Suggestion(it.optString("wording"), it.optString("action"), it.text("behaviourId"), it.text("qualifier"),
                    it.optJSONObject("own")?.let(::own), it)
            }.takeIf { it.isNotEmpty() }
    }

    fun cleanupApply(context: Context, suggestions: List<Suggestion>): Boolean =
        obj("journal.cleanupApply", base(context).put("suggestions", JSONArray(suggestions.map { it.raw }))) != null

    /** The entry one sentence describes: an own entry to check, or the catalogue entry it already is. */
    suspend fun coachAssistant(context: Context, sentence: String): Pair<OwnEntry?, String?>? {
        if (!coachReady(context)) return null
        return obj("coach.journalAssistant", JSONObject().put("sentence", sentence))?.let { o ->
            o.optJSONObject("own")?.let(::own) to o.text("catalogue")
        }
    }
}
