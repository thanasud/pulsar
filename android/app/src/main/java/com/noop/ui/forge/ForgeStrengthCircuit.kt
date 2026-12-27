package com.noop.ui.forge

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.RadioButtonUnchecked
import androidx.compose.material.icons.rounded.Tune
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.noop.core.CoreStrengthRound
import com.noop.core.CoreTraining
import com.noop.core.StudioText
import com.noop.ui.UnitSystem
import org.json.JSONObject

// Fork (DX23876): circuits, supersets of any members, timed sets and held repetitions in the running session, as iOS
// `WorkoutCircuitViews.swift`. Each opens from the exercise's own menu; an ordinary set is logged exactly as before.
//
// Analysis migration required: no.

/** What [CircuitCard] can do, each one change to the draft. */
internal class CircuitActions(val edit: () -> Unit, val start: () -> Unit, val log: () -> Unit, val undo: () -> Unit,
                              val finish: (Int?) -> Unit)

/** A circuit on its clock: what is due, one big button for a finished round, and the result. */
@Composable
internal fun CircuitCard(circuit: CoreStrengthRound.Circuit, stations: List<Pair<String, String>>, actions: CircuitActions) {
    var asksForReps by remember { mutableStateOf(false) }
    ForgeCard(Modifier.fillMaxWidth(), radius = ForgeMetrics.groupedRadius) {
        Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(circuit.title, style = Forge.type.headline, color = Forge.colors.text)
                    Text(circuit.line, style = Forge.type.caption, color = Forge.colors.textSecondary)
                }
                if (!circuit.isStarted) IconButton(onClick = actions.edit) {
                    Icon(Icons.Rounded.Tune, StudioText.t("Change the circuit"), tint = Forge.colors.textSecondary)
                }
            }
            val moment = circuit.moment
            when {
                circuit.result != null -> {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        Icon(Icons.Rounded.CheckCircle, contentDescription = null, tint = Forge.colors.charge, modifier = Modifier.size(18.dp))
                        Text(circuit.result, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.charge)
                    }
                    if (circuit.roundsDone > 0) StrengthRowAction(StudioText.t("Undo last round"), onClick = actions.undo)
                }
                circuit.isRunning && moment != null -> {
                    CircuitClockRow(circuit, moment)
                    CircuitStations(stations, moment.station)
                    CircuitFilledButton(StudioText.t("Round done"), actions.log)
                    Row(Modifier.fillMaxWidth()) {
                        if (circuit.roundsDone > 0) StrengthRowAction(StudioText.t("Undo last round"), onClick = actions.undo)
                        Spacer(Modifier.weight(1f))
                        // Only a circuit for time leaves a round half done that counts.
                        StrengthRowAction(StudioText.t("Finish")) {
                            if (circuit.kind == "rounds_in_time") asksForReps = true else actions.finish(null)
                        }
                    }
                }
                else -> {
                    CircuitStations(stations, null)
                    CircuitFilledButton(StudioText.t("Start"), actions.start)
                }
            }
        }
    }
    if (asksForReps) ExtraRepsDialog(onDismiss = { asksForReps = false }) { asksForReps = false; actions.finish(it) }
}

@Composable
private fun CircuitClockRow(circuit: CoreStrengthRound.Circuit, moment: CoreStrengthRound.CircuitMoment) {
    val label = if (moment.countsDown) StudioText.t("Time remaining") else StudioText.t("Time so far")
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(workoutClock(moment.shown.toLong()), color = if (moment.isResting) Forge.colors.textSecondary else Forge.colors.text,
             style = Forge.type.title1.copy(fontSize = 48.sp, fontFeatureSettings = "tnum"),
             modifier = Modifier.weight(1f).semantics { contentDescription = label })
        Column(horizontalAlignment = Alignment.End) {
            Text(when {
                moment.isOver -> StudioText.t("Time is up")
                moment.isResting -> StudioText.t("Rest time")
                else -> StudioText.t("Round %lld", moment.round)
            }, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.text)
            Text(StudioText.t("%lld done", circuit.roundsDone), style = Forge.type.caption, color = Forge.colors.textSecondary)
        }
    }
}

/** 60 dp high: pressed between two exercises, out of breath. */
@Composable
private fun CircuitFilledButton(title: String, onClick: () -> Unit) {
    Box(Modifier.fillMaxWidth().heightIn(min = 60.dp).background(Forge.colors.accent, RoundedCornerShape(18.dp))
            .clickable(role = Role.Button, onClick = onClick), contentAlignment = Alignment.Center) {
        Text(title, style = Forge.type.headline, color = Forge.colors.onAccent)
    }
}

@Composable
private fun CircuitStations(stations: List<Pair<String, String>>, current: Int?) {
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        stations.forEachIndexed { index, (title, detail) ->
            val due = current == null || index == current
            Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(title, style = Forge.type.subhead.copy(fontWeight = if (index == current) FontWeight.Bold else FontWeight.Normal),
                     color = if (due) Forge.colors.text else Forge.colors.textTertiary, modifier = Modifier.weight(1f))
                Text(detail, style = Forge.type.caption.copy(fontFeatureSettings = "tnum"), color = Forge.colors.textSecondary)
            }
        }
    }
}

@Composable
private fun ExtraRepsDialog(onDismiss: () -> Unit, onFinish: (Int?) -> Unit) {
    var text by remember { mutableStateOf("") }
    AlertDialog(onDismissRequest = onDismiss, containerColor = Forge.colors.surface,
        title = { Text(StudioText.t("Repetitions of the last round"), style = Forge.type.headline, color = Forge.colors.text) },
        text = {
            OutlinedTextField(text, { new -> text = new.filter(Char::isDigit).take(4) }, singleLine = true, colors = forgeFieldColors(),
                              label = { Text(StudioText.t("Repetitions")) },
                              keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number), modifier = Modifier.fillMaxWidth())
        },
        confirmButton = { TextButton(onClick = { onFinish(text.toIntOrNull()?.takeIf { it > 0 }) }) { Text(StudioText.t("Finish")) } },
        dismissButton = { TextButton(onClick = onDismiss) { Text(StudioText.t("Cancel")) } })
}

/** What one round asks of a station: its next open working set, else its last, in the wearer's units. */
internal fun stationDetail(exercise: CoreTraining.DraftExercise, columns: List<TrainingSetInput>, units: UnitSystem): String {
    val work = exercise.sets.filter { !it.warmup }
    val set = work.firstOrNull { !it.done } ?: work.lastOrNull() ?: return ""
    val reps = if (TrainingSetInput.Left in columns) listOfNotNull(set.leftReps ?: set.reps, set.rightReps ?: set.reps).joinToString("/")
               else set.reps?.toString().orEmpty()
    val parts = listOfNotNull(
        reps.ifEmpty { null },
        (set.durationS ?: set.targetDurationS)?.takeIf { TrainingSetInput.Seconds in columns }?.let { workoutClock(it.toLong()) },
        set.weightKg?.takeIf { it > 0 && TrainingSetInput.Weight in columns }?.let { strengthWeight(it, units) })
    return parts.joinToString(" × ")
}

/** The circuit of a superset: which kind, and the one or two numbers that kind needs. [plan] is null for a new one. */
@Composable
internal fun CircuitSetupSheet(group: String, plan: JSONObject?, onSave: (JSONObject) -> Unit, onRemove: () -> Unit, onDismiss: () -> Unit) {
    val context = LocalContext.current
    val kinds by produceState(emptyList<CoreStrengthRound.Choice>()) { value = core(context) { CoreStrengthRound.circuitChoices() } }
    var kind by remember { mutableStateOf(plan?.optString("kind")?.ifEmpty { null } ?: "rounds_for_time") }
    var rounds by remember { mutableIntStateOf(plan?.optInt("rounds", 3) ?: 3) }
    var capped by remember { mutableStateOf(plan?.has("capSeconds") == true) }
    var minutes by remember { mutableIntStateOf(((plan?.optInt("capSeconds", 600) ?: 600) / 60).coerceAtLeast(1)) }
    var interval by remember { mutableIntStateOf(plan?.optInt("intervalSeconds", 60) ?: 60) }
    var work by remember { mutableIntStateOf(plan?.optInt("workSeconds", 20) ?: 20) }
    var rest by remember { mutableIntStateOf(plan?.optInt("restSeconds", 10) ?: 10) }
    val timed = kind == "rounds_in_time" || (kind == "rounds_for_time" && capped)
    StrengthSheet(StudioText.t("Circuit"), onDismiss, onConfirm = {
        onSave(JSONObject().put("groupId", group).put("kind", kind).put("rounds", rounds).put("intervalSeconds", interval)
                   .put("workSeconds", work).put("restSeconds", rest).apply { if (timed) put("capSeconds", minutes * 60) })
    }) {
        val chosen = kinds.firstOrNull { it.kind == kind }
        SettingRow(StudioText.t("Kind")) {
            MenuPicker(chosen?.title ?: "", kinds, { it.title }) { kind = it.kind }
        }
        chosen?.let { ReportNote(it.line) }
        if (kind != "rounds_in_time") Count(StudioText.t("Rounds: %lld", rounds), rounds, 1..99) { rounds = it }
        if (kind == "rounds_for_time") ToggleRow(StudioText.t("Time limit"), null, capped) { capped = it }
        if (timed) Count(StudioText.t("Minutes: %lld", minutes), minutes, 1..120) { minutes = it }
        if (kind == "on_the_minute") {
            Count(StudioText.t("A round every %@", workoutClock(interval.toLong())), interval, 15..900, 15) { interval = it }
        }
        if (kind == "intervals") {
            Count(StudioText.t("Work: %@", workoutClock(work.toLong())), work, 5..900, 5) { work = it }
            Count(StudioText.t("Rest: %@", workoutClock(rest.toLong())), rest, 0..900, 5) { rest = it }
        }
        if (plan != null) TextButton(onClick = { onRemove(); onDismiss() }) {
            Text(StudioText.t("Do it as a superset again"), color = ForgeTokens.Color.systemRed.resolve())
        }
    }
}

/** A counted value in its row, kept inside [range]. */
@Composable
internal fun Count(label: String, value: Int, range: IntRange, step: Int = 1, onChange: (Int) -> Unit) =
    StepperRow(label, value > range.first, value < range.last, { onChange((value - step).coerceIn(range)) },
               { onChange((value + step).coerceIn(range)) })

/** Ticks the exercises that belong together, wherever they stand in the session. */
@Composable
internal fun SupersetPickerSheet(entries: List<Pair<String, String>>, first: String, onForm: (List<String>) -> Unit, onDismiss: () -> Unit) {
    var chosen by remember { mutableStateOf(setOf(first)) }
    StrengthSheet(StudioText.t("Superset"), onDismiss, confirm = StudioText.t("Join"), canConfirm = chosen.size > 1,
                  onConfirm = { onForm(entries.map { it.first }.filter { it in chosen }) }) {
        entries.forEach { (id, title) ->
            val on = id in chosen
            Row(Modifier.fillMaxWidth().heightIn(min = 48.dp)
                    .toggleable(on, role = Role.Checkbox) { chosen = if (on) chosen - id else chosen + id },
                verticalAlignment = Alignment.CenterVertically) {
                Text(title, style = Forge.type.body, color = Forge.colors.text, modifier = Modifier.weight(1f))
                Icon(if (on) Icons.Rounded.CheckCircle else Icons.Rounded.RadioButtonUnchecked, contentDescription = null,
                     tint = if (on) strengthAccent() else Forge.colors.textTertiary)
            }
        }
        ReportNote(StudioText.t("They move together, and the rest comes after the last one."))
    }
}

/** Seconds held at the hard point of each repetition. */
@Composable
internal fun HoldPickerSheet(title: String, seconds: Int, onPick: (Int) -> Unit, onDismiss: () -> Unit) {
    var value by remember { mutableIntStateOf(seconds) }
    StrengthSheet(title, onDismiss, confirm = StudioText.t("Done"), onConfirm = { onPick(value) }) {
        Count(holdLabel(value), value, 0..60) { value = it }
        ReportNote(StudioText.t("Start the set from its Hold button and Forge counts every repetition for you."))
    }
}

internal fun holdLabel(seconds: Int): String =
    if (seconds == 0) StudioText.t("No hold") else StudioText.t("%lld s each repetition", seconds)

/** The running timed set, pinned where the rest runs: the time left, the held repetition in words, and Finish. */
@Composable
internal fun TimedSetDock(timed: CoreStrengthRound.TimedSet, onFinish: () -> Unit, modifier: Modifier = Modifier) {
    val label = StudioText.t("Time remaining")
    Row(modifier.fillMaxWidth().padding(horizontal = ForgeMetrics.screenPadding).padding(bottom = ForgeMetrics.space2)
            .background(Forge.colors.surfaceTop, RoundedCornerShape(20.dp))
            .border(1.dp, Forge.colors.border, RoundedCornerShape(20.dp)).padding(16.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(timed.hold ?: StudioText.t("Time"), style = Forge.type.caption.copy(fontWeight = FontWeight.SemiBold),
                 color = if (timed.hold == null) Forge.colors.textSecondary else Forge.colors.accent)
            Text(workoutClock((timed.remaining ?: 0).toLong()), color = Forge.colors.text,
                 style = Forge.type.title1.copy(fontSize = 30.sp, fontFeatureSettings = "tnum"),
                 modifier = Modifier.semantics { contentDescription = label })
        }
        Box(Modifier.heightIn(min = 48.dp).background(Forge.colors.accent, RoundedCornerShape(50))
                .clickable(role = Role.Button, onClick = onFinish).padding(horizontal = 20.dp), contentAlignment = Alignment.Center) {
            Text(StudioText.t("Finish"), style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.onAccent)
        }
    }
}
