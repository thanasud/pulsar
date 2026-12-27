package com.noop.core

import android.content.Context
import com.noop.ui.NoopPrefs
import org.json.JSONArray
import org.json.JSONObject

/**
 * Fork (DX23876), Training Load plan §9.7: the safety record (`TrainingSafety`) and the walking and running plans
 * (`LadderPlan`) through the core. Every change is made there (`safety.update`, `ladder.make`, `ladder.answer`,
 * `ladder.end`); this keeps only the stored strings, under the iPhone's keys, and parses what the screens show.
 * The words come from the core too (`training.texts`), so both apps say the same.
 */
object CoreTrainingFlagship {
    const val KEY_WALK_PLAN = "training.walkPlan"
    const val KEY_RUN_PLAN = "training.runPlan"

    data class Texts(val unwellTitle: String, val unwellPrompt: String, val doctorNoteTitle: String,
                     val doctorNoteBody: String, val clearWarnings: String, val signs: List<Pair<String, String>>,
                     val pregnancyTitle: String, val postpartumTitle: String, val pregnancyWarningSigns: String,
                     val pregnancyHolds: String, val clearanceNote: String, val postpartumClearance: String,
                     val professionalNoteTitle: String, val professionalNoteBody: String,
                     val pulseQuestionTitle: String, val pulseQuestionBody: String, val markDone: String,
                     val markPainful: String, val markSkipped: String, val undo: String, val painNote: String,
                     val startWalkPlan: String, val startRunPlan: String, val endPlan: String, val today: String,
                     val days: String, val startAt: String, val startPlan: String, val cancel: String, val save: String,
                     val healthAndSafety: String, val pregnancy: String, val notPregnant: String, val pregnant: String,
                     val afterBirth: String, val knownCondition: String, val knownConditionCaption: String,
                     val pulseCaption: String, val notAnswered: String, val yes: String, val no: String,
                     val tierBeginner: String, val tierLeisure: String, val walkPlanName: String, val runPlanName: String,
                     val yesterdayTitle: String = "", val sorenessQuestion: String = "", val modeTitle: String = "",
                     val modeCaption: String = "", val offerDetailed: String = "", val showDetailed: String = "",
                     val keepSimple: String = "", val efforts: List<Triple<String, String, Double>> = emptyList(),
                     val soreness: List<Pair<String, String>> = emptyList(), val modes: List<Pair<String, String>> = emptyList(),
                     val goEasyOn: String = "", val goEasyCaption: String = "", val oneWeek: String = "",
                     val twoWeeks: String = "", val untilRemoved: String = "", val remove: String = "",
                     val parts: List<Pair<String, String>> = emptyList(), val unwellFooter: String = "",
                     val more: More = More())

    /** The words of the redesigned Training block (design critique 2026-11-30), as `TrainingFlagshipText`. */
    data class More(val yourPlan: String = "", val yourBody: String = "", val walkPlanPitch: String = "",
                    val runPlanPitch: String = "", val walkPlanIntro: String = "", val runPlanIntro: String = "",
                    val planKind: String = "", val daysCaption: String = "", val otherAnswer: String = "",
                    val doneToday: String = "", val skippedToday: String = "", val noSessionThisWeek: String = "",
                    val comingDays: String = "", val howItGrowsTitle: String = "", val howItGrows: String = "",
                    val endPlanQuestion: String = "", val endPlanDetail: String = "", val unwellRowCaption: String = "",
                    val goEasyRowCaption: String = "", val bodyPart: String = "", val howLong: String = "",
                    val tierAmbitious: String = "", val raceDay: String = "", val raceDistanceTitle: String = "",
                    val weeklyMinutesNow: String = "", val raceIntro: String = "",
                    val distances: List<Pair<String, String>> = emptyList(),
                    val planSettings: String = "", val done: String = "")

    data class Day(val id: String, val day: String, val status: String, val text: String)
    data class Plan(val kind: String, val tier: String, val step: Int, val stepCount: Int, val name: String,
                    val stepText: String, val texts: List<String>, val days: List<Day>, val stageLine: String = "",
                    val race: Boolean = false, val raceLine: String? = null, val growsText: String = "",
                    val weekdays: List<Int> = emptyList(), val raw: String = "")

    /** The order the iPhone lists the warning signs in. */
    private val signOrder = listOf("chestPain", "dizziness", "palpitations", "breathlessness", "fainting", "swollenCalf")

    fun texts(): Texts? {
        if (!SwiftCore.available) return null
        val o = SwiftCore.call("training.texts", "{}")?.let { runCatching { JSONObject(it) }.getOrNull() } ?: return null
        val signs = o.optJSONObject("signs")
        fun s(k: String) = o.optString(k)
        return Texts(s("unwellTitle"), s("unwellPrompt"), s("doctorNoteTitle"), s("doctorNoteBody"), s("clearWarnings"),
                     signOrder.mapNotNull { k -> signs?.optString(k)?.takeIf { it.isNotEmpty() }?.let { k to it } },
                     s("pregnancyTitle"), s("postpartumTitle"), s("pregnancyWarningSigns"), s("pregnancyHolds"),
                     s("clearanceNote"), s("postpartumClearance"), s("professionalNoteTitle"), s("professionalNoteBody"),
                     s("pulseQuestionTitle"), s("pulseQuestionBody"), s("markDone"), s("markPainful"), s("markSkipped"),
                     s("undo"), s("painNote"), s("startWalkPlan"), s("startRunPlan"), s("endPlan"), s("today"),
                     s("days"), s("startAt"), s("startPlan"), s("cancel"), s("save"), s("healthAndSafety"), s("pregnancy"),
                     s("notPregnant"), s("pregnant"), s("afterBirth"), s("knownCondition"), s("knownConditionCaption"),
                     s("pulseCaption"), s("notAnswered"), s("yes"), s("no"), s("tierBeginner"), s("tierLeisure"),
                     s("walkPlanName"), s("runPlanName"), s("yesterdayTitle"), s("sorenessQuestion"), s("modeTitle"),
                     s("modeCaption"), s("offerDetailed"), s("showDetailed"), s("keepSimple"),
                     listOf("easy", "moderate", "hard").mapNotNull { k ->
                         o.optJSONObject("efforts")?.optString(k)?.takeIf { it.isNotEmpty() }?.let { label ->
                             Triple(k, label, o.optJSONObject("effortRpe")?.optDouble(k) ?: 5.0)
                         }
                     },
                     listOf("none", "some", "alot").mapNotNull { k -> o.optJSONObject("soreness")?.optString(k)?.takeIf { it.isNotEmpty() }?.let { k to it } },
                     listOf("simple", "detailed").mapNotNull { k -> o.optJSONObject("modes")?.optString(k)?.takeIf { it.isNotEmpty() }?.let { k to it } },
                     s("goEasyOn"), s("goEasyCaption"), s("oneWeek"), s("twoWeeks"), s("untilRemoved"), s("remove"),
                     listOf("knee", "hip", "ankle", "back", "shoulder", "elbow", "wrist", "neck").mapNotNull { k ->
                         o.optJSONObject("parts")?.optString(k)?.takeIf { it.isNotEmpty() }?.let { k to it }
                     }, unwellFooter = s("unwellFooter"),
                     more = More(s("yourPlan"), s("yourBody"), s("walkPlanPitch"), s("runPlanPitch"), s("walkPlanIntro"),
                                 s("runPlanIntro"), s("planKind"), s("daysCaption"), s("otherAnswer"), s("doneToday"),
                                 s("skippedToday"), s("noSessionThisWeek"), s("comingDays"), s("howItGrowsTitle"),
                                 s("howItGrows"), s("endPlanQuestion"), s("endPlanDetail"), s("unwellRowCaption"),
                                 s("goEasyRowCaption"), s("bodyPart"), s("howLong"), s("tierAmbitious"), s("raceDay"),
                                 s("raceDistanceTitle"), s("weeklyMinutesNow"), s("raceIntro"),
                                 listOf("fiveK", "tenK", "half", "marathon").mapNotNull { k ->
                                     o.optJSONObject("distances")?.optString(k)?.takeIf { it.isNotEmpty() }?.let { k to it }
                                 }, planSettings = s("planSettings"), done = s("done")))
    }

    /** "How was yesterday?": the soreness answer, stored by the core (`yesterday.answer`). */
    fun answerSoreness(value: String) {
        if (SwiftCore.available) SwiftCore.call("yesterday.answer", JSONObject().put("soreness", value).toString())
    }

    /** Simple or Detailed, and the one offer of Detailed answered (`TrainingDetailMode`, the iPhone's keys). */
    fun setMode(context: Context, mode: String, answeringOffer: Boolean) {
        NoopPrefs.of(context).edit().putString("training.detailMode", mode).apply {
            if (answeringOffer) putString("training.detailModeOffered", java.time.LocalDate.now().toString())
        }.apply()
    }

    /** "Go easy on…" (Q73): one mark set ([days] null: until removed) or removed, through the core (`bodycare.set`). */
    fun setBodyCare(context: Context, part: String, days: Int?, remove: Boolean) {
        if (!SwiftCore.available) return
        val prefs = NoopPrefs.of(context)
        val args = JSONObject().put("current", prefs.getString("training.bodyCare", null) ?: "[]").put("part", part)
            .put("remove", remove).apply { if (days != null) put("days", days) }
        val next = SwiftCore.call("bodycare.set", args.toString()) ?: return
        prefs.edit().putString("training.bodyCare", next).apply()
    }

    /** The planner's sore spots on saving (`bodycare.marking`): [parts] spared for two weeks, a planner mark taken off removed. */
    fun markBodyCare(context: Context, parts: Collection<String>) {
        if (!SwiftCore.available) return
        val prefs = NoopPrefs.of(context)
        val current = prefs.getString("training.bodyCare", null) ?: "[]"
        val next = SwiftCore.call("bodycare.marking", JSONObject().put("current", current)
            .put("parts", org.json.JSONArray(parts.toList())).toString()) ?: return
        if (next != current) prefs.edit().putString("training.bodyCare", next).apply()
    }

    /** The parts whose planner mark ran out, for the inbox's "Does it still hurt?" (`bodycare.toAsk`). */
    fun bodyCareToAsk(context: Context): List<String> {
        if (!SwiftCore.available) return emptyList()
        val current = NoopPrefs.of(context).getString("training.bodyCare", null) ?: return emptyList()
        val json = SwiftCore.call("bodycare.toAsk", JSONObject().put("current", current).toString()) ?: return emptyList()
        return runCatching { org.json.JSONArray(json).let { a -> (0 until a.length()).map { a.getString(it) } } }.getOrDefault(emptyList())
    }

    /** The answer to "Does it still hurt?" for one part (`bodycare.answer`). */
    fun answerBodyCare(context: Context, part: String, stillHurts: Boolean) {
        if (!SwiftCore.available) return
        val prefs = NoopPrefs.of(context)
        val next = SwiftCore.call("bodycare.answer", JSONObject().put("current", prefs.getString("training.bodyCare", null) ?: "[]")
            .put("part", part).put("stillHurts", stillHurts).toString()) ?: return
        prefs.edit().putString("training.bodyCare", next).apply()
    }

    fun bodyCare(context: Context): String? = NoopPrefs.of(context).getString("training.bodyCare", null)

    // MARK: Safety

    /** The stored record. */
    fun safetyJSON(context: Context): String = safety(context)

    /**
     * The stored record with the planner's health answers laid over it, without storing anything: each answer goes
     * through `safety.update` on a copy, so the board is built with what saving would store.
     */
    fun safetyWith(context: Context, knownCondition: Boolean?, pulseMedication: Boolean?, lifeState: String?,
                   signs: List<String> = emptyList()): String {
        var s = safety(context)
        if (!SwiftCore.available) return s
        fun step(args: JSONObject) { SwiftCore.call("safety.update", args.put("settings", s).toString())?.let { s = it } }
        // Warning signs the coach heard, once the wearer confirmed them on the health card.
        if (signs.isNotEmpty()) step(JSONObject().put("action", "report").put("signs", org.json.JSONArray(signs)))
        knownCondition?.let { step(JSONObject().put("action", "knownCondition").put("value", it)) }
        pulseMedication?.let { step(JSONObject().put("action", "pulseMedication").put("value", it)) }
        if (lifeState != null && lifeState != safetyAnswers(context).lifeState) {
            step(JSONObject().put("action", "lifeState").put("state", lifeState))
        }
        return s
    }

    /** Stores the record [safetyWith] produced, when it differs from the stored one. */
    fun storeSafety(context: Context, json: String) {
        if (json != safety(context)) NoopPrefs.of(context).edit().putString(TrainingGuidancePrefs.SAFETY, json).apply()
    }

    private fun safety(context: Context): String = NoopPrefs.of(context).getString(TrainingGuidancePrefs.SAFETY, null) ?: "{}"

    /** One change of the safety record ([args] as `safety.update` takes them), stored as the core returns it. */
    fun updateSafety(context: Context, args: JSONObject) {
        if (!SwiftCore.available) return
        val next = SwiftCore.call("safety.update", args.put("settings", safety(context)).toString()) ?: return
        NoopPrefs.of(context).edit().putString(TrainingGuidancePrefs.SAFETY, next).apply()
    }

    data class SafetyAnswers(val lifeState: String, val knownCondition: Boolean?, val pulseMedication: Boolean?)

    fun safetyAnswers(context: Context): SafetyAnswers {
        val o = runCatching { JSONObject(safety(context)) }.getOrNull() ?: JSONObject()
        fun opt(k: String): Boolean? = if (o.has(k) && !o.isNull(k)) o.optBoolean(k) else null
        return SafetyAnswers(o.optString("lifeState", "none").ifEmpty { "none" }, opt("knownCondition"), opt("pulseMedication"))
    }

    // MARK: Plans

    private fun key(kind: String) = if (kind == "walk") KEY_WALK_PLAN else KEY_RUN_PLAN

    fun plan(context: Context, kind: String, hold: Boolean): Plan? {
        if (!SwiftCore.available) return null
        val raw = NoopPrefs.of(context).getString(key(kind), null) ?: return null
        val json = SwiftCore.call("ladder.state", JSONObject().put("plan", raw).put("hold", hold).toString()) ?: return null
        if (json.trim() == "null") return null
        return runCatching {
            val o = JSONObject(json)
            val texts = o.optJSONArray("texts")?.let { a -> (0 until a.length()).map { a.optString(it) } }.orEmpty()
            val days = o.optJSONArray("days")?.let { a ->
                (0 until a.length()).map { i ->
                    val d = a.getJSONObject(i)
                    Day(d.optString("id"), d.optString("day"), d.optString("status"), d.optString("text"))
                }
            }.orEmpty()
            Plan(o.optString("kind"), o.optString("tier"), o.optInt("step"), o.optInt("stepCount"), o.optString("name"),
                 o.optString("stepText"), texts, days, o.optString("stageLine"), o.optBoolean("race"),
                 o.optString("raceLine").takeIf { o.has("raceLine") && !o.isNull("raceLine") }, o.optString("growsText"),
                 o.optJSONArray("weekdays")?.let { a -> (0 until a.length()).map { a.optInt(it) } }.orEmpty(),
                 o.optString("plan"))
        }.getOrNull()
    }

    /** A new plan from the wearer's choices, made in the core and stored under the iPhone's key. */
    fun start(context: Context, kind: String, tier: String, weekdays: List<Int>, startStep: Int,
              raceDay: String? = null, raceDistance: String? = null, startMinutes: Int? = null,
              existing: String? = null): Boolean {
        if (!SwiftCore.available) return false
        val args = JSONObject().put("kind", kind).put("tier", tier).put("weekdays", JSONArray(weekdays))
            .put("startStep", startStep).apply {
                raceDay?.let { put("raceDay", it) }; raceDistance?.let { put("raceDistance", it) }
                startMinutes?.let { put("startMinutes", it) }
                existing?.let { put("existing", it) }
            }
        val made = SwiftCore.call("ladder.make", args.toString()) ?: return false
        if (made.trim() == "null") return false
        NoopPrefs.of(context).edit().putString(key(kind), made).apply()
        return true
    }

    fun answer(id: String, answer: String): Boolean {
        if (!SwiftCore.available) return false
        val reply = SwiftCore.call("ladder.answer", JSONObject().put("id", id).put("answer", answer).toString()) ?: return false
        return runCatching { JSONObject(reply).optBoolean("ok") }.getOrDefault(false)
    }

    fun end(context: Context, kind: String) {
        NoopPrefs.of(context).edit().remove(key(kind)).apply()
        if (SwiftCore.available) SwiftCore.call("ladder.end", JSONObject().put("kind", kind).toString())
    }

    /** The ladder a new plan would climb, as text per step, for the setup's start picker. */
    fun preview(kind: String, tier: String): List<String> {
        if (!SwiftCore.available) return emptyList()
        val made = SwiftCore.call("ladder.make", JSONObject().put("kind", kind).put("tier", tier)
            .put("weekdays", JSONArray(listOf(1))).toString()) ?: return emptyList()
        val json = SwiftCore.call("ladder.state", JSONObject().put("plan", made).toString()) ?: return emptyList()
        return runCatching {
            val a = JSONObject(json).optJSONArray("texts")
            a.jsonOptStrings()
        }.getOrDefault(emptyList())
    }
}
