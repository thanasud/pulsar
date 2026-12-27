package com.noop.ui.forge.studio

import android.net.Uri
import android.provider.OpenableColumns
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.noop.core.CoreRace
import com.noop.core.CoreStudio.objects
import com.noop.core.CoreStudio.str
import com.noop.core.StudioText
import com.noop.ui.TimeChip
import com.noop.ui.forge.Forge
import com.noop.ui.forge.ForgeLinesLoading
import com.noop.ui.forge.ForgeTokens
import com.noop.ui.forge.resolve
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import org.json.JSONObject

/*
 * Fork (DX23876): iOS `RaceFormView.swift` and `RaceSetupView.swift`. The race setup, the shoes and the sweat test share
 * one drawn form: its rows come from the core (`RaceFormModel`), a tap sends the row's id with a value back.
 */

@Composable
internal fun RaceForm(form: JSONObject, apply: (String, String) -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(20.dp)) {
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(form.optString("title"), Modifier.semantics { heading() }, style = Forge.type.title1.copy(fontWeight = FontWeight.Bold), color = Forge.colors.text)
            form.str("lead")?.let { Text(it, style = Forge.type.body, color = Forge.colors.textSecondary) }
        }
        form.str("error")?.let { Text(it, style = Forge.type.body, color = ForgeTokens.Color.systemRed.resolve()) }
        for (section in form.optJSONArray("sections").objects()) key(section.optString("id")) {
            BuilderFormSection(section.str("title"), footer = section.str("footer")) {
                section.optJSONArray("fields").objects().forEachIndexed { i, field ->
                    if (i > 0) BuilderDivider()
                    RaceFormRow(field, apply)
                }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun RaceFormRow(field: JSONObject, apply: (String, String) -> Unit) {
    val id = field.optString("id")
    val title = field.optString("title")
    val detail = field.str("detail")?.ifEmpty { null }
    val options = field.optJSONArray("options").objects()
    when (field.optString("kind")) {
        "choice" -> Column {
            BuilderMenuRow(title, options.map { it.optString("id") to it.optString("title") },
                options.firstOrNull { it.optBoolean("on") }?.optString("id") ?: "", { apply(id, it) })
            detail?.let { BuilderCaption(it, Modifier.padding(bottom = 8.dp)) }
        }
        "tiles", "chips" -> Column(Modifier.padding(vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            if (field.optString("kind") == "chips") Text(title, style = Forge.type.body, color = Forge.colors.text)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                for (o in options) RaceTile(o.optString("title"), null, o.optBoolean("on"), Modifier.weight(1f).widthIn(min = 96.dp)) { apply(id, o.optString("id")) }
            }
        }
        "toggle" -> BuilderToggle(title, field.optBoolean("on"), { apply(id, it.toString()) }, subtitle = detail)
        "stepper" -> StepperRow(field, apply)
        "time" -> Row(Modifier.fillMaxWidth().heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(title, Modifier.weight(1f), style = Forge.type.body, color = Forge.colors.text)
            TimeChip(field.optString("value").toIntOrNull() ?: 540, title) { apply(id, it.toString()) }
        }
        "text" -> TextRow(field, apply)
        else -> ButtonRow(field, apply)
    }
}

@Composable
private fun StepperRow(field: JSONObject, apply: (String, String) -> Unit) {
    val id = field.optString("id")
    val title = field.optString("title")
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        Column(Modifier.weight(1f)) {
            Text(title, style = Forge.type.body, color = Forge.colors.text)
            field.str("detail")?.let { Text(it, style = Forge.type.caption, color = Forge.colors.textSecondary) }
        }
        Text(field.optString("value"), style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.text)
        for ((sign, way) in listOf("−" to "down", "+" to "up")) {
            val next = field.str(way)
            val spoken = StudioText.t(if (way == "up") "More" else "Less") + ", " + title
            Box(Modifier.size(48.dp).clip(CircleShape).clickable(enabled = next != null, role = Role.Button) { next?.let { apply(id, it) } }
                .semantics { contentDescription = spoken; stateDescription = field.optString("value") }, contentAlignment = Alignment.Center) {
                Box(Modifier.size(34.dp).background(studioFill(), CircleShape), contentAlignment = Alignment.Center) {
                    Text(sign, style = Forge.type.headline, color = if (next != null) Forge.colors.text else Forge.colors.textTertiary)
                }
            }
        }
    }
}

/** A name, sent when the wearer is done with it. */
@Composable
private fun TextRow(field: JSONObject, apply: (String, String) -> Unit) {
    val stored = field.optString("value")
    val focus = LocalFocusManager.current
    var text by remember(stored) { mutableStateOf(stored) }
    var had by remember { mutableStateOf(false) }
    OutlinedTextField(text, { text = it }, label = { Text(field.optString("title")) }, singleLine = true,
        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done), keyboardActions = KeyboardActions(onDone = { focus.clearFocus() }),
        modifier = Modifier.fillMaxWidth().padding(vertical = 8.dp).onFocusChanged {
            if (had && !it.isFocused && text != stored) apply(field.optString("id"), text)
            had = it.isFocused
        })
}

/** A row that only shows something has no symbol and does nothing. */
@Composable
private fun ButtonRow(field: JSONObject, apply: (String, String) -> Unit) {
    val symbol = field.str("symbol")
    val danger = field.optString("kind") == "danger"
    val still = !danger && symbol == null && field.str("detail") == null
    val chevron = symbol?.startsWith("chevron") == true
    val tint = if (danger) ForgeTokens.Color.systemRed.resolve() else builderAccent()
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp)
        .then(if (still) Modifier.semantics(mergeDescendants = true) {} else Modifier.clickable(role = Role.Button) { apply(field.optString("id"), "") })
        .padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        if (symbol != null && !chevron) Icon(studioSymbol(symbol), null, tint = tint, modifier = Modifier.size(22.dp))
        Column(Modifier.weight(1f)) {
            Text(field.optString("title"), style = Forge.type.body, color = if (danger) tint else Forge.colors.text)
            field.str("detail")?.takeIf { it.isNotEmpty() }?.let { Text(it, style = Forge.type.caption, color = Forge.colors.textSecondary) }
        }
        field.str("value")?.takeIf { it.isNotEmpty() }?.let { Text(it, style = Forge.type.body, color = Forge.colors.textSecondary, textAlign = TextAlign.End) }
        if (chevron) Icon(studioSymbol(symbol), null, tint = Forge.colors.textTertiary, modifier = Modifier.size(18.dp))
    }
}

/** The preview that stays in view while the wearer answers: what it is, the big value, one line. */
@Composable
internal fun RacePreviewStrip(preview: JSONObject) {
    Row(Modifier.fillMaxWidth().background(Forge.colors.surface).semantics(mergeDescendants = true) {}.padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(preview.optString("title"), style = Forge.type.caption, color = Forge.colors.textSecondary, maxLines = 2)
            preview.str("detail")?.let { Text(it, style = Forge.type.caption, color = Forge.colors.textSecondary) }
        }
        Text(preview.optString("value"), style = Forge.type.headline.copy(fontWeight = FontWeight.Bold), color = Forge.colors.text, textAlign = TextAlign.End)
    }
}

/** The step's bar at the foot: back as a quiet circle, the one filled button forward. */
@Composable
private fun RaceStepBar(title: String, enabled: Boolean, onBack: (() -> Unit)?, onNext: () -> Unit) {
    Row(Modifier.fillMaxWidth().background(Forge.colors.surface).navigationBarsPadding().padding(horizontal = 16.dp, vertical = 10.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        if (onBack != null) {
            val back = StudioText.t("Back")
            Box(Modifier.size(50.dp).clip(CircleShape).background(studioFill()).clickable(role = Role.Button, onClick = onBack)
                .semantics { contentDescription = back }, contentAlignment = Alignment.Center) {
                Icon(studioSymbol("chevron.left"), null, tint = Forge.colors.text)
            }
        }
        Box(Modifier.weight(1f).heightIn(min = 50.dp).clip(CircleShape).background(builderAccent())
            .clickable(enabled = enabled, role = Role.Button, onClick = onNext), contentAlignment = Alignment.Center) {
            Text(title, style = Forge.type.headline.copy(fontWeight = FontWeight.Bold), color = studioOnAccent())
        }
    }
}

/**
 * iOS `RaceSetupView`: the race's own questions in five steps over the core's open setup. [open] names the goal with
 * its `plan` or `builder`; [onSaved] gets the stored `plan` or the builder's page.
 */
@Composable
internal fun RaceSetupPage(open: JSONObject, onClose: () -> Unit, onSaved: (JSONObject) -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    // Answers go one after another, so a fast second tap never overtakes the first.
    val turn = remember { Mutex() }
    var id by remember { mutableStateOf<String?>(null) }
    var form by remember { mutableStateOf<JSONObject?>(null) }
    var failed by remember { mutableStateOf(false) }
    var saving by remember { mutableStateOf(false) }
    var notSaved by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        val out = CoreRace.call(context, "open", open)
        id = out?.str("id"); form = out?.optJSONObject("form"); failed = out == null
    }
    fun send(op: String, args: JSONObject) {
        val setup = id ?: return
        scope.launch { turn.withLock { CoreRace.call(context, op, args.put("id", setup))?.optJSONObject("form")?.let { form = it } } }
    }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) scope.launch {
            val (name, data) = withContext(Dispatchers.IO) { readFile(context, uri) }
            send("course", JSONObject().put("name", name).put("data", data))
        }
    }
    // A name still being typed is an answer too: leaving its field sends it before what follows.
    val focus = LocalFocusManager.current
    fun save() {
        focus.clearFocus()
        val setup = id ?: return
        if (saving) return
        saving = true
        notSaved = false
        scope.launch {
            val out = turn.withLock { CoreRace.call(context, "save", JSONObject().put("id", setup)) }
            // The answers stay on the page, so saving can be tried again.
            if (out != null) onSaved(out) else { notSaved = true; saving = false }
        }
    }
    val close: () -> Unit = {
        id?.let { setup -> scope.launch { CoreRace.call(context, "close", JSONObject().put("id", setup)); onClose() } } ?: onClose()
    }
    // A dialog, since the builder itself may sit in one.
    Dialog(onDismissRequest = close, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Column(Modifier.fillMaxSize().background(Forge.colors.canvas).imePadding()) {
            Row(Modifier.fillMaxWidth().heightIn(min = 52.dp).padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.weight(1f)) { BarButton(StudioText.t("Cancel"), bold = false, onClick = close) }
                Text(StudioText.t("Race"), style = Forge.type.headline, color = Forge.colors.text, maxLines = 1,
                     modifier = Modifier.semantics { heading() })
                Box(Modifier.weight(1f), contentAlignment = Alignment.CenterEnd) {
                    BarButton(StudioText.t("Save"), bold = true, enabled = form != null && !saving) { save() }
                }
            }
            val f = form
            if (f == null) {
                Box(Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
                    if (failed) Text(StudioText.t("This race could not be read. Go back and open it again."), style = Forge.type.body, color = Forge.colors.text)
                    else CircularProgressIndicator(color = builderAccent())
                }
                return@Column
            }
            val step = f.optInt("step")
            val steps = f.optInt("steps", 1)
            val spoken = StudioText.t("Step %lld of %lld", step + 1, steps)
            LinearProgressIndicator(progress = { (step + 1f) / steps }, color = builderAccent(), trackColor = studioFill(),
                modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp).semantics { contentDescription = spoken })
            f.optJSONObject("preview")?.let { RacePreviewStrip(it) }
            key(step) {
                Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(16.dp)) {
                    RaceForm(f) { field, value ->
                        if (field == "courseFile") picker.launch(arrayOf("*/*"))
                        else send("set", JSONObject().put("field", field).put("value", value))
                    }
                }
            }
            if (notSaved) Box(Modifier.padding(horizontal = 16.dp, vertical = 4.dp)) { com.noop.ui.forge.StrengthNotSaved() }
            RaceStepBar(f.optString("done"), enabled = !saving,
                onBack = if (step > 0) ({ focus.clearFocus(); send("go", JSONObject().put("by", -1)) }) else null) {
                if (step + 1 == steps) save() else { focus.clearFocus(); send("go", JSONObject().put("by", 1)) }
            }
        }
    }
}

/** The file's name and its bytes in base64; empty when it cannot be read, which the core words for the wearer. */
private fun readFile(context: android.content.Context, uri: Uri): Pair<String, String> {
    val name = runCatching {
        context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { if (it.moveToFirst()) it.getString(0) else null }
    }.getOrNull() ?: ""
    val bytes = runCatching { context.contentResolver.openInputStream(uri)?.use { it.readBytes() } }.getOrNull() ?: ByteArray(0)
    return name to android.util.Base64.encodeToString(bytes, android.util.Base64.NO_WRAP)
}

/** iOS `RaceShoesView`: each pair with its distance, and which pair a run was done in. */
@Composable
internal fun RaceShoesPage(onClose: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val turn = remember { Mutex() }
    var form by remember { mutableStateOf<JSONObject?>(null) }
    var open by remember { mutableStateOf<String?>(null) }
    var deleting by remember { mutableStateOf<String?>(null) }
    var failed by remember { mutableStateOf(false) }
    // An answer without a form leaves the page as it was and says so.
    fun show(out: JSONObject?) {
        val next = out?.optJSONObject("form")
        failed = next == null
        if (next != null) { form = next; open = out?.str("open") }
    }
    fun answer(field: String, value: String) {
        scope.launch { turn.withLock {
            show(CoreRace.call(context, "shoesSet", JSONObject().put("field", field).put("value", value).put("open", open ?: JSONObject.NULL)))
        } }
    }
    suspend fun read() = turn.withLock { failed = false; show(CoreRace.call(context, "shoes")) }
    LaunchedEffect(Unit) { read() }
    val focus = LocalFocusManager.current
    // A name still being typed is sent before the page goes.
    RacePlainPage({ focus.clearFocus(); scope.launch { turn.withLock { }; onClose() } }) {
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).imePadding().padding(16.dp)) {
            val f = form
            if (failed && f != null) Box(Modifier.padding(bottom = 12.dp)) { com.noop.ui.forge.StrengthNotSaved() }
            if (f != null) RaceForm(f) { field, value -> if (field.startsWith("delete.")) deleting = field else answer(field, value) }
            else if (failed) RaceReadFailed { scope.launch { read() } }
            else ForgeLinesLoading(lines = 4)
        }
    }
    deleting?.let { field ->
        AlertDialog(onDismissRequest = { deleting = null }, title = { Text(StudioText.t("Delete these shoes?")) },
            text = { Text(StudioText.t("Their distance goes with them. Your runs stay.")) },
            confirmButton = { TextButton({ deleting = null; answer(field, "") }) { Text(StudioText.t("Delete"), color = ForgeTokens.Color.systemRed.resolve()) } },
            dismissButton = { TextButton({ deleting = null }) { Text(StudioText.t("Cancel")) } })
    }
}

/** iOS `RaceSweatView`: weight before and after, what was drunk, and what it says for the race. */
@Composable
internal fun RaceSweatPage(onClose: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val turn = remember { Mutex() }
    var model by remember { mutableStateOf<JSONObject?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    var saving by remember { mutableStateOf(false) }
    fun send(op: String, args: JSONObject, failed: () -> Unit = {}, then: (JSONObject) -> Unit) {
        scope.launch { turn.withLock {
            CoreRace.call(context, op, args.apply { model?.optJSONObject("sweat")?.let { put("sweat", it) } })?.let(then) ?: failed()
        } }
    }
    var failed by remember { mutableStateOf(false) }
    suspend fun read() { failed = false; model = CoreRace.call(context, "sweat"); failed = model?.optJSONObject("form") == null }
    LaunchedEffect(Unit) { read() }
    RacePlainPage(onClose) {
        val form = model?.optJSONObject("form")
        if (form == null) {
            Box(Modifier.padding(16.dp)) { if (failed) RaceReadFailed { scope.launch { read() } } else ForgeLinesLoading(lines = 4) }
            return@RacePlainPage
        }
        form.optJSONObject("preview")?.let { RacePreviewStrip(it) }
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            error?.let { Text(it, style = Forge.type.body, color = ForgeTokens.Color.systemRed.resolve()) }
            RaceForm(form) { field, value ->
                error = null
                send("sweatSet", JSONObject().put("field", field).put("value", value)) { model = it }
            }
        }
        RaceStepBar(form.optString("done"), enabled = !saving, onBack = null) {
            if (saving) return@RaceStepBar
            saving = true
            send("sweatSave", JSONObject(), failed = {
                saving = false
                error = StudioText.t("That could not be saved. Nothing was changed.")
            }) {
                if (it.optBoolean("saved")) onClose()
                else {
                    saving = false
                    error = StudioText.t("These numbers do not fit together. Check the weights and the time.")
                }
            }
        }
    }
}

/** The core gave no page: says so and offers another try. */
@Composable
private fun RaceReadFailed(onRetry: () -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(StudioText.t("That could not be read. Try again."), style = Forge.type.body, color = Forge.colors.text)
        TextButton(onRetry) { Text(StudioText.t("Try again"), color = builderAccent()) }
    }
}

/** A page with only a way back in its bar; the form carries the title. */
@Composable
private fun RacePlainPage(onClose: () -> Unit, content: @Composable androidx.compose.foundation.layout.ColumnScope.() -> Unit) {
    Column(Modifier.fillMaxSize().background(Forge.colors.canvas).statusBarsPadding()) {
        val back = StudioText.t("Close")
        Box(Modifier.padding(horizontal = 8.dp, vertical = 8.dp).size(48.dp).clip(CircleShape).clickable(role = Role.Button, onClick = onClose)
            .semantics { contentDescription = back }, contentAlignment = Alignment.Center) {
            Icon(studioSymbol("chevron.left"), null, tint = Forge.colors.text)
        }
        content()
    }
}
