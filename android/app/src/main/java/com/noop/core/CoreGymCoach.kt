package com.noop.core

import org.json.JSONArray
import org.json.JSONObject

/**
 * Fork (DX23876), wave 2 package W2-1: coaching in the gym through the shared core (`CoreGymCoach` in NoopCore,
 * rules in StrandCore's `GymCoach`, words in the shared `GymCoachText`). The next weight after a set, the lighter day
 * at the start and the ready cue between sets are decided and worded in the core, the same as on the iPhone; this
 * object passes what only Android knows (live heart rate, the unit and step it shows, the score name) and parses the
 * answer. Blocking; call off the main thread.
 */
object CoreGymCoach {
    /**
     * The one offer for the next set [set] of draft exercise [exercise] (`GymCoach.nextSet`), worded as on the iPhone.
     * [source] is `reserve` (from the reserve logged for the set; no [basis]) or `history` (the gym coach's rule of
     * thumb, with what it rests on).
     */
    data class Hint(val exercise: String, val set: String, val weightKg: Double, val move: String, val source: String,
                    val title: String, val reason: String, val basis: String?)

    /** The lighter-day card: the question, the reason in one sentence, what taking it does, the rule-of-thumb line. */
    data class Lighter(val sessionStart: Long, val title: String, val reason: String, val proposal: String,
                       val basis: String)

    /** Whether the hints may show (the dial "How much should Forge say?") and the session's own low heart rate. */
    data class State(val mayCoach: Boolean, val floor: Int?)

    /** The ready cue: `none`, `settling` or `ready`, with the dock's word and the rest page's lines. */
    data class Cue(val state: String, val word: String?, val line: String?, val basis: String?) {
        val ready get() = state == "ready"
        companion object { val NONE = Cue("none", null, null, null) }
    }

    private fun call(op: String, args: JSONObject = JSONObject()): String? =
        if (SwiftCore.available) SwiftCore.call(op, args.toString()) else null

    /**
     * The offer after a logged set. `stepPrefs` holds what Android stores for the weight step (`unit`, `system`,
     * `stepKg`, `stepLbKg`, `platesKg`, `platesLbKg`; `TrainingStepPrefs.coreArgs`); the core resolves the step.
     */
    fun afterSet(exercise: String, set: String, stepPrefs: JSONObject, dismissedWorkouts: List<String>): Hint? {
        val args = JSONObject(stepPrefs.toString()).put("exercise", exercise).put("set", set)
            .put("dismissedWorkouts", JSONArray(dismissedWorkouts))
        return call("training.coach.afterSet", args)?.let(::parseHint)
    }

    /**
     * Takes an offer: the history's offer also moves the open sets that rode along with that set, the reserve's offer
     * changes that set only. The saved draft, null when it did not save.
     */
    fun acceptWeight(hint: Hint): CoreTraining.Draft? =
        call("training.coach.acceptWeight", JSONObject().put("exercise", hint.exercise).put("set", hint.set)
            .put("weightKg", hint.weightKg).put("source", hint.source))
            ?.let(CoreTraining::parseDraft)

    fun lighterDay(chargeName: String, dismissedWorkouts: List<String>): Lighter? =
        call("training.coach.lighterDay", JSONObject().put("chargeName", chargeName)
            .put("dismissedWorkouts", JSONArray(dismissedWorkouts)))?.let(::parseLighter)

    /** The answer to the lighter-day card; taken, the draft gets easier the way [choice] says (`fewer_sets`,
     *  `lighter_weight`, `both`). The draft as saved. */
    fun answerLighterDay(took: Boolean, choice: String? = null): CoreTraining.Draft? =
        call("training.coach.answerLighterDay", JSONObject().put("took", took).apply { if (choice != null) put("choice", choice) })?.let(CoreTraining::parseDraft)

    fun state(liveBpm: List<Int>): State =
        call("training.coach.state", JSONObject().put("liveBpm", JSONArray(liveBpm)))?.let(::parseState)
            ?: State(false, null)

    /** [samples] are live readings as (epoch seconds, bpm); [restStartedAt] is the end of the set, epoch seconds. */
    fun restCue(samples: List<Pair<Long, Int>>, restStartedAt: Long, now: Long, floor: Int?): Cue {
        val array = JSONArray()
        samples.forEach { (ts, bpm) -> array.put(JSONArray().put(ts).put(bpm)) }
        val args = JSONObject().put("samples", array).put("restStartedAt", restStartedAt).put("now", now)
        if (floor != null) args.put("floor", floor)
        return call("training.coach.restCue", args)?.let(::parseCue) ?: Cue.NONE
    }

    internal fun parseHint(json: String): Hint? = runCatching {
        if (json == "null") return null
        val o = JSONObject(json)
        Hint(o.getString("exercise"), o.getString("set"), o.getDouble("weightKg"), o.getString("move"),
             o.optString("source", "history"), o.getString("title"), o.getString("reason"),
             if (o.has("basis") && !o.isNull("basis")) o.getString("basis") else null)
    }.getOrNull()

    internal fun parseLighter(json: String): Lighter? = runCatching {
        if (json == "null") return null
        val o = JSONObject(json)
        Lighter(o.getLong("sessionStart"), o.getString("title"), o.getString("reason"), o.getString("proposal"),
                o.getString("basis"))
    }.getOrNull()

    internal fun parseState(json: String): State? = runCatching {
        val o = JSONObject(json)
        State(o.optBoolean("mayCoach"), if (o.has("floor") && !o.isNull("floor")) o.getInt("floor") else null)
    }.getOrNull()

    internal fun parseCue(json: String): Cue? = runCatching {
        val o = JSONObject(json)
        fun text(key: String) = if (o.has(key) && !o.isNull(key)) o.getString(key) else null
        Cue(o.optString("state", "none"), text("word"), text("line"), text("basis"))
    }.getOrNull()
}
