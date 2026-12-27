package com.noop.ui

import com.noop.R
import com.noop.core.CoreWorkouts
import com.noop.data.HrBucket
import androidx.compose.ui.unit.sp
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Accessible
import android.app.DatePickerDialog
import android.app.TimePickerDialog
import androidx.compose.material.icons.filled.Hiking
import androidx.compose.material.icons.filled.IceSkating
import androidx.compose.material.icons.filled.Kayaking
import androidx.compose.material.icons.filled.Sailing
import androidx.compose.material.icons.filled.ScubaDiving
import androidx.compose.material.icons.filled.Skateboarding
import androidx.compose.material.icons.filled.Snowshoeing
import androidx.compose.material.icons.filled.SportsCricket
import androidx.compose.material.icons.filled.SportsFootball
import androidx.compose.material.icons.filled.SportsHandball
import androidx.compose.material.icons.filled.SportsHockey
import androidx.compose.material.icons.filled.SportsRugby
import androidx.compose.material.icons.filled.Surfing
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.CalendarMonth
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.automirrored.filled.MergeType
import androidx.compose.material.icons.filled.RadioButtonUnchecked
import androidx.compose.material.icons.filled.SportsEsports
import androidx.compose.material.icons.filled.SportsMotorsports
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.automirrored.filled.DirectionsBike
import androidx.compose.material.icons.automirrored.filled.DirectionsRun
import androidx.compose.material.icons.automirrored.filled.DirectionsWalk
import androidx.compose.material.icons.filled.FitnessCenter
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.Pool
import androidx.compose.material.icons.filled.Rowing
import androidx.compose.material.icons.filled.SelfImprovement
import androidx.compose.material.icons.filled.DownhillSkiing
import androidx.compose.material.icons.filled.Snowboarding
import androidx.compose.material.icons.filled.SportsBaseball
import androidx.compose.material.icons.filled.SportsBasketball
import androidx.compose.material.icons.filled.SportsGolf
import androidx.compose.material.icons.filled.SportsGymnastics
import androidx.compose.material.icons.filled.SportsMartialArts
import androidx.compose.material.icons.filled.SportsVolleyball
import androidx.compose.material.icons.filled.Terrain
import androidx.compose.material.icons.automirrored.filled.ShowChart
import androidx.compose.material.icons.filled.SportsSoccer
import androidx.compose.material.icons.filled.SportsTennis
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.Switch
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.collectAsState
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Size
import com.noop.analytics.ActivityHeatmap
import com.noop.analytics.RouteMath
import com.noop.ingest.RouteExport
import kotlinx.coroutines.launch
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.noop.analytics.WorkoutSport
import com.noop.analytics.HeartRateRecovery
import com.noop.data.WorkoutRow
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import com.noop.analytics.ClockFormat
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Locale
import kotlin.math.roundToInt

// MARK: - Manual workout add / edit dialog
//
// Five inputs — sport, start (date-time, here entered as minutes-ago for simplicity on phone),
// duration, distance, average HR, calories — validated by WorkoutEditing.buildManualRow (the same honest-row
// rules the engine uses). Editing carries the original's captured maxHr/strain/route over via
// preservingCaptured so changing sport/duration never wipes them. Android mirror of macOS
// ManualWorkoutSheet (the macOS sheet uses a DatePicker; on phone we take "minutes ago" to keep the
// dialog to plain numeric fields — the persisted startTs is identical).

@Composable
internal fun ManualWorkoutDialog(
    editing: WorkoutRow?,
    isCopy: Boolean = false,
    onDismiss: () -> Unit,
    onSave: (row: WorkoutRow, replacing: WorkoutRow?) -> Unit,
) {
    val nowSec = System.currentTimeMillis() / 1000
    // Pre-fill from the edited row ("detected" shown as "Activity" so a re-label starts clean).
    var sport by remember { mutableStateOf(editing?.let { WorkoutEditing.displaySport(it.sport) } ?: "") }
    // #598 — absolute start date+time (parity with the macOS/iOS sheet's DatePicker) instead of the old
    // "minutes ago" field. Defaults to the edited row's start, or one hour ago for a fresh add.
    var startMillis by remember {
        mutableStateOf((editing?.startTs ?: (nowSec - 3_600)) * 1000L)
    }
    // #2034: the END is state of record beside the start, not something re-derived from whole minutes on
    // save. Duration stays as an input, two-way bound below, because "a 45 minute run" is how a session
    // is often remembered; it is just no longer the thing that gets stored. A row opened only to fix its
    // sport therefore keeps its exact span instead of snapping to the nearest minute.
    var endMillis by remember {
        mutableStateOf((editing?.endTs ?: (nowSec - 3_600 + 45 * 60)) * 1000L)
    }
    var durationMin by remember {
        mutableStateOf(
            editing?.let { WorkoutEditing.spanDurationMin(it.startTs, it.endTs).coerceAtLeast(1).toString() }
                ?: "45",
        )
    }
    var avgHr by remember { mutableStateOf(editing?.avgHr?.toString() ?: "") }
    var kcal by remember { mutableStateOf(editing?.energyKcal?.let { it.roundToInt().toString() } ?: "") }
    // #1195: distance as ENTERED, in the user's unit (km/mi), converted to stored metres on save. Pre-fill
    // in that unit so an untouched edit round-trips the stored value. Period decimal (Locale.US) to match
    // toDoubleOrNull parsing, exactly as the macOS ManualWorkoutSheet does.
    val unitSystem = UnitPrefs.distanceSystem(LocalContext.current)
    val distUnit = if (unitSystem == UnitSystem.IMPERIAL) "mi" else "km"
    var distance by remember {
        mutableStateOf(
            editing?.distanceM?.let { m ->
                val v = (m / 1000.0).let { if (unitSystem == UnitSystem.IMPERIAL) it * UnitFormatter.MILES_PER_KILOMETER else it }
                java.util.Locale.US.let { String.format(it, "%.2f", v) }.trimEnd('0').trimEnd('.')
            } ?: "",
        )
    }

    // Build the validated row (null disables Save). Start = the chosen date+time. Captured fields preserved.
    val built: WorkoutRow? = run {
        val dur = durationMin.trim().toIntOrNull()
        val hrText = avgHr.trim()
        val kText = kcal.trim()
        // A typed-but-unparseable number is invalid (e.g. "abc" in Avg HR) — reject before building.
        val hr: Int? = if (hrText.isEmpty()) null else hrText.toIntOrNull()
        val k: Double? = if (kText.isEmpty()) null else kText.toDoubleOrNull()
        val dText = distance.trim()
        // Distance entered in the user's unit → stored metres. null for blank (no distance). (#1195)
        val distM: Double? = if (dText.isEmpty()) null else dText.toDoubleOrNull()?.let { v ->
            (if (unitSystem == UnitSystem.IMPERIAL) v / UnitFormatter.MILES_PER_KILOMETER else v) * 1000.0
        }
        // A typed duration that is blank, unparseable or non-positive blocks Save. It also means the
        // binding below did NOT move the end, so the span on screen would not be the span saved.
        if (dur == null || dur <= 0) return@run null
        if (hrText.isNotEmpty() && hr == null) return@run null
        if (kText.isNotEmpty() && k == null) return@run null
        if (dText.isNotEmpty() && distM == null) return@run null
        // A manual workout ALWAYS lives under the strap source (where live-tracked sessions land), so
        // a "duplicate as manual" of an imported apple-health/whoop row never writes back to it.
        val base = WorkoutEditing.buildManualRowFromSpan(
            deviceId = "my-whoop",
            startSeconds = (startMillis / 1000L).coerceAtMost(nowSec),
            endSeconds = endMillis / 1000L,
            sport = sport,
            avgHr = hr,
            energyKcal = k,
            distanceM = distM,
            nowSeconds = nowSec,
        ) ?: return@run null
        WorkoutEditing.preservingCaptured(base, editing)
    }

    // A full page with Cancel and Add on top, as iOS's `ForgeWorkoutEditor` sheet (owner 2026-12-13).
    NoopPageDialog(
        onDismissRequest = onDismiss,
        title = {
            // A small Effort-world glyph so the dialog reads as part of the workouts (amber) world.
            Row(verticalAlignment = Alignment.CenterVertically) {
                Box(
                    modifier = Modifier
                        .size(30.dp)
                        .clip(RoundedCornerShape(9.dp))
                        .background(Palette.effortColor.copy(alpha = 0.14f)),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        Icons.AutoMirrored.Filled.DirectionsRun,
                        contentDescription = null,
                        tint = Palette.effortColor,
                        modifier = Modifier.size(18.dp),
                    )
                }
                Spacer(Modifier.width(10.dp))
                Column {
                    Text(if (editing == null) uiString(R.string.cx_add_workout) else uiString(R.string.cx_edit_workout),
                        style = NoopType.title2, color = Palette.textPrimary)
                    Text(uiString(if (editing == null) R.string.cx_add_workout_subtitle else R.string.cx_edit_workout_subtitle),
                        style = NoopType.footnote, color = Palette.textSecondary)
                }
            }
        },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                SportPickerField(sport, onChange = { sport = it })
                SpanTimeField(
                    uiString(R.string.l10n_workouts_screen_started_faa9e7e7),
                    startMillis,
                    // Moving the start keeps the LENGTH and carries the end with it. Computed from the
                    // old start before it is reassigned, or the span would collapse.
                    //
                    // Clamped so the carried end cannot land in the future: dragging the start forward
                    // would otherwise push the end past now and invalidate the sheet on a move that
                    // looks entirely reasonable. Clamping the START keeps the length the user set,
                    // where clamping the end would silently shorten the session instead.
                    onPick = { picked ->
                        val spanMillis = endMillis - startMillis
                        val newStart = picked.coerceAtMost(System.currentTimeMillis() - spanMillis)
                        endMillis = WorkoutEditing.endAfterStartMove(
                            startMillis / 1000L, endMillis / 1000L, newStart / 1000L,
                        ) * 1000L
                        startMillis = newStart
                    },
                )
                SpanTimeField(
                    uiString(R.string.l10n_workouts_screen_ended_90303d8d),
                    endMillis,
                    onPick = { picked ->
                        endMillis = picked
                        durationMin = WorkoutEditing.spanDurationMin(startMillis / 1000L, picked / 1000L).toString()
                    },
                )
                // Minus and plus in steps of five, as iOS's duration stepper.
                val minutes = durationMin.toIntOrNull() ?: 45
                val setMinutes = { m: Int ->
                    val next = m.coerceIn(1, 24 * 60)
                    durationMin = next.toString()
                    endMillis = WorkoutEditing.endForDuration(startMillis / 1000L, next) * 1000L
                }
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text(com.noop.core.StudioText.t("Duration"), style = NoopType.body, color = Palette.textPrimary,
                         modifier = Modifier.weight(1f))
                    Text(if (minutes < 60) androidx.compose.ui.res.stringResource(R.string.forge_tw_min, minutes)
                         else androidx.compose.ui.res.stringResource(R.string.forge_day_h_min, minutes / 60, minutes % 60),
                         style = NoopType.body, color = Palette.textSecondary)
                    androidx.compose.material3.TextButton(enabled = minutes > 1, onClick = { setMinutes(minutes - 5) }) {
                        Text("−", style = NoopType.title2)
                    }
                    androidx.compose.material3.TextButton(enabled = minutes < 24 * 60, onClick = { setMinutes(minutes + 5) }) {
                        Text("+", style = NoopType.title2)
                    }
                }
                val optional = com.noop.core.StudioText.t("optional")
                DialogField("${com.noop.core.StudioText.t("Distance")} ($distUnit, $optional)", distance, onChange = { distance = it }, numeric = true)
                DialogField("${com.noop.core.StudioText.t("Avg HR")} (bpm, $optional)", avgHr, onChange = { avgHr = it }, numeric = true)
                DialogField("${com.noop.core.StudioText.t("Calories")} (kcal, $optional)", kcal, onChange = { kcal = it }, numeric = true)
                if (built == null) {
                    Text(
                        uiString(R.string.l10n_workouts_screen_enter_a_sport_a_positive_duration_3da88ad5),
                        style = NoopType.footnote, color = Palette.statusWarningForeground,
                    )
                }
                // #18: editing the Avg HR on a row that carries CAPTURED strain/zones saves the typed
                // average while the HR graph, zones and Effort stay from the recorded session
                // (preservingCaptured keeps them verbatim). That mismatch is silent, so say so plainly.
                // We do NOT re-score from one number. Parity with macOS ManualWorkoutSheet.avgHrEditedNote.
                if (built != null && WorkoutEditing.avgHrEdited(built, editing)) {
                    Text(
                        uiString(R.string.l10n_workouts_screen_avg_hr_is_shown_as_typed_2c8db249),
                        style = NoopType.footnote, color = Palette.statusWarningForeground,
                    )
                }
            }
        },
        confirmButton = {
            // Pass `replacing` only when editing an existing MANUAL or DETECTED row (the repo replaces
            // it: a manual key change deletes the stale row; a detected original is durably dismissed).
            // Duplicating an imported WHOOP/Apple row is a pure ADD — never pass it, or a changed key
            // would delete the imported original.
            //
            // The source test alone never enforced that. A duplicate is built with source "manual" so the
            // form treats it as editable, so it classified as MANUAL and passed straight through, carrying
            // the ORIGINAL's startTs. That reaches the Health Connect write-back, which deletes by startTs
            // ALONE (`noop-workout-<startTs>`, no deviceId in the key) — so duplicating a strap session
            // removed the original's records, and a duplicate saved at a new start left them deleted with
            // nothing to restore them. [DialogTarget.isCopy] carries what the source cannot. (#1488)
            val replacing = WorkoutEditing.replacingRowFor(editing, isCopy)
            val context = LocalContext.current
            TextButton(onClick = {
                built?.let {
                    // #297: a confirmed save is a real selection — fold the (validated) sport into the recents.
                    RecentSportsPrefs.record(context, it.sport)
                    onSave(it, replacing)
                }
            }, enabled = built != null) {
                Text(if (editing == null) uiString(R.string.cx_add) else uiString(R.string.cx_save),
                    style = NoopType.body, color = if (built != null) Palette.accent else Palette.textTertiary)
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) {
                Text(uiString(R.string.l10n_workouts_screen_cancel_77dfd213), style = NoopType.body, color = Palette.textSecondary)
            }
        },
    )
}

/**
 * Absolute date + time for one end of the manual add/edit dialog's span — parity with the macOS/iOS
 * sheet's DatePicker (#598; the old Android sheet only took "minutes ago"). A tappable row that opens a
 * date picker, then chains to a time picker, both capped at now (you can't log a workout in the future).
 *
 * [caption] names which end it is, so the same picker serves Started and Ended (#2034). The cap is why
 * the start's own handler clamps as well: this stops a FUTURE pick, not a pick that drags the carried
 * end past now.
 */
@Composable
private fun SpanTimeField(caption: String, millis: Long, onPick: (Long) -> Unit) {
    val context = LocalContext.current
    val label = remember(millis) { SimpleDateFormat(displayDatePattern("dMMMyyyy") + " · " + ClockFormat.hourMinutePattern(ClockPrefs.uses24Hour(context)), Locale.getDefault()).format(java.util.Date(millis)) }
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(caption, style = NoopType.footnote, color = Palette.textSecondary)
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(10.dp))
                .background(Palette.surfaceInset)
                .border(1.dp, Palette.hairline, RoundedCornerShape(10.dp))
                .clickable {
                    val cal = Calendar.getInstance().apply { timeInMillis = millis }
                    DatePickerDialog(
                        context,
                        { _, y, mo, d ->
                            TimePickerDialog(
                                context,
                                { _, h, mi ->
                                    val c = Calendar.getInstance().apply {
                                        timeInMillis = millis
                                        set(Calendar.YEAR, y); set(Calendar.MONTH, mo); set(Calendar.DAY_OF_MONTH, d)
                                        set(Calendar.HOUR_OF_DAY, h); set(Calendar.MINUTE, mi); set(Calendar.SECOND, 0)
                                    }
                                    onPick(c.timeInMillis.coerceAtMost(System.currentTimeMillis()))
                                },
                                cal.get(Calendar.HOUR_OF_DAY), cal.get(Calendar.MINUTE), false,
                            ).show()
                        },
                        cal.get(Calendar.YEAR), cal.get(Calendar.MONTH), cal.get(Calendar.DAY_OF_MONTH),
                    ).apply { datePicker.maxDate = System.currentTimeMillis() }.show()
                }
                .padding(horizontal = 12.dp, vertical = 11.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Icon(Icons.Filled.CalendarMonth, contentDescription = null, tint = Palette.textTertiary, modifier = Modifier.width(16.dp))
            Text(label, style = NoopType.body, color = Palette.textPrimary)
        }
    }
}

/**
 * Sport field for the manual add/edit dialog — a searchable PICKER over the shared catalogue
 * ([WorkoutSport.all], the SAME list the live "Start a workout" sheet uses) with a free-text
 * FALLBACK so an unusual sport NOOP doesn't enumerate still saves exactly as typed (#519). The text
 * field IS the value: typing filters the catalogue beneath it; tapping a match fills the field; not
 * tapping anything keeps whatever was typed. The list only shows while the typed text is a partial
 * match (an exact catalogue hit, or a free-typed sport, collapses it).
 */
@Composable
internal fun SportPickerField(value: String, onChange: (String) -> Unit) {
    val context = LocalContext.current
    val sportScroll = rememberScrollState()
    // The field shows the name the wearer reads; [value] keeps the stored one. Null while the field holds a chosen
    // sport rather than typed text: its name then follows [value], and fills in when the core has it.
    var typed by remember { mutableStateOf(value.takeUnless { v -> WorkoutSport.all.any { it.name == v } }) }
    val text = typed ?: WorkoutEditing.shownSport(value)
    val q = text.trim()
    val matches = if (q.isEmpty()) WorkoutSport.all
    else WorkoutSport.all.filter { WorkoutEditing.sportMatches(it.name, q) }
    // Hide the list once the field exactly equals a catalogue name (a settled choice) or once it's a
    // free-typed sport with no partial matches — so the dialog isn't permanently half-covered.
    val exact = typed == null || WorkoutSport.all.any { it.name.equals(WorkoutEditing.storedSport(q), ignoreCase = true) }
    val showList = matches.isNotEmpty() && !exact
    // #297: the user's last selections, one tap away above the full catalogue. Raw stored names —
    // this picker allows free text, so an off-catalogue recent stays selectable here (it just
    // carries no GPS hint). Only rendered while the field is empty (typing means searching).
    val recents = if (q.isEmpty()) RecentSportsPrefs.recent(context) else emptyList()

    val pick = { name: String -> typed = null; onChange(name) }

    DialogField(com.noop.core.StudioText.t("Sport"), text, onChange = { typed = it; onChange(WorkoutEditing.storedSport(it)) }, placeholder = uiString(R.string.l10n_workouts_screen_e_g_running_7dc6eba4))
    if (showList) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(max = 168.dp)
                .verticalScroll(sportScroll),
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            if (recents.isNotEmpty()) {
                Overline(uiString(R.string.cx_recent), modifier = Modifier.padding(top = 6.dp))
                recents.forEach { name ->
                    SportSuggestionRow(
                        name = name,
                        isDistance = WorkoutSport.all
                            .firstOrNull { it.name.equals(name, ignoreCase = true) }?.isDistanceSport == true,
                        onPick = { pick(name) },
                    )
                }
                Overline(uiString(R.string.cx_all_sports), modifier = Modifier.padding(top = 6.dp))
            }
            matches.forEach { sp ->
                SportSuggestionRow(name = sp.name, isDistance = sp.isDistanceSport, onPick = { pick(sp.name) })
            }
        }
    }
}

/** One tappable suggestion row — shared by the #297 Recent block and the full catalogue list. */
@Composable
private fun SportSuggestionRow(name: String, isDistance: Boolean, onPick: () -> Unit) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onPick)
            .padding(vertical = 8.dp),
    ) {
        Text(WorkoutEditing.shownSport(name), style = NoopType.body, color = Palette.textPrimary)
        if (isDistance) {
            Spacer(Modifier.width(6.dp))
            Text(uiString(R.string.l10n_workouts_screen_gps_124667d8), style = NoopType.footnote, color = Palette.textTertiary)
        }
    }
}

@Composable
private fun DialogField(
    label: String,
    value: String,
    onChange: (String) -> Unit,
    placeholder: String = "",
    numeric: Boolean = false,
) {
    OutlinedTextField(
        value = value,
        onValueChange = onChange,
        label = { Text(label, style = NoopType.footnote) },
        placeholder = { if (placeholder.isNotEmpty()) Text(placeholder, style = NoopType.body, color = Palette.textTertiary) },
        singleLine = true,
        keyboardOptions = if (numeric) KeyboardOptions(keyboardType = KeyboardType.Number) else KeyboardOptions.Default,
        colors = workoutFieldColors(),
        modifier = Modifier.fillMaxWidth(),
    )
}

@Composable
internal fun workoutFieldColors() = OutlinedTextFieldDefaults.colors(
    focusedTextColor = Palette.textPrimary,
    unfocusedTextColor = Palette.textPrimary,
    cursorColor = Palette.accent,
    focusedBorderColor = Palette.accent,
    unfocusedBorderColor = androidx.compose.ui.graphics.Color.Transparent,
    focusedLabelColor = Palette.accent,
    unfocusedLabelColor = Palette.textSecondary,
    focusedContainerColor = Palette.surfaceInset,
    unfocusedContainerColor = Palette.surfaceInset,
)
