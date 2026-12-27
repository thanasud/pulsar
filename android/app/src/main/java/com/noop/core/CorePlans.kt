package com.noop.core

import org.json.JSONArray
import org.json.JSONObject
import java.time.LocalDate

/**
 * Training plans through the shared core (`CorePlans` in NoopCore): the plans the wearer holds, what each
 * one amounts to in a week, the ready-made ones, the builder, the blocks a plan has run, and a session kept
 * as a routine.
 *
 * Nothing here decides anything. Which plan may be followed, how a plan is built, what a week adds up to and
 * what stands out about it are all the core's answers, so this and the Apple app say the same thing rather
 * than agreeing by accident. Blocking; call off the main thread.
 */
object CorePlans {

    data class Routine(val id: String, val title: String, val exerciseCount: Int, val minutes: Int,
                       /** ISO weekdays, Monday 1. */
                       val weekdays: List<Int>)

    data class Block(val weeks: Int, val progression: String, val deloadInFinalWeek: Boolean,
                     val deloadEveryWeeks: Int?, val deloadFactor: Double,
                     /** Null while the plan rests: a plan nobody follows has no week to report. */
                     val week: Int?, val isDeload: Boolean, val isFinished: Boolean,
                     /** The lifter's experience while the sets rise with the answers (`VolumeRampPlan`); null while they do not. */
                     val risingSets: String? = null)

    data class Plan(val id: String, val title: String, val kind: String, val notes: String?,
                    val isActive: Boolean, val sessionsPerWeek: Int?, val cardioMinutesPerWeek: Int?,
                    val originKind: String, val originName: String?, val originAttribution: String?,
                    val block: Block?, val routines: List<Routine>,
                    /** Weekday (ISO, Monday 1) to the routine ids planned on it. */
                    val days: Map<Int, List<String>>,
                    /** The goal with its urgency and the if-then plan (Q46), in the core's words. */
                    val goalLine: String? = null, val ifThenLine: String? = null,
                    /** Last week in two sentences (Q46), for a followed plan. */
                    val weekReview: List<String> = emptyList(),
                    /** "lighter week" and its sentence while this week's sessions are eased, in the core's words. */
                    val lighterWeek: String? = null, val lighterWeekDetail: String? = null,
                    /** The programme holding a Studio plan's strength routines: the Studio card shows those. */
                    val isStudioCarrier: Boolean = false,
                    /** The empty, unnamed plan every store starts with: no plan the wearer made. */
                    val isUntouchedHolder: Boolean = false) {
        val dayCount get() = days.count { it.value.isNotEmpty() }
    }

    /** One thing that stood out, with the figures it compared. The wording is the screen's. */
    data class Finding(val kind: String, val region: String? = null, val weeklySets: Double? = null,
                       val usualWeeklySets: Double? = null, val firstWeekday: Int? = null,
                       val secondWeekday: Int? = null, val routineId: String? = null,
                       val minutes: Int? = null, val askedMinutes: Int? = null)

    data class Review(val setsByRegion: Map<String, Double>, val minutesByRoutine: Map<String, Int>,
                      val sessionsPerWeek: Int, val findings: List<Finding>)

    data class Template(val id: String, val title: String, val summary: String, val daysPerWeek: Int,
                        val requiredEquipment: List<String>, val sourceName: String?,
                        val sourceAttribution: String?)

    data class BlockRun(val id: String, val startedOn: String, val endedOn: String?, val outcome: String,
                        val plannedSessions: Int?, val doneSessions: Int, val daysTrained: Int,
                        val workSets: Int, val loadKg: Double, val unpricedWorkSets: Int,
                        val deltaWorkSets: Int?, val deltaLoadKg: Double?, val strength: BlockStrength? = null)

    /** The strength half of a block's report (Q27), the iPhone's `BlockStrengthText.readout`. */
    data class BlockStrength(val title: String, val headline: String, val direction: String,
                             val lifts: List<BlockLift>, val suggestion: String, val protein: String?)
    data class BlockLift(val name: String, val text: String, val direction: String)


    data class SetPlan(val id: String, val phase: String, val weightKg: Double?, val repsMin: Int?,
                       val repsMax: Int?, val durationS: Int?, val holdPerRepS: Int? = null) {
        val isWarmup get() = phase == "warmup"
    }

    data class Progression(val policy: String, val weightIncrementKg: Double, val repsMin: Int,
                           val repsMax: Int, val failuresBeforeDeload: Int,
                           /** Sets a triple progression adds before the weight goes up. */
                           val extraSets: Int = 1,
                           /** The training max and its week as the core keeps them (`TrainingMaxPlan`). */
                           val trainingMax: JSONObject? = null)

    data class RoutineExerciseDetail(val id: String, val exerciseId: String, val title: String,
                                     val mode: String, val restSeconds: Int, val warmupRestSeconds: Int?,
                                     val supersetId: String?, val note: String?,
                                     /** Null when the exercise follows the routine's own default. */
                                     val progression: Progression?, val sets: List<SetPlan>,
                                     /** The exercise's own warm-up; null while it follows Settings. */
                                     val warmupSteps: List<WarmupStep>? = null, val unilateral: Boolean = false) {
        val workSets get() = sets.count { !it.isWarmup }
    }

    data class RoutineDetail(val id: String, val title: String, val notes: String?, val planId: String?,
                             val planTitle: String?, val weekdays: List<Int>, val minutes: Int,
                             val defaultProgression: Progression, val excludeFromProgression: Boolean,
                             val exercises: List<RoutineExerciseDetail>,
                             /** The supersets that run on the clock (`CircuitPlan`), each with its words. */
                             val circuits: List<Pair<JSONObject, String>> = emptyList())

    /** One step of a warm-up: its share of the first working set and its repetitions (`WarmupStep`). */
    data class WarmupStep(val share: Double, val reps: Int) {
        val percent get() = Math.round(share * 100).toInt()

        companion object {
            /** At most this many steps (`WarmupSteps.maximumSteps`). */
            const val MAXIMUM = 6
            /** Forge's own ramp (`WarmupSteps.standard`), shown while nothing else is stored. */
            val STANDARD = listOf(WarmupStep(0.35, 6), WarmupStep(0.575, 6), WarmupStep(0.8, 6))

            fun parse(a: JSONArray?): List<WarmupStep> = a.objects().map { WarmupStep(it.getDouble("share"), it.getInt("reps")) }
            fun wire(steps: List<WarmupStep>): JSONArray =
                JSONArray().apply { steps.forEach { put(JSONObject().put("share", it.share).put("reps", it.reps)) } }
        }
    }

    data class Snapshot(val plans: List<Plan>, val templates: List<Template>) {
        val activeStrength get() = plans.firstOrNull { it.isActive && it.kind == "strength" }
    }

    data class PreviewRoutine(val title: String, val minutes: Int, val lines: List<String>,
                              val entries: List<PreviewEntry> = emptyList(), val shownTitle: String = title,
                              /** The routine's id and the weekdays it falls on (Monday 1), from the plan's schedule. */
                              val id: String = "", val weekdays: List<Int> = emptyList())

    /** One exercise card on the board: why it is there and the slot a swap pins (`PlanReason`, `PlanPin`). */
    data class PreviewEntry(val exerciseId: String, val name: String, val sets: String, val reason: String?,
                            val pattern: String?, val occurrence: Int?,
                            val primary: List<String> = emptyList(), val secondary: List<String> = emptyList(),
                            /** The weight the plan carries for the first working set, when it carries one (L4). */
                            val targetKg: Double? = null)

    /** An exercise the wearer chose on the board, kept through every rebuild (`PlanPin`). */
    data class Pin(val pattern: String, val occurrence: Int, val exerciseId: String)

    /** The guided way (`PlanIntake`): the cards still to ask, when the plan shows, the prefill and the levers. */
    data class Intake(val cards: List<String>, val planVisibleAfter: Int, val daysPerWeek: Int, val minutes: Int,
                      val experience: String, val levers: List<String>, val regions: Map<String, String>,
                      /** The goal card asks how long the wearer has trained (no log yet). */
                      val asksExperience: Boolean = false,
                      /** Parts the wearer already spares (`BodyCare`). */
                      val spared: List<String> = emptyList(),
                      /** The ready-made programmes the goal card offers, the ones the safety layer holds back left out. */
                      val templates: List<OfferedTemplate> = emptyList(),
                      /** The run and walk plans' days this week: weekday (Monday 1) to whether it is a key run. */
                      val endurance: Map<Int, Boolean> = emptyMap())

    /** A ready-made programme on the goal card, with the equipment the chosen place lacks for it. */
    data class OfferedTemplate(val id: String, val title: String, val summary: String, val daysPerWeek: Int,
                               val sourceName: String?, val missing: List<String>)

    /** A saved plan's answers, to open the board on it ("Adjust", `plans.reopen`). */
    data class Reopened(val planId: String, val title: String, val rebuilds: Boolean, val daysPerWeek: Int,
                        val minutes: Int, val experience: String, val emphasis: String, val weightStepKg: Double,
                        val focus: List<String>, val pins: List<Pin>, val templateId: String?, val goal: String?,
                        val place: String?, val cue: String?, val dueDay: String?, val important: Boolean,
                        val blockWeeks: Int?, val weekdays: List<Int>?)

    /** "Lighter week?" for the plan being followed (`plans.lighterWeek`). */
    data class LighterWeek(val planId: String, val names: List<String>, val throughDay: String)

    /** "Did the weights fit?" (`plans.testWeek`): one suggestion per lift whose logged weight differs. */
    data class TestWeek(val planId: String, val suggestions: List<TestSuggestion>)
    data class TestSuggestion(val entryId: String, val name: String, val loggedKg: Double, val suggestedKg: Double)

    /** The newest top working set of one exercise, for the board's "last time" (`plans.lastTimes`). */
    data class LastTime(val weightKg: Double?, val reps: Int?, val durationS: Int?)

    /** A plan the builder produced that nobody has saved yet. */
    data class Preview(val title: String, val routines: List<PreviewRoutine>, val review: Review,
                       /** The weekly hard-set range for the plan's experience and its sentence (Q21, Q22). */
                       val volumeRange: IntRange? = null, val volumeNote: String? = null,
                       /** The safety layer's lines above the plan (`PlanNote`); "stopped" comes with no routines. */
                       val notes: List<String> = emptyList(),
                       /** The plan's id once saving wrote it. */
                       val savedId: String? = null,
                       /** Every session's day in the split's order (Monday 1), empty sessions included (`weekdays`). */
                       val sessionWeekdays: List<Int> = emptyList(),
                       /** The same band for each body region (`VolumeTargets.range(_:region:)`), by region name. */
                       val regionRanges: Map<String, IntRange> = emptyMap())

    private fun call(op: String, args: JSONObject = JSONObject()): String? =
        if (SwiftCore.available) SwiftCore.call(op, args.toString()) else null

    private fun today(): String = LocalDate.now().toString()

    // MARK: Reads

    fun snapshot(): Snapshot? =
        call("plans.snapshot", JSONObject().put("day", today()))?.let { json ->
            runCatching {
                val o = JSONObject(json)
                Snapshot(o.optJSONArray("plans").objects().map(::parsePlan),
                         o.optJSONArray("templates").objects().map(::parseTemplate))
            }.getOrNull()
        }

    /** What a plan amounts to in a week. [minutes] is what the wearer said a session may take, if anything. */
    fun review(planId: String, minutes: Int? = null): Review? =
        call("plans.review", JSONObject().put("id", planId)
            .apply { if (minutes != null) put("minutes", minutes) })
            ?.let { json -> runCatching { parseReview(JSONObject(json)) }.getOrNull() }

    fun blockRuns(planId: String, weightKg: Double? = null): List<BlockRun> =
        call("plans.blockRuns", JSONObject().put("id", planId).put("day", today())
            .apply { if (weightKg != null && weightKg > 0) put("weightKg", weightKg) })
            ?.let { json ->
                runCatching { JSONArray(json).objects().map(::parseRun) }.getOrNull()
            } ?: emptyList()

    // MARK: Writes

    /**
     * Creates or edits a plan. Only the fields given are changed, so a rename sends a title alone.
     * Returns the plan's id.
     */
    fun save(id: String? = null, title: String? = null, kind: String? = null, notes: String? = null,
             sessionsPerWeek: Int? = null, cardioMinutesPerWeek: Int? = null,
             blockWeeks: Int? = null, deloadInFinalWeek: Boolean? = null, deloadEveryWeeks: Int? = null,
             blockProgression: String? = null, clearBlock: Boolean = false,
             targets: Boolean = false,
             /** `beginner`, `intermediate` or `advanced` lets the block's sets rise with the answers; "" turns it off. */
             risingSets: String? = null): String? {
        val args = JSONObject()
        if (id != null) args.put("id", id)
        if (title != null) args.put("title", title)
        if (kind != null) args.put("kind", kind)
        if (notes != null) args.put("notes", notes)
        if (targets) {
            args.put("sessionsPerWeek", sessionsPerWeek ?: JSONObject.NULL)
            args.put("cardioMinutesPerWeek", cardioMinutesPerWeek ?: JSONObject.NULL)
        }
        // A block is only touched when the caller says so: `clearBlock` removes it, a week count sets it.
        if (clearBlock) args.put("blockWeeks", 0)
        else if (blockWeeks != null) {
            args.put("blockWeeks", blockWeeks)
            if (deloadInFinalWeek != null) args.put("deloadInFinalWeek", deloadInFinalWeek)
            args.put("deloadEveryWeeks", deloadEveryWeeks ?: JSONObject.NULL)
            if (blockProgression != null) args.put("blockProgression", blockProgression)
            if (risingSets != null) args.put("risingSets", risingSets)
        }
        return call("plans.save", args)?.let {
            runCatching { JSONObject(it).optString("id").ifEmpty { null } }.getOrNull()
        }
    }

    /** Takes a plan up. The day is this device's own, which is what a block counts from. */
    fun activate(id: String): Boolean =
        call("plans.activate", JSONObject().put("id", id).put("day", today()))?.contains("true") == true

    /** Runs a followed plan's block again from today (the block report's "carry on", Q46). */
    fun restartBlock(id: String): Boolean =
        call("plans.restartBlock", JSONObject().put("id", id).put("day", today()))?.contains("true") == true

    fun deactivate(id: String): Boolean =
        call("plans.deactivate", JSONObject().put("id", id).put("day", today()))?.contains("true") == true

    fun delete(id: String): Boolean =
        call("plans.delete", JSONObject().put("id", id))?.contains("true") == true

    fun duplicate(id: String, title: String): String? =
        call("plans.duplicate", JSONObject().put("id", id).put("title", title))?.let {
            runCatching { JSONObject(it).optString("id").ifEmpty { null } }.getOrNull()
        }

    /**
     * Builds a plan from the wearer's answers. With [save] false it is only shown, which is what the
     * wizard's preview is: nothing is written until they say so.
     */
    fun build(daysPerWeek: Int, equipment: List<String>, experience: String, emphasis: String,
              minutes: Int, weightStepKg: Double, blockWeeks: Int? = null, title: String? = null,
              save: Boolean = false, activate: Boolean = false, goal: String? = null, dueDay: String? = null,
              important: Boolean = false, cue: String? = null, place: String? = null,
              focus: List<String> = emptyList(), spare: List<String> = emptyList(),
              pins: List<Pin> = emptyList(), equipmentProfiles: String? = null, safety: String? = null,
              age: Int? = null, endurance: Map<Int, Boolean> = emptyMap(), weekdays: List<Int>? = null,
              template: String? = null, planId: String? = null, makeOwn: Boolean = false,
              coachBrief: Boolean = false, recommended: List<String> = emptyList()): Preview? {
        val args = JSONObject()
            .put("daysPerWeek", daysPerWeek).put("equipment", JSONArray(equipment))
            .put("experience", experience).put("emphasis", emphasis)
            .put("minutes", minutes).put("weightStepKg", weightStepKg)
            .put("save", save).put("activate", activate).put("day", today())
        if (blockWeeks != null) args.put("blockWeeks", blockWeeks)
        if (title != null) args.put("title", title)
        goal?.let { args.put("goal", it).put("important", important) }
        dueDay?.let { args.put("dueDay", it) }
        cue?.let { args.put("cue", it) }
        place?.let { args.put("place", it) }
        args.put("focus", JSONArray(focus)).put("spare", JSONArray(spare))
        // With the saved profiles the core turns a picked place into its equipment (`PlanIntake.equipment`).
        if (place != null && equipmentProfiles != null) args.put("usePlace", true).put("profiles", equipmentProfiles)
        args.put("pins", JSONArray(pins.map {
            JSONObject().put("pattern", it.pattern).put("occurrence", it.occurrence).put("exerciseId", it.exerciseId)
        }))
        // The safety record with the health card's answers over it, so the board shows what they change at once.
        safety?.let { args.put("safety", it) }
        age?.let { args.put("age", it) }
        args.put("endurance", JSONObject().apply { endurance.forEach { (d, key) -> put("$d", key) } })
        weekdays?.let { args.put("weekdays", JSONArray(it)) }
        template?.let { args.put("template", it) }
        planId?.let { args.put("planId", it).put("makeOwn", makeOwn) }
        // The coach's brief shapes the request in the core (wished and avoided exercises, the chosen critiques).
        if (coachBrief) args.put("coachBrief", true).put("recommended", JSONArray(recommended))
        return call("plans.build", args)?.let { json ->
            runCatching {
                val o = JSONObject(json)
                if (o.has("error")) return@runCatching null
                Preview(o.optString("title"),
                        o.optJSONArray("routines").objects().map {
                            PreviewRoutine(it.optString("title"), it.optInt("minutes"),
                                           it.optJSONArray("lines").strings(),
                                           it.optJSONArray("entries").objects().map { e ->
                                               PreviewEntry(e.optString("exerciseId"), e.optString("name"),
                                                            e.optString("sets"), e.optStringOrNull("reason"),
                                                            e.optStringOrNull("pattern"), e.optIntOrNull("occurrence"),
                                                            e.optJSONArray("primary").strings(),
                                                            e.optJSONArray("secondary").strings(),
                                                            e.optDoubleOrNull("targetKg"))
                                           },
                                           it.optString("shownTitle").ifEmpty { it.optString("title") },
                                           it.optString("id"), it.optJSONArray("weekdays").ints())
                        },
                        parseReview(o.getJSONObject("review")),
                        o.optJSONArray("volumeRange")?.takeIf { it.length() == 2 }?.let { it.getInt(0)..it.getInt(1) },
                        o.optString("volumeNote").takeIf { o.has("volumeNote") && !o.isNull("volumeNote") },
                        o.optJSONArray("notes").strings(), o.optStringOrNull("savedId"),
                        o.optJSONArray("sessionWeekdays")?.ints().orEmpty(),
                        o.optJSONObject("regionRanges")?.let { ranges ->
                            ranges.keys().asSequence().mapNotNull { key ->
                                ranges.optJSONArray(key)?.takeIf { it.length() == 2 }?.let { key to (it.getInt(0)..it.getInt(1)) }
                            }.toMap()
                        }.orEmpty())
            }.getOrNull()
        }
    }

    /** One point the coach disagreed with: the wish, the recommendation and why, each side's value for its lever. */
    data class Critique(val id: String, val lever: String, val wish: String, val recommendation: String, val why: String,
                        val wishValue: String?, val recommendedValue: String?)

    /**
     * The coach's brief for the planner (`PlanCoachBrief`): its answers as the cards' prefill, its critiques, and the
     * health answers it suggests over the stored record, with the warning signs it heard in words.
     */
    data class CoachBrief(
        val goal: String?, val daysPerWeek: Int?, val minutes: Int?, val place: String?, val experience: String?,
        val emphasis: String?, val focus: List<String>, val spare: List<String>, val critiques: List<Critique>,
        val hasSuggestion: Boolean, val suggestedKnownCondition: Boolean?, val suggestedPulseMedication: Boolean?,
        val suggestedLifeState: String?, val heardSigns: List<String>, val heardWords: String,
    )

    /** The brief waiting for the planner (`plans.coachBrief`), or null when the coach left none. */
    fun coachBrief(safety: String): CoachBrief? =
        call("plans.coachBrief", JSONObject().put("safety", safety).put("day", today()))?.let { json ->
            runCatching {
                val o = JSONObject(json)
                val b = o.optJSONObject("brief") ?: return@runCatching null
                val ids = o.optJSONArray("critiqueIds").strings()
                val suggested = o.optStringOrNull("suggestedHealth")?.let { runCatching { JSONObject(it) }.getOrNull() }
                CoachBrief(
                    b.optStringOrNull("goal"), b.optIntOrNull("daysPerWeek"), b.optIntOrNull("minutes"),
                    b.optStringOrNull("place"), b.optStringOrNull("experience"), b.optStringOrNull("emphasis"),
                    b.optJSONArray("focus").strings(), b.optJSONArray("spare").strings(),
                    b.optJSONArray("critiques").objects().mapIndexed { i, c ->
                        Critique(ids.getOrNull(i) ?: "$i", c.optString("lever"), c.optString("wish"),
                                 c.optString("recommendation"), c.optString("why"),
                                 c.optStringOrNull("wishValue"), c.optStringOrNull("recommendedValue"))
                    },
                    suggested != null,
                    suggested?.let { if (it.has("knownCondition") && !it.isNull("knownCondition")) it.getBoolean("knownCondition") else null },
                    suggested?.let { if (it.has("pulseMedication") && !it.isNull("pulseMedication")) it.getBoolean("pulseMedication") else null },
                    suggested?.optStringOrNull("lifeState"),
                    o.optJSONArray("heardSigns").strings(), o.optString("heardWords"),
                )
            }.getOrNull()
        }

    /** The brief has been used or put aside: the next plan starts from a new talk (`plans.clearCoachBrief`). */
    fun clearCoachBrief() { call("plans.clearCoachBrief") }

    /** The guided way's and the board's words, from the catalogue the iPhone reads (`plans.boardTexts`). */
    fun boardTexts(): Map<String, String> =
        call("plans.boardTexts")?.let { json ->
            runCatching { JSONObject(json).let { o -> o.keys().asSequence().associateWith { o.optString(it) } } }.getOrNull()
        }.orEmpty()

    /** The guided way from what the store knows plus Android's own settings (`plans.intake`). */
    fun intake(equipmentKnown: Boolean, healthAnswered: Boolean, hasEatingPlan: Boolean, detailed: Boolean,
               muscleIds: List<String>, bodyCare: String? = null, safety: String? = null, age: Int? = null,
               equipment: List<String> = emptyList(), firstWeekday: Int = 2, template: String? = null,
               place: String? = null, profiles: String? = null): Intake? =
        call("plans.intake", JSONObject().put("day", today()).put("equipmentKnown", equipmentKnown)
            .put("healthAnswered", healthAnswered).put("hasEatingPlan", hasEatingPlan).put("detailed", detailed)
            .put("muscleIds", JSONArray(muscleIds)).put("equipment", JSONArray(equipment))
            .put("firstWeekday", firstWeekday).put("template", template ?: "")
            .apply {
                bodyCare?.let { put("bodyCare", it) }; safety?.let { put("safety", it) }; age?.let { put("age", it) }
                place?.let { put("place", it) }; profiles?.let { put("profiles", it) }
            }
        )?.let { json ->
            runCatching {
                val o = JSONObject(json)
                val regions = o.optJSONObject("regions")
                val endurance = o.optJSONObject("endurance")
                Intake(o.optJSONArray("cards").strings(), o.optInt("planVisibleAfter"), o.optInt("daysPerWeek", 3),
                       o.optInt("minutes", 60), o.optString("experience", "beginner"), o.optJSONArray("levers").strings(),
                       regions?.keys()?.asSequence()?.associateWith { regions.optString(it) }.orEmpty(),
                       o.optBoolean("asksExperience"), o.optJSONArray("spared").strings(),
                       o.optJSONArray("templates").objects().map {
                           OfferedTemplate(it.optString("id"), it.optString("title"), it.optString("summary"),
                                           it.optInt("daysPerWeek"), it.optStringOrNull("sourceName"),
                                           it.optJSONArray("missing").strings())
                       },
                       endurance?.keys()?.asSequence()?.mapNotNull { k -> k.toIntOrNull()?.let { it to endurance.optBoolean(k) } }
                           ?.toMap().orEmpty())
            }.getOrNull()
        }

    /** A saved plan's answers, to open the board on it ("Adjust"). */
    fun reopen(id: String, weightStepKg: Double): Reopened? =
        call("plans.reopen", JSONObject().put("id", id).put("weightStepKg", weightStepKg))?.let { json ->
            runCatching {
                val o = JSONObject(json)
                if (o.has("error")) return@runCatching null
                Reopened(o.optString("planId"), o.optString("title"), o.optBoolean("rebuilds"), o.optInt("daysPerWeek", 3),
                         o.optInt("minutes", 60), o.optString("experience", "beginner"), o.optString("emphasis", "balanced"),
                         o.optDouble("weightStepKg", 2.5), o.optJSONArray("focus").strings(),
                         o.optJSONArray("pins").objects().mapNotNull { p ->
                             val occurrence = p.optString("occurrence").toIntOrNull() ?: return@mapNotNull null
                             Pin(p.optString("pattern"), occurrence, p.optString("exerciseId"))
                         },
                         o.optStringOrNull("templateId"), o.optStringOrNull("goal"), o.optStringOrNull("place"),
                         o.optStringOrNull("cue"), o.optStringOrNull("dueDay"), o.optBoolean("important"),
                         o.optIntOrNull("blockWeeks"), o.optJSONArray("weekdays")?.ints())
            }.getOrNull()
        }

    /** "Lighter week?" for the plan being followed, or null when there is nothing to offer. */
    fun lighterWeek(dietPlan: String?): LighterWeek? =
        call("plans.lighterWeek", JSONObject().put("day", today()).apply { dietPlan?.let { put("dietPlan", it) } })
            ?.let { json ->
                runCatching {
                    val o = JSONObject(json)
                    if (!o.has("planId")) return@runCatching null
                    LighterWeek(o.optString("planId"), o.optJSONArray("names").strings(), o.optString("throughDay"))
                }.getOrNull()
            }

    fun answerLighterWeek(id: String, throughDay: String, take: Boolean): Boolean =
        call("plans.answerLighterWeek", JSONObject().put("id", id).put("throughDay", throughDay).put("take", take)
            .put("day", today()))?.contains("true") == true

    /** "Did the weights fit?" after the plan's first week, or null. */
    fun testWeek(weightStepKg: Double): TestWeek? =
        call("plans.testWeek", JSONObject().put("day", today()).put("weightStepKg", weightStepKg))?.let { json ->
            runCatching {
                val o = JSONObject(json)
                if (!o.has("planId")) return@runCatching null
                TestWeek(o.optString("planId"), o.optJSONArray("suggestions").objects().map {
                    TestSuggestion(it.optString("entryId"), it.optString("name"), it.optDouble("loggedKg"),
                                   it.optDouble("suggestedKg"))
                })
            }.getOrNull()
        }

    /** Takes the suggestions named in [take] (entry ids, possibly none) and closes the card. */
    fun answerTestWeek(id: String, take: List<String>, weightStepKg: Double): Boolean =
        call("plans.answerTestWeek", JSONObject().put("id", id).put("take", JSONArray(take)).put("day", today())
            .put("weightStepKg", weightStepKg))?.contains("true") == true

    /** The newest top working set of each exercise, for the board's "last time". */
    fun lastTimes(exerciseIds: List<String>, dismissed: List<String> = emptyList()): Map<String, LastTime> =
        call("plans.lastTimes", JSONObject().put("exerciseIds", JSONArray(exerciseIds)).put("dismissed", JSONArray(dismissed)))
            ?.let { json ->
                runCatching {
                    val o = JSONObject(json)
                    o.keys().asSequence().associateWith { k ->
                        val v = o.getJSONObject(k)
                        LastTime(v.optDoubleOrNull("weightKg"), v.optIntOrNull("reps"), v.optIntOrNull("durationS"))
                    }
                }.getOrNull()
            }.orEmpty()

    /** A plan's session on [plannedDay] will not happen, with an optional reason ([reason] null keeps none). */
    fun skipDay(plannedDay: String, routineId: String, reason: String?, undo: Boolean = false, firstWeekday: Int = 2): Boolean =
        call("plans.skipDay", JSONObject().put("plannedDay", plannedDay).put("routineId", routineId).put("undo", undo)
            .put("firstWeekday", firstWeekday).put("day", today()).apply { reason?.let { put("reason", it) } })
            ?.contains("true") == true

    /** The eating plan after the planner's eating card, to store under `food.plan`; null without a weight. */
    fun eatingGoal(goal: String, currentPlan: String?, weightKg: Double?): String? =
        call("plans.eatingGoal", JSONObject().put("goal", goal).put("day", today())
            .apply { currentPlan?.let { put("plan", it) }; weightKg?.let { put("weightKg", it) } })?.let { json ->
            runCatching { JSONObject(json).optString("plan").ifEmpty { null } }.getOrNull()
        }

    /** Other exercises for the same movement, by the logger's swap rule: (id, name). */
    fun swapOptions(exerciseId: String, equipment: List<String>): List<Pair<String, String>> =
        call("plans.swapOptions", JSONObject().put("exerciseId", exerciseId).put("equipment", JSONArray(equipment)))
            ?.let { json ->
                runCatching {
                    val a = JSONArray(json)
                    (0 until a.length()).mapNotNull { i -> a.optJSONArray(i)?.let { it.optString(0) to it.optString(1) } }
                }.getOrNull()
            }.orEmpty()

    /** The week strip of the guided way: ISO weekday (Monday 1) and the session's shown name, per training day. */
    fun weekShape(days: Int, emphasis: String): List<Pair<Int, String>> =
        call("plans.weekShape", JSONObject().put("days", days).put("emphasis", emphasis))
            ?.let { json ->
                runCatching {
                    val a = JSONArray(json)
                    (0 until a.length()).mapNotNull { i ->
                        a.optJSONArray(i)?.let { (it.optString(0).toIntOrNull() ?: return@let null) to it.optString(1) }
                    }
                }.getOrNull()
            }.orEmpty()

    /** Writes one of the ready-made plans, resting, and returns its id. */
    fun useTemplate(id: String, weightStepKg: Double): String? =
        call("plans.useTemplate", JSONObject().put("id", id).put("weightStepKg", weightStepKg))?.let {
            runCatching { JSONObject(it).optString("id").ifEmpty { null } }.getOrNull()
        }

    /** Keeps a session that has been done as a routine, in the plan the wearer picked. */
    fun routineFromWorkout(workoutId: String, title: String, planId: String?): Boolean =
        call("plans.routineFromWorkout", JSONObject().put("workoutId", workoutId).put("title", title)
            .apply { if (planId != null) put("planId", planId) })?.contains("true") == true

    // MARK: Parsing

    private fun parsePlan(o: JSONObject): Plan {
        val days = mutableMapOf<Int, List<String>>()
        o.optJSONObject("days")?.let { raw ->
            raw.keys().forEach { key ->
                key.toIntOrNull()?.let { days[it] = raw.optJSONArray(key).strings() }
            }
        }
        return Plan(
            o.getString("id"), o.optString("title"), o.optString("kind", "strength"),
            o.optStringOrNull("notes"), o.optBoolean("isActive"),
            o.optIntOrNull("sessionsPerWeek"), o.optIntOrNull("cardioMinutesPerWeek"),
            o.optString("originKind", "own"), o.optStringOrNull("originName"),
            o.optStringOrNull("originAttribution"),
            o.optJSONObject("block")?.let { b ->
                Block(b.optInt("weeks"), b.optString("progression", "none"),
                      b.optBoolean("deloadInFinalWeek"), b.optIntOrNull("deloadEveryWeeks"),
                      b.optDouble("deloadFactor", 0.9), b.optIntOrNull("week"),
                      b.optBoolean("isDeload"), b.optBoolean("isFinished"), b.optStringOrNull("risingSets"))
            },
            o.optJSONArray("routines").objects().map {
                Routine(it.getString("id"), it.optString("title"), it.optInt("exerciseCount"),
                        it.optInt("minutes"), it.optJSONArray("weekdays").ints())
            },
            days, o.optStringOrNull("goalLine"), o.optStringOrNull("ifThenLine"),
            o.optJSONArray("weekReview")?.strings().orEmpty(),
            o.optStringOrNull("lighterWeek"), o.optStringOrNull("lighterWeekDetail"),
            o.optBoolean("isStudioCarrier"), o.optBoolean("isUntouchedHolder"))
    }

    /** The builder's experience preset from the strength log (Q16): the level and the sentence that says why. */
    fun experienceSuggestion(): Pair<String, String>? =
        call("plans.experienceSuggestion", JSONObject().put("day", today()))?.takeIf { it != "null" }?.let { json ->
            runCatching { JSONObject(json).let { it.getString("experience") to it.getString("line") } }.getOrNull()
        }

    /** The builder's goal, cue and place choices, as (raw, words); a goal also carries the emphasis it suggests. */
    data class IntentChoices(val goalTitle: String, val whenTitle: String, val note: String,
                             val goals: List<List<String>>, val cues: List<List<String>>, val places: List<List<String>>)

    fun intentChoices(): IntentChoices? = call("plans.intentChoices", JSONObject())?.let { json ->
        runCatching {
            val o = JSONObject(json)
            fun lists(k: String) = o.optJSONArray(k)?.let { a -> (0 until a.length()).map { a.getJSONArray(it).strings() } }.orEmpty()
            IntentChoices(o.optString("goalTitle"), o.optString("whenTitle"), o.optString("note"),
                          lists("goals"), lists("cues"), lists("places"))
        }.getOrNull()
    }

    private fun parseTemplate(o: JSONObject) = Template(
        o.getString("id"), o.optString("title"), o.optString("summary"), o.optInt("daysPerWeek"),
        o.optJSONArray("requiredEquipment").strings(), o.optStringOrNull("sourceName"),
        o.optStringOrNull("sourceAttribution"))

    private fun parseReview(o: JSONObject): Review {
        val sets = mutableMapOf<String, Double>()
        o.optJSONObject("setsByRegion")?.let { raw -> raw.keys().forEach { sets[it] = raw.optDouble(it) } }
        val minutes = mutableMapOf<String, Int>()
        o.optJSONObject("minutesByRoutine")?.let { raw -> raw.keys().forEach { minutes[it] = raw.optInt(it) } }
        return Review(sets, minutes, o.optInt("sessionsPerWeek"),
                      o.optJSONArray("findings").objects().map {
                          Finding(it.optString("kind"), it.optStringOrNull("region"),
                                  it.optDoubleOrNull("weeklySets"), it.optDoubleOrNull("usualWeeklySets"),
                                  it.optIntOrNull("firstWeekday"), it.optIntOrNull("secondWeekday"),
                                  it.optStringOrNull("routineId"), it.optIntOrNull("minutes"),
                                  it.optIntOrNull("askedMinutes"))
                      })
    }

    private fun parseRun(o: JSONObject) = BlockRun(
        o.getString("id"), o.optString("startedOn"), o.optStringOrNull("endedOn"),
        o.optString("outcome", "running"), o.optIntOrNull("plannedSessions"), o.optInt("doneSessions"),
        o.optInt("daysTrained"), o.optInt("workSets"), o.optDouble("loadKg", 0.0),
        o.optInt("unpricedWorkSets"), o.optIntOrNull("deltaWorkSets"), o.optDoubleOrNull("deltaLoadKg"),
        o.optJSONObject("strength")?.let { st ->
            BlockStrength(st.optString("title"), st.optString("headline"), st.optString("direction"),
                          st.optJSONArray("lifts")?.objects()?.map { BlockLift(it.optString("name"), it.optString("text"),
                                                                                 it.optString("direction")) }.orEmpty(),
                          st.optString("suggestion"), st.optStringOrNull("protein"))
        })

    // MARK: One routine, in full

    /** Everything a routine holds, for the editor. */
    fun routine(id: String): RoutineDetail? =
        call("plans.routine", JSONObject().put("id", id))?.let { json ->
            runCatching {
                val o = JSONObject(json)
                if (o.has("error")) return@runCatching null
                RoutineDetail(
                    o.getString("id"), o.optString("title"), o.optStringOrNull("notes"),
                    o.optStringOrNull("planId"), o.optStringOrNull("planTitle"),
                    o.optJSONArray("weekdays").ints(), o.optInt("minutes"),
                    parseProgression(o.getJSONObject("defaultProgression")),
                    o.optBoolean("excludeFromProgression"),
                    o.optJSONArray("exercises").objects().map { e ->
                        RoutineExerciseDetail(
                            e.getString("id"), e.optString("exerciseId"), e.optString("title"),
                            e.optString("mode", "weight_reps"), e.optInt("restSeconds"),
                            e.optIntOrNull("warmupRestSeconds"), e.optStringOrNull("supersetId"),
                            e.optStringOrNull("note"),
                            e.optJSONObject("progression")?.let(::parseProgression),
                            e.optJSONArray("sets").objects().map { set ->
                                SetPlan(set.getString("id"), set.optString("phase", "work"),
                                        set.optDoubleOrNull("weightKg"), set.optIntOrNull("repsMin"),
                                        set.optIntOrNull("repsMax"), set.optIntOrNull("durationS"), set.optIntOrNull("holdPerRepS"))
                            },
                            e.optJSONArray("warmupSteps")?.let(WarmupStep::parse), e.optBoolean("isUnilateral"))
                    },
                    o.optJSONArray("circuits").objects().zip(o.optJSONArray("circuitTexts").strings()))
            }.getOrNull()
        }

    /** Creates a routine and gives back its id, so a screen can go on editing what it just made. */
    fun createRoutine(title: String, planId: String?): String? =
        call("plans.createRoutine", JSONObject().put("title", title)
            .apply { if (planId != null) put("planId", planId) })?.let {
            runCatching { JSONObject(it).optString("id").ifEmpty { null } }.getOrNull()
        }

    /**
     * One edit to a routine, applied and saved by the core.
     *
     * The screen names the operation and sends the values it changed; what a new set or a new exercise
     * starts out as is the core's decision, once, for both platforms.
     */
    fun editRoutine(op: String, routineId: String? = null, args: JSONObject = JSONObject()): Boolean {
        val payload = JSONObject().put("op", op)
        if (routineId != null) payload.put("routineId", routineId)
        args.keys().forEach { payload.put(it, args.get(it)) }
        return call("plans.editRoutine", payload)?.contains("true") == true
    }

    private fun parseProgression(o: JSONObject) = Progression(
        o.optString("policy", "off"), o.optDouble("weightIncrementKg", 2.5),
        o.optInt("repsMin", 6), o.optInt("repsMax", 10), o.optInt("failuresBeforeDeload", 3),
        o.optInt("extraSets", 1), o.optJSONObject("trainingMax"))

    private fun JSONArray?.objects(): List<JSONObject> =
        if (this == null) emptyList() else (0 until length()).map { getJSONObject(it) }

    private fun JSONArray?.strings(): List<String> =
        if (this == null) emptyList() else (0 until length()).map { getString(it) }

    private fun JSONArray?.ints(): List<Int> =
        if (this == null) emptyList() else (0 until length()).map { getInt(it) }

    private fun JSONObject.optStringOrNull(key: String): String? =
        if (isNull(key)) null else optString(key).ifEmpty { null }

    private fun JSONObject.optIntOrNull(key: String): Int? = if (isNull(key)) null else optInt(key)

    private fun JSONObject.optDoubleOrNull(key: String): Double? =
        if (isNull(key)) null else optDouble(key).takeIf { !it.isNaN() }
}
