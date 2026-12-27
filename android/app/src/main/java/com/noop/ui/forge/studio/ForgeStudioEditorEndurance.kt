package com.noop.ui.forge.studio

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.noop.core.CoreStudio
import com.noop.core.CoreStudio.int
import com.noop.core.CoreStudio.objects
import com.noop.core.CoreStudio.str
import com.noop.core.CoreStudio.strings
import com.noop.core.StudioText
import com.noop.ui.forge.Forge
import com.noop.ui.forge.ForgeSegmented
import org.json.JSONObject

/*
 * Fork (DX23876), Training Studio on Android: iOS `StudioEnduranceEditor.swift` (the session's step profile on top, a
 * tap on a bar opens its step, the steps below with repeat groups as their own sections) and `StudioStepSheet.swift`
 * (one step: kind, how long, what it aims for). Edits are core ops (`studio.editor.endurance`, `studio.editor.step`)
 * running the shared rules, so the session's minutes are measured again by the core after every change.
 */

// MARK: - StudioEnduranceEditor

/** iOS `StudioEnduranceEditor`. [top] is the sheet's photo header, scrolled with the steps. */
@Composable
fun StudioEnduranceEditor(session: JSONObject, onChange: (JSONObject) -> Unit, detailed: Boolean,
                          top: (@Composable () -> Unit)? = null) {
    val editor = rememberStudioEditor("studio.editor.endurance", "session", session,
                                      JSONObject().put("detailed", detailed), onChange)
    val v = editor.view
    // The step the sheet edits: its place (top, child) and the family the sheet offers aims for.
    var editing by remember { mutableStateOf<Pair<Int, Int?>?>(null) }
    val tint = studioTint(v?.str("tint"))
    val stepItems = with(CoreStudio) { v?.optJSONArray("items").objects() }

    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 24.dp),
               verticalArrangement = Arrangement.spacedBy(16.dp)) {
        if (top != null) item(key = "top") { top() }
        if (v != null) item(key = "profile") { EnduranceProfile(v, tint) { editing = it } }
        items(stepItems, key = { it.optJSONObject("row")?.optString("id") ?: it.optString("id") }) { item ->
            if (item.optBoolean("group")) {
                val index = item.optInt("top")
                Column {
                    // The header: "Repeat N×" with its stepper (1 to 40).
                    Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 0.dp, bottom = 6.dp),
                        verticalAlignment = Alignment.CenterVertically) {
                        Text(StudioText.t("Repeat %lld×", item.optInt("repeats")),
                             style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.text,
                             modifier = Modifier.weight(1f))
                        EditorStepperButtons(JSONObject().put("down", item.optBoolean("repeatsDown"))
                                                 .put("up", item.optBoolean("repeatsUp"))) { up ->
                            editor.edit(editorEdit("repeats", "top" to index, "up" to up))
                        }
                    }
                    EditorSection {
                        with(CoreStudio) { item.optJSONArray("children").objects() }.forEachIndexed { c, row ->
                            if (c > 0) EditorDivider(68.dp)
                            StepRow(row, tint, onOpen = { editing = index to c }) {
                                editor.edit(editorEdit("delete", "top" to index, "child" to c))
                            }
                        }
                        EditorDivider()
                        Row(Modifier.fillMaxWidth().heightIn(min = 44.dp)
                                .clickable(role = Role.Button) { editor.edit(editorEdit("addChild", "top" to index)) }
                                .padding(horizontal = 16.dp, vertical = 10.dp),
                            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            Icon(studioSymbol("plus"), null, tint = studioTint("trainingAccent"), modifier = Modifier.size(18.dp))
                            Text(StudioText.t("Add a step to the set"), style = Forge.type.body, color = studioTint("trainingAccent"))
                        }
                    }
                }
            } else {
                val row = item.optJSONObject("row") ?: JSONObject()
                EditorSection {
                    StepRow(row, tint, onOpen = { editing = row.optInt("top") to null }) {
                        editor.edit(editorEdit("delete", "top" to row.optInt("top")))
                    }
                }
            }
        }
        if (v != null) item(key = "add") { AddStepMenu(v) { editor.edit(it) } }
    }

    editing?.let { (topIndex, child) ->
        val step = stepItems.firstNotNullOfOrNull { item ->
            if (item.optBoolean("group")) {
                if (item.optInt("top") != topIndex) null
                else with(CoreStudio) { item.optJSONArray("children").objects() }.getOrNull(child ?: 0)?.optJSONObject("step")
            } else item.optJSONObject("row")?.takeIf { it.optInt("top") == topIndex }?.optJSONObject("step")
        }
        if (step != null && v != null) {
            StudioStepSheet(step = step, onChange = { value ->
                editor.edit(editorEdit("replace", "top" to topIndex, "child" to child, "step" to value))
            }, family = v.optString("family"), detailed = detailed, onClose = { editing = null })
        }
    }
}

/** "Session profile": the bars full width, the tallest step setting the height; a tap on a bar opens its step. */
@Composable
private fun EnduranceProfile(v: JSONObject, tint: Color, onOpen: (Pair<Int, Int?>) -> Unit) {
    val bars = with(CoreStudio) { v.optJSONArray("bars").objects() }
    val refs = v.optJSONArray("barRefs")
    val maxHeight = v.optDouble("maxHeight", 0.3)
    val label = StudioText.t("Session profile")
    val value = v.optString("profileValue")
    Column(Modifier.fillMaxWidth().padding(vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(verticalAlignment = Alignment.Bottom) {
            Text(label, style = Forge.type.title2.merge(editorRounded).copy(fontWeight = FontWeight.Bold),
                 color = Forge.colors.text, modifier = Modifier.weight(1f))
            Text(StudioText.t("Tap a bar to change it"), style = Forge.type.caption.copy(fontWeight = FontWeight.Medium),
                 color = Forge.colors.textSecondary)
        }
        BoxWithConstraints(Modifier.fillMaxWidth().height(72.dp * maxHeight.toFloat())
                .clearAndSetSemantics { contentDescription = label; stateDescription = value }) {
            val width = constraints.maxWidth.toFloat()
            StudioStepProfile(bars, tint, Modifier.fillMaxSize(), unitHeight = 72.dp)
            Box(Modifier.fillMaxSize().pointerInput(bars, refs) {
                detectTapGestures { point ->
                    val x = point.x / maxOf(width, 1f)
                    val n = bars.indexOfFirst { x >= it.optDouble("start") && x < it.optDouble("start") + it.optDouble("width") }
                    val ref = if (n >= 0) refs?.optJSONObject(n) else null
                    if (ref != null) onOpen(ref.optInt("top") to with(CoreStudio) { ref.int("child") })
                }
            })
        }
    }
}

/** One step: its effort as a deep tile, its name and aim, its length large on the right; swipe left deletes. */
@Composable
private fun StepRow(row: JSONObject, tint: Color, onOpen: () -> Unit, onDelete: () -> Unit) {
    val colors = Forge.colors
    EditorSwipeRow(null, StudioText.t("Delete") to onDelete, tint) {
        Row(Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = onOpen).padding(horizontal = 16.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            // The step's effort as a deep tile: hard steps in the kind's colour, easy ones a step quieter.
            StudioDeepSymbol(row.optString("symbol"), if (row.optBoolean("hard")) tint else tint.copy(alpha = 0.55f), size = 40.dp)
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(row.optString("title"), style = Forge.type.headline.merge(editorRounded).copy(fontWeight = FontWeight.Bold),
                     color = colors.text)
                Text(row.optString("target"), style = Forge.type.footnote.copy(fontWeight = FontWeight.Medium),
                     color = colors.textSecondary)
                row.str("tip")?.let { Text(it, style = Forge.type.caption, color = colors.textSecondary) }
            }
            Spacer(Modifier.width(8.dp))
            Text(row.optString("length"), style = Forge.type.title2.merge(editorRounded).copy(fontWeight = FontWeight.Bold),
                 color = colors.text)
        }
    }
}

/** "Add step": every kind of step from its template, then a repeat set. */
@Composable
private fun AddStepMenu(v: JSONObject, onEdit: (JSONObject) -> Unit) {
    var open by remember { mutableStateOf(false) }
    EditorSection {
        Box {
            Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(role = Role.Button) { open = true }
                    .padding(horizontal = 16.dp, vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Icon(studioSymbol("plus.circle.fill"), null, tint = studioTint("trainingAccent"), modifier = Modifier.size(20.dp))
                Text(StudioText.t("Add step"), style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold),
                     color = studioTint("trainingAccent"))
            }
            DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
                with(CoreStudio) { v.optJSONArray("roles").objects() }.forEach { role ->
                    DropdownMenuItem(text = { Text(role.optString("text")) }, onClick = {
                        open = false
                        onEdit(editorEdit("append", "role" to role.optString("raw")))
                    })
                }
                HorizontalDivider()
                DropdownMenuItem(text = { Text(StudioText.t("Repeat set")) }, onClick = {
                    open = false
                    onEdit(editorEdit("append", "repeat" to true))
                })
            }
        }
    }
}

// MARK: - StudioStepSheet

/**
 * iOS `StudioStepSheet`: what kind of step, how long (time, distance, until the pulse is low in Detailed, or open) and
 * what it aims for (the seven feelings; Detailed adds zone, pace, pulse and, for cycling and rowing, power). Every
 * change writes through to [onChange] at once; the sheet has only Done.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun StudioStepSheet(step: JSONObject, onChange: (JSONObject) -> Unit, family: String, detailed: Boolean, onClose: () -> Unit) {
    val editor = rememberStudioEditor("studio.editor.step", "step", step,
                                      JSONObject().put("family", family).put("detailed", detailed), onChange)
    val v = editor.view
    val colors = Forge.colors
    fun edit(action: String, vararg pairs: Pair<String, Any?>) = editor.edit(editorEdit(action, *pairs))
    ModalBottomSheet(onDismissRequest = onClose, containerColor = colors.canvas,
                     sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = false)) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).navigationBarsPadding()
                   .padding(bottom = 24.dp)) {
            SheetBar(v?.optString("title") ?: "", confirm = StudioText.t("Done") to onClose)
            if (v == null) return@Column
            // Step
            EditorSection(Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
                val roles = with(CoreStudio) { v.optJSONArray("roles").objects() }
                MenuRow(StudioText.t("Step"), roles.map { it.optString("raw") to it.optString("text") }, v.optString("role")) {
                    edit("role", "value" to it)
                }
            }
            // How long
            StepSectionTitle(StudioText.t("How long"))
            val lengthWords = mapOf("time" to StudioText.t("Time"), "distance" to StudioText.t("Distance"),
                                    "heartRate" to StudioText.t("Heart rate"), "open" to StudioText.t("Open"))
            val lengthKinds = with(CoreStudio) { v.optJSONArray("lengthKinds").strings() }
            ForgeSegmented(lengthKinds.map { lengthWords[it] ?: it }, lengthKinds.indexOf(v.optString("lengthKind")),
                           Modifier.fillMaxWidth().padding(horizontal = 16.dp).padding(bottom = 8.dp)) {
                edit("lengthKind", "value" to lengthKinds[it])
            }
            EditorSection(Modifier.padding(horizontal = 16.dp)) {
                v.optJSONObject("seconds")?.let { s ->
                    EditorStepperRow(StudioText.t("Duration"), s.optString("value"), s) { edit("seconds", "up" to it) }
                }
                v.optJSONObject("meters")?.let { s ->
                    EditorStepperRow(StudioText.t("Distance"), s.optString("value"), s) { edit("meters", "up" to it) }
                }
                v.optJSONObject("bpm")?.let { s ->
                    EditorStepperRow(StudioText.t("Until the pulse is below"), StudioText.t("%lld bpm", v.optInt("bpmValue")), s) {
                        edit("bpm", "up" to it)
                    }
                    EditorDivider()
                    val cap = v.optJSONObject("cap")
                    EditorStepperRow(StudioText.t("At most"), cap?.optString("value") ?: "", cap) { edit("cap", "up" to it) }
                }
                if (v.optString("lengthKind") == "open") {
                    Text(StudioText.t("You end this step yourself."), style = Forge.type.footnote, color = colors.textSecondary,
                         modifier = Modifier.padding(horizontal = 16.dp, vertical = 12.dp))
                }
            }
            // Aim
            StepSectionTitle(StudioText.t("Aim"))
            if (detailed) {
                val targetWords = mapOf("feeling" to StudioText.t("Feeling"), "zone" to StudioText.t("Zone"),
                                        "pace" to StudioText.t("Pace"), "heartRate" to StudioText.t("Pulse"),
                                        "power" to StudioText.t("Power"))
                val targetKinds = with(CoreStudio) { v.optJSONArray("targetKinds").strings() }
                val aimBy = StudioText.t("Aim by")
                ForgeSegmented(targetKinds.map { targetWords[it] ?: it }, targetKinds.indexOf(v.optString("targetKind")),
                               Modifier.fillMaxWidth().padding(horizontal = 16.dp).padding(bottom = 8.dp)
                                   .semantics { contentDescription = aimBy }) {
                    edit("targetKind", "value" to targetKinds[it])
                }
            }
            EditorSection(Modifier.padding(horizontal = 16.dp)) {
                when (v.optString("targetKind")) {
                    "zone" -> MenuRow(StudioText.t("Zone"), (1..5).map { it.toString() to StudioText.t("Zone %lld", it) },
                                      v.optInt("zone").toString()) { edit("zone", "zone" to it.toInt()) }
                    "pace" -> {
                        val fast = v.optJSONObject("paceFast"); val slow = v.optJSONObject("paceSlow")
                        EditorStepperRow(StudioText.t("Fastest"), fast?.optString("value") ?: "", fast) { edit("paceFast", "up" to it) }
                        EditorDivider()
                        EditorStepperRow(StudioText.t("Slowest"), slow?.optString("value") ?: "", slow) { edit("paceSlow", "up" to it) }
                    }
                    "heartRate" -> {
                        EditorStepperRow(StudioText.t("From"), StudioText.t("%lld bpm", v.optInt("heartLowValue")),
                                         v.optJSONObject("heartLow")) { edit("heartLow", "up" to it) }
                        EditorDivider()
                        EditorStepperRow(StudioText.t("To"), StudioText.t("%@ bpm", v.optInt("heartHighValue").toString()),
                                         v.optJSONObject("heartHigh")) { edit("heartHigh", "up" to it) }
                    }
                    "power" -> {
                        EditorStepperRow(StudioText.t("From"), StudioText.t("%lld W", v.optInt("powerLowValue")),
                                         v.optJSONObject("powerLow")) { edit("powerLow", "up" to it) }
                        EditorDivider()
                        EditorStepperRow(StudioText.t("To"), StudioText.t("%lld W", v.optInt("powerHighValue")),
                                         v.optJSONObject("powerHigh")) { edit("powerHigh", "up" to it) }
                    }
                    else -> {
                        // The seven feelings as a native inline list, the chosen one ticked.
                        val efforts = with(CoreStudio) { v.optJSONArray("efforts").objects() }
                        efforts.forEachIndexed { i, e ->
                            if (i > 0) EditorDivider()
                            Row(Modifier.fillMaxWidth().heightIn(min = 44.dp)
                                    .clickable(role = Role.RadioButton) { edit("effort", "value" to e.optString("raw")) }
                                    .padding(horizontal = 16.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                                Text(e.optString("text"), style = Forge.type.body, color = colors.text, modifier = Modifier.weight(1f))
                                if (e.optString("raw") == v.optString("effort")) {
                                    Icon(studioSymbol("checkmark"), null, tint = studioTint("trainingAccent"), modifier = Modifier.size(18.dp))
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun StepSectionTitle(text: String) {
    Text(text.uppercase(), style = Forge.type.footnote, color = Forge.colors.textSecondary,
         modifier = Modifier.padding(start = 32.dp, end = 32.dp, top = 20.dp, bottom = 6.dp))
}

/** iOS's default `Picker` in a form: the title, the chosen value on the right, a tap lists the choices. */
@Composable
private fun MenuRow(title: String, choices: List<Pair<String, String>>, selected: String, onPick: (String) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        Row(Modifier.fillMaxWidth().heightIn(min = 44.dp).clickable(role = Role.Button) { open = true }
                .padding(horizontal = 16.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(title, style = Forge.type.body, color = Forge.colors.text, modifier = Modifier.weight(1f))
            Text(choices.firstOrNull { it.first == selected }?.second ?: "", style = Forge.type.body,
                 color = Forge.colors.textSecondary)
            Icon(studioSymbol("chevron.down"), null, tint = Forge.colors.textTertiary,
                 modifier = Modifier.padding(start = 4.dp).size(14.dp))
        }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            choices.forEach { (raw, text) ->
                DropdownMenuItem(text = { Text(text) }, onClick = { open = false; onPick(raw) },
                    trailingIcon = { if (raw == selected) Icon(studioSymbol("checkmark"), null) })
            }
        }
    }
}
