package com.noop.core

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

/**
 * Fork (DX23876), the second strength round through the shared core (`CoreStrengthRound` in NoopCore): what is offered
 * today, the questions after a session, changes that can be taken back, circuits, the training max, own weights and
 * strength for endurance. The rules and nearly every sentence come from the core, the same as on the iPhone; this only
 * carries arguments. Blocking; call off the main thread.
 */
object CoreStrengthRound {
    private fun call(op: String, args: JSONObject = JSONObject()): String? =
        if (SwiftCore.available) SwiftCore.call("training.round.$op", args.toString()) else null

    private fun obj(op: String, args: JSONObject = JSONObject()): JSONObject? = call(op, args)
        ?.let { runCatching { JSONObject(it) }.getOrNull() }?.takeUnless { it.has("error") }

    private fun list(op: String, args: JSONObject = JSONObject()): JSONArray? = call(op, args)
        ?.let { runCatching { JSONArray(it) }.getOrNull() }

    private fun ok(op: String, args: JSONObject = JSONObject()): Boolean = obj(op, args)?.optBoolean("ok") == true

    /**
     * Hands the core what Android keeps in its own preferences: the unit, the weight steps, the plates and the places
     * ([prefs] from `TrainingStepPrefs.roundArgs`). Called before a session starts and before anything is offered.
     */
    fun mirrorSettings(prefs: JSONObject): Boolean = ok("settings", prefs)

    // MARK: Offers

    /** One way to make today easier: [choice] is `fewer_sets`, `lighter_weight` or `both`. */
    data class Way(val choice: String, val title: String, val detail: String)
    data class Day(val offerId: String, val title: String, val line: String, val ways: List<Way>)
    /** An offer or something in force, with what the core needs to act on it in [key]. */
    data class Item(val key: String, val title: String, val line: String, val wire: JSONObject)
    data class WeekRow(val title: String, val sets: Int, val baseSets: Int, val reason: String)
    data class Week(val title: String, val line: String, val rows: List<WeekRow>)

    data class Cards(val day: Day?, val taken: Pair<String, String>?, val stalls: List<Item>, val eased: List<Item>,
                     val doses: List<Item>, val changedDoses: List<Item>, val week: Week?) {
        val hasOffer get() = day != null || stalls.isNotEmpty() || doses.isNotEmpty()
        val hasInForce get() = taken != null || eased.isNotEmpty() || changedDoses.isNotEmpty()
    }

    fun cards(dismissedWorkouts: List<String>): Cards? =
        obj("cards", dismissed(dismissedWorkouts))?.let(::parseCards)

    internal fun parseCards(o: JSONObject): Cards = Cards(
        day = o.optJSONObject("day")?.let { d ->
            Day(d.getString("offerId"), d.getString("title"), d.getString("line"), d.objects("ways").map(::way))
        },
        taken = o.optJSONObject("taken")?.let { it.getString("title") to it.getString("line") },
        stalls = o.objects("stalls").map { item(it, "exerciseId") },
        eased = o.objects("eased").map { item(it, "exerciseId") },
        doses = o.objects("doses").map(::dose),
        changedDoses = o.objects("changedDoses").map { item(it, "muscleId") },
        week = o.optJSONObject("week")?.let { w ->
            Week(w.getString("title"), w.getString("line"), w.objects("rows").map {
                WeekRow(it.getString("title"), it.getInt("sets"), it.getInt("baseSets"), it.getString("reason"))
            })
        })

    internal fun way(o: JSONObject) = Way(o.getString("choice"), o.getString("title"), o.getString("detail"))
    private fun item(o: JSONObject, key: String) = Item(o.getString(key), o.getString("title"), o.getString("line"), o)
    private fun dose(o: JSONObject) =
        Item(o.getJSONObject("offer").getString("muscleId"), o.getString("title"), o.getString("line"), o)

    fun takeDay(day: Day, way: Way) = ok("takeDay", JSONObject().put("choice", way.choice).put("offerId", day.offerId))
    fun takeDayBack() = ok("takeDayBack")
    fun ease(stall: Item) = ok("ease", JSONObject().put("exerciseId", stall.key).put("offerId", stall.wire.getString("offerId")))
    fun stopEasing(eased: Item) = ok("stopEasing", JSONObject().put("exerciseId", eased.key))
    fun acceptDose(dose: Item) = ok("acceptDose", JSONObject().put("offer", dose.wire.getJSONObject("offer")))
    /** Back to the plan's own sets, for an accepted offer or a changed muscle. */
    fun resetDose(dose: Item): Boolean {
        val from = dose.wire.optJSONObject("offer") ?: dose.wire
        return ok("resetDose", JSONObject().put("programId", from.getString("programId")).put("muscleId", from.getString("muscleId")))
    }
    fun decline(offerId: String) = ok("decline", JSONObject().put("offerId", offerId))
    fun declineStall(stall: Item) = decline(stall.wire.getString("offerId"))
    fun declineDose(dose: Item) = decline(dose.wire.getJSONObject("offer").getString("id"))

    // MARK: After a session

    /** One muscle of the session: [answer] is the stored answer as the core keeps it, changed by key and sent back. */
    data class Muscle(val id: String, val title: String, val measured: String?, val answer: JSONObject) {
        val load: String? get() = answer.optString("load").ifEmpty { null }
        fun with(key: String, value: Any?): JSONObject = JSONObject(answer.toString()).apply {
            if (value == null) remove(key) else put(key, value)
        }
    }
    data class StructureChange(val id: String, val text: String, val isSuggested: Boolean)
    data class AfterSession(val muscles: List<Muscle>, val changes: List<StructureChange>,
                            val follows: List<Pair<String, String>>, val doses: List<Item>)

    fun afterSession(workoutId: String, dismissedWorkouts: List<String>): AfterSession? =
        obj("afterSession", dismissed(dismissedWorkouts).put("workoutId", workoutId))?.let(::parseAfterSession)

    internal fun parseAfterSession(o: JSONObject) = AfterSession(
        o.objects("muscles").map { Muscle(it.getString("muscleId"), it.getString("title"), it.text("measured"), it.getJSONObject("answer")) },
        o.objects("changes").map { StructureChange(it.getString("id"), it.getString("text"), it.optBoolean("isSuggested")) },
        o.objects("follows").map { it.getString("muscleId") to it.getString("text") },
        o.objects("doses").map(::dose))

    fun answer(answer: JSONObject) = ok("answerQuestion", JSONObject().put("answer", answer))

    /** Takes the ticked differences into the routine; the id that undoes it, null when nothing was changed. */
    fun applyStructure(workoutId: String, changes: Collection<String>): String? =
        obj("applyStructure", JSONObject().put("workoutId", workoutId).put("changes", JSONArray(changes)))
            ?.takeIf { it.optBoolean("ok") }?.text("changeId")

    // MARK: Changes

    data class ChangeRow(val id: String, val at: Long, val title: String, val line: String, val isUndone: Boolean = false)

    fun changes(): List<ChangeRow>? = list("changeRows")?.objects()?.map {
        ChangeRow(it.getString("id"), it.getLong("at"), it.getString("title"), it.getString("line"),
                  it.optBoolean("isUndone"))
    }

    fun undo(changeId: String) = ok("undoChange", JSONObject().put("id", changeId))

    // MARK: The picture

    data class PictureLine(val title: String, val detail: String)
    data class Picture(val title: String, val day: String, val facts: List<Pair<String, String>>, val lines: List<PictureLine>,
                       val more: String?, val muscles: Map<String, Double>)

    fun picture(workoutId: String, showsWeights: Boolean): Picture? =
        obj("picture", JSONObject().put("workoutId", workoutId).put("weights", showsWeights))?.let { o ->
            val muscles = o.optJSONObject("muscles")
            Picture(o.getString("title"), o.getString("day"),
                    o.objects("facts").map { it.getString("value") to it.getString("label") },
                    o.objects("lines").map { PictureLine(it.getString("title"), it.getString("detail")) }, o.text("more"),
                    muscles?.keys()?.asSequence()?.associateWith { muscles.getDouble(it) }.orEmpty())
        }

    // MARK: Progression

    /** A choice with its name and what it does, in the core's words. */
    data class Choice(val kind: String, val title: String, val line: String)

    fun progressionChoices(): List<Choice> = choices(list("progressionWords"))
    fun circuitChoices(): List<Choice> = choices(list("circuitWords"))
    private fun choices(a: JSONArray?) = a?.objects().orEmpty().map { Choice(it.getString("kind"), it.getString("title"), it.optString("line")) }

    data class TrainingMax(val rangeText: String?, val isRough: Boolean, val suggestedKg: Double?, val stateText: String?,
                           val setTexts: List<String>)

    fun trainingMax(exerciseId: String, plan: JSONObject?, dismissedWorkouts: List<String>): TrainingMax? =
        obj("trainingMax", dismissed(dismissedWorkouts).put("exerciseId", exerciseId).apply { if (plan != null) put("plan", plan) })
            ?.let { o ->
                TrainingMax(o.text("rangeText"), o.optJSONObject("range")?.optBoolean("isRough") == true,
                            o.number("suggestedKg"), o.text("stateText"), o.strings("setTexts"))
            }

    fun search(query: String, recent: Collection<String>, limit: Int = 200): List<String>? =
        list("search", JSONObject().put("query", query).put("recent", JSONArray(recent)).put("limit", limit))
            ?.let { a -> List(a.length()) { a.getString(it) } }

    // MARK: Strength for endurance

    data class EnduranceWords(val sports: List<Choice>, val gears: List<Choice>, val phases: List<Choice>, val source: String)
    data class EnduranceSession(val title: String, val exercises: List<String>)
    data class EndurancePage(val phase: String, val ownPhase: String, val title: String, val lines: List<String>, val race: String?,
                             val sessions: List<EnduranceSession>)
    data class EnduranceAsk(val sport: String = "running", val phase: String? = null, val gear: String = "gym",
                            val mobility: Boolean = true) {
        internal fun args(create: Boolean = false) = JSONObject().put("sport", sport).put("gear", gear).put("mobility", mobility)
            .put("create", create).apply { if (phase != null) put("phase", phase) }
    }

    fun enduranceWords(): EnduranceWords? = obj("enduranceWords")?.let { o ->
        EnduranceWords(choices(o.optJSONArray("sports")), choices(o.optJSONArray("gears")), choices(o.optJSONArray("phases")),
                       o.optString("source"))
    }

    fun endurance(ask: EnduranceAsk): EndurancePage? = obj("endurance", ask.args())?.let { o ->
        EndurancePage(o.getString("phase"), o.getString("ownPhase"), o.getString("title"), o.strings("lines"), o.text("race"),
                      o.objects("sessions").map { EnduranceSession(it.getString("title"), it.strings("exercises")) })
    }

    /** Puts the previewed routines into the library; the id that undoes it. */
    fun createEndurance(ask: EnduranceAsk): String? =
        obj("endurance", ask.args(create = true))?.takeIf { it.optBoolean("ok") }?.text("changeId")

    // MARK: Own weights

    data class OwnedRow(val kind: String, val title: String, val weightsKg: List<Double>)

    /** The weights named for a place, null for the usual one. */
    fun owned(place: String?): List<OwnedRow>? =
        obj("owned", JSONObject().apply { if (place != null) put("place", place) })?.let(::ownedRows)

    fun setOwned(place: String?, kind: String, weightsKg: List<Double>): List<OwnedRow>? =
        obj("setOwned", JSONObject().put("kind", kind).put("weightsKg", JSONArray(weightsKg))
            .apply { if (place != null) put("place", place) })?.takeIf { it.has("rows") }?.let(::ownedRows)

    private fun ownedRows(o: JSONObject) = o.objects("rows").map { row ->
        val a = row.optJSONArray("weightsKg") ?: JSONArray()
        OwnedRow(row.getString("kind"), row.getString("title"), List(a.length()) { a.getDouble(it) })
    }

    // MARK: The session's clocks

    /** The rest a just-ticked set starts, in seconds; zero when none is due (`NativeWorkoutEngine.restTimer`). */
    fun restSeconds(exercise: String, set: String, restPauseSeconds: Int): Int =
        obj("rest", JSONObject().put("exercise", exercise).put("set", set).put("restPauseSeconds", restPauseSeconds))
            ?.optInt("seconds") ?: 0

    data class CircuitMoment(val elapsed: Int, val remaining: Int?, val round: Int, val station: Int?, val isResting: Boolean,
                             val stretchRemaining: Int?, val isOver: Boolean) {
        /** The figure in large: what is left of the stretch, else of the circuit, else the time so far. */
        val shown get() = stretchRemaining ?: remaining ?: elapsed
        val countsDown get() = stretchRemaining != null || remaining != null
    }
    data class Circuit(val group: String, val plan: JSONObject, val isStarted: Boolean, val isRunning: Boolean, val roundsDone: Int,
                       val title: String, val line: String, val result: String?, val moment: CircuitMoment?) {
        val kind: String get() = plan.optString("kind")
    }
    /** A timed set that runs: the seconds left, or past its end, and the held repetition in words. */
    data class TimedSet(val setId: String, val remaining: Int?, val over: Int?, val hold: String?,
                        /** Epoch seconds when its time is up, null while it is paused. */
                        val endsAtTs: Long? = null)
    data class Clock(val circuits: List<Circuit>, val timed: TimedSet?)

    fun clock(): Clock? = obj("clock", JSONObject().put("now", System.currentTimeMillis() / 1000))?.let(::parseClock)

    internal fun parseClock(o: JSONObject) = Clock(
        o.objects("circuits").map { c ->
            val run = c.getJSONObject("run")
            val started = run.number("startedAtTs") != null
            Circuit(c.getString("groupId"), run.getJSONObject("plan"), started, started && run.number("endedAtTs") == null,
                    run.optInt("roundsDone"), c.getString("title"), c.getString("line"), c.text("result"),
                    c.optJSONObject("moment")?.let { m ->
                        CircuitMoment(m.optInt("elapsed"), m.int("remaining"), m.optInt("round", 1), m.int("station"),
                                      m.optBoolean("isResting"), m.int("stretchRemaining"), m.optBoolean("isOver"))
                    })
        },
        o.text("timedSetId")?.let { TimedSet(it, o.int("timerRemaining"), o.int("timerOver"), o.text("holdText"),
                                                 o.optLong("timedEndsAtTs").takeIf { t -> t > 0 }) })

    // MARK: Parsing

    private fun dismissed(workouts: List<String>) = JSONObject().put("dismissedWorkouts", JSONArray(workouts))
    private fun JSONArray.objects(): List<JSONObject> = List(length()) { getJSONObject(it) }
    private fun JSONObject.objects(key: String): List<JSONObject> = optJSONArray(key)?.objects().orEmpty()
    private fun JSONObject.strings(key: String): List<String> = optJSONArray(key)?.let { a -> List(a.length()) { a.getString(it) } }.orEmpty()
    private fun JSONObject.text(key: String): String? = if (has(key) && !isNull(key)) getString(key).ifEmpty { null } else null
    private fun JSONObject.number(key: String): Double? = if (has(key) && !isNull(key)) getDouble(key) else null
    private fun JSONObject.int(key: String): Int? = number(key)?.toInt()
}
