package com.noop.ui.forge

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.FilterList
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material.icons.rounded.MoreHoriz
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import com.noop.core.StudioText
import com.noop.core.CoreWorkouts
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import com.noop.R
import com.noop.data.WorkoutRow
import com.noop.ui.AppViewModel
import com.noop.ui.NoopPrefs
import com.noop.ui.UnitFormatter
import com.noop.ui.UnitPrefs
import com.noop.ui.WorkoutEditing
import com.noop.ui.WorkoutSource
import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.roundToInt

/**
 * Fork (DX23876), Forge parity 2026-11: the Workouts page as iOS's `ForgeWorkoutsView`: thirteen weeks of activity as a
 * calendar, this week in numbers, and the sessions grouped by week. Each session opens its detail; holding one edits,
 * relabels or removes it as the classic list allows; a session can be added afterwards. The classic list stays one
 * tap away under "Manage sessions" for its filters, multi-select and merging. Analysis migration required: no.
 */
@Composable
internal fun ForgeWorkoutsPage(viewModel: AppViewModel, onBack: () -> Unit) {
    val context = LocalContext.current
    var managing by remember { mutableStateOf(false) }
    if (managing) {
        BackHandler { managing = false }
        Hosted(stringResource(R.string.forge_wk_manage), onBack = { managing = false }) { com.noop.ui.WorkoutsScreen(viewModel) }
        return
    }
    val onManage = { managing = true }
    val colors = Forge.colors
    val loaded by viewModel.workouts.collectAsState()
    // An empty list before the first read is loading: the page said "0 this week" over a store full of sessions.
    val read by viewModel.workoutsRead.collectAsState()
    // The shared undo bar (decision 7, 2026-12-17; iOS `ForgeWorkoutsView.deleteWithUndo`): a deleted session leaves
    // the page at once and is deleted when the bar goes.
    val undo = rememberForgeUndoState()
    var hidden by remember { mutableStateOf(emptySet<String>()) }
    val all = remember(loaded, hidden) { if (hidden.isEmpty()) loaded else loaded.filter { workoutKey(it) !in hidden } }
    val zone = ZoneId.systemDefault()
    val today = LocalDate.now(zone)
    val sundayFirst = WeekStartPrefs.sundayFirst(context)
    val firstDay = if (sundayFirst) DayOfWeek.SUNDAY else DayOfWeek.MONDAY
    // Worked out once per change of the list, the day or the first weekday, as iOS's `Memo`: the page draws again on
    // every read that comes back, and each time grouped the quarter anew.
    val quarter = remember(all, zone, today, firstDay) { WorkoutQuarter.of(all, zone, today, firstDay) }
    val rows = quarter.rows
    val weeks = quarter.weeks
    val thisWeek = quarter.thisWeek
    var editing by remember { mutableStateOf<Pair<WorkoutRow?, Boolean>?>(null) }
    var detail by remember { mutableStateOf<WorkoutRow?>(null) }
    val titles = rememberSessionTitles(rows)
    BackHandler(onBack = onBack)
    val deleteWithUndo: (WorkoutRow) -> Unit = { row ->
        val key = workoutKey(row)
        hidden = hidden + key
        val day = Instant.ofEpochSecond(row.startTs).atZone(zone).toLocalDate()
            .format(DateTimeFormatter.ofPattern(android.text.format.DateFormat.getBestDateTimePattern(Locale.getDefault(), DAY_MONTH_ONLY), Locale.getDefault()))
        undo.offer(context.getString(R.string.forge_b_deleted, "${WorkoutEditing.displaySport(row.sport)}, $day"),
                   failure = context.getString(R.string.forge_b_not_deleted_workout),
                   undo = { hidden = hidden - key },
                   commit = {
                       val deleted = viewModel.deleteWorkoutsNow(listOf(row))
                       hidden = hidden - key
                       deleted
                   })
    }
    Box(Modifier.fillMaxSize()) {
    val weekOfFormat = remember {
        DateTimeFormatter.ofPattern(android.text.format.DateFormat.getBestDateTimePattern(Locale.getDefault(), DAY_MONTH_ONLY), Locale.getDefault())
    }
    // Thirteen weeks of sessions: a week is built when it scrolls into view. The head stays one item, so a card in it
    // that has nothing to show leaves no gap.
    SettingsLazyColumn {
        item(key = "head") {
            Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.gap)) {
                PageTitle(stringResource(R.string.forge_wk_title), onBack)
                Row(horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
                    ActionChip(Icons.Rounded.Add, stringResource(R.string.forge_wk_add), prominent = true) { editing = null to false }
                    ActionChip(Icons.Rounded.FilterList, stringResource(R.string.forge_wk_manage), prominent = false, onClick = onManage)
                }
                CalendarCard(quarter, today)
                WeekNumbers(quarter.current, loading = !read)
                // Heart rate after training over time (wave 2, the long view); hidden until enough sessions.
                ForgeHeartRecoveryCard()
            }
        }
        items(weeks.size, key = { weeks[it].first.toString() }) { index ->
            val (start, week) = weeks[index]
            Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.gap)) {
                Text(when (start) {
                    thisWeek -> stringResource(R.string.forge_wk_this_week)
                    thisWeek.minusWeeks(1) -> stringResource(R.string.forge_wk_last_week)
                    else -> stringResource(R.string.forge_wk_week_of, start.format(weekOfFormat))
                }, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = Forge.sceneInk.secondary,
                     modifier = Modifier.padding(start = ForgeMetrics.space1, top = ForgeMetrics.space1))
                ForgeCard(Modifier.fillMaxWidth(), contentPadding = 0.dp) {
                    week.forEachIndexed { i, row ->
                        if (i > 0) Box(Modifier.padding(start = 64.dp).fillMaxWidth().height(ForgeMetrics.hairline).background(colors.divider))
                        SessionRow(viewModel, row, sessionName(row, titles), onOpen = { detail = row }, onEdit = { r, copy -> editing = r to copy },
                                   onDelete = deleteWithUndo)
                    }
                }
            }
        }
        if (rows.isEmpty() && read) item(key = "empty") {
            Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.gap)) {
                ForgePagePhoto(R.drawable.empty_workouts)
                Text(stringResource(R.string.forge_wk_empty), style = Forge.type.body, color = Forge.sceneInk.secondary,
                     modifier = Modifier.padding(horizontal = ForgeMetrics.space1))
            }
        }
    }
    ForgeUndoBarHost(undo, Modifier.align(Alignment.BottomCenter))
    }
    detail?.let { row ->
        ForgeWorkoutDetail(vm = viewModel, row = row, onDismiss = { detail = null }, actions = {
            ForgeWorkoutActions(viewModel, row, onEdit = { r, copy -> detail = null; editing = r to copy }, onRemoved = { detail = null })
        })
    }
    editing?.let { (row, copy) ->
        ForgeWorkoutEditDialog(viewModel, row, copy, onClose = { editing = null })
    }
}

/**
 * The names the wearer gave the strength sessions among [rows] ("Push day"), read once from the shared core off the
 * main thread, keyed by [com.noop.core.CoreWorkoutRows.titleKey]. Reloads when the rows or the core's data change.
 */
@Composable
internal fun rememberSessionTitles(rows: List<WorkoutRow>): Map<String, String> {
    // The names live on the strength sessions alone (native and Hevy), so a pass that only scored days reads none.
    val revision = rememberDataKey("strength", "workouts")
    val from = rows.minOfOrNull { it.startTs } ?: 0L
    val to = rows.maxOfOrNull { it.startTs } ?: 0L
    // Opens on the names it held for this span when the page was last shown, and reads again behind them.
    val titles by produceCachedState("workouts.titles.$from.$to.${rows.size}", emptyMap<String, String>(), revision) {
        if (rows.isEmpty()) emptyMap()
                else kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
                    com.noop.core.CoreWorkoutRows.sessionTitles(from, to + 1)
                }
    }
    return titles
}

/** One row's name, for a page that shows a single session (Today, the reports): the same core read as the lists. */
@Composable
internal fun rememberSessionName(row: WorkoutRow): String = sessionName(row, rememberSessionTitles(listOf(row)))

/** The row's own name when the wearer gave the session one, else its sport, as iOS's lists show it. */
internal fun sessionName(row: WorkoutRow, titles: Map<String, String>): String =
    titles[com.noop.core.CoreWorkoutRows.titleKey(row)] ?: WorkoutEditing.shownSport(row.sport)

/** The day and month skeleton for "Week of …", localised by `getBestDateTimePattern`. */
private const val DAY_MONTH_ONLY = "dMMM"

/** A capsule action at the top of the page, as iOS's `ForgeWorkoutActionChip`. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun ActionChip(icon: androidx.compose.ui.graphics.vector.ImageVector, title: String, prominent: Boolean, onClick: () -> Unit) {
    val colors = Forge.colors
    // The Training tab's orange, as iOS: Charge's green is a score's colour, not an action's.
    val fill = if (prominent) forgeTabTint(ForgeTab.Training) else colors.inset
    val ink = if (prominent) (if (colors.dark) Color.Black else Color.White) else colors.text
    Row(Modifier.heightIn(min = 44.dp).clip(CircleShape).background(fill).combinedClickable(role = Role.Button, onClick = onClick)
            .padding(horizontal = ForgeMetrics.space4), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Icon(icon, null, tint = ink, modifier = Modifier.size(18.dp))
        Text(title, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = ink)
    }
}

/**
 * Active energy (or Effort when energy is missing) per day for the last 13 weeks, one column per week. One drawing:
 * the 91 days as boxes of their own were measured, clipped and layered one by one when the page opened.
 */
@Composable
private fun CalendarCard(quarter: WorkoutQuarter, today: LocalDate) {
    val colors = Forge.colors
    val load = quarter.load
    val top = (load.values.maxOrNull() ?: 1.0).coerceAtLeast(1.0)
    val steps = if (colors.dark) HEAT_DARK else HEAT_LIGHT
    val label = stringResource(R.string.forge_wk_cal_label)
    val value = pluralStringResource(R.plurals.forge_wk_cal_value, load.size, load.size)
    ForgeCard(Modifier.fillMaxWidth(), contentPadding = ForgeMetrics.space4) {
        Row(verticalAlignment = Alignment.Bottom) {
            Text(stringResource(R.string.forge_wk_13), style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = colors.text,
                 modifier = Modifier.weight(1f))
            Text(stringResource(R.string.forge_wk_13_sub), style = Forge.type.caption, color = colors.textSecondary)
        }
        Spacer(Modifier.height(ForgeMetrics.space2))
        Canvas(Modifier.fillMaxWidth().layout { measurable, constraints ->
            // Square days: seven rows of a cell that thirteen columns leave room for.
            val gap = 4.dp.toPx()
            val cell = ((constraints.maxWidth - 12 * gap) / 13).coerceAtLeast(0f)
            val height = (7 * cell + 6 * gap).roundToInt()
            val placeable = measurable.measure(Constraints.fixed(constraints.maxWidth, height))
            layout(placeable.width, placeable.height) { placeable.place(0, 0) }
        }.clearAndSetSemantics { contentDescription = label; stateDescription = value }) {
            val gap = 4.dp.toPx()
            val cell = (size.width - 12 * gap) / 13
            val corner = CornerRadius(4.dp.toPx())
            repeat(13) { w ->
                // The oldest week stands where reading starts.
                val x = (if (layoutDirection == LayoutDirection.Rtl) 12 - w else w) * (cell + gap)
                repeat(7) { d ->
                    val day = quarter.first.plusDays((w * 7 + d).toLong())
                    val v = load[day] ?: 0.0
                    if (!day.isAfter(today)) {
                        drawRoundRect(if (v > 0) steps[minOf(3, (v / top * 4).toInt())] else colors.inset,
                                      Offset(x, d * (cell + gap)), Size(cell, cell), corner)
                    }
                }
            }
        }
    }
}

private val HEAT_DARK = listOf(Color(0xFF6E2412), Color(0xFFA83A16), Color(0xFFE0601E), Color(0xFFFF9447))
private val HEAT_LIGHT = listOf(Color(0xFFFFD8BF), Color(0xFFFFB07A), Color(0xFFF5803A), Color(0xFFD4560F))

/** This week's count, time and Effort total, as iOS's `weekNumbers`. */
@Composable
private fun WeekNumbers(week: List<WorkoutRow>, loading: Boolean) {
    val effortFormat = rememberEffortFormat()
    val minutes = week.sumOf { (it.durationS ?: (it.endTs - it.startTs).coerceAtLeast(0).toDouble()) / 60 }.let { Math.round(it).toInt() }
    val time = if (minutes < 60) stringResource(R.string.forge_wk_min, minutes)
               else stringResource(R.string.forge_wk_h_min, minutes / 60, "%02d".format(minutes % 60))
    ForgeCard(Modifier.fillMaxWidth(), contentPadding = ForgeMetrics.space4) {
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Stat(week.size.toString().takeUnless { loading }, stringResource(R.string.forge_wk_this_week_n), Modifier.weight(1f))
            Stat(time.takeUnless { loading }, stringResource(R.string.forge_wk_time), Modifier.weight(1f))
            Stat(effortFormat(week.mapNotNull { it.strain }.sum()).takeUnless { loading }, stringResource(R.string.forge_wk_effort_total), Modifier.weight(1f))
        }
    }
}

@Composable
private fun Stat(value: String?, label: String, modifier: Modifier) {
    Column(modifier.semantics(mergeDescendants = true) {}) {
        if (value == null) ForgeLoadingBar(44.dp, 22.dp, Modifier.padding(vertical = 3.dp))
        // Shrinks before it is cut, as iOS's `minimumScaleFactor(0.5)`: "1 Std. 45 Min." lost its last word in a third
        // of the card.
        else ForgeFitText(value, Forge.type.title2.copy(fontWeight = FontWeight.Bold), Forge.colors.text, minScale = 0.5f)
        Text(label, style = Forge.type.caption, color = Forge.colors.textSecondary)
    }
}

/** One session: its sport, when and how long (and how far), its Effort; holding it shows what can be done with it. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun SessionRow(viewModel: AppViewModel, row: WorkoutRow, name: String, onOpen: () -> Unit, onEdit: (WorkoutRow, Boolean) -> Unit,
                       onDelete: ((WorkoutRow) -> Unit)? = null) {
    val context = LocalContext.current
    val colors = Forge.colors
    val effortFormat = rememberEffortFormat()
    val clock = rememberClockFormatter()
    val zone = ZoneId.systemDefault()
    val locale = Locale.getDefault()
    val start = Instant.ofEpochSecond(row.startTs).atZone(zone)
    val minutes = ((row.durationS ?: (row.endTs - row.startTs).coerceAtLeast(0).toDouble()) / 60).toInt()
    val parts = listOfNotNull(start.format(DateTimeFormatter.ofPattern("EEE", locale)) + " " + start.format(clock),
                              stringResource(R.string.forge_wk_min, minutes),
                              row.distanceM?.takeIf { it > 0 }?.let { UnitFormatter.distanceFromMeters(it, UnitPrefs.distanceSystem(context)) })
    var menu by remember { mutableStateOf(false) }
    Box {
        Row(Modifier.fillMaxWidth().combinedClickable(role = Role.Button, onClick = onOpen, onLongClick = { menu = true })
                .padding(start = 14.dp, end = 4.dp, top = 12.dp, bottom = 12.dp).semantics(mergeDescendants = true) {},
            verticalAlignment = Alignment.CenterVertically) {
            val tint = forgeSportTint(row.sport)
            // The list rows' one mark: the sport's symbol alone in its colour (iOS, design review 2026-11-28).
            Box(Modifier.size(28.dp), contentAlignment = Alignment.Center) {
                Icon(com.noop.ui.sportIcon(row.sport), contentDescription = null, tint = tint, modifier = Modifier.size(22.dp))
            }
            Spacer(Modifier.width(ForgeMetrics.space3))
            Column(Modifier.weight(1f)) {
                Text(name, style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold),
                     color = colors.text, maxLines = 2, overflow = TextOverflow.Ellipsis)
                Text(parts.joinToString(" · "), style = Forge.type.caption, color = colors.textSecondary, maxLines = 2,
                     overflow = TextOverflow.Ellipsis)
            }
            row.strain?.let { e ->
                Spacer(Modifier.width(ForgeMetrics.space2))
                Column(horizontalAlignment = Alignment.End) {
                    Text(effortFormat(e), style = Forge.type.headline, color = colors.effort)
                    Text(stringResource(R.string.forge_effort), style = Forge.type.caption, color = colors.textSecondary)
                }
            }
            // Visible, as in the classic list (owner, 2026-11-21): a long press alone hid how to delete a workout.
            // The menu hangs from the button, as iOS's; a long press on the row opens the same one there.
            Box {
                ForgeWorkoutMoreButton { menu = true }
                ForgeWorkoutMenu(viewModel, row, expanded = menu, onDismiss = { menu = false }, onEdit = onEdit, onDelete = onDelete)
            }
        }
    }
}

/** A session's natural key, as the classic list selects it. */
private fun workoutKey(row: WorkoutRow): String = "${row.startTs}|${row.sport}"

/** The "•••" with its menu in one, for a workout's own page; [onRemoved] closes that page after a delete. */
@Composable
internal fun ForgeWorkoutActions(viewModel: AppViewModel, row: WorkoutRow, onEdit: (WorkoutRow, Boolean) -> Unit,
                                 onRemoved: () -> Unit) {
    var menu by remember { mutableStateOf(false) }
    Box {
        ForgeWorkoutMoreButton { menu = true }
        ForgeWorkoutMenu(viewModel, row, expanded = menu, onDismiss = { menu = false }, onEdit = onEdit, onRemoved = onRemoved)
    }
}

/** The "•••" at a workout row's end, as iOS's `ForgeWorkoutActionsButton`. */
@Composable
internal fun ForgeWorkoutMoreButton(onClick: () -> Unit) {
    IconButton(onClick = onClick) {
        Icon(Icons.Rounded.MoreHoriz, contentDescription = stringResource(R.string.forge_workout_actions),
             tint = Forge.colors.textSecondary)
    }
}

/**
 * A workout's choices, the classic list's: a detected bout is re-labelled, edited or dismissed, a manual one edited or
 * deleted, imported history copied, edited or removed (`CoreWorkouts.canRemove`). Shared by the Workouts page and the Training tab's recent list.
 */
@Composable
internal fun ForgeWorkoutMenu(viewModel: AppViewModel, row: WorkoutRow, expanded: Boolean, onDismiss: () -> Unit,
                              onEdit: (WorkoutRow, Boolean) -> Unit, onRemoved: () -> Unit = {},
                              onDelete: ((WorkoutRow) -> Unit)? = null) {
    val colors = Forge.colors
    var relabel by remember { mutableStateOf(false) }
    var confirmRemoval by remember { mutableStateOf(false) }
    DropdownMenu(expanded = expanded, onDismissRequest = onDismiss) {
        when (WorkoutEditing.classify(row.source)) {
            WorkoutSource.DETECTED -> {
                DropdownMenuItem(text = { Text(stringResource(R.string.l10n_workouts_screen_re_label_as_33fec7b2)) },
                                 onClick = { onDismiss(); relabel = true })
                DropdownMenuItem(text = { Text(stringResource(R.string.l10n_workouts_screen_edit_details_9e62bb59)) },
                                 onClick = { onDismiss(); onEdit(row, false) })
                DropdownMenuItem(text = { Text(stringResource(R.string.l10n_workouts_screen_dismiss_not_a_workout_560c7bb5), color = colors.effort) },
                                 onClick = { onDismiss(); viewModel.dismissDetected(row); onRemoved() })
            }
            WorkoutSource.MANUAL -> {
                DropdownMenuItem(text = { Text(stringResource(R.string.l10n_workouts_screen_edit_b454359e)) },
                                 onClick = { onDismiss(); onEdit(row, false) })
                DropdownMenuItem(text = { Text(stringResource(R.string.l10n_workouts_screen_delete_f6fdbe48), color = colors.effort) },
                                 onClick = {
                                     onDismiss()
                                     // A list with the undo bar takes the delete (iOS `forgeWorkoutDelete`); otherwise it goes now.
                                     if (onDelete != null) onDelete(row) else { viewModel.deleteWorkout(row); onRemoved() }
                                 })
            }
            else -> if (CoreWorkouts.isStrengthImport(row.source)) {
                // Deleting takes its sets along; editing would lose them, so a copy stands in for it.
                DropdownMenuItem(text = { Text(stringResource(R.string.l10n_workouts_screen_duplicate_as_manual_2d580d46)) },
                                 onClick = { onDismiss(); onEdit(WorkoutEditing.asManualCopy(row), true) })
                DropdownMenuItem(text = { Text(stringResource(R.string.l10n_workouts_screen_delete_f6fdbe48), color = colors.effort) },
                                 onClick = { onDismiss(); confirmRemoval = true })
            } else if (CoreWorkouts.canRemove(row.source)) {
                // Edited in place: [ForgeWorkoutEditDialog] saves the correction and removes this import, so the
                // list never holds the session twice. onEdit gets the ORIGINAL here, with copy = true.
                DropdownMenuItem(text = { Text(stringResource(R.string.l10n_workouts_screen_edit_b454359e)) },
                                 onClick = { onDismiss(); onEdit(row, true) })
                DropdownMenuItem(text = { Text(stringResource(R.string.l10n_workouts_screen_delete_f6fdbe48), color = colors.effort) },
                                 onClick = { onDismiss(); confirmRemoval = true })
            } else {
                // An import NOOP cannot remove (a WHOOP export, Oura) stays read-only: only a copy.
                DropdownMenuItem(text = { Text(stringResource(R.string.l10n_workouts_screen_duplicate_as_manual_2d580d46)) },
                                 onClick = { onDismiss(); onEdit(WorkoutEditing.asManualCopy(row), true) })
            }
        }
    }
    if (confirmRemoval) {
        AlertDialog(
            onDismissRequest = { confirmRemoval = false },
            title = { Text(stringResource(R.string.forge_workout_remove_import)) },
            text = { Text(removeImportMessage(row.source)) },
            confirmButton = {
                TextButton(onClick = { confirmRemoval = false; viewModel.removeImportedWorkout(row, onRemoved) }) {
                    Text(stringResource(R.string.l10n_workouts_screen_delete_f6fdbe48), color = ForgeTokens.Color.systemRed.resolve())
                }
            },
            dismissButton = { TextButton(onClick = { confirmRemoval = false }) { Text(stringResource(R.string.forge_bp_cancel)) } },
        )
    }
    DropdownMenu(expanded = relabel, onDismissRequest = { relabel = false }) {
        WorkoutEditing.relabelSports.forEach { sport ->
            DropdownMenuItem(text = { Text(sport) }, onClick = {
                // The detected session is replaced by a new one, so a page on the old one closes.
                relabel = false; viewModel.relabelDetected(row, sport); onRemoved()
            })
        }
    }
}

/** What removing an import keeps, by where it came from: a health store, a Hevy account or an imported file. */
@Composable
internal fun removeImportMessage(source: String): String = when {
    CoreWorkouts.isHealthConnect(source) -> stringResource(R.string.forge_workout_remove_import_hc)
    CoreWorkouts.isHevyAccount(source) ->
        StudioText.t("It stays in Hevy. NOOP removes its sets too and will not import it again.")
    CoreWorkouts.isStrengthImport(source) ->
        StudioText.t("Your file is not changed. NOOP removes its sets too and will not import this session again.")
    CoreWorkouts.isActivityFile(source) -> stringResource(R.string.forge_workout_remove_import_file)
    else -> stringResource(R.string.forge_workout_remove_import_apple)
}

/**
 * The edit form behind every [ForgeWorkoutMenu] host, for what the menu hands `onEdit`:
 *  - `copy = false`: the wearer's own row, edited in place ([AppViewModel.saveManualWorkout] with `replacing`);
 *  - `copy = true` and an import NOOP can remove: the ORIGINAL import. The form opens on its manual copy, and the save
 *    stores the correction and then removes the import ([AppViewModel.replaceImportedWorkout]), so the session is
 *    listed once;
 *  - `copy = true` otherwise: an already built copy of a read-only import, saved as a pure add.
 */
@Composable
internal fun ForgeWorkoutEditDialog(viewModel: AppViewModel, row: WorkoutRow?, copy: Boolean, onClose: () -> Unit) {
    // No row when a workout is added; only the copy of a removable import replaces its original.
    val replaced = row?.takeIf { copy && CoreWorkouts.canRemove(it.source) }
    com.noop.ui.ManualWorkoutDialog(
        editing = replaced?.let { WorkoutEditing.asManualCopy(it) } ?: row,
        isCopy = copy,
        onDismiss = onClose,
        onSave = { saved, replacing ->
            if (replaced != null) viewModel.replaceImportedWorkout(saved, original = replaced)
            else viewModel.saveManualWorkout(saved, if (copy) null else replacing)
            onClose()
        },
    )
}
