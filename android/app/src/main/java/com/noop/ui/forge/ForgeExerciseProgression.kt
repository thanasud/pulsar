package com.noop.ui.forge

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.RemoveCircleOutline
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.noop.core.CorePlans
import com.noop.core.CoreStrengthRound
import com.noop.core.StudioText
import com.noop.ui.UnitFormatter
import com.noop.ui.UnitSystem
import org.json.JSONObject
import java.time.LocalDate

// Fork (DX23876): how one exercise moves on, as iOS `ExerciseProgressionSections.swift`: the method in a sentence, the few
// numbers it needs, the training max with its week, the exercise's own warm-up and the hold. Cards of the routine
// editor's exercise page; every edit is the core's (`plans.editRoutine`), which keeps what an edit does not name.
//
// Analysis migration required: no.

private const val TRAINING_MAX_SOURCE = "The shares are those of Jim Wendler's published 5/3/1 method. They are its rule, not a study result."
private val BACK_OFFS = listOf("none" to "None", "first_set" to "The first set's weight again", "light" to "Light, half of the training max")

@Composable
internal fun ExerciseProgressionCards(entry: CorePlans.RoutineExerciseDetail, onEdit: (String, JSONObject) -> Unit) {
    val context = LocalContext.current
    val units = strengthUnits()
    val usesWeight = entry.mode == "weight_reps"
    val now = entry.progression
    // The best single and the training max's next session, read again when the training max changes.
    var view by remember { mutableStateOf<CoreStrengthRound.TrainingMax?>(null) }
    val planText = now?.trainingMax?.toString()
    LaunchedEffect(entry.exerciseId, planText) {
        if (!usesWeight) return@LaunchedEffect
        val dismissed = dismissedTrainingWorkouts(context)
        view = core(context) { CoreStrengthRound.trainingMax(entry.exerciseId, planText?.let(::JSONObject), dismissed) }
    }
    fun change(edit: JSONObject.() -> Unit) = onEdit("exerciseProgression", JSONObject().put("value", true).apply(edit))
    fun setMax(plan: JSONObject) = change { put("trainingMax", plan) }

    ForgeCard(Modifier.fillMaxWidth()) {
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            CardTitle(StudioText.t("Progression"))
            MethodPicker(now?.policy, usesWeight) { policy ->
                if (policy == null) onEdit("exerciseProgression", JSONObject())
                else change {
                    put("policy", policy)
                    if (now == null) put("weightIncrementKg", TrainingStepPrefs.weightIncrementKg(context))
                    val best = view?.suggestedKg
                    if (policy == "training_max" && now?.trainingMax == null && best != null) {
                        put("trainingMax", newPlan(best, TrainingStepPrefs.weightIncrementKg(context)))
                    }
                }
            }
            if (now != null) ProgressionNumbers(now, usesWeight, units, ::change)
            view?.rangeText?.let { range ->
                FactRow(StudioText.t(if (view?.isRough == true) "Your best single, rough estimate" else "Your best single, estimate"), range)
            }
        }
    }
    if (now?.policy == "training_max") {
        TrainingMaxCard(now.trainingMax, view?.suggestedKg, units, TrainingStepPrefs.weightIncrementKg(context), ::setMax)
        view?.let { NextSessionCard(it) }
    }
    if (usesWeight) WarmupCard(entry, onEdit)
    if (!entry.unilateral && entry.mode in REPETITION_MODES) HoldCard(entry, onEdit)
}

private val REPETITION_MODES = setOf("weight_reps", "weighted_bodyweight", "assisted_bodyweight", "bodyweight_reps", "repetitions")

@Composable
private fun CardTitle(text: String) = Text(text, style = Forge.type.headline, color = Forge.colors.text)

@Composable
private fun FactRow(label: String, value: String) =
    Row(Modifier.fillMaxWidth().heightIn(min = 40.dp).semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.CenterVertically) {
        Text(label, style = Forge.type.subhead, color = Forge.colors.textSecondary, modifier = Modifier.weight(1f))
        Text(value, style = Forge.type.subhead.copy(fontFeatureSettings = "tnum"), color = Forge.colors.text)
    }

/** The methods in the core's words, the chosen one's sentence under it. */
@Composable
private fun MethodPicker(policy: String?, usesWeight: Boolean, onPick: (String?) -> Unit) {
    val context = LocalContext.current
    val words by produceState(emptyList<CoreStrengthRound.Choice>()) { value = core(context) { CoreStrengthRound.progressionChoices() } }
    val standard = StudioText.t("Use routine default")
    val options: List<String?> = listOf<String?>(null) + words.map { it.kind }.filter { it != "training_max" || usesWeight }
    fun title(kind: String?) = if (kind == null) standard else words.firstOrNull { it.kind == kind }?.title.orEmpty()
    SettingRow(StudioText.t("Method")) { MenuPicker(title(policy), options, { title(it) }, onPick) }
    words.firstOrNull { it.kind == policy }?.line?.takeIf { it.isNotEmpty() }?.let { ReportNote(it) }
}

@Composable
private fun ProgressionNumbers(p: CorePlans.Progression, usesWeight: Boolean, units: UnitSystem, change: (JSONObject.() -> Unit) -> Unit) {
    if (p.policy !in setOf("linear", "double_progression", "triple_progression", "greyskull_lp")) return
    if (p.policy == "double_progression" || p.policy == "triple_progression") {
        Count(StudioText.t("From %lld repetitions", p.repsMin), p.repsMin, 1..p.repsMax) { change { put("repsMin", it) } }
        Count(StudioText.t("Up to %lld repetitions", p.repsMax), p.repsMax, p.repsMin..50) { change { put("repsMax", it) } }
    }
    if (p.policy == "triple_progression") {
        Count(StudioText.t("Up to %lld more sets", p.extraSets), p.extraSets, 1..4) { change { put("extraSets", it) } }
    }
    if (usesWeight) WeightCount(StudioText.t("Weight step: %@", strengthWeight(p.weightIncrementKg, units)), p.weightIncrementKg, units,
                                lowest = if (units == UnitSystem.IMPERIAL) 1.0 else 0.5, highest = if (units == UnitSystem.IMPERIAL) 50.0 else 20.0) {
        change { put("weightIncrementKg", it) }
    }
}

/** A weight stepped in the wearer's own unit, half a kilogram or a pound at a time. */
@Composable
private fun WeightCount(label: String, kg: Double, units: UnitSystem, lowest: Double, highest: Double, onChange: (Double) -> Unit) {
    val step = if (units == UnitSystem.IMPERIAL) 1.0 else 0.5
    val shown = UnitFormatter.massValue(kg, units)
    fun to(value: Double) = onChange(TrainingSetInput.massForStore(value.coerceIn(lowest, highest), units))
    StepperRow(label, shown > lowest + 0.01, shown < highest - 0.01, { to(shown - step) }, { to(shown + step) })
}

/** A new training max starts a new round from today (`TrainingMaxPlan`). */
private fun newPlan(kg: Double, stepKg: Double): JSONObject =
    JSONObject().put("trainingMaxKg", kg).put("from", LocalDate.now().toString()).put("incrementKg", stepKg)
        .put("lightWeek", true).put("lastSetOpen", true).put("backOff", "none").put("backOffSets", 5).put("backOffReps", 5)

@Composable
private fun TrainingMaxCard(plan: JSONObject?, suggestedKg: Double?, units: UnitSystem, stepKg: Double, onPlan: (JSONObject) -> Unit) {
    val current = plan?.optDouble("trainingMaxKg", 0.0) ?: 0.0
    fun with(key: String, value: Any) = plan?.let { onPlan(JSONObject(it.toString()).put(key, value)) }
    // A new number starts a new round from today; the other choices keep the round running.
    fun start(kg: Double) = onPlan(plan?.let { JSONObject(it.toString()).put("trainingMaxKg", kg).put("from", LocalDate.now().toString()) }
                                       ?: newPlan(kg, stepKg))
    ForgeCard(Modifier.fillMaxWidth()) {
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(StudioText.t("Training max"), style = Forge.type.headline, color = Forge.colors.text, modifier = Modifier.weight(1f))
                ExplainerInfoButton(StudioText.t("Where this comes from"), StudioText.t(TRAINING_MAX_SOURCE)) {}
            }
            WeightField(current, units, ::start)
            if (suggestedKg != null && kotlin.math.abs(suggestedKg - current) > 0.01) {
                StrengthButton(StudioText.t("Start from %@", strengthWeight(suggestedKg, units)), Modifier.fillMaxWidth()) { start(suggestedKg) }
            }
            if (plan != null) {
                val increment = plan.optDouble("incrementKg", stepKg)
                WeightCount(StudioText.t("After each round: +%@", strengthWeight(increment, units)), increment, units, 0.0,
                            if (units == UnitSystem.IMPERIAL) 20.0 else 10.0) { with("incrementKg", it) }
                ToggleRow(StudioText.t("Fourth week lighter"), null, plan.optBoolean("lightWeek", true)) { with("lightWeek", it) }
                ToggleRow(StudioText.t("Last set with as many as you have"), null, plan.optBoolean("lastSetOpen", true)) { with("lastSetOpen", it) }
                val backOff = plan.optString("backOff", "none")
                SettingRow(StudioText.t("Sets after it")) {
                    MenuPicker(StudioText.t(BACK_OFFS.firstOrNull { it.first == backOff }?.second ?: "None"), BACK_OFFS,
                               { StudioText.t(it.second) }) { with("backOff", it.first) }
                }
                if (backOff != "none") {
                    val sets = plan.optInt("backOffSets", 5); val reps = plan.optInt("backOffReps", 5)
                    Count(StudioText.t("%lld sets", sets), sets, 1..10) { with("backOffSets", it) }
                    Count(StudioText.t("%lld repetitions", reps), reps, 1..20) { with("backOffReps", it) }
                }
            }
        }
    }
}

/** The number itself, taken over with Done or when the field is left. */
@Composable
private fun WeightField(kg: Double, units: UnitSystem, onWeight: (Double) -> Unit) {
    val focus = LocalFocusManager.current
    val stored = if (kg > 0) strengthWeight(kg, units).substringBefore(' ') else ""
    var text by remember(stored) { mutableStateOf(stored) }
    // Taken over once: with Done, on leaving the field or on leaving the page.
    var taken by remember(stored) { mutableStateOf(stored) }
    fun take() {
        if (text == taken) return
        strengthKilograms(text, units)?.let { taken = text; onWeight(it) }
    }
    val leave by rememberUpdatedState(::take)
    DisposableEffect(Unit) { onDispose { leave() } }
    var focused by remember { mutableStateOf(false) }
    OutlinedTextField(text, { new -> text = new.filter { it.isDigit() || it == '.' || it == ',' }.take(7) }, singleLine = true,
                      colors = forgeFieldColors(), suffix = { Text(UnitFormatter.massUnit(units)) },
                      label = { Text(StudioText.t("Training max")) }, modifier = Modifier.fillMaxWidth().onFocusChanged {
                          if (focused && !it.isFocused) take()
                          focused = it.isFocused
                      },
                      keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal, imeAction = ImeAction.Done),
                      keyboardActions = KeyboardActions(onDone = { focus.clearFocus(); take() }))
}

@Composable
private fun NextSessionCard(view: CoreStrengthRound.TrainingMax) {
    val state = view.stateText ?: return
    if (view.setTexts.isEmpty()) return
    ForgeCard(Modifier.fillMaxWidth()) {
        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
            CardTitle(StudioText.t("Next session"))
            view.setTexts.forEachIndexed { i, text -> FactRow(StudioText.t("Set %lld", i + 1), text) }
            ReportNote(state)
        }
    }
}

// MARK: Warm-up and hold

@Composable
private fun WarmupCard(entry: CorePlans.RoutineExerciseDetail, onEdit: (String, JSONObject) -> Unit) {
    val prefs = rememberCorePrefs()
    val steps = entry.warmupSteps
    ForgeCard(Modifier.fillMaxWidth()) {
        ToggleRow(StudioText.t("Own warm-up for this exercise"), null, steps != null) { on ->
            onEdit("warmupSteps", JSONObject().apply { if (on) put("value", CorePlans.WarmupStep.wire(storedWarmupSteps(prefs.string(WARMUP_STEPS)))) })
        }
        if (steps != null) WarmupStepsRows(steps) { onEdit("warmupSteps", JSONObject().put("value", CorePlans.WarmupStep.wire(it))) }
    }
}

/** Where Settings keeps the warm-up every exercise gets (`WarmupSteps.settingsKey`). */
internal const val WARMUP_STEPS = "training.warmupSteps"

internal fun storedWarmupSteps(raw: String?): List<CorePlans.WarmupStep> =
    raw?.let { runCatching { CorePlans.WarmupStep.parse(org.json.JSONArray(it)) }.getOrNull() }?.takeIf { it.isNotEmpty() }
        ?: CorePlans.WarmupStep.STANDARD

/** The steps of a warm-up, each a share of the first working set and its repetitions. */
@Composable
internal fun WarmupStepsRows(steps: List<CorePlans.WarmupStep>, onSteps: (List<CorePlans.WarmupStep>) -> Unit) {
    steps.forEachIndexed { i, step ->
        fun replace(new: CorePlans.WarmupStep) = onSteps(steps.toMutableList().also { it[i] = new })
        // Fives from 20 to 90 %, and the step's own share when it lies between them (57.5 % reads as 58).
        val shares = (List(15) { 20 + it * 5 } + step.percent).distinct().sorted()
        Row(Modifier.fillMaxWidth().heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
            MenuPicker(StudioText.t("%lld %%", step.percent), shares, { StudioText.t("%lld %%", it) }) { replace(step.copy(share = it / 100.0)) }
            Text("×", style = Forge.type.body, color = Forge.colors.textSecondary, textAlign = TextAlign.Center, modifier = Modifier.width(32.dp))
            MenuPicker(step.reps.toString(), (1..20).toList(), { it.toString() }) { replace(step.copy(reps = it)) }
            Spacer(Modifier.weight(1f))
            if (steps.size > 1) IconButton(onClick = { onSteps(steps.filterIndexed { at, _ -> at != i }) }) {
                Icon(Icons.Rounded.RemoveCircleOutline, StudioText.t("Remove step %lld", i + 1), tint = Forge.colors.textSecondary)
            }
        }
    }
    if (steps.size < CorePlans.WarmupStep.MAXIMUM) TextButton(onClick = {
        val last = steps.lastOrNull() ?: CorePlans.WarmupStep(0.4, 8)
        onSteps(steps + CorePlans.WarmupStep(minOf(0.9, last.share + 0.1), maxOf(1, last.reps - 2)))
    }) { Text(StudioText.t("Add a step"), color = strengthAccent()) }
}

@Composable
private fun HoldCard(entry: CorePlans.RoutineExerciseDetail, onEdit: (String, JSONObject) -> Unit) {
    val hold = entry.sets.firstOrNull { !it.isWarmup }?.holdPerRepS ?: 0
    ForgeCard(Modifier.fillMaxWidth()) {
        CardTitle(StudioText.t("Hold each repetition"))
        Count(holdLabel(hold), hold, 0..60) { onEdit("holdPerRep", JSONObject().put("value", it)) }
    }
}

// MARK: Circuits of a routine

/** The routine's supersets, each to tap and run as rounds on the clock (iOS "Supersets and circuits"). */
@Composable
internal fun RoutineCircuitsCard(routine: CorePlans.RoutineDetail, onEdit: (String, JSONObject) -> Unit) {
    val groups = routine.exercises.filter { it.supersetId != null }.groupBy { it.supersetId!! }
    if (groups.isEmpty()) return
    var open by remember { mutableStateOf<String?>(null) }
    fun circuit(group: String) = routine.circuits.firstOrNull { it.first.optString("groupId") == group }
    ForgeCard(Modifier.fillMaxWidth()) {
        CardTitle(StudioText.t("Supersets and circuits"))
        ReportNote(StudioText.t("Tap one to run it as rounds on the clock."))
        groups.forEach { (group, members) ->
            Column(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(role = Role.Button) { open = group },
                   verticalArrangement = Arrangement.Center) {
                Text(members.joinToString(" + ") { it.title }, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.text)
                Text(circuit(group)?.second ?: StudioText.t("Set by set, without a clock"), style = Forge.type.caption, color = Forge.colors.textSecondary)
            }
        }
    }
    open?.let { group ->
        val member = groups[group]?.firstOrNull()
        if (member != null) CircuitSetupSheet(group, circuit(group)?.first,
            onSave = { onEdit("circuit", JSONObject().put("exerciseEntryId", member.id).put("value", it)) },
            onRemove = { onEdit("circuit", JSONObject().put("exerciseEntryId", member.id)) }, onDismiss = { open = null })
    }
}
