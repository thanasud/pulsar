package com.noop.ui.forge.studio

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Remove
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.SwipeToDismissBox
import androidx.compose.material3.Switch
import androidx.compose.material3.SwipeToDismissBoxValue
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.material3.rememberSwipeToDismissBoxState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.noop.core.CoreStudio
import com.noop.core.CoreStudio.objects
import com.noop.core.CoreStudio.str
import com.noop.core.StudioText
import com.noop.ui.forge.Forge
import com.noop.ui.forge.ForgeTokens
import com.noop.ui.forge.forgeSwitchColors
import com.noop.ui.forge.resolve
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject

/*
 * Fork (DX23876), Training Studio on Android: iOS `StudioSessionSheet.swift`. The sheet's words, figures and edits come
 * from the core (`studio.plan.sheet`, `CoreStudioPlan`); see docs/fork/android/studio-parity/plan.md.
 */

/**
 * One session opened from the week board (ui-brief.md §4): its day, its length and its content in the editor of its
 * kind. Done hands the edited session back; the plan page writes it as that week's override and the validator judges
 * it like any other change. Remove leaves a rest day. [nutrition] is the session's one nutrition line, resolved by the
 * plan page; [onDismiss] closes the sheet (iOS `dismiss`).
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun StudioSessionSheet(session: JSONObject, detailed: Boolean, onSave: (JSONObject) -> Unit, onRemove: () -> Unit,
                       onStart: ((JSONObject) -> Unit)? = null, onStartStrength: (() -> Unit)? = null,
                       setup: JSONObject? = null, onSwapWholePlan: ((JSONObject, String) -> Unit)? = null,
                       onRate: ((String, Boolean) -> Unit)? = null, nutrition: String? = null,
                       // The thresholds a file of this session is written with; null offers no file.
                       profile: JSONObject? = null, onDismiss: () -> Unit = {}) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var current by remember { mutableStateOf(session) }
    var model by remember { mutableStateOf<JSONObject?>(null) }
    var filesOpen by remember { mutableStateOf(false) }

    /** The sheet's view model for the session as edited, with an optional day, length or drill edit applied. */
    fun reload(edit: JSONObject? = null) {
        val args = JSONObject().put("session", current)
        if (setup != null) args.put("setup", setup)
        if (edit != null) args.put("edit", edit)
        scope.launch {
            val out = withContext(Dispatchers.IO) { CoreStudio.call(context, "studio.plan.sheet", args) } ?: return@launch
            model = out
            out.optJSONObject("session")?.let { current = it }
        }
    }
    LaunchedEffect(Unit) { reload() }

    val m = model
    val kind = m?.optString("kind") ?: ""
    val isEditor = kind == "strength" || kind == "endurance"
    val isEndurance = kind == "endurance"
    val dismiss = onDismiss
    // The sheet's start, if this session can start from here.
    val start: Pair<String, () -> Unit>? = when {
        onStart != null && isEndurance -> StudioText.t("Start guided") to { onStart(current); dismiss() }
        onStartStrength != null && kind == "strength" -> StudioText.t("Start") to { dismiss(); onStartStrength() }
        else -> null
    }

    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = Forge.colors.canvas, dragHandle = null) {
        Column(Modifier.fillMaxSize()) {
            // The photo carries the title; the bar keeps only Cancel and Done.
            Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                TextButton(onClick = dismiss) { Text(StudioText.t("Cancel"), color = accent()) }
                Text(if (isEditor || m == null) "" else m.optString("title"), maxLines = 1,
                    modifier = Modifier.weight(1f), color = Forge.colors.text,
                    style = Forge.type.headline, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
                TextButton(onClick = { onSave(current); dismiss() }) {
                    Text(StudioText.t("Done"), color = accent(), fontWeight = FontWeight.SemiBold)
                }
            }
            Box(Modifier.weight(1f)) {
                if (m != null) {
                    val header: @Composable () -> Unit = {
                        SheetHeader(m, nutrition, isEndurance, ::reload,
                                    onFiles = if (profile != null && isEndurance) ({ filesOpen = true }) else null)
                    }
                    when (kind) {
                        "strength" -> StudioStrengthEditor(session = current, onChange = { current = it; reload() },
                            detailed = detailed, setup = setup, onSwapWholePlan = onSwapWholePlan, onRate = onRate,
                            top = header)
                        "endurance" -> StudioEnduranceEditor(session = current, onChange = { current = it; reload() },
                            detailed = detailed, top = header)
                        "mobility" -> MobilityList(m, isEndurance, ::reload)
                        else -> LazyColumn(Modifier.fillMaxSize().padding(horizontal = 16.dp)) {
                            item { GroupCard { DayAndLength(m, isEndurance, ::reload) } }
                        }
                    }
                }
            }
            Actions(start, onRemove = { onRemove(); dismiss() })
        }
    }
    if (filesOpen && profile != null) {
        SessionFileSheet(current, profile, poolLengthM = setup?.optInt("poolLengthM", 25)?.takeIf { it > 0 } ?: 25) {
            filesOpen = false
        }
    }
}

@Composable
private fun accent() = ForgeTokens.StrandPalette.forgeTrainingAccent.resolve()

@Composable
private fun GroupCard(content: @Composable () -> Unit) {
    Box(Modifier.fillMaxWidth().padding(vertical = 8.dp)
        .background(Forge.colors.surface, RoundedCornerShape(studioCardRadius)).padding(horizontal = 16.dp, vertical = 12.dp)) {
        content()
    }
}

/** The session's photo with its title and figures, then day and length, at the head of the kind's editor. */
@Composable
private fun SheetHeader(m: JSONObject, nutrition: String?, isEndurance: Boolean, reload: (JSONObject?) -> Unit,
                        onFiles: (() -> Unit)? = null) {
    Column {
        StudioPhotoHeader(photo = m.optString("photo"), title = m.optString("title"), eyebrow = m.str("eyebrow"),
            figures = m.optJSONArray("figures").objects().map { it.optString("value") to it.optString("label") },
            height = 210.dp, modifier = Modifier.clip(RoundedCornerShape(studioCardRadius)))
        // Day and length, and the session's nutrition line.
        Column(Modifier.padding(top = 12.dp).fillMaxWidth()
            .background(Forge.colors.surface, RoundedCornerShape(studioCardRadius))
            .padding(horizontal = 16.dp, vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            DayAndLength(m, isEndurance, reload)
            Variants(m, reload)
            m.str("tip")?.let {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Icon(studioSymbol("lightbulb.fill"), null, tint = accent(), modifier = Modifier.size(16.dp))
                    Text(it, style = Forge.type.caption, color = Forge.colors.textSecondary)
                }
            }
            if (nutrition != null) {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Icon(studioSymbol("fork.knife"), null, tint = Forge.colors.nutritionInk, modifier = Modifier.size(16.dp))
                    Text(nutrition, style = Forge.type.caption, color = Forge.colors.textSecondary)
                }
            }
            if (onFiles != null) {
                Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(role = Role.Button, onClick = onFiles),
                    verticalAlignment = Alignment.CenterVertically) {
                    Text(StudioText.t("Save as a file"), style = Forge.type.body, color = Forge.colors.text,
                         modifier = Modifier.weight(1f))
                    Icon(studioSymbol("chevron.right"), null, tint = Forge.colors.textSecondary, modifier = Modifier.size(18.dp))
                }
            }
        }
    }
}

/** The same session another way: another ride of its kind, or the run on a treadmill (iOS `variants`). */
@Composable
private fun Variants(m: JSONObject, reload: (JSONObject?) -> Unit) {
    val rides = m.optJSONArray("rides")?.let { a -> List(a.length()) { a.optString(it) } }.orEmpty()
    if (rides.isNotEmpty()) {
        var choosing by remember { mutableStateOf(false) }
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(StudioText.t("Another ride"), style = Forge.type.body, color = Forge.colors.text)
            Spacer(Modifier.weight(1f))
            Box {
                Box(Modifier.heightIn(min = 48.dp).clickable(role = Role.DropdownList) { choosing = true },
                    contentAlignment = Alignment.Center) {
                    Text(StudioText.t("Choose"), style = Forge.type.body, color = accent())
                }
                DropdownMenu(expanded = choosing, onDismissRequest = { choosing = false }) {
                    rides.forEachIndexed { index, label ->
                        DropdownMenuItem(text = { Text(label) }, onClick = {
                            choosing = false
                            reload(JSONObject().put("ride", index))
                        })
                    }
                }
            }
        }
    }
    if (m.has("treadmill")) {
        val on = m.optBoolean("treadmill")
        Row(Modifier.fillMaxWidth().heightIn(min = 48.dp)
            .toggleable(value = on, role = Role.Switch) { reload(JSONObject().put("treadmill", it)) },
            verticalAlignment = Alignment.CenterVertically) {
            Text(StudioText.t("On a treadmill"), style = Forge.type.body, color = Forge.colors.text)
            Spacer(Modifier.weight(1f))
            Switch(checked = on, onCheckedChange = null, colors = forgeSwitchColors())
        }
    }
}

/** The day picker, and for every kind but endurance the length stepper (10 to 240 min in fives). */
@Composable
private fun DayAndLength(m: JSONObject, isEndurance: Boolean, reload: (JSONObject?) -> Unit) {
    var picking by remember { mutableStateOf(false) }
    val weekdays = m.optJSONArray("weekdays").objects()
    val chosen = weekdays.firstOrNull { it.optInt("value") == m.optInt("weekday") }?.optString("name") ?: ""
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(StudioText.t("Day"), style = Forge.type.body, color = Forge.colors.text)
            Spacer(Modifier.weight(1f))
            Box {
                Text(chosen, style = Forge.type.body, color = accent(),
                    modifier = Modifier.clickable { picking = true }
                        .semantics { contentDescription = StudioText.t("Day") + ", " + chosen; role = Role.DropdownList }
                        .padding(vertical = 6.dp))
                DropdownMenu(expanded = picking, onDismissRequest = { picking = false }) {
                    for (w in weekdays) {
                        DropdownMenuItem(text = { Text(w.optString("name")) }, onClick = {
                            picking = false
                            reload(JSONObject().put("weekday", w.optInt("value")))
                        })
                    }
                }
            }
        }
        if (!isEndurance) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(StudioText.t("Length"), style = Forge.type.body, color = Forge.colors.text)
                Spacer(Modifier.weight(1f))
                Text(StudioText.t("%lld min", m.optInt("minutes")), style = Forge.type.bodyNumber,
                    color = Forge.colors.textSecondary)
                val minutes = m.optInt("minutes")
                StepButton(Icons.Rounded.Remove, enabled = minutes > 10) { reload(JSONObject().put("minutesStep", -1)) }
                StepButton(Icons.Rounded.Add, enabled = minutes < 240) { reload(JSONObject().put("minutesStep", 1)) }
            }
        }
    }
}

@Composable
private fun StepButton(icon: androidx.compose.ui.graphics.vector.ImageVector, enabled: Boolean, onClick: () -> Unit) {
    Box(Modifier.size(width = 44.dp, height = 32.dp).clip(RoundedCornerShape(8.dp)).background(studioFill())
        .clickable(enabled = enabled, onClick = onClick), contentAlignment = Alignment.Center) {
        Icon(icon, null, tint = if (enabled) Forge.colors.text else Forge.colors.textTertiary, modifier = Modifier.size(18.dp))
    }
}

/** A mobility session: day and length, the balance safety note, and the drills (swipe one away to remove it). */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun MobilityList(m: JSONObject, isEndurance: Boolean, reload: (JSONObject?) -> Unit) {
    val drills = m.optJSONArray("drills").objects()
    LazyColumn(Modifier.fillMaxSize().padding(horizontal = 16.dp)) {
        item { GroupCard { DayAndLength(m, isEndurance, reload) } }
        if (m.optBoolean("balance")) {
            item {
                GroupCard {
                    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                            Icon(studioSymbol("hand.raised.fill"), null, tint = accent(), modifier = Modifier.size(18.dp))
                            Text(StudioText.t("Stand next to a counter or a sturdy chair."), style = Forge.type.body,
                                color = Forge.colors.text)
                        }
                        Text(StudioText.t("Recommended by the WHO for people over 65."), style = Forge.type.caption,
                            color = Forge.colors.textSecondary)
                    }
                }
            }
        }
        item {
            Text(StudioText.t("Drills"), style = Forge.type.footnote, color = Forge.colors.textSecondary,
                modifier = Modifier.padding(start = 16.dp, top = 16.dp, bottom = 4.dp))
        }
        itemsIndexed(drills, key = { i, d -> "$i-${d.optString("name")}" }) { index, drill ->
            val swipe = rememberSwipeToDismissBoxState(confirmValueChange = { value ->
                if (value == SwipeToDismissBoxValue.EndToStart) reload(JSONObject().put("removeDrill", index))
                value == SwipeToDismissBoxValue.EndToStart
            })
            SwipeToDismissBox(state = swipe, enableDismissFromStartToEnd = false, backgroundContent = {
                Box(Modifier.fillMaxSize().background(ForgeTokens.Color.systemRed.resolve()).padding(end = 16.dp),
                    contentAlignment = Alignment.CenterEnd) {
                    Icon(studioSymbol("trash"), StudioText.t("Remove"), tint = studioOnPhoto)
                }
            }) {
                Row(Modifier.fillMaxWidth().background(Forge.colors.surface).padding(horizontal = 16.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(drill.optString("name"), style = Forge.type.body, color = Forge.colors.text)
                        drill.str("cue")?.let { Text(it, style = Forge.type.caption, color = Forge.colors.textSecondary) }
                    }
                    Text(drill.optString("dose"), style = Forge.type.bodyNumber, color = Forge.colors.textSecondary)
                }
            }
        }
    }
}

/**
 * One filled button per sheet: the start, in the training colour. Removing stays quiet, a red symbol beside it (or a
 * red word on a plain capsule when there is nothing to start), so it is never the button the eye finds first.
 */
@Composable
private fun Actions(start: Pair<String, () -> Unit>?, onRemove: () -> Unit) {
    val red = ForgeTokens.Color.systemRed.resolve()
    Row(Modifier.fillMaxWidth().background(Forge.colors.surface).navigationBarsPadding()
        .padding(horizontal = 16.dp, vertical = 10.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
        if (start != null) {
            val remove = StudioText.t("Remove")
            Box(Modifier.size(52.dp).clip(CircleShape).background(studioFill())
                .semantics { contentDescription = remove; role = Role.Button }
                .clickable(onClick = onRemove), contentAlignment = Alignment.Center) {
                Icon(studioSymbol("trash"), null, tint = red)
            }
            Row(Modifier.weight(1f).heightIn(min = 52.dp).clip(CircleShape).background(accent())
                .clickable(onClick = start.second),
                horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
                Icon(studioSymbol("play.fill"), null, tint = studioOnAccent(), modifier = Modifier.size(18.dp))
                Spacer(Modifier.size(8.dp))
                Text(start.first, color = studioOnAccent(), style = Forge.type.headline.copy(fontWeight = FontWeight.Bold))
            }
        } else {
            Row(Modifier.weight(1f).heightIn(min = 48.dp).clip(CircleShape).background(studioFill())
                .clickable(onClick = onRemove),
                horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
                Icon(studioSymbol("trash"), null, tint = red, modifier = Modifier.size(18.dp))
                Spacer(Modifier.size(8.dp))
                Text(StudioText.t("Remove"), color = red, style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold))
            }
        }
    }
}
