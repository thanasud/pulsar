package com.noop.ui.forge.studio

import com.noop.ui.forge.ForgePhoto
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGesturesAfterLongPress
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.DragHandle
import androidx.compose.material.icons.rounded.RemoveCircle
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.scale
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.noop.core.CoreStudio
import com.noop.core.CoreStudio.objects
import com.noop.core.CoreStudio.str
import com.noop.core.StudioText
import com.noop.ui.UnitPrefs
import com.noop.ui.UnitSystem
import com.noop.ui.forge.Forge
import com.noop.ui.forge.LongTermSetupPage
import com.noop.ui.forge.RaceDatePicker
import com.noop.ui.forge.ForgeTokens
import com.noop.ui.forge.resolve
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.time.LocalDate
import kotlin.math.roundToInt

/*
 * Fork (DX23876), Training Studio on Android: iOS `StudioGoalStackView.swift` (StudioGoalStackView,
 * StudioConflictSheet) and `StudioGoalDetailSheet.swift`. The picking, ranking and every rule of a goal's details are
 * the shared ones (`StudioGoalStackLogic`, `StudioGoalDetailLogic`) behind `studio.goals.*` (`CoreStudioGoals`).
 *
 * Analysis migration required: no.
 */


// MARK: StudioGoalStackView

/**
 * iOS `StudioGoalStackView`: large picture tiles by kind to pick from, the picked goals as a stack below that is
 * dragged to rank them, the first marked as the one that leads, and the first conflict as one sentence with its
 * reason a tap away. [stack] is `CoreStudioGoals.stack`; [onTap] gets a tile's index, [onMove] the list's drop offset
 * as SwiftUI's `onMove` gives it, [onRemove] and [onDetails] a goal id.
 */
@Composable
fun StudioGoalStackView(stack: JSONObject, onTap: (Int) -> Unit, onMove: (Int, Int) -> Unit, onRemove: (String) -> Unit,
                        onDetails: (String) -> Unit) {
    var why by remember { mutableStateOf<JSONObject?>(null) }
    val large = LocalDensity.current.fontScale >= 1.3f
    val tiles = stack.optJSONArray("tiles").objects()
    val picked = stack.optJSONArray("picked").objects()
    Column(verticalArrangement = Arrangement.spacedBy(20.dp)) {
        // Two picture tiles a row; one at the large text sizes, where two would cut their titles off.
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            tiles.chunked(if (large) 1 else 2).forEach { row ->
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    for (tile in row) GoalTile(tile, large, Modifier.weight(1f)) { onTap(tile.optInt("index")) }
                    if (row.size == 1 && !large) Spacer(Modifier.weight(1f))
                }
            }
        }
        if (picked.isNotEmpty()) {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                BuilderSection(StudioText.t("Your goals, most important first"))
                BuilderCaption(StudioText.t("Drag to change the order. The first goal decides the phases; the others get at least what keeps them."))
                GoalRows(picked, onMove, onRemove, onDetails)
                stack.optJSONObject("conflict")?.let { conflict ->
                    Row(Modifier.fillMaxWidth().heightIn(min = 44.dp).clickable(role = Role.Button) { why = conflict },
                        verticalAlignment = Alignment.Top, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Icon(studioSymbol("exclamationmark.circle"), null, tint = Forge.colors.effort,
                             modifier = Modifier.size(18.dp))
                        Text(conflict.optString("sentence"), Modifier.weight(1f), style = Forge.type.footnote,
                             color = Forge.colors.text)
                        Text(StudioText.t("Why"), style = Forge.type.caption.copy(fontWeight = FontWeight.SemiBold),
                             color = builderAccent())
                    }
                }
            }
        }
    }
    why?.let { StudioConflictSheet(it.optString("sentence"), it.optString("why")) { why = null } }
}

@Composable
private fun GoalTile(tile: JSONObject, large: Boolean, modifier: Modifier, onSelect: () -> Unit) {
    val rank = tile.optInt("rank", 0).takeIf { tile.has("rank") && !tile.isNull("rank") }
    val count = tile.optInt("count")
    val disabled = tile.optBoolean("disabled")
    val tint = studioTint(tile.str("tint"))
    val title = tile.optString("title")
    val shape = RoundedCornerShape(studioCardRadius)
    val badge by animateFloatAsState(if (rank != null) 1f else 0f, label = "rank")
    val hint = if (count > 0 && tile.optBoolean("toggles")) StudioText.t("Removes this goal") else StudioText.t("Adds this goal")
    Box(modifier.aspectRatio(if (large) 16f / 9f else 4f / 3f).clip(shape)
            .then(if (rank != null) Modifier.border(3.dp, tint, shape) else Modifier)
            .clickable(enabled = !disabled, role = Role.Button, onClick = onSelect)
            .alpha(if (disabled) 0.45f else 1f)
            .clearAndSetSemantics {
                contentDescription = title
                stateDescription = rank?.let { StudioText.t("Rank %lld", it) } ?: ""
                selected = count > 0
                onClick(label = hint) { onSelect(); true }
            }) {
        StudioPhotoImage(tile.optString("photo"), Modifier.fillMaxSize())
        Box(Modifier.fillMaxSize().background(Brush.verticalGradient(
            0.5f to ForgePhoto.shade.copy(alpha = 0f), 1f to ForgePhoto.shade.copy(alpha = 0.62f))))
        Column(Modifier.align(Alignment.BottomStart).padding(12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Icon(studioSymbol(tile.optString("symbol")), null, tint = studioOnPhoto, modifier = Modifier.size(18.dp))
            Text(title, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = studioOnPhoto, maxLines = 2)
        }
        if (rank != null) {
            Box(Modifier.align(Alignment.TopEnd).padding(8.dp).scale(badge).widthIn(min = 28.dp).heightIn(min = 28.dp)
                    .clip(CircleShape).background(tint).padding(horizontal = 6.dp),
                contentAlignment = Alignment.Center) {
                Text(rank.toString() + (if (count > 1) "+" else ""),
                     style = Forge.type.bodyNumber.copy(fontWeight = FontWeight.Bold), color = studioOnPhoto)
            }
        }
    }
}

/**
 * The picked goals as iOS's list in edit mode: a delete control leading, a drag handle trailing (long-press anywhere
 * on the row works too), the rank, the goal and its details. Talkback gets "move up" and "move down" as actions.
 */
@Composable
private fun GoalRows(picked: List<JSONObject>, onMove: (Int, Int) -> Unit, onRemove: (String) -> Unit,
                     onDetails: (String) -> Unit) {
    var dragging by remember { mutableStateOf<Int?>(null) }
    var dragY by remember { mutableFloatStateOf(0f) }
    var rowHeight by remember { mutableFloatStateOf(1f) }
    fun drop(from: Int) {
        val target = (from + (dragY / rowHeight).roundToInt()).coerceIn(0, picked.size - 1)
        dragging = null
        dragY = 0f
        // SwiftUI's drop offset: moving down lands before the row after the target.
        if (target != from) onMove(from, if (target > from) target + 1 else target)
    }
    BuilderGroup {
        picked.forEachIndexed { index, goal ->
            if (index > 0) BuilderDivider(inset = 52.dp)
            val lifted = dragging == index
            val rank = goal.optInt("rank")
            val tint = studioTint(goal.str("tint"))
            val title = goal.optString("title")
            val dragModifier = Modifier.pointerInput(index, picked.size) {
                detectDragGesturesAfterLongPress(
                    onDragStart = { dragging = index; dragY = 0f },
                    onDragEnd = { drop(index) }, onDragCancel = { dragging = null; dragY = 0f },
                    onDrag = { change, amount -> change.consume(); dragY += amount.y })
            }
            Row(Modifier.fillMaxWidth().heightIn(min = 60.dp)
                    .onSizeChanged { rowHeight = it.height.toFloat().coerceAtLeast(1f) }
                    .offset { IntOffset(0, if (lifted) dragY.roundToInt() else 0) }
                    .background(if (lifted) Forge.colors.surfaceTop else Color.Transparent)
                    .then(dragModifier)
                    .padding(start = 8.dp, end = 4.dp, top = 6.dp, bottom = 6.dp)
                    .semantics(mergeDescendants = true) {
                        customActions = buildList {
                            if (index > 0) add(CustomAccessibilityAction(StudioText.t("Move up")) { onMove(index, index - 1); true })
                            if (index < picked.size - 1) {
                                add(CustomAccessibilityAction(StudioText.t("Move down")) { onMove(index, index + 2); true })
                            }
                            add(CustomAccessibilityAction(StudioText.t("Delete")) { onRemove(goal.optString("id")); true })
                        }
                    },
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Icon(Icons.Rounded.RemoveCircle, contentDescription = StudioText.t("Delete"),
                     tint = ForgeTokens.Color.systemRed.resolve(),
                     modifier = Modifier.size(32.dp).clip(CircleShape)
                         .clickable(role = Role.Button) { onRemove(goal.optString("id")) }.padding(4.dp))
                Text(StudioText.t("%lld", rank), Modifier.width(20.dp),
                     style = Forge.type.bodyNumber.copy(fontWeight = FontWeight.Bold),
                     color = if (rank == 1) Forge.colors.text else Forge.colors.textSecondary)
                Icon(studioSymbol(goal.optString("symbol")), null, tint = tint, modifier = Modifier.width(24.dp).size(20.dp))
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
                    Text(title, style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.text)
                    goal.str("detail")?.let { Text(it, style = Forge.type.caption, color = Forge.colors.textSecondary) }
                }
                if (rank == 1) {
                    Text(StudioText.t("Leads"), Modifier.clip(CircleShape).background(tint.copy(alpha = 0.24f))
                            .padding(horizontal = 8.dp, vertical = 3.dp),
                         style = Forge.type.overline.copy(letterSpacing = Forge.type.caption.letterSpacing,
                                                          fontWeight = FontWeight.SemiBold), color = Forge.colors.text)
                }
                if (goal.optBoolean("hasDetails")) {
                    Icon(studioSymbol("slider.horizontal.3"), contentDescription = StudioText.t("Details"),
                         tint = Forge.colors.textSecondary,
                         modifier = Modifier.size(40.dp).clip(CircleShape)
                             .clickable(role = Role.Button) { onDetails(goal.optString("id")) }.padding(10.dp))
                }
                Icon(Icons.Rounded.DragHandle, null, tint = Forge.colors.textTertiary,
                     modifier = Modifier.size(24.dp).pointerInput(index, picked.size) {
                         detectVerticalDragGestures(
                             onDragStart = { dragging = index; dragY = 0f },
                             onDragEnd = { drop(index) }, onDragCancel = { dragging = null; dragY = 0f },
                             onVerticalDrag = { change, amount -> change.consume(); dragY += amount })
                     })
            }
        }
    }
}

// MARK: StudioConflictSheet

/** iOS `StudioConflictSheet`: the reason behind a conflict, in a few sentences. */
@Composable
fun StudioConflictSheet(sentence: String, why: String, onDismiss: () -> Unit) {
    BuilderSheet("", onDismiss = onDismiss, trailing = StudioText.t("Done") to onDismiss) {
        Text(sentence, Modifier.semantics { heading() }, style = Forge.type.title2.copy(fontWeight = FontWeight.Bold),
             color = Forge.colors.text)
        Text(why, style = Forge.type.body, color = Forge.colors.textSecondary)
    }
}

// MARK: StudioGoalDetailSheet

/**
 * iOS `StudioGoalDetailSheet`: only what the goal's kind needs. A race asks distance, sport, day, importance and an
 * optional time; an endurance goal its sport; a strength goal up to three lifts; a muscle goal the regions; weight
 * loss shows the app's one target weight; a sport goal which sport, the days and matches, the season. The sheet lives
 * in the core between taps (`studio.goals.detail`, `.edit`); Done saves it into the builder ([onSaved] gets the
 * builder's page), Cancel leaves the goal as it was.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun StudioGoalDetailSheet(builderId: String, goalId: String, onSaved: (JSONObject) -> Unit, onRaceSetup: (String) -> Unit = {},
                          onClose: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var view by remember { mutableStateOf<JSONObject?>(null) }
    var pickingDate by remember { mutableStateOf<String?>(null) }
    var settingWeight by remember { mutableStateOf(false) }
    fun args(): JSONObject = JSONObject().put("id", builderId)
        .put("imperial", UnitPrefs.system(context) == UnitSystem.IMPERIAL)
        .apply { com.noop.ui.NoopPrefs.of(context).getString(com.noop.core.CoreDietPlan.KEY, null)?.let { put("dietPlan", it) } }
    LaunchedEffect(builderId, goalId) {
        view = withContext(Dispatchers.IO) {
            CoreStudio.call(context, "studio.goals.detail", args().put("goalId", goalId))
        }
    }
    fun edit(change: JSONObject) {
        val sheet = view?.optJSONObject("sheet") ?: return
        scope.launch {
            withContext(Dispatchers.IO) {
                CoreStudio.call(context, "studio.goals.edit", args().put("sheet", sheet).put("change", change))
            }?.let { view = it }
        }
    }
    fun save(then: () -> Unit = {}) {
        val sheet = view?.optJSONObject("sheet") ?: return
        scope.launch {
            withContext(Dispatchers.IO) { CoreStudio.call(context, "studio.goals.save", args().put("sheet", sheet)) }
                ?.let(onSaved)
            then()
            onClose()
        }
    }
    if (settingWeight) {
        Dialog(onDismissRequest = { settingWeight = false }, properties = DialogProperties(usePlatformDefaultWidth = false)) {
            Box(Modifier.fillMaxSize().background(Forge.colors.canvas)) {
                LongTermSetupPage(onBack = { settingWeight = false }, onCreated = { settingWeight = false; edit(JSONObject()) })
            }
        }
    }
    val v = view
    BuilderSheet(v?.optString("title") ?: "", onDismiss = onClose, leading = StudioText.t("Cancel") to onClose,
                 trailing = StudioText.t("Done") to { save() }) {
        if (v == null) return@BuilderSheet
        val sheet = v.optJSONObject("sheet") ?: JSONObject()
        val goal = sheet.optJSONObject("goal") ?: JSONObject()
        when (v.optString("kind")) {
            "race" -> {
                val multisport = v.optJSONObject("multisport")
                if (multisport != null) StudioMultisportSection(multisport, ::edit)
                BuilderFormSection(StudioText.t("Race")) {
                    if (multisport == null) {
                        BuilderMenuRow(StudioText.t("Distance"), v.optJSONArray("distances").objects().map { it.optDouble("meters") to it.optString("label") },
                                       goal.optDouble("distanceM", 10_000.0), { edit(JSONObject().put("distance", it)) })
                        BuilderDivider()
                        BuilderMenuRow(StudioText.t("Sport"), v.optJSONArray("families").objects().map { it.optString("key") to it.optString("name") },
                                       goal.str("family") ?: "running", { edit(JSONObject().put("family", it)) })
                        BuilderDivider()
                    }
                    DateRow(StudioText.t("Race day"), v.optString("raceDayText")) { pickingDate = "raceDay" }
                    BuilderDivider()
                    BuilderMenuRow(StudioText.t("Importance"), listOf("a" to StudioText.t("Main race"), "b" to StudioText.t("Important"), "c" to StudioText.t("Training race")),
                                   v.optString("tier", "a"), { edit(JSONObject().put("tier", it)) })
                }
                BuilderFormSection(null, footer = if (multisport == null) StudioText.t("Add your GPX file and see your finishing time right away. You can also do it later.")
                                                  else StudioText.t("One value for each sport and you see your finishing time right away. You can also do it later.")) {
                    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(role = Role.Button) { save { onRaceSetup(goalId) } },
                        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        Icon(studioSymbol("map"), null, tint = builderAccent())
                        Text(StudioText.t("Course, start and food"), style = Forge.type.body, color = builderAccent())
                    }
                }
                BuilderFormSection(null, footer = StudioText.t("Without a target the plan trains for your best on the day.")) {
                    val hasTime = sheet.optBoolean("hasTime")
                    BuilderToggle(StudioText.t("Target time"), hasTime, { edit(JSONObject().put("hasTime", it)) })
                    if (hasTime) {
                        val hours = sheet.optInt("hours")
                        val minutes = sheet.optInt("minutes", 50)
                        BuilderDivider()
                        BuilderStepper(StudioText.t("%lld h", hours), hours, 0..9, 1) { edit(JSONObject().put("hours", it)) }
                        BuilderDivider()
                        BuilderStepper(StudioText.t("%lld min", minutes), minutes, 0..59, 1) { edit(JSONObject().put("minutes", it)) }
                    }
                }
                StudioOpenWaterSection(v.optJSONObject("openWater"), ::edit)
            }
            "endurance" -> {
                BuilderFormSection(StudioText.t("Sport")) {
                    val chosen = goal.str("family") ?: "running"
                    v.optJSONArray("families").objects().forEachIndexed { i, f ->
                        if (i > 0) BuilderDivider()
                        val on = f.optString("key") == chosen
                        Row(Modifier.fillMaxWidth().heightIn(min = 44.dp)
                                .clickable(role = Role.RadioButton) { edit(JSONObject().put("family", f.optString("key"))) }
                                .semantics { selected = on },
                            verticalAlignment = Alignment.CenterVertically) {
                            Text(f.optString("name"), Modifier.weight(1f), style = Forge.type.body, color = Forge.colors.text)
                            if (on) Icon(studioSymbol("checkmark"), null, tint = builderAccent())
                        }
                    }
                }
                StudioOpenWaterSection(v.optJSONObject("openWater"), ::edit)
            }
            "strength" -> BuilderFormSection(StudioText.t("Lifts to get stronger in"),
                                             footer = StudioText.t("Up to three. Without a choice the plan uses the main lifts of each movement.")) {
                v.optJSONArray("lifts").objects().forEachIndexed { i, lift ->
                    if (i > 0) BuilderDivider()
                    BuilderToggle(lift.optString("title"), lift.optBoolean("on"),
                                  { edit(JSONObject().put("lift", JSONObject().put("id", lift.optString("id")).put("on", it))) })
                }
            }
            "muscle" -> BuilderFormSection(StudioText.t("Where to build")) {
                v.optJSONArray("regions").objects().forEachIndexed { i, r ->
                    if (i > 0) BuilderDivider()
                    BuilderToggle(r.optString("name"), r.optBoolean("on"),
                                  { edit(JSONObject().put("region", JSONObject().put("region", r.optString("region")).put("on", it))) })
                }
            }
            "weightLoss" -> BuilderFormSection(StudioText.t("Target weight"), footer = StudioText.t("The same target as on the weight page.")) {
                val target = v.str("weightTarget")
                if (target != null) {
                    Row(Modifier.fillMaxWidth().heightIn(min = 44.dp), verticalAlignment = Alignment.CenterVertically) {
                        Text(StudioText.t("Target weight"), Modifier.weight(1f), style = Forge.type.body, color = Forge.colors.text)
                        Text(target, style = Forge.type.bodyNumber, color = Forge.colors.textSecondary)
                    }
                    BuilderDivider()
                }
                Row(Modifier.fillMaxWidth().heightIn(min = 44.dp).clickable(role = Role.Button) { settingWeight = true },
                    verticalAlignment = Alignment.CenterVertically) {
                    Text(if (target == null) StudioText.t("Set a target weight") else StudioText.t("Change the target weight"), Modifier.weight(1f),
                         style = Forge.type.body, color = Forge.colors.text)
                    Icon(studioSymbol("chevron.right"), null, tint = Forge.colors.textTertiary)
                }
            }
            "sport" -> {
                BuilderFormSection(StudioText.t("Sport")) {
                    BuilderMenuRow(StudioText.t("Sport"), v.optJSONArray("sports").objects().map { it.optString("key") to it.optString("name") },
                                   v.optString("sport"), { edit(JSONObject().put("sport", it)) })
                }
                val days = v.optJSONArray("days").objects()
                val played = days.filter { it.optBoolean("played") }
                BuilderFormSection(StudioText.t("When do you play?"),
                                   footer = if (played.isEmpty()) StudioText.t("Without days your sport does not show in the plan. The plan builds around the days you pick.")
                                            else StudioText.t("The plan builds around these days and keeps hard sessions away from them.")) {
                    DayChips(days, on = { it.optBoolean("played") }) { edit(JSONObject().put("played", it.optInt("weekday"))) }
                    BuilderDivider()
                    val minutes = sheet.optInt("playedMinutes", 90)
                    val range = v.optJSONArray("minutesRange")
                    BuilderStepper(StudioText.t("%lld min each time", minutes), minutes,
                                   (range?.optInt(0) ?: 30)..(range?.optInt(1) ?: 240), range?.optInt(2) ?: 15) {
                        edit(JSONObject().put("playedMinutes", it))
                    }
                }
                if (played.isNotEmpty()) {
                    BuilderFormSection(StudioText.t("Which of these days are matches?"),
                                       footer = StudioText.t("The day before a match stays light and the day after is for recovery.")) {
                        DayChips(played, on = { it.optBoolean("match") }) { edit(JSONObject().put("match", it.optInt("weekday"))) }
                    }
                }
                BuilderFormSection(null, footer = StudioText.t("With dates the plan runs a pre-season before the start and holds strength with one session a week in season.")) {
                    val season = v.optBoolean("season")
                    BuilderToggle(StudioText.t("Season dates"), season, { edit(JSONObject().put("season", it)) })
                    if (season) {
                        BuilderDivider()
                        DateRow(StudioText.t("Season starts"), v.optString("seasonStartText")) { pickingDate = "seasonStart" }
                        BuilderDivider()
                        DateRow(StudioText.t("Season ends"), v.optString("seasonEndText")) { pickingDate = "seasonEnd" }
                    }
                }
            }
            else -> BuilderFormSection(null) {
                Text(StudioText.t("Nothing to set. The plan doses this goal from your week and your data."),
                     Modifier.padding(vertical = 12.dp), style = Forge.type.body, color = Forge.colors.textSecondary)
            }
        }
    }
    pickingDate?.let { key ->
        val current = when (key) {
            "raceDay" -> sheet(v)?.optString("raceDay")
            else -> sheet(v)?.optJSONObject("goal")?.str(key)
        }
        val initial = runCatching { LocalDate.parse(current) }.getOrNull() ?: LocalDate.now()
        RaceDatePicker(initial, confirm = StudioText.t("Done"), onDismiss = { pickingDate = null },
                       earliest = if (key == "raceDay") LocalDate.now() else LocalDate.now().minusYears(5)) { picked ->
            pickingDate = null
            edit(JSONObject().put(key, picked.toString()))
        }
    }
}

private fun sheet(view: JSONObject?): JSONObject? = view?.optJSONObject("sheet")

/** A date row: the label and the day, opening the date picker. */
@Composable
private fun DateRow(label: String, value: String, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 44.dp).clickable(role = Role.Button, onClick = onClick),
        verticalAlignment = Alignment.CenterVertically) {
        Text(label, Modifier.weight(1f), style = Forge.type.body, color = Forge.colors.text)
        Text(value, Modifier.clip(RoundedCornerShape(6.dp)).background(studioFill()).padding(horizontal = 10.dp, vertical = 6.dp),
             style = Forge.type.body, color = Forge.colors.text)
    }
}

/** iOS's day chips: a weekday's short name in a capsule, the accent filled when on; seven wrap at large text. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun DayChips(days: List<JSONObject>, on: (JSONObject) -> Boolean, onTap: (JSONObject) -> Unit) {
    FlowRow(Modifier.fillMaxWidth().padding(vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(6.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp), maxItemsInEachRow = 7) {
        for (day in days) {
            val isOn = on(day)
            Box(Modifier.weight(1f).widthIn(min = 40.dp).heightIn(min = 36.dp).clip(CircleShape)
                    .background(if (isOn) builderAccent() else studioFill())
                    .clickable(role = Role.Checkbox) { onTap(day) }
                    .clearAndSetSemantics { contentDescription = day.optString("name"); selected = isOn },
                contentAlignment = Alignment.Center) {
                Text(day.optString("short"),
                     style = Forge.type.footnote.copy(fontWeight = if (isOn) FontWeight.SemiBold else FontWeight.Normal),
                     color = if (isOn) studioOnAccent() else Forge.colors.text)
            }
        }
    }
}
