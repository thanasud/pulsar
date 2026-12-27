package com.noop.ui.forge

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Group
import androidx.compose.material.icons.rounded.Healing
import androidx.compose.material.icons.rounded.HelpOutline
import androidx.compose.material.icons.rounded.Lightbulb
import androidx.compose.material.icons.rounded.Remove
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.noop.core.CoreTraining
import com.noop.core.CoreWorkoutDetail
import com.noop.core.StudioText
import com.noop.ui.UnitSystem
import com.noop.ui.forge.studio.studioOnAccent

/*
 * Fork (DX23876): the guided logger, one set and one button (iOS `NativeWorkoutLoggerView.guidedContent`,
 * `GuidedLogViews.swift`). Which set comes next, its words and the steps of plus and minus come from the core.
 *
 * Analysis migration required: no.
 */

/** Training's one strong button, tall enough to hit between two sets. */
@Composable
private fun GuidedButton(title: String, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 56.dp).clip(RoundedCornerShape(14.dp)).background(strengthAccent())
            .clickable(role = Role.Button, onClick = onClick),
        horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally), verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Rounded.Check, contentDescription = null, tint = studioOnAccent(), modifier = Modifier.size(22.dp))
        Text(title, style = Forge.type.headline, color = studioOnAccent())
    }
}

/** What the guided page can do besides the set itself. */
internal class GuidedActions(val undo: (() -> Unit)?, val adjust: (field: TrainingSetInput, up: Boolean) -> Unit,
                             val commit: (CoreTraining.DraftSet) -> Unit, val done: (CoreTraining.DraftSet) -> Unit,
                             val startTimed: (() -> Unit)?, val taken: () -> Unit, val howTo: () -> Unit, val hurts: () -> Unit)

@Composable
internal fun GuidedSetPage(step: CoreWorkoutDetail.Step, figures: CoreTraining.Figures?, exercise: CoreTraining.DraftExercise,
                           set: CoreTraining.DraftSet, title: String, columns: List<TrainingSetInput>, hint: String?, reason: String?,
                           massUnits: UnitSystem, distanceUnits: UnitSystem, actions: GuidedActions) {
    val focus = LocalFocusManager.current
    val entry = rememberSetEntry(set, columns, massUnits, distanceUnits)
    Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
        GuidedProgress(step.progress, figures, actions.undo)
        ForgeCard(Modifier.fillMaxWidth(), radius = ForgeMetrics.groupedRadius) {
            Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space4)) {
                ForgeLocalExerciseMedia(exercise.exerciseId, title)
                Column {
                    Text(title, style = Forge.type.title1, color = Forge.colors.text, modifier = Modifier.semantics { heading() })
                    Text(step.label, style = Forge.type.headline, color = Forge.colors.textSecondary)
                }
                exercise.note?.let { Text(it, style = Forge.type.subhead, color = Forge.colors.textSecondary) }
                hint?.let { line ->
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        Icon(Icons.Rounded.Lightbulb, contentDescription = null, tint = strengthAccent(), modifier = Modifier.size(18.dp))
                        Text(line, style = Forge.type.subhead, color = Forge.colors.text)
                    }
                }
                reason?.let { Text(it, style = Forge.type.subhead, color = Forge.colors.text) }
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    columns.forEach { field ->
                        GuidedValue(field, entry, massUnits, distanceUnits, onDone = { actions.commit(entry.values()) }) { up ->
                            // Leaving the field stores what was typed first, so the step starts from it.
                            focus.clearFocus(); actions.adjust(field, up)
                        }
                    }
                    actions.startTimed?.let { start ->
                        StrengthButton(StudioText.t("Start timed set"), Modifier.fillMaxWidth(), tinted = false) { focus.clearFocus(); start() }
                    }
                }
                GuidedButton(step.done) { focus.clearFocus(); actions.done(entry.values(done = true)) }
            }
        }
        ForgeCard(Modifier.fillMaxWidth(), radius = ForgeMetrics.groupedRadius) {
            Column {
                GuidedRow(Icons.Rounded.Group, StudioText.t("Machine is taken"), actions.taken)
                HorizontalDivider(color = Forge.colors.divider)
                GuidedRow(Icons.Rounded.HelpOutline, step.howTo, actions.howTo)
                HorizontalDivider(color = Forge.colors.divider)
                GuidedRow(Icons.Rounded.Healing, StudioText.t("This joint hurts"), actions.hurts)
            }
        }
        step.next?.let { Text(it, style = Forge.type.subhead, color = Forge.colors.textSecondary) }
    }
}

/** Every set is done: one sentence and the way out. */
@Composable
internal fun GuidedEnd(step: CoreWorkoutDetail.Step, undo: (() -> Unit)?, onAdd: () -> Unit, onFinish: () -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
        if (undo != null) GuidedProgress("", null, undo)
        ForgeCard(Modifier.fillMaxWidth(), radius = ForgeMetrics.groupedRadius) {
            Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space4)) {
                Text(step.allDone, style = Forge.type.title1, color = Forge.colors.text, modifier = Modifier.semantics { heading() })
                GuidedButton(step.finish, onFinish)
                TextButton(onClick = onAdd, modifier = Modifier.fillMaxWidth()) {
                    Text(StudioText.t("Add exercise"), style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = strengthAccent())
                }
            }
        }
    }
}

/** The one offer of a level, at the start of a workout. */
@Composable
internal fun DetailOfferCard(offer: CoreWorkoutDetail.Offer, onAnswer: (take: Boolean) -> Unit) {
    ForgeCard(Modifier.fillMaxWidth(), radius = ForgeMetrics.groupedRadius) {
        Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
            Text(offer.title, style = Forge.type.headline, color = Forge.colors.text)
            Text(offer.body, style = Forge.type.subhead, color = Forge.colors.textSecondary)
            StrengthButton(offer.take, Modifier.fillMaxWidth()) { onAnswer(true) }
            TextButton(onClick = { onAnswer(false) }, modifier = Modifier.fillMaxWidth()) {
                Text(offer.leave, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = strengthAccent())
            }
        }
    }
}

@Composable
private fun GuidedProgress(text: String, figures: CoreTraining.Figures?, undo: (() -> Unit)?) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(Modifier.fillMaxWidth().heightIn(min = 40.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(text, style = Forge.type.subhead, color = Forge.colors.textSecondary, modifier = Modifier.weight(1f))
            undo?.let {
                TextButton(onClick = it) {
                    Text(StudioText.t("Undo"), style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.text)
                }
            }
        }
        val share = figures?.takeIf { it.totalSets > 0 }?.let { it.completedSets.toFloat() / it.totalSets } ?: if (text.isEmpty()) 1f else 0f
        LinearProgressIndicator(progress = { share }, color = strengthAccent(), trackColor = Forge.colors.inset,
                                modifier = Modifier.fillMaxWidth())
    }
}

/** One value with a large minus and plus (iOS `GuidedValueRow`); tapping the number types it. */
@Composable
private fun GuidedValue(field: TrainingSetInput, entry: SetEntry, mass: UnitSystem, distance: UnitSystem, onDone: () -> Unit,
                        onStep: (up: Boolean) -> Unit) {
    val name = guidedFieldName(field, mass, distance)
    Column(Modifier.fillMaxWidth().background(Forge.colors.inset, RoundedCornerShape(ForgeMetrics.groupedRadius)).padding(ForgeMetrics.space3),
           horizontalAlignment = Alignment.CenterHorizontally) {
        Text(name, style = Forge.type.subhead, color = Forge.colors.textSecondary)
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
            GuidedStep(Icons.Rounded.Remove, "$name, " + StudioText.t("Less")) { onStep(false) }
            ValuePill(entry[field], field.decimal, Modifier.weight(1f), onChange = { entry.type(field, it) }, onDone = onDone,
                      style = Forge.type.title1.copy(fontSize = 34.sp, lineHeight = 40.sp, fontWeight = FontWeight.Bold), height = 56.dp)
            GuidedStep(Icons.Rounded.Add, "$name, " + StudioText.t("More")) { onStep(true) }
        }
    }
}

@Composable
private fun GuidedStep(icon: ImageVector, label: String, onClick: () -> Unit) {
    Box(Modifier.size(56.dp).clip(CircleShape).background(Forge.colors.surfaceTop).clickable(role = Role.Button, onClick = onClick)
            .semantics { contentDescription = label }, contentAlignment = Alignment.Center) {
        Icon(icon, contentDescription = null, tint = Forge.colors.text, modifier = Modifier.size(24.dp))
    }
}

private fun guidedFieldName(field: TrainingSetInput, mass: UnitSystem, distance: UnitSystem): String = when (field) {
    TrainingSetInput.Weight -> StudioText.t("Weight in %@", if (mass == UnitSystem.IMPERIAL) "lb" else "kg")
    TrainingSetInput.Reps -> StudioText.t("Repetitions")
    TrainingSetInput.Left -> StudioText.t("Left repetitions")
    TrainingSetInput.Right -> StudioText.t("Right repetitions")
    TrainingSetInput.Seconds -> StudioText.t("Duration") + " (s)"
    TrainingSetInput.Distance -> StudioText.t("Distance") + if (distance == UnitSystem.IMPERIAL) " (mi)" else " (km)"
}

@Composable
private fun GuidedRow(icon: ImageVector, title: String, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(role = Role.Button, onClick = onClick),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Icon(icon, contentDescription = null, tint = Forge.colors.textSecondary, modifier = Modifier.size(22.dp))
        Text(title, style = Forge.type.body, color = Forge.colors.text)
    }
}
