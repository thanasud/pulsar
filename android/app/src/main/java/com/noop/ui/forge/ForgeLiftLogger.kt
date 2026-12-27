package com.noop.ui.forge

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.AddCircle
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.EditNote
import androidx.compose.material.icons.rounded.KeyboardArrowDown
import androidx.compose.material.icons.rounded.MoreHoriz
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Timer
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.noop.R
import com.noop.core.CoreTraining
import com.noop.core.StudioText
import com.noop.ui.UnitFormatter
import com.noop.ui.UnitSystem
import kotlinx.coroutines.delay
import java.text.NumberFormat

/*
 * Fork (DX23876), Android parity: the strength logger drawn as iOS draws it (`NativeWorkoutLoggerView`,
 * `WorkoutLoggerHeader`, `WorkoutRestDock`, `TrainingHubView.exerciseCard` / `setRow`). The column widths are
 * iOS's `SetColumns`, so a row reads the same on both phones.
 */

internal object LoggerColumns {
    val spacing = 4.dp
    val set = 32.dp
    val previous = 52.dp
    val weight = 64.dp
    val reps = 52.dp
    val effort = 44.dp
    val check = 44.dp
}

/** The top bar: minimize, the workout's name, and the options menu beside Finish in one capsule. */
@Composable
internal fun LoggerTopBar(title: String, onMinimize: () -> Unit, onFinish: () -> Unit,
                          menu: @Composable (dismiss: () -> Unit) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth().padding(top = ForgeMetrics.space2), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
        Box(Modifier.size(44.dp).background(Forge.colors.surfaceTop, CircleShape).border(1.dp, Forge.colors.border, CircleShape)
                .clickable(onClick = onMinimize), contentAlignment = Alignment.Center) {
            Icon(Icons.Rounded.KeyboardArrowDown, stringResource(R.string.forge_lg_minimize), tint = Forge.colors.text)
        }
        Text(title, style = Forge.type.headline, color = Forge.colors.text, maxLines = 1, overflow = TextOverflow.Ellipsis,
             modifier = Modifier.weight(1f))
        Row(Modifier.height(44.dp).background(Forge.colors.surfaceTop, RoundedCornerShape(50))
                .border(1.dp, Forge.colors.border, RoundedCornerShape(50)).padding(horizontal = 6.dp),
            verticalAlignment = Alignment.CenterVertically) {
            Box {
                Box(Modifier.size(36.dp).clickable { open = true }, contentAlignment = Alignment.Center) {
                    Box(Modifier.size(24.dp).border(1.5.dp, Forge.colors.text, CircleShape), contentAlignment = Alignment.Center) {
                        Icon(Icons.Rounded.MoreHoriz, stringResource(R.string.forge_wl_options), tint = Forge.colors.text,
                             modifier = Modifier.size(16.dp))
                    }
                }
                androidx.compose.material3.DropdownMenu(open, onDismissRequest = { open = false }) { menu { open = false } }
            }
            Text(stringResource(R.string.forge_lg_finish), style = Forge.type.headline, color = Forge.colors.charge,
                 modifier = Modifier.clickable(onClick = onFinish).padding(horizontal = 10.dp, vertical = 8.dp))
        }
    }
}

/** Duration (or Paused), Volume and Sets in one slim row with the pause button, and the share of sets done. */
@Composable
internal fun LoggerHeaderCard(figures: CoreTraining.Figures?, units: UnitSystem, onPause: () -> Unit) {
    var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(figures) { while (true) { now = System.currentTimeMillis(); delay(1_000) } }
    val f = figures
    val paused = f?.paused == true
    val seconds = (f?.activeSeconds ?: 0) + if (f != null && !paused) ((now - f.fetchedAtMs) / 1000).coerceAtLeast(0) else 0
    ForgeCard(Modifier.fillMaxWidth(), radius = ForgeMetrics.groupedRadius) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
            HeaderStat(stringResource(if (paused) R.string.forge_lg_paused else R.string.forge_lg_duration), workoutClock(seconds),
                       if (paused) ForgeTokens.StrandPalette.statusWarning.resolve() else null)
            HeaderStat(stringResource(R.string.forge_lg_volume), volumeText(f?.volumeKg ?: 0.0, units))
            HeaderStat(stringResource(R.string.forge_lg_sets),
                       stringResource(R.string.forge_count_of, f?.completedSets ?: 0, f?.totalSets ?: 0))
            Spacer(Modifier.weight(1f))
            Box(Modifier.size(40.dp).background(Forge.colors.inset, CircleShape).clickable(onClick = onPause),
                contentAlignment = Alignment.Center) {
                Icon(if (paused) Icons.Rounded.PlayArrow else Icons.Rounded.Pause,
                     stringResource(if (paused) R.string.forge_lg_resume else R.string.forge_lg_pause), tint = Forge.colors.text)
            }
        }
        Spacer(Modifier.height(ForgeMetrics.space3))
        LoggerBar((f?.completedSets ?: 0).toFloat() / (f?.totalSets ?: 0).coerceAtLeast(1), Forge.colors.charge)
    }
}

/** A thin progress bar on the inset track, as SwiftUI's linear `ProgressView`. */
@Composable
internal fun LoggerBar(fraction: Float, color: Color) {
    Box(Modifier.fillMaxWidth().height(4.dp).background(Forge.colors.inset, RoundedCornerShape(2.dp))) {
        Box(Modifier.fillMaxWidth(fraction.coerceIn(0f, 1f)).height(4.dp).background(color, RoundedCornerShape(2.dp)))
    }
}

@Composable
private fun HeaderStat(title: String, value: String, titleColor: Color? = null) {
    Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Text(title, style = Forge.type.caption, color = titleColor ?: Forge.colors.textTertiary, maxLines = 1)
        Text(value, style = Forge.type.headline.copy(fontSize = 17.sp, fontFeatureSettings = "tnum"), color = Forge.colors.text,
             maxLines = 1)
    }
}

/** iOS `ActiveWorkoutClock.clock`: m:ss, or h:mm:ss from an hour. */
internal fun workoutClock(seconds: Long): String {
    val h = seconds / 3600; val m = (seconds % 3600) / 60; val s = seconds % 60
    return if (h > 0) "%d:%02d:%02d".format(h, m, s) else "%d:%02d".format(m, s)
}

/** iOS `TrainingPreferences.formattedVolume`: whole units with the unit symbol. */
internal fun volumeText(kg: Double, units: UnitSystem): String =
    "${NumberFormat.getIntegerInstance().format(Math.round(TrainingSetInput.massForInput(kg, units)))} ${UnitFormatter.massUnit(units)}"

/** A capsule chip under the exercise's name ("Rest: 2 min", "Note"), as iOS `chipLabel`. */
@Composable
internal fun LoggerChip(title: String, icon: ImageVector, onClick: () -> Unit) {
    Row(Modifier.background(Forge.colors.inset, RoundedCornerShape(50)).clickable(onClick = onClick)
            .padding(horizontal = ForgeMetrics.space3, vertical = ForgeMetrics.space2),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Icon(icon, contentDescription = null, tint = Forge.colors.textSecondary, modifier = Modifier.size(14.dp))
        Text(title, style = Forge.type.caption.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.textSecondary,
             maxLines = 1)
    }
}

/** "2 min, 30 sec" in the reader's language, "Off" for none (iOS `TrainingRestText.text`). */
@Composable
internal fun restText(seconds: Int): String {
    if (seconds <= 0) return stringResource(R.string.forge_lg_off)
    val m = seconds / 60; val s = seconds % 60
    val parts = buildList {
        if (m > 0) add(android.icu.util.Measure(m, android.icu.util.MeasureUnit.MINUTE))
        if (s > 0) add(android.icu.util.Measure(s, android.icu.util.MeasureUnit.SECOND))
    }
    return android.icu.text.MeasureFormat.getInstance(java.util.Locale.getDefault(),
        android.icu.text.MeasureFormat.FormatWidth.SHORT).formatMeasures(*parts.toTypedArray())
}

/** Quarter minutes up to five, then half minutes up to ten (iOS `TrainingRestText.choices`). */
internal val REST_CHOICES: List<Int> = listOf(0) + (15..300 step 15) + (330..600 step 30)

@Composable
internal fun RestPickerDialog(title: String, seconds: Int, onPick: (Int) -> Unit, onDismiss: () -> Unit) {
    var index by remember { mutableStateOf(REST_CHOICES.indexOf(seconds).takeIf { it >= 0 } ?: REST_CHOICES.indexOfFirst { it >= seconds }.coerceAtLeast(0)) }
    AlertDialog(onDismissRequest = onDismiss, containerColor = Forge.colors.surface,
        title = { Text(title, style = Forge.type.headline, color = Forge.colors.text) },
        text = {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(restText(REST_CHOICES[index]), style = Forge.type.title2, color = Forge.colors.text, modifier = Modifier.weight(1f))
                Stepper("", onMinus = { index = (index - 1).coerceAtLeast(0) },
                        onPlus = { index = (index + 1).coerceAtMost(REST_CHOICES.lastIndex) })
            }
        },
        confirmButton = { TextButton(onClick = { onPick(REST_CHOICES[index]); onDismiss() }) { Text(stringResource(R.string.forge_lg_save)) } },
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.forge_lg_cancel)) } })
}

@Composable
internal fun NoteDialog(title: String, note: String, onSave: (String) -> Unit, onDismiss: () -> Unit) {
    var text by remember { mutableStateOf(note) }
    AlertDialog(onDismissRequest = onDismiss, containerColor = Forge.colors.surface,
        title = { Text(title, style = Forge.type.headline, color = Forge.colors.text) },
        text = {
            BasicTextField(text, { text = it }, textStyle = Forge.type.body.copy(color = Forge.colors.text),
                           cursorBrush = SolidColor(Forge.colors.accent),
                           modifier = Modifier.fillMaxWidth().heightIn(min = 96.dp)
                               .background(Forge.colors.inset, RoundedCornerShape(ForgeMetrics.groupedRadius)).padding(12.dp))
        },
        confirmButton = { TextButton(onClick = { onSave(text); onDismiss() }) { Text(stringResource(R.string.forge_lg_save)) } },
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.forge_lg_cancel)) } })
}

/** The exercise's name in the accent, its main muscle under it, and the options menu at the end. */
@Composable
internal fun LoggerExerciseHeader(title: String, muscle: String?, trailing: @Composable RowScope.() -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, style = Forge.type.headline, color = Forge.colors.accent)
            if (!muscle.isNullOrEmpty()) Text(muscle, style = Forge.type.caption, color = Forge.colors.textTertiary)
        }
        trailing()
    }
}

@Composable
internal fun LoggerChips(restLabel: String, onRest: () -> Unit, onNote: () -> Unit,
                         /** The seconds held at each repetition of the next set and what starts it; null without a hold. */
                         hold: Pair<Int, () -> Unit>? = null) {
    Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
        hold?.let { (seconds, start) -> LoggerChip(StudioText.t("Hold %lld s", seconds), Icons.Rounded.PlayArrow, start) }
        LoggerChip(restLabel, Icons.Rounded.Timer, onRest)
        LoggerChip(stringResource(R.string.forge_lg_note), Icons.Rounded.EditNote, onNote)
    }
}

/** The column titles over the sets, each as wide as the control it names. */
@Composable
internal fun LoggerSetHeader(columns: List<TrainingSetInput>, showsPrevious: Boolean, effortScale: String) {
    @Composable fun label(text: String, modifier: Modifier) =
        Text(text, style = Forge.type.caption.copy(fontWeight = FontWeight.Medium), color = Forge.colors.textTertiary,
             textAlign = TextAlign.Center, maxLines = 1, modifier = modifier)
    Row(horizontalArrangement = Arrangement.spacedBy(LoggerColumns.spacing), verticalAlignment = Alignment.CenterVertically) {
        label(stringResource(R.string.forge_lg_col_set), Modifier.width(LoggerColumns.set))
        if (showsPrevious) label(stringResource(R.string.forge_lg_col_previous), Modifier.weight(1f))
        columns.forEach { field ->
            label(columnTitle(field), fieldWidth(field, showsPrevious))
        }
        if (effortScale != "off") label(stringResource(if (effortScale == "rir") R.string.forge_lg_col_rir else R.string.forge_lg_col_rpe),
                                        Modifier.width(LoggerColumns.effort))
        Spacer(Modifier.width(LoggerColumns.check))
    }
}

@Composable
private fun columnTitle(field: TrainingSetInput): String = when (field) {
    TrainingSetInput.Weight -> stringResource(R.string.forge_lg_col_weight)
    TrainingSetInput.Reps -> stringResource(R.string.forge_lg_col_reps)
    TrainingSetInput.Left -> stringResource(R.string.forge_library_left).uppercase()
    TrainingSetInput.Right -> stringResource(R.string.forge_library_right).uppercase()
    TrainingSetInput.Seconds -> stringResource(R.string.forge_lg_col_time)
    TrainingSetInput.Distance -> stringResource(R.string.forge_lg_col_dist)
}

/** Weight and reps keep iOS's fixed widths beside the PREVIOUS column; otherwise the fields share the row. */
@Composable
private fun RowScope.fieldWidth(field: TrainingSetInput, showsPrevious: Boolean): Modifier = when {
    showsPrevious && field == TrainingSetInput.Weight -> Modifier.width(LoggerColumns.weight)
    showsPrevious -> Modifier.width(LoggerColumns.reps)
    else -> Modifier.weight(1f)
}

/** iOS shows the last session beside load and repetition sets only. */
internal fun showsPreviousColumn(mode: String): Boolean =
    mode in setOf("weight_reps", "weighted_bodyweight", "assisted_bodyweight", "bodyweight_reps", "repetitions")

/**
 * One set: its badge (number or W), the last session's set, the value pills, the effort badge and the check.
 * The next set to log is ringed in Charge green; a completed set dims a little.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun LoggerSetRow(number: Int?, set: CoreTraining.DraftSet, columns: List<TrainingSetInput>,
                          previous: CoreTraining.PreviousSet?, showsPrevious: Boolean, isNext: Boolean,
                          massUnits: UnitSystem, distanceUnits: UnitSystem, effortScale: String,
                          onEffort: () -> Unit, onRemove: (() -> Unit)? = null,
                          onCopyDown: (() -> Unit)? = null,
                          /** Phase and intensifier for the set (`TrainingSetPhase`, `TrainingSetIntensifier`). */
                          onKind: ((phase: String, intensifier: String) -> Unit)? = null,
                          /** A drop-set (`drop_set`) or rest-pause (`rest_pause`) segment after this set. */
                          onTechnique: ((intensifier: String) -> Unit)? = null,
                          onDuplicate: (() -> Unit)? = null,
                          /** Runs a set held for time on the clock (iOS "Start timed set"); null where there is none to run. */
                          onStartTimed: (() -> Unit)? = null,
                          /** Whether the set's menu offers the kinds only the full logger shows (`WorkoutDetail`). */
                          allKinds: Boolean = true,
                          onChange: (CoreTraining.DraftSet) -> Unit) {
    val context = LocalContext.current
    val focusManager = LocalFocusManager.current
    val entry = rememberSetEntry(set, columns, massUnits, distanceUnits)
    fun commit(done: Boolean = set.done) = onChange(entry.values(done))
    val charge = Forge.colors.charge
    val shape = RoundedCornerShape(ForgeMetrics.groupedRadius)
    Row(Modifier.fillMaxWidth()
            .then(if (isNext) Modifier.background(charge.copy(alpha = 0.10f), shape).border(1.dp, charge.copy(alpha = 0.45f), shape) else Modifier)
            .alpha(if (set.done) 0.72f else 1f).padding(vertical = 4.dp),
        horizontalArrangement = Arrangement.spacedBy(LoggerColumns.spacing), verticalAlignment = Alignment.CenterVertically) {
        // Holding the set's badge opens what can be done to the set: carry its numbers down to the sets
        // still to come, and take the set back. Both were missing (#43). The badge, not the whole row,
        // because every other part of the row is a field someone is typing in.
        var menu by remember(set.id) { mutableStateOf(false) }
        var removing by remember(set.id) { mutableStateOf(false) }
        val holdable = onRemove != null || onCopyDown != null || onKind != null || onTechnique != null
            || onDuplicate != null
        Box(Modifier.size(LoggerColumns.set).background(Forge.colors.inset, RoundedCornerShape(8.dp))
                .then(if (!holdable) Modifier else Modifier.combinedClickable(
                    onClick = {}, onLongClick = { menu = true })),
            contentAlignment = Alignment.Center) {
            Text(setBadge(set, number), style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold),
                 color = when {
                     set.warmup -> ForgeTokens.StrandPalette.metricAmber.resolve()
                     set.intensifier != "none" -> Forge.colors.accent
                     else -> Forge.colors.text
                 }, maxLines = 1)
            DropdownMenu(menu, onDismissRequest = { menu = false }) {
                // The iPhone's set menu (`setKindMenu`), its words from the shared catalogue.
                onKind?.let { kind ->
                    DropdownMenuItem(text = { Text(StudioText.t("Working set")) },
                                     onClick = { menu = false; kind("work", "none") })
                    DropdownMenuItem(text = { Text(StudioText.t("Warm-up")) },
                                     onClick = { menu = false; kind("warmup", "none") })
                    if (!set.warmup && !set.segment) onTechnique?.let { technique ->
                        DropdownMenuItem(text = { Text(StudioText.t("Drop set")) },
                                         onClick = { menu = false; technique("drop_set") })
                        DropdownMenuItem(text = { Text(StudioText.t("Rest-pause")) },
                                         onClick = { menu = false; technique("rest_pause") })
                    }
                    if (allKinds) {
                        DropdownMenuItem(text = { Text(StudioText.t("AMRAP")) },
                                         onClick = { menu = false; kind("work", "amrap") })
                        DropdownMenuItem(text = { Text(StudioText.t("To failure")) },
                                         onClick = { menu = false; kind("work", "failure") })
                    }
                }
                onCopyDown?.let { copy ->
                    DropdownMenuItem(text = { Text(stringResource(R.string.forge_lg_copy_down)) },
                                     onClick = { menu = false; copy() })
                }
                onDuplicate?.let { duplicate ->
                    DropdownMenuItem(text = { Text(StudioText.t("Duplicate set")) },
                                     onClick = { menu = false; duplicate() })
                }
                onRemove?.let {
                    DropdownMenuItem(text = { Text(stringResource(R.string.forge_lg_remove),
                                                   color = ForgeTokens.Color.systemRed.resolve()) },
                                     onClick = { menu = false; removing = true })
                }
            }
        }
        if (removing && onRemove != null) {
            AlertDialog(onDismissRequest = { removing = false },
                text = { Text(stringResource(R.string.forge_lg_remove_set_q)) },
                confirmButton = { TextButton(onClick = { removing = false; onRemove() }) {
                    Text(stringResource(R.string.forge_lg_remove), color = ForgeTokens.Color.systemRed.resolve()) } },
                dismissButton = { TextButton(onClick = { removing = false }) {
                    Text(stringResource(R.string.forge_lg_keep)) } })
        }
        if (showsPrevious) {
            val text = previous?.let { previousText(it, columns, massUnits) } ?: "—"
            Box(Modifier.weight(1f).heightIn(min = 44.dp)
                     .clickable(enabled = previous != null && !set.done) {
                         // Tapping the last session's set copies its numbers into this one, as iOS `previousCell`.
                         val p = previous ?: return@clickable
                         if (TrainingSetInput.Weight in columns) p.weightKg?.let { entry[TrainingSetInput.Weight] = decimal(TrainingSetInput.massForInput(it, massUnits)) }
                         if (TrainingSetInput.Left in columns) {
                             (p.leftReps ?: p.reps)?.let { entry[TrainingSetInput.Left] = it.toString() }
                             (p.rightReps ?: p.reps)?.let { entry[TrainingSetInput.Right] = it.toString() }
                         } else p.reps?.let { entry[TrainingSetInput.Reps] = it.toString() }
                         commit()
                     }, contentAlignment = Alignment.Center) {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(text, style = Forge.type.caption.copy(fontFeatureSettings = "tnum"), color = Forge.colors.textTertiary,
                         textAlign = TextAlign.Center, maxLines = 1)
                    // Last time's effort under its numbers, on the scale of the badge beside it (iOS `previousCell`).
                    previous?.let { previousEffortText(it, effortScale) }?.let { effort ->
                        Text(effort, style = Forge.type.caption.copy(fontFeatureSettings = "tnum"),
                             color = Forge.colors.textTertiary, textAlign = TextAlign.Center, maxLines = 1)
                    }
                }
            }
        }
        columns.forEach { field ->
            ValuePill(entry[field], field.decimal, fieldWidth(field, showsPrevious), onChange = { entry.type(field, it) },
                      onDone = { commit() })
        }
        onStartTimed?.let { start ->
            val label = StudioText.t("Start timed set")
            Box(Modifier.size(40.dp).clickable { focusManager.clearFocus(); start() }.semantics { contentDescription = label },
                contentAlignment = Alignment.Center) {
                Icon(Icons.Rounded.Timer, contentDescription = null, tint = Forge.colors.accent, modifier = Modifier.size(22.dp))
            }
        }
        if (effortScale != "off") {
            val rated = set.effortValue?.takeIf { set.effortScale != null }
            val label = stringResource(if (effortScale == "rir") R.string.forge_ef_rir_label else R.string.forge_ef_rpe)
            val stateText = rated?.let(SetEffort::format) ?: stringResource(R.string.forge_ef_not_rated)
            val described = stringResource(R.string.forge_label_value, label, stateText)
            EffortBadge((if (set.effortScale == "rir") "R" else "") + (rated?.let(SetEffort::format) ?: "—"),
                        rated?.let { SetEffort.color(SetEffort.level(set.effortScale!!, it)) },
                        Modifier.size(LoggerColumns.effort, 32.dp).clickable(onClick = onEffort)
                            .semantics { contentDescription = described })
        }
        // Ticking a set closes the number pad: the set is done, and the pad would cover the rest timer.
        Box(Modifier.size(LoggerColumns.check).clickable { focusManager.clearFocus(); commit(!set.done) }
                .semantics { contentDescription = context.getString(if (set.done) R.string.forge_lg_mark_open else R.string.forge_lg_mark_done) },
            contentAlignment = Alignment.Center) {
            when {
                set.done -> Box(Modifier.size(26.dp).background(charge, CircleShape), contentAlignment = Alignment.Center) {
                    Icon(Icons.Rounded.Check, contentDescription = null, tint = Color.White, modifier = Modifier.size(18.dp))
                }
                isNext -> Box(Modifier.size(26.dp).border(1.5.dp, charge, CircleShape), contentAlignment = Alignment.Center) {
                    Icon(Icons.Rounded.Check, contentDescription = null, tint = charge, modifier = Modifier.size(16.dp))
                }
                else -> Box(Modifier.size(26.dp).border(1.5.dp, Forge.colors.textTertiary, CircleShape))
            }
        }
    }
}

/**
 * What is typed into a set's fields until it is stored, and the set those texts make. A stored value that did not change
 * on screen keeps its exact number, so reading "142,5" back never rounds what is in the database.
 */
internal class SetEntry(private val set: CoreTraining.DraftSet, private val columns: List<TrainingSetInput>,
                        private val mass: UnitSystem, private val distance: UnitSystem) {
    private val initial = mapOf(
        TrainingSetInput.Weight to (set.weightKg?.let { decimal(TrainingSetInput.massForInput(it, mass)) } ?: ""),
        TrainingSetInput.Reps to (set.reps?.toString() ?: ""),
        TrainingSetInput.Left to ((set.leftReps ?: set.reps)?.toString() ?: ""),
        TrainingSetInput.Right to ((set.rightReps ?: set.reps)?.toString() ?: ""),
        TrainingSetInput.Seconds to (set.durationS?.toString() ?: ""),
        TrainingSetInput.Distance to (set.distanceM?.let { decimal(TrainingSetInput.distanceForInput(it, distance)) } ?: ""))
    private val typed = mutableStateMapOf<TrainingSetInput, String>()

    operator fun get(field: TrainingSetInput): String = typed[field] ?: initial.getValue(field)
    operator fun set(field: TrainingSetInput, text: String) { typed[field] = text }
    fun type(field: TrainingSetInput, input: String) {
        typed[field] = input.filter { it.isDigit() || (field.decimal && (it == '.' || it == ',')) }
    }

    fun values(done: Boolean = set.done): CoreTraining.DraftSet {
        fun whole(field: TrainingSetInput, kept: Int?) = if (field in columns) this[field].toIntOrNull() else kept
        fun measured(field: TrainingSetInput, kept: Double?, store: (Double) -> Double) =
            if (field in columns) TrainingSetInput.editedMeasurement(kept, initial.getValue(field), this[field], store) else kept
        return set.copy(
            weightKg = measured(TrainingSetInput.Weight, set.weightKg) { TrainingSetInput.massForStore(it, mass) },
            reps = if (TrainingSetInput.Left in columns) null else whole(TrainingSetInput.Reps, set.reps),
            leftReps = whole(TrainingSetInput.Left, set.leftReps),
            rightReps = whole(TrainingSetInput.Right, set.rightReps),
            durationS = whole(TrainingSetInput.Seconds, set.durationS),
            distanceM = measured(TrainingSetInput.Distance, set.distanceM) { TrainingSetInput.distanceForStore(it, distance) },
            done = done)
    }
}

/** The fields start again from the stored set whenever one of its numbers changed; ticking it off changes none. */
@Composable
internal fun rememberSetEntry(set: CoreTraining.DraftSet, columns: List<TrainingSetInput>, mass: UnitSystem, distance: UnitSystem): SetEntry =
    remember(set, columns, mass, distance) { SetEntry(set, columns, mass, distance) }

/** A value in its inset pill, centred, committed on Done or when the field loses focus. */
@Composable
internal fun ValuePill(value: String, decimal: Boolean, modifier: Modifier, onChange: (String) -> Unit, onDone: () -> Unit,
                       style: TextStyle = Forge.type.subhead, height: Dp = 40.dp) {
    var focused by remember { mutableStateOf(false) }
    // The text and its selection, so a tap on a set's number selects it and the next digits replace it. With a
    // plain String the cursor landed where the finger did: "5" then "4" gave 45 repetitions (emulator 2026-11-27).
    var field by remember { mutableStateOf(TextFieldValue(value)) }
    // The tap that focuses the field places the cursor in the next change; that one is turned into "select all".
    var selectOnNextTap by remember { mutableStateOf(false) }
    if (field.text != value) field = TextFieldValue(value, TextRange(value.length))
    val focusManager = LocalFocusManager.current
    val shape = RoundedCornerShape(ForgeMetrics.groupedRadius)
    BasicTextField(field, { next ->
            if (selectOnNextTap && next.text == field.text) {
                selectOnNextTap = false
                field = next.copy(selection = TextRange(0, next.text.length))
                return@BasicTextField
            }
            selectOnNextTap = false
            field = next
            if (next.text != value) onChange(next.text)
        }, singleLine = true,
        textStyle = style.copy(color = Forge.colors.text, textAlign = TextAlign.Center, fontFeatureSettings = "tnum"),
        cursorBrush = SolidColor(Forge.colors.accent),
        keyboardOptions = KeyboardOptions(keyboardType = if (decimal) KeyboardType.Decimal else KeyboardType.Number, imeAction = ImeAction.Done),
        // Done closes the pad; losing focus commits the value below.
        keyboardActions = KeyboardActions(onDone = { focusManager.clearFocus() }),
        modifier = modifier.height(height).background(Forge.colors.inset, shape)
            .border(1.5.dp, if (focused) Forge.colors.accent else Color.Transparent, shape)
            .onFocusEdge { now ->
                if (now && !focused) {
                    field = field.copy(selection = TextRange(0, field.text.length))
                    selectOnNextTap = true
                }
                if (focused && !now) onDone()
                focused = now
            },
        decorationBox = { inner ->
            Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                if (field.text.isEmpty()) Text("—", style = style, color = Forge.colors.textTertiary)
                inner()
            }
        })
}

private fun Modifier.onFocusEdge(onChange: (Boolean) -> Unit): Modifier =
    this.onFocusChanged { onChange(it.isFocused) }

private fun decimal(v: Double): String = NumberFormat.getNumberInstance().apply {
    minimumFractionDigits = 0; maximumFractionDigits = 2; isGroupingUsed = false
}.format(v)

/** iOS `TrainingSetText.cell`: "142,5 × 4" for a load, the repetitions alone without one, "L 8 · R 6" per side. */
private fun previousText(p: CoreTraining.PreviousSet, columns: List<TrainingSetInput>, units: UnitSystem): String {
    val reps = if (TrainingSetInput.Left in columns) "${p.leftReps ?: p.reps ?: "—"}/${p.rightReps ?: p.reps ?: "—"}"
               else p.reps?.toString() ?: "—"
    return if (TrainingSetInput.Weight in columns && p.weightKg != null) "${decimal(TrainingSetInput.massForInput(p.weightKg, units))} × $reps" else reps
}

/** "RIR 0,5" / "RPE 9,5" for the previous cell's second line; null when the column is off or last time had none. */
private fun previousEffortText(p: CoreTraining.PreviousSet, effortScale: String): String? {
    val value = p.effortValue ?: return null
    if (effortScale == "off" || p.effortScale != effortScale) return null
    return (if (effortScale == "rir") "RIR " else "RPE ") + SetEffort.format(value)
}

/** Full-width "Add exercise" in the accent's tint, as iOS's bordered button. */
@Composable
internal fun LoggerAddExerciseButton(onClick: () -> Unit) {
    val accent = Forge.colors.accent
    Row(Modifier.fillMaxWidth().background(accent.copy(alpha = 0.16f), RoundedCornerShape(ForgeMetrics.groupedRadius + 6.dp))
            .clickable(onClick = onClick).padding(vertical = 14.dp),
        horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Rounded.AddCircle, contentDescription = null, tint = accent, modifier = Modifier.size(20.dp))
        Spacer(Modifier.width(ForgeMetrics.space2))
        Text(stringResource(R.string.forge_lg_add_exercise), style = Forge.type.body, color = accent)
    }
}

/** Notes for the whole workout, saved when the field loses focus. */
@Composable
internal fun LoggerNotesCard(note: String?, onSave: (String) -> Unit) {
    var text by remember(note) { mutableStateOf(note.orEmpty()) }
    ForgeCard(Modifier.fillMaxWidth(), radius = ForgeMetrics.groupedRadius) {
        BasicTextField(text, { text = it }, textStyle = Forge.type.body.copy(color = Forge.colors.text),
            cursorBrush = SolidColor(Forge.colors.accent),
            modifier = Modifier.fillMaxWidth().onFocusEdge { focused -> if (!focused && text != note.orEmpty()) onSave(text) },
            decorationBox = { inner ->
                Box {
                    if (text.isEmpty()) Text(stringResource(R.string.forge_lg_workout_notes), style = Forge.type.body,
                                             color = Forge.colors.textTertiary)
                    inner()
                }
            })
    }
}

/** The set's badge as the iPhone writes it (`setLabel`): W for a warm-up, D or RP for a segment, A or F for an
 *  AMRAP or a set to failure, else the working-set number. */
internal fun setBadge(set: CoreTraining.DraftSet, number: Int?): String = when {
    set.warmup -> "W"
    set.segment -> if (set.intensifier == "rest_pause") "RP" else "D"
    else -> when (set.intensifier) {
        "drop_set" -> "D"; "rest_pause" -> "RP"; "amrap" -> "A"; "failure" -> "F"
        else -> number?.toString() ?: "—"
    }
}

/** The sentence for a progression reason (`ProgressionReasonText.text`), nil where there is nothing worth saying. */
internal fun progressionLine(reason: String?): String? = when (reason) {
    "repeat_target" -> StudioText.t("Same target as last time")
    "successful_session" -> StudioText.t("Every rep last time, load goes up")
    "top_of_rep_range" -> StudioText.t("Top of the rep range, load goes up")
    "exceptional_amrap" -> StudioText.t("Strong last set, bigger step up")
    "stalled_deload" -> StudioText.t("Stalled, load goes down to rebuild")
    "add_repetition" -> StudioText.t("One more rep than last time")
    "add_set" -> StudioText.t("One more set than last time")
    "add_load_or_variation" -> StudioText.t("Ready for more load or a harder variation")
    "add_time" -> StudioText.t("A little longer than last time")
    "held_by_safety" -> StudioText.t("Same as last time while your health comes first")
    "light_week" -> StudioText.t("Welcome back: fewer sets this week, same weight")
    "important_date" -> StudioText.t("Easy last time and your date matters, so two steps up")
    "training_max_week" -> StudioText.t("This week’s weights come from your training max")
    "training_max_raised" -> StudioText.t("Strong round, so your training max went up")
    "training_max_lowered" -> StudioText.t("Two rounds fell short, so your training max went down to rebuild")
    "exercise_eased" -> StudioText.t("Lighter for a while, as you chose")
    "easier_day" -> StudioText.t("An easier day, as you chose")
    "lighter_week" -> StudioText.t("A lighter week for this muscle: fewer sets, same weight")
    else -> null
}
