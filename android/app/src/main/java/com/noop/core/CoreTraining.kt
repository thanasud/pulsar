package com.noop.core

import org.json.JSONArray
import org.json.JSONObject

/**
 * Fork (DX23876), Android parity plan 2.3: native training through the shared core (`CoreTraining` in NoopCore),
 * the same store calls, draft builder and workout engine the Apple app uses. Blocking; call off the main thread.
 * The draft and workouts come back as the core's JSON; the screens keep the parts they show and send changes as
 * operations, so prefill, progression and completion are never rebuilt in Kotlin.
 */
object CoreTraining {
    data class Exercise(val id: String, val title: String, val primaryMuscle: String?,
                        val mode: String = "weight_reps", val unilateral: Boolean = false)
    data class Routine(val id: String, val title: String, val exerciseIds: List<String>,
                       val muscles: Map<String, Double>, val weekdays: List<Int>) {
        val exerciseCount get() = exerciseIds.size
    }
    /** [openRoutineIds]: the planned routines no workout of that day was run from yet (core `PlannedToday`). */
    data class PlannedDay(val day: String, val weekday: Int, val isToday: Boolean, val routineIds: List<String>,
                          val openRoutineIds: List<String> = routineIds)
    data class SetLine(val weightKg: Double?, val reps: Int?, val durationS: Double?, val distanceM: Double?)
    data class ExerciseLine(val title: String, val sets: List<SetLine>)
    data class Session(val id: String, val title: String, val startTs: Long, val durationS: Double,
                       val workingSets: Int, val volumeKg: Double, val exerciseCount: Int, val lines: List<ExerciseLine>)
    data class ActivityDay(val day: String, val minutes: Double)
    data class Coverage(val workingSets: Int, val mappedSets: Int, val ratedSets: Int)
    data class Evidence(val exercise: String, val session: String)
    data class Balance(val muscleId: String, val effectiveSets: Double, val share: Double, val usualShare: Double?,
                       val state: String, val evidence: List<Evidence>)
    data class Fatigue(val muscleId: String, val relative: Double, val tauHours: Double, val personal: Boolean,
                       val evidence: List<Evidence>)
    data class StrengthExercise(val title: String, val points: Int, val slopePerWeek: Double?, val unclear: Boolean)
    data class Strength(val muscleId: String, val slopePerWeek: Double?, val direction: String,
                        val exercises: List<StrengthExercise>)
    /** The three readings of the muscle analytics card (`MuscleAnalyticsSnapshot`), with what each one covers. */
    data class MuscleAnalytics(val balance: List<Balance>, val balanceCoverage: Coverage, val personalBaseline: Boolean,
                               val fatigue: List<Fatigue>, val fatigueCoverage: Coverage,
                               val strength: List<Strength>, val strengthCoverage: Coverage)
    data class Snapshot(val exercises: List<Exercise>, val routines: List<Routine>, val week: List<PlannedDay>,
                        val sessions: List<Session>, val hasDraft: Boolean, val activity: List<ActivityDay>,
                        val muscles: MuscleAnalytics,
                        /** Tonnes per finished week, oldest first, and the four-week change in percent (`StrengthWeeklyVolume`). */
                        val weeklyTonnes: List<Double> = emptyList(), val fourWeekChange: Int? = null)
    data class Starter(val index: Int, val title: String, val exercises: List<String>)

    data class DraftSet(val id: String, val index: Int, val warmup: Boolean, val weightKg: Double?, val reps: Int?,
                        val done: Boolean, val leftReps: Int? = null, val rightReps: Int? = null,
                        val durationS: Int? = null, val distanceM: Double? = null,
                        val effortScale: String? = null, val effortValue: Double? = null,
                        /** `none`, `failure`, `amrap`, `drop_set` or `rest_pause` (`TrainingSetIntensifier`). */
                        val intensifier: String = "none",
                        /** The set a drop or rest-pause segment hangs off; null for every other set. */
                        val parentSetId: String? = null,
                        /** Seconds held at the hard point of each repetition; null without a hold. */
                        val holdPerRepS: Int? = null,
                        /** The planned length of a timed set. */
                        val targetDurationS: Int? = null) {
        /** A drop or rest-pause segment: it takes no set number of its own. */
        val segment get() = parentSetId != null
    }
    data class DraftExercise(val id: String, val exerciseId: String, val restSeconds: Int, val sets: List<DraftSet>,
                             val warmupRestSeconds: Int = 60, val note: String? = null,
                             /** What this exercise's load means here (`ExerciseLoadSemantics`), where it
                              *  differs from what the catalogue's measurement mode implies. */
                             val loadSemantics: String? = null,
                             /** The superset this exercise belongs to, null when it stands alone. */
                             val supersetId: String? = null,
                             /** Why today's target is what it is (`ProgressionReason`), null where there is nothing to say. */
                             val progressionReason: String? = null)
    data class Draft(val id: String, val title: String, val startedAt: Long, val exercises: List<DraftExercise>,
                     val activeExerciseId: String? = null, val note: String? = null, val paused: Boolean = false,
                     /** The supersets that run as a circuit on the clock, each as the core's own plan (`CircuitPlan`). */
                     val circuits: List<JSONObject> = emptyList(),
                     /** The set a running timed set belongs to; the rest runs on the page and is not in the draft. */
                     val timedSetId: String? = null) {
        fun circuit(group: String?): JSONObject? = group?.let { circuits.firstOrNull { c -> c.optString("groupId") == it } }
        /** The exercise the focus view shows (`NativeWorkoutSessionModel.activeExerciseIndex`): the cursor's, else the first. */
        val activeIndex get() = exercises.indexOfFirst { it.id == activeExerciseId }.coerceAtLeast(0)
    }

    private fun call(op: String, args: JSONObject = JSONObject()): String? =
        if (SwiftCore.available) SwiftCore.call(op, args.toString()) else null

    /** The followed Studio plan's open sessions by day (a local "yyyy-MM-dd" each way), named as the plan names them. */
    fun weekStudio(from: String, to: String): Map<String, List<String>> =
        call("training.weekStudio", JSONObject().put("from", from).put("to", to))?.let { raw ->
            val o = JSONObject(raw)
            o.keys().asSequence().associateWith { day -> o.getJSONArray(day).let { a -> List(a.length()) { a.getString(it) } } }
        }.orEmpty()

    /** [days] bounds the sessions and history read; the routines and the week come whole either way. */
    fun snapshot(dismissedWorkouts: List<String> = emptyList(), days: Int = 4_000, weekStartsOn: String = "monday"): Snapshot? =
        call("training.snapshot", JSONObject().put("days", days).put("dismissedWorkouts", JSONArray(dismissedWorkouts))
            .put("weekStartsOn", weekStartsOn))
            ?.let(::parseSnapshot)

    /**
     * Starts a session. [settings] is what Android keeps for itself and the core needs to size the first set (the weight
     * step, the plates, the places; `TrainingStepPrefs.roundArgs`), handed over first: without it the core rounded every
     * suggestion to 2.5 kg whatever the wearer had set.
     */
    fun startDraft(routineIds: List<String>, settings: JSONObject): Draft? {
        CoreStrengthRound.mirrorSettings(settings)
        return startDraft(routineIds)
    }

    private fun startDraft(routineIds: List<String>): Draft? =
        call("training.startDraft", JSONObject().put("routineIds", JSONArray(routineIds)))?.let(::parseDraft)

    fun setValues(exercise: String, set: DraftSet): Draft? =
        call("training.changeDraft", JSONObject().put("change", "set").put("exercise", exercise).put("set", set.id)
            .put("weightKg", set.weightKg ?: JSONObject.NULL).put("reps", set.reps ?: JSONObject.NULL)
            .put("leftReps", set.leftReps ?: JSONObject.NULL).put("rightReps", set.rightReps ?: JSONObject.NULL)
            .put("durationS", set.durationS ?: JSONObject.NULL).put("distanceM", set.distanceM ?: JSONObject.NULL)
            .put("done", set.done))?.let(::parseDraft)

    /**
     * Takes back a set that was added by mistake (`NativeWorkoutEngine.removeSet`). The core refuses the
     * only set of an exercise and a set other rows hang off, and answers with the draft either way.
     */
    fun removeSet(exercise: String, set: String): Draft? =
        call("training.changeDraft", JSONObject().put("change", "removeSet")
            .put("exercise", exercise).put("set", set))?.let(::parseDraft)

    /**
     * One set's numbers into the later sets of the same exercise that are still open
     * (`NativeWorkoutEngine.copySetToOpenSets`). The core leaves ticked sets, warm-ups and cluster
     * segments alone, and answers with the draft either way.
     */
    fun copySet(exercise: String, set: String): Draft? =
        call("training.changeDraft", JSONObject().put("change", "copySet")
            .put("exercise", exercise).put("set", set))?.let(::parseDraft)

    /**
     * What an exercise's load means in this workout, for a movement the catalogue calls bodyweight:
     * `added_bodyweight` records the plate hung from it, `bodyweight_only` goes back to reps alone. The
     * column rule reads it (`TrainingSetColumns`), so both apps show the same fields.
     */
    fun loadSemantics(exercise: String, semantics: String): Draft? =
        call("training.changeDraft", JSONObject().put("change", "loadSemantics")
            .put("exercise", exercise).put("semantics", semantics))?.let(::parseDraft)

    /** The set's effort rating, `rir` or `rpe` (`NativeWorkoutSessionModel.setEffort`); a null value clears it. */
    fun setEffort(exercise: String, set: String, scale: String, value: Double?): Draft? =
        call("training.changeDraft", JSONObject().put("change", "set").put("exercise", exercise).put("set", set)
            .put("effortScale", scale).put("effortValue", value ?: JSONObject.NULL))?.let(::parseDraft)

    /** What a strap double-tap did (`CoreTraining.strapStep`); [draft] is set when a set was completed. */
    data class StrapStep(val outcome: String, val exerciseId: String?, val warmup: Boolean, val segment: String?,
                         val number: Int?, val draft: Draft?)

    fun strapStep(): StrapStep? = call("training.strapStep")?.let(::parseStrapStep)

    internal fun parseStrapStep(json: String): StrapStep? = runCatching {
        val o = JSONObject(json)
        StrapStep(o.getString("outcome"), o.optStringOrNull("exerciseId"), o.optBoolean("warmup"), o.optStringOrNull("segment"),
                  o.optIntOrNull("number"), o.optJSONObject("draft")?.let { parseDraft(it.toString()) })
    }.getOrNull()

    data class PlateLoading(val platesPerSideKg: List<Double>, val achievableTotalKg: Double, val remainderKg: Double)

    /** The plate calculator's loading per side (`PlateCalculator.loading`); null below the bar weight. */
    fun plates(totalKg: Double, barKg: Double, platesKg: List<Double>): PlateLoading? =
        call("training.plates", JSONObject().put("totalKg", totalKg).put("barKg", barKg).put("platesKg", JSONArray(platesKg)))
            ?.let(::parsePlates)

    internal fun parsePlates(json: String): PlateLoading? = runCatching {
        if (json == "null") return null
        val o = JSONObject(json)
        val plates = o.getJSONArray("platesPerSideKg")
        PlateLoading((0 until plates.length()).map(plates::getDouble), o.getDouble("achievableTotalKg"), o.getDouble("remainderKg"))
    }.getOrNull()

    /** The logger header's figures (`CoreTraining.draftFigures`), read at [fetchedAtMs]. */
    data class Figures(val activeSeconds: Long, val paused: Boolean, val volumeKg: Double, val completedSets: Int,
                       val totalSets: Int, val nextSetId: String? = null, val fetchedAtMs: Long = System.currentTimeMillis())

    fun figures(): Figures? = call("training.draftFigures")?.let { json ->
        runCatching {
            val o = JSONObject(json)
            Figures(o.getLong("activeSeconds"), o.getBoolean("paused"), o.getDouble("volumeKg"),
                    o.getInt("completedSets"), o.getInt("totalSets"), o.optStringOrNull("nextSetId"))
        }.getOrNull()
    }

    /** [effortScale]/[effortValue]: last time's effort, already on the scale the wearer reads (null when none). */
    data class PreviousSet(val weightKg: Double?, val reps: Int?, val leftReps: Int?, val rightReps: Int?,
                           val durationS: Int?, val distanceM: Double?,
                           val effortScale: String? = null, val effortValue: Double? = null)

    /** The PREVIOUS column: the last session's set with the same number, by draft set id (`CoreTraining.previousSets`),
     *  with its effort converted to [effortScale] ("rpe", "rir" or "off") by the core. */
    fun previousSets(dismissedWorkouts: List<String>, effortScale: String): Map<String, PreviousSet> =
        call("training.previousSets", JSONObject().put("dismissedWorkouts", JSONArray(dismissedWorkouts))
            .put("effortScale", effortScale))?.let { json ->
            runCatching {
                val o = JSONObject(json)
                o.keys().asSequence().associateWith { k ->
                    val p = o.getJSONObject(k)
                    PreviousSet(p.optDoubleOrNull("weightKg"), p.optIntOrNull("reps"), p.optIntOrNull("leftReps"),
                                p.optIntOrNull("rightReps"), p.optIntOrNull("durationS"), p.optDoubleOrNull("distanceM"),
                                p.optString("effortScale").takeIf { it.isNotEmpty() && !p.isNull("effortScale") },
                                p.optDoubleOrNull("effortValue"))
                }
            }.getOrNull()
        } ?: emptyMap()

    /** The draft's exercises the wearer never did before, by catalogue id (`CoreTraining.newExercises`). */
    fun newExercises(dismissedWorkouts: List<String>): List<String> =
        call("training.newExercises", JSONObject().put("dismissedWorkouts", JSONArray(dismissedWorkouts)))
            ?.let { runCatching { JSONArray(it).strings() }.getOrNull() } ?: emptyList()

    /** The first-time line over an exercise's sets, by draft entry id, for the exercises in [new] (`FirstTimeGuide`). */
    fun firstTimeLines(new: List<String>): Map<String, String> =
        if (new.isEmpty()) emptyMap() else call("training.firstTimeLines", JSONObject().put("new", JSONArray(new)))?.let { json ->
            runCatching { JSONObject(json).let { o -> o.keys().asSequence().associateWith { o.getString(it) } } }.getOrNull()
        } ?: emptyMap()

    /** "Machine is taken": what to do meanwhile, worded by the core; [doLater] is null for an exercise that stands last. */
    data class WhileTaken(val title: String, val suggestions: List<Pair<String, String>>, val library: String, val wait: String,
                          val doLater: String?)

    fun whileTaken(context: android.content.Context, exercise: String, dismissedWorkouts: List<String>): WhileTaken? {
        val args = JSONObject().put("exercise", exercise).put("day", java.time.LocalDate.now().toString())
            .put("equipment", JSONArray(effectiveEquipment(context).toList())).put("dismissedWorkouts", JSONArray(dismissedWorkouts))
        val o = call("training.whileTaken", args)?.let { runCatching { JSONObject(it) }.getOrNull() } ?: return null
        val a = o.optJSONArray("suggestions") ?: JSONArray()
        return WhileTaken(o.optString("title"), (0 until a.length()).map { a.getJSONArray(it).let { p -> p.getString(0) to p.getString(1) } },
                          o.optString("library"), o.optString("wait"), o.optStringOrNull("doLater"))
    }

    /** "Do it at the end": the exercise, or its whole superset, goes last and the session on to the next one. */
    fun postponeExercise(exercise: String): Draft? =
        change(JSONObject().put("change", "postponeExercise").put("exercise", exercise))

    fun togglePause(): Draft? = change(JSONObject().put("change", "togglePause"))
    fun workoutNote(note: String): Draft? = change(JSONObject().put("change", "workoutNote").put("note", note))
    fun exerciseNote(exercise: String, note: String): Draft? =
        change(JSONObject().put("change", "exerciseNote").put("exercise", exercise).put("note", note))
    fun restSeconds(exercise: String, seconds: Int): Draft? =
        change(JSONObject().put("change", "restSeconds").put("exercise", exercise).put("seconds", seconds))
    private fun change(args: JSONObject): Draft? = call("training.changeDraft", args)?.let(::parseDraft)

    fun selectExercise(exercise: String): Draft? =
        call("training.changeDraft", JSONObject().put("change", "selectExercise").put("exercise", exercise))?.let(::parseDraft)

    fun addSet(exercise: String): Draft? =
        call("training.changeDraft", JSONObject().put("change", "addSet").put("exercise", exercise))?.let(::parseDraft)

    fun addExercise(exerciseId: String): Draft? =
        call("training.changeDraft", JSONObject().put("change", "addExercise").put("exerciseId", exerciseId))
            ?.let(::parseDraft)

    /** Swaps an exercise (Q29, `NativeWorkoutEngine.replaceExercise` in the core). [standIn]: only because the machine was
     *  taken; [movesOn]: the guided page goes on with the replacement; [stepPrefs]: the wearer's weight steps. */
    fun replaceExercise(exercise: String, with: String, stepPrefs: JSONObject, standIn: Boolean = false, movesOn: Boolean = false): Draft? =
        call("training.changeDraft", JSONObject(stepPrefs.toString()).put("change", "replaceExercise").put("exercise", exercise)
            .put("exerciseId", with).put("standIn", standIn).put("movesOn", movesOn))?.let(::parseDraft)

    /** Joins an exercise and the next one into a superset, or dissolves the superset it is in (Q29). */
    fun supersetWithNext(exercise: String): Draft? =
        call("training.changeDraft", JSONObject().put("change", "supersetWithNext").put("exercise", exercise))?.let(::parseDraft)

    fun dissolveSuperset(exercise: String): Draft? =
        call("training.changeDraft", JSONObject().put("change", "dissolveSuperset").put("exercise", exercise))?.let(::parseDraft)

    /** One place up (-1) or down (+1) in the session. */
    fun moveExercise(exercise: String, offset: Int): Draft? =
        change(JSONObject().put("change", "moveExercise").put("exercise", exercise).put("offset", offset))
    /** Ends the exercise early; the focus moves on to the next exercise with open sets. */
    fun skipExercise(exercise: String): Draft? =
        change(JSONObject().put("change", "skipExercise").put("exercise", exercise))
    /** A set's phase (`work`, `warmup`) and intensifier (`none`, `failure`, `amrap`). */
    fun setKind(exercise: String, set: String, phase: String, intensifier: String): Draft? =
        change(JSONObject().put("change", "setKind").put("exercise", exercise).put("set", set)
            .put("phase", phase).put("intensifier", intensifier))
    /** A drop-set (`drop_set`) or rest-pause (`rest_pause`) segment right after the set. */
    fun technique(exercise: String, set: String, intensifier: String): Draft? =
        change(JSONObject().put("change", "technique").put("exercise", exercise).put("set", set)
            .put("intensifier", intensifier))
    fun duplicateSet(exercise: String, set: String): Draft? =
        change(JSONObject().put("change", "duplicateSet").put("exercise", exercise).put("set", set))
    /** A warm-up ramp from the first working set's load, on the wearer's own steps and weights; nothing without a load. */
    fun addWarmup(exercise: String): Draft? = change(JSONObject().put("change", "addWarmup").put("exercise", exercise))

    /** Starts the clock of a timed set or of held repetitions; the core refuses a set without a length to count. */
    fun startTimedSet(exercise: String, set: String): Draft? =
        change(JSONObject().put("change", "startTimedSet").put("exercise", exercise).put("set", set))
    /** Stops it, writes the time and ticks the set. */
    fun finishTimedSet(): Draft? = change(JSONObject().put("change", "finishTimedSet"))
    /** Seconds held at each repetition for every open working set of the exercise; zero takes the hold away. */
    fun holdPerRep(exercise: String, seconds: Int): Draft? =
        change(JSONObject().put("change", "holdPerRep").put("exercise", exercise).put("seconds", seconds))
    /** Joins any exercises of the session, wherever they stand. */
    fun formSuperset(exercises: List<String>): Draft? =
        change(JSONObject().put("change", "formSuperset").put("exercises", JSONArray(exercises)))
    /** Runs a superset against the clock ([plan] as the core's `CircuitPlan`, its `groupId` the superset). */
    fun setCircuit(plan: JSONObject): Draft? = change(JSONObject().put("change", "setCircuit").put("circuit", plan))
    fun removeCircuit(group: String): Draft? = change(JSONObject().put("change", "removeCircuit").put("group", group))
    fun startCircuit(group: String): Draft? = change(JSONObject().put("change", "startCircuit").put("group", group))
    fun logRound(group: String): Draft? = change(JSONObject().put("change", "logRound").put("group", group))
    fun undoRound(group: String): Draft? = change(JSONObject().put("change", "undoRound").put("group", group))
    fun finishCircuit(group: String, extraReps: Int?): Draft? =
        change(JSONObject().put("change", "finishCircuit").put("group", group).put("extraReps", extraReps ?: JSONObject.NULL))
    fun removeExercise(exercise: String): Draft? =
        call("training.changeDraft", JSONObject().put("change", "removeExercise").put("exercise", exercise))
            ?.let(::parseDraft)

    /** The current draft unchanged; null when no session is in progress. */
    fun draft(): Draft? = call("training.changeDraft", JSONObject().put("change", "none"))?.let(::parseDraft)

    /**
     * What finishing a workout did (`CoreTraining.FinishOutcome`). Four different failures used to arrive
     * as one false and were all shown as "mark at least one set as done", so a workout whose sets WERE all
     * ticked could not be finished and the message named the one thing that was not wrong (#43, #47).
     */
    enum class Finish { SAVED, NO_DRAFT, NO_COMPLETED_WORK, CLOCK_WENT_BACKWARDS, NOT_STORED, NO_CORE }

    fun finish(sessionRPE: Double?): Finish = finishSession(sessionRPE).outcome

    /** [outcome] with the saved session's id, for opening its page after the save (null when not saved). */
    data class Finished(val outcome: Finish, val sessionId: String?)

    fun finishSession(sessionRPE: Double?): Finished =
        call("training.finishDraft", JSONObject().put("sessionRPE", sessionRPE ?: JSONObject.NULL))?.let { json ->
            Finished(parseFinished(json),
                     runCatching { JSONObject(json).optString("sessionId").takeIf { it.isNotEmpty() } }.getOrNull())
        } ?: Finished(Finish.NO_CORE, null)

    fun discard(draftId: String): Boolean =
        call("training.discardDraft", JSONObject().put("id", draftId))?.contains("true") == true

    /**
     * Creates or, with [id], edits a routine: exercises it already had keep their planned sets, new ones get the Apple
     * editor's defaults, and [weekdays] (ISO, Monday 1) schedule it on exactly those days.
     */
    fun createRoutine(title: String, exerciseIds: List<String>, id: String? = null, weekdays: List<Int>? = null): Boolean =
        call("training.createRoutine", JSONObject().put("title", title).put("exerciseIds", JSONArray(exerciseIds))
            .apply { if (id != null) put("id", id) }
            .apply { if (weekdays != null) put("weekdays", JSONArray(weekdays)) })?.contains("true") == true

    fun duplicateRoutine(id: String, title: String): Boolean =
        call("training.duplicateRoutine", JSONObject().put("id", id).put("title", title))?.contains("true") == true

    fun starters(): List<Starter> = call("training.starters")?.takeIf { it.startsWith("[") }?.let { json ->
        JSONArray(json).objects().map { Starter(it.getInt("index"), it.getString("title"), it.optJSONArray("exercises").strings()) }
    }.orEmpty()

    fun addStarter(index: Int): Boolean =
        call("training.addStarter", JSONObject().put("index", index))?.contains("true") == true

    /** Replaces the weekly schedule: routine ids per ISO weekday (Monday 1). */
    fun setSchedule(days: Map<Int, List<String>>): Boolean =
        call("training.setSchedule", JSONObject().put("days", JSONObject().apply {
            days.forEach { (weekday, ids) -> put(weekday.toString(), JSONArray(ids)) }
        }))?.contains("true") == true

    fun deleteRoutine(id: String): Boolean =
        call("training.deleteRoutine", JSONObject().put("id", id))?.contains("true") == true

    internal fun parseFinished(json: String): Finish = runCatching {
        val o = JSONObject(json)
        if (o.has("error")) return@runCatching Finish.NO_CORE
        when (o.optString("reason")) {
            "saved" -> Finish.SAVED
            "noDraft" -> Finish.NO_DRAFT
            "noCompletedWork" -> Finish.NO_COMPLETED_WORK
            "clockWentBackwards" -> Finish.CLOCK_WENT_BACKWARDS
            "notStored" -> Finish.NOT_STORED
            else -> Finish.NO_CORE
        }
    }.getOrDefault(Finish.NO_CORE)

    internal fun parseSnapshot(json: String): Snapshot? {
        if (json == "null" || json.contains("\"error\"")) return null
        val o = JSONObject(json)
        val exercises = o.optJSONArray("exercises").objects().map {
            Exercise(it.getString("id"), it.getString("title"), it.optStringOrNull("primaryMuscleId"),
                it.optString("mode", "weight_reps"), it.optBoolean("isUnilateral"))
        }
        val plan = o.getJSONObject("plan")
        val routineMuscles = o.optJSONObject("routineMuscles")
        val routineWeekdays = o.optJSONObject("routineWeekdays")
        val routines = plan.optJSONArray("routines").objects().map {
            val id = it.getString("id")
            Routine(id, it.getString("title"),
                    it.optJSONArray("exercises").objects().map { e -> e.getString("exerciseId") },
                    routineMuscles?.optJSONObject(id).doubles(),
                    routineWeekdays?.optJSONArray(id).ints())
        }
        val week = o.optJSONArray("week").objects().map {
            PlannedDay(it.getString("day"), it.getInt("weekday"), it.getBoolean("isToday"),
                       it.optJSONArray("routineIds").strings(),
                       (it.optJSONArray("openRoutineIds") ?: it.optJSONArray("routineIds")).strings())
        }
        val sessions = o.optJSONArray("strength").objects().map {
            Session(it.getString("id"), it.getString("title"), it.getLong("startTs"), it.getDouble("durationS"),
                    it.getInt("workingSets"), it.getDouble("volumeKg"), it.optInt("exerciseCount"),
                    it.optJSONArray("lines").objects().map { l ->
                        ExerciseLine(l.getString("title"), l.optJSONArray("sets").objects().map { st ->
                            SetLine(st.optDoubleOrNull("weightKg"), st.optIntOrNull("reps"), st.optDoubleOrNull("durationS"),
                                    st.optDoubleOrNull("distanceM"))
                        })
                    })
        }
        val activity = o.optJSONArray("activity").objects().map { ActivityDay(it.getString("day"), it.getDouble("minutes")) }
        val m = o.optJSONObject("muscles") ?: JSONObject()
        fun coverage(key: String) = m.optJSONObject(key)?.let {
            Coverage(it.optInt("workingSets"), it.optInt("mappedSets"), it.optInt("ratedSets"))
        } ?: Coverage(0, 0, 0)
        fun evidence(a: JSONArray?) = a.objects().map { Evidence(it.getString("exercise"), it.getString("session")) }
        val muscles = MuscleAnalytics(
            balance = m.optJSONArray("balance").objects().map {
                Balance(it.getString("muscleId"), it.getDouble("effectiveSets"), it.getDouble("share"),
                        it.optDoubleOrNull("usualShare"), it.getString("state"), evidence(it.optJSONArray("evidence")))
            },
            balanceCoverage = coverage("balanceCoverage"), personalBaseline = m.optBoolean("personalBaseline"),
            fatigue = m.optJSONArray("fatigue").objects().map {
                Fatigue(it.getString("muscleId"), it.getDouble("relative"), it.getDouble("tauHours"),
                        it.optBoolean("personal"), evidence(it.optJSONArray("evidence")))
            },
            fatigueCoverage = coverage("fatigueCoverage"),
            strength = m.optJSONArray("strength").objects().map {
                Strength(it.getString("muscleId"), it.optDoubleOrNull("slopePerWeek"), it.getString("direction"),
                         it.optJSONArray("exercises").objects().map { e ->
                             StrengthExercise(e.getString("title"), e.optInt("points"), e.optDoubleOrNull("slopePerWeek"),
                                              e.optBoolean("unclear"))
                         })
            },
            strengthCoverage = coverage("strengthCoverage"),
        )
        val tonnes = o.optJSONArray("weeklyTonnes")?.let { a -> (0 until a.length()).map { a.getDouble(it) } }.orEmpty()
        val change = if (o.has("fourWeekChange") && !o.isNull("fourWeekChange")) o.getInt("fourWeekChange") else null
        return Snapshot(exercises, routines, week, sessions, o.has("draft") && !o.isNull("draft"), activity, muscles,
                        tonnes, change)
    }

    internal fun parseDraft(json: String): Draft? {
        if (json == "null" || json.contains("\"error\"")) return null
        val o = JSONObject(json)
        return Draft(o.getString("id"), o.getString("title"), o.getLong("startedAt"),
            o.optJSONArray("exercises").objects().map { e ->
                DraftExercise(e.getString("id"), e.getString("exerciseId"), e.optInt("restSeconds", 90),
                    e.optJSONArray("sets").objects().map { s ->
                        DraftSet(s.getString("id"), s.optInt("index"), s.optString("phase") == "warmup",
                                 if (s.has("weightKg") && !s.isNull("weightKg")) s.getDouble("weightKg") else null,
                                 if (s.has("reps") && !s.isNull("reps")) s.getInt("reps") else null,
                                 s.optBoolean("isCompleted"), s.optIntOrNull("leftReps"), s.optIntOrNull("rightReps"),
                                 s.optIntOrNull("durationS"), s.optDoubleOrNull("distanceM"),
                                 s.optJSONObject("effort")?.optStringOrNull("scale"),
                                 s.optJSONObject("effort")?.optDoubleOrNull("value"),
                                 s.optString("intensifier", "none"), s.optStringOrNull("parentSetId"),
                                 s.optIntOrNull("holdPerRepS"), s.optIntOrNull("targetDurationS"))
                    }, e.optInt("warmupRestSeconds", 60), e.optStringOrNull("note"),
                    e.optJSONObject("equipmentSnapshot")?.optStringOrNull("loadSemantics"), e.optStringOrNull("supersetId"),
                    e.optStringOrNull("progressionReason"))
            }, o.optJSONObject("cursor")?.optStringOrNull("exerciseId"), o.optStringOrNull("note"),
            o.optString("state", "active") != "active",
            o.optJSONArray("circuits").objects().mapNotNull { it.optJSONObject("plan") },
            o.optJSONObject("timer")?.takeIf { it.optString("kind") == "timed_set" }?.optStringOrNull("setId"))
    }

    private fun JSONArray?.objects(): List<JSONObject> = if (this == null) emptyList() else (0 until length()).map { getJSONObject(it) }
    private fun JSONArray?.strings(): List<String> = if (this == null) emptyList() else (0 until length()).map { getString(it) }
    private fun JSONObject.optStringOrNull(key: String): String? = if (has(key) && !isNull(key)) getString(key) else null
    private fun JSONObject.optDoubleOrNull(key: String): Double? = if (has(key) && !isNull(key)) getDouble(key) else null
    private fun JSONObject.optIntOrNull(key: String): Int? = if (has(key) && !isNull(key)) getInt(key) else null
    private fun JSONObject?.doubles(): Map<String, Double> =
        if (this == null) emptyMap() else keys().asSequence().associateWith { getDouble(it) }
    private fun JSONArray?.ints(): List<Int> = if (this == null) emptyList() else (0 until length()).map { getInt(it) }

    /** "This joint hurts" (Q24, Q73) from the core: the reports to keep, the dialog title and up to five swaps. */
    data class JointPain(val reports: String, val title: String, val suggestions: List<Pair<String, String>>,
                         val library: String, val keep: String)

    fun jointPain(context: android.content.Context, exerciseId: String): JointPain? {
        val prefs = com.noop.ui.NoopPrefs.of(context)
        val equipment = effectiveEquipment(context).toList()
        val args = JSONObject().put("exerciseId", exerciseId).put("day", java.time.LocalDate.now().toString())
            .put("equipment", org.json.JSONArray(equipment))
            .apply { prefs.getString("training.jointPainReports", null)?.let { put("reports", it) } }
        val o = call("training.jointPain", args)?.let { runCatching { JSONObject(it) }.getOrNull() } ?: return null
        prefs.edit().putString("training.jointPainReports", o.optString("reports", "[]")).apply()
        val a = o.optJSONArray("suggestions") ?: org.json.JSONArray()
        return JointPain(o.optString("reports"), o.optString("title"),
                         (0 until a.length()).map { a.getJSONArray(it).let { p -> p.getString(0) to p.getString(1) } },
                         o.optString("library"), o.optString("keep"))
    }

    /** The equipment in effect today (Q73) from the core: today's other place, or the usual selection. */
    fun effectiveEquipment(context: android.content.Context, usualPayload: String? = null): Set<String> {
        val prefs = com.noop.ui.NoopPrefs.of(context)
        val usual = (usualPayload ?: prefs.getString("training.availableEquipment", "").orEmpty())
            .lineSequence().filter { it.isNotBlank() }.toList()
        val o = equipmentRead(context, usual) ?: return usual.toSet()
        val a = o.optJSONArray("effective") ?: return usual.toSet()
        return (0 until a.length()).map(a::getString).toSet()
    }

    /** The places, today's choice and their words, as the core reads them (`training.equipment`). */
    fun equipmentRead(context: android.content.Context, usual: List<String>? = null): JSONObject? {
        val prefs = com.noop.ui.NoopPrefs.of(context)
        val list = usual ?: prefs.getString("training.availableEquipment", "").orEmpty().lineSequence().filter { it.isNotBlank() }.toList()
        val args = JSONObject().put("usual", org.json.JSONArray(list)).put("day", java.time.LocalDate.now().toString())
            .apply { prefs.getString("training.equipmentProfiles", null)?.let { put("profiles", it) } }
        return call("training.equipment", args)?.let { runCatching { JSONObject(it) }.getOrNull() }
    }
}
