package com.noop.ui

import android.content.Context
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

/**
 * Intervals in every workout (owner 2026-12-12), Android's side of iOS's `IntervalTemplateViews`: the start sheet's
 * "With intervals" picker, the training settings' template list and the editor. The templates, which sports get
 * intervals, every summary and every label come from the core (`intervals.*`); Kotlin only draws and edits the
 * template JSON the core hands over.
 */
object IntervalCore {
    private fun call(op: String, args: JSONObject = JSONObject()): JSONObject? =
        if (!com.noop.core.SwiftCore.available) null
        else com.noop.core.SwiftCore.call(op, args.toString())?.let { runCatching { JSONObject(it) }.getOrNull() }

    /** Whether a sport runs with intervals: endurance sports and HIIT. */
    fun offered(sport: String): Boolean = call("intervals.offered", JSONObject().put("sport", sport))?.optBoolean("offered") ?: false

    /**
     * The templates, today's intervals.icu plan first (each carries `intervalsICU`). With [context] the wearer's
     * maximum and zones go along, so a planned workout with heart-rate targets can be offered.
     */
    fun list(context: Context? = null): List<JSONObject> = call("intervals.list", zoneArgs(context))?.optJSONArray("templates")?.let { a ->
        (0 until a.length()).mapNotNull { a.optJSONObject(it) }
    } ?: emptyList()

    fun words(): JSONObject = call("intervals.words") ?: JSONObject()
    fun blank(): JSONObject? = call("intervals.blank")?.optJSONObject("template")?.optJSONObject("template")
    fun describe(template: JSONObject, imperial: Boolean): JSONObject =
        call("intervals.describe", JSONObject().put("template", template).put("imperial", imperial)) ?: JSONObject()
    fun save(template: JSONObject): Boolean = call("intervals.save", JSONObject().put("template", template))?.optBoolean("saved") ?: false
    fun delete(id: String) { call("intervals.delete", JSONObject().put("id", id)) }
    fun phases(id: String, context: Context? = null): String? = call("intervals.phases", zoneArgs(context).put("id", id))
        ?.let { o -> o.optString("phases").takeIf { o.has("phases") && !o.isNull("phases") } }

    /** The wearer's maximum heart rate and zone edges for the intervals.icu plan, or no arguments without [context]. */
    private fun zoneArgs(context: Context?): JSONObject =
        context?.let { com.noop.core.CoreIntervalsICU.zoneArgs(it) } ?: JSONObject()

    fun saveLaps(guidance: String, row: com.noop.data.WorkoutRow, seconds: Double, meters: Double) {
        call("intervals.saveLaps", JSONObject().put("guidance", guidance).put("deviceId", row.deviceId)
            .put("startTs", row.startTs).put("sport", row.sport).put("seconds", seconds).put("meters", meters))
    }

    private fun key(row: com.noop.data.WorkoutRow) =
        JSONObject().put("deviceId", row.deviceId).put("startTs", row.startTs).put("sport", row.sport)

    /** An edited workout keeps its laps under its new key. */
    fun moveLaps(from: com.noop.data.WorkoutRow, to: com.noop.data.WorkoutRow) {
        call("intervals.moveLaps", JSONObject().put("from", key(from)).put("to", key(to)))
    }

    /** What sensors measured in the parts of a merged workout becomes the merged one's; called before the parts go. */
    fun carryMeasures(from: List<com.noop.data.WorkoutRow>, to: com.noop.data.WorkoutRow) {
        call("measures.carry", JSONObject().put("from", org.json.JSONArray(from.map { key(it) })).put("to", key(to)))
    }

    /** A deleted workout takes its laps with it. */
    fun deleteLaps(row: com.noop.data.WorkoutRow) {
        call("intervals.deleteLaps", JSONObject().put("from", key(row)))
    }

    /** A workout's laps `{title, laps: [{title, line, skipped}]}`, or null without any. */
    fun laps(deviceId: String, startTs: Long, sport: String, imperial: Boolean): JSONObject? =
        call("intervals.laps", JSONObject().put("deviceId", deviceId).put("startTs", startTs).put("sport", sport)
            .put("imperial", imperial))?.takeIf { (it.optJSONArray("laps")?.length() ?: 0) > 0 }

    /** A copy of a built-in the wearer can change: new identity, no built-in key. */
    fun ownCopy(template: JSONObject, name: String): JSONObject = JSONObject(template.toString()).apply {
        put("id", UUID.randomUUID().toString().uppercase()); remove("builtIn"); put("name", name)
    }
}

/** The start sheet's "With intervals" row, as iOS's `IntervalStartPicker`. The pick becomes the next workout's plan. */
@Composable
fun IntervalStartPicker(gpsOn: Boolean) {
    val c = LocalContext.current
    val scope = rememberCoroutineScope()
    var templates by remember { mutableStateOf<List<JSONObject>>(emptyList()) }
    // Each template's plan, read with the list: a tap chooses it at once, so a workout started right after has it.
    var phases by remember { mutableStateOf<Map<String, String>>(emptyMap()) }
    var words by remember { mutableStateOf(JSONObject()) }
    var revision by remember { mutableIntStateOf(0) }
    LaunchedEffect(revision) {
        val (list, plans, texts) = withContext(Dispatchers.IO) {
            val list = IntervalCore.list(c)
            val plans = list.map { it.optString("id") }.mapNotNull { id -> IntervalCore.phases(id, c)?.let { id to it } }.toMap()
            Triple(list, plans, IntervalCore.words())
        }
        templates = list; phases = plans; words = texts
    }
    var enabled by remember { mutableStateOf(GuidedPlanPrefs.enabled(c)) }
    var selectedId by remember { mutableStateOf(GuidedPlanPrefs.selected(c)) }
    val selected = if (enabled) templates.firstOrNull { it.optString("id") == selectedId } else null
    var open by remember { mutableStateOf(false) }
    var editing by remember { mutableStateOf<JSONObject?>(null) }
    var listing by remember { mutableStateOf(false) }
    fun choose(t: JSONObject?) {
        if (t == null) { GuidedPlanPrefs.setEnabled(c, false); enabled = false; return }
        val plan = phases[t.optString("id")] ?: return
        GuidedPlanPrefs.pick(c, t.optString("id"), plan)
        selectedId = t.optString("id"); enabled = true
    }
    Column(Modifier.fillMaxWidth().padding(top = 8.dp)) {
        Row(Modifier.fillMaxWidth().heightIn(min = 44.dp).clickable { open = true },
            verticalAlignment = Alignment.CenterVertically) {
            Text(words.optString("title"), style = NoopType.body, color = Palette.textPrimary, modifier = Modifier.weight(1f))
            Text(selected?.optString("name") ?: words.optString("none"), style = NoopType.body, color = Palette.accent, maxLines = 1)
            DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
                DropdownMenuItem(text = { Text(words.optString("none")) }, onClick = { open = false; choose(null) })
                templates.forEach { t ->
                    DropdownMenuItem(text = {
                        Column {
                            Text(t.optString("name"), style = NoopType.body)
                            // A workout from the wearer's intervals.icu plan says where it came from.
                            if (t.optBoolean("intervalsICU")) {
                                Text(androidx.compose.ui.res.stringResource(com.noop.R.string.icu_from_intervals),
                                     style = NoopType.caption, color = Palette.accent)
                            }
                            Text(t.optString("summary"), style = NoopType.caption, color = Palette.textSecondary)
                        }
                    }, onClick = { open = false; choose(t) })
                }
                HorizontalDivider()
                DropdownMenuItem(text = { Text(words.optString("newTemplate"), color = Palette.accent) },
                                 onClick = {
                                     open = false
                                     scope.launch { editing = withContext(Dispatchers.IO) { IntervalCore.blank() } }
                                 })
                DropdownMenuItem(text = { Text(words.optString("edit"), color = Palette.accent) },
                                 onClick = { open = false; listing = true })
            }
        }
        selected?.let { t ->
            val needsGps = t.optBoolean("requiresGPS") && !gpsOn
            Text(if (needsGps) words.optString("needsGPS") else t.optString("summary"), style = NoopType.caption,
                 color = if (needsGps) Palette.statusWarningForeground else Palette.textSecondary)
        }
    }
    editing?.let { t ->
        IntervalTemplateEditorDialog(t, words, onDismiss = { editing = null }) { saved ->
            editing = null
            revision++
            scope.launch {
                val id = saved.optString("id")
                val plan = withContext(Dispatchers.IO) { IntervalCore.phases(id, c) } ?: return@launch
                GuidedPlanPrefs.pick(c, id, plan)
                selectedId = id; enabled = true
            }
        }
    }
    if (listing) IntervalTemplatesDialog(onDismiss = { listing = false; revision++ })
}

/** The training settings' "Interval templates", as iOS's `IntervalTemplatesView`. */
@Composable
fun IntervalTemplatesDialog(onDismiss: () -> Unit) {
    var templates by remember { mutableStateOf<List<JSONObject>>(emptyList()) }
    var words by remember { mutableStateOf(JSONObject()) }
    var revision by remember { mutableIntStateOf(0) }
    var editing by remember { mutableStateOf<JSONObject?>(null) }
    val scope = rememberCoroutineScope()
    LaunchedEffect(revision) {
        val (list, texts) = withContext(Dispatchers.IO) { IntervalCore.list() to IntervalCore.words() }
        templates = list; words = texts
    }
    // The intervals.icu plan is offered in the start sheet only; it is not the wearer's to edit here.
    val own = templates.filter { !it.optBoolean("builtIn") && !it.optBoolean("studio") && !it.optBoolean("intervalsICU") }
    val builtIns = templates.filter { it.optBoolean("builtIn") }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(words.optString("templates")) },
        text = {
            Column(Modifier.heightIn(max = 560.dp).verticalScroll(rememberScrollState()),
                   verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Overline(words.optString("own"))
                own.forEach { t ->
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        TemplateRow(t, Modifier.weight(1f)) { editing = t.optJSONObject("template") }
                        TextButton(onClick = {
                            scope.launch { withContext(Dispatchers.IO) { IntervalCore.delete(t.optString("id")) }; revision++ }
                        }) { Text(words.optString("delete"), color = Palette.statusWarningForeground, style = NoopType.caption) }
                    }
                }
                TextButton(onClick = {
                    scope.launch { editing = withContext(Dispatchers.IO) { IntervalCore.blank() } }
                }) { Text(words.optString("newTemplate"), color = Palette.accent) }
                HorizontalDivider()
                Overline(words.optString("builtIn"))
                builtIns.forEach { t ->
                    TemplateRow(t, Modifier.fillMaxWidth()) {
                        t.optJSONObject("template")?.let { editing = IntervalCore.ownCopy(it, t.optString("name")) }
                    }
                }
                Text(words.optString("copyToEdit"), style = NoopType.caption, color = Palette.textSecondary)
            }
        },
        confirmButton = { TextButton(onClick = onDismiss) { Text(androidx.compose.ui.res.stringResource(com.noop.R.string.forge_th_done)) } },
    )
    editing?.let { t ->
        IntervalTemplateEditorDialog(t, words, onDismiss = { editing = null }) { editing = null; revision++ }
    }
}

@Composable
private fun TemplateRow(t: JSONObject, modifier: Modifier, onClick: () -> Unit) {
    Column(modifier.clickable(onClick = onClick).padding(vertical = 6.dp)) {
        Text(t.optString("name"), style = NoopType.body, color = Palette.textPrimary)
        Text(t.optString("summary"), style = NoopType.caption, color = Palette.textSecondary)
    }
}

/** One template in blocks, as iOS's `IntervalTemplateEditorView`; the core says the summary and whether it saves. */
@Composable
fun IntervalTemplateEditorDialog(start: JSONObject, words: JSONObject, onDismiss: () -> Unit, onSaved: (JSONObject) -> Unit) {
    val c = LocalContext.current
    val imperial = UnitPrefs.distanceSystem(c) == UnitSystem.IMPERIAL
    var t by remember { mutableStateOf(JSONObject(start.toString())) }
    var revision by remember { mutableIntStateOf(0) }
    // The core's words for the template as it stands; the last ones stay until the next are there. Save waits for
    // them, so it never stores a template judged before the newest change.
    var info by remember { mutableStateOf(JSONObject()) }
    var described by remember { mutableIntStateOf(-1) }
    LaunchedEffect(revision) {
        val edited = t
        info = withContext(Dispatchers.IO) { IntervalCore.describe(edited, imperial) }
        described = revision
    }
    val scope = rememberCoroutineScope()
    var saving by remember { mutableStateOf(false) }
    fun changed(block: JSONObject.() -> Unit) { t = JSONObject(t.toString()).apply(block); revision++ }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(if (described < 0) "" else info.optString("name").ifEmpty { words.optString("newTemplate") }) },
        text = {
            Column(Modifier.heightIn(max = 600.dp).verticalScroll(rememberScrollState()),
                   verticalArrangement = Arrangement.spacedBy(6.dp)) {
                OutlinedTextField(value = t.optString("name"), onValueChange = { v -> changed { put("name", v) } },
                                  label = { Text(words.optString("name")) }, singleLine = true, colors = noopFieldColors(),
                                  modifier = Modifier.fillMaxWidth())
                OptionalPhase(words.optString("warmup"), t.optJSONObject("warmup"), "warmup", 600.0, 2, words, c,
                              imperial) { p -> changed { if (p == null) remove("warmup") else put("warmup", p) } }
                val blocks = t.optJSONArray("blocks") ?: JSONArray()
                for (i in 0 until blocks.length()) {
                    val b = blocks.getJSONObject(i)
                    fun setBlock(nb: JSONObject) = changed {
                        val a = optJSONArray("blocks") ?: JSONArray(); a.put(i, nb); put("blocks", a)
                    }
                    HorizontalDivider()
                    val repeats = b.optInt("repeats", 1)
                    Stepper(info.optJSONArray("repeatsLabels")?.optString(i) ?: "$repeats",
                            { setBlock(JSONObject(b.toString()).put("repeats", (repeats - 1).coerceAtLeast(1))) },
                            { setBlock(JSONObject(b.toString()).put("repeats", (repeats + 1).coerceAtMost(30))) })
                    Text(words.optString("work"), style = NoopType.caption, color = Palette.textSecondary)
                    PhaseEditor(b.getJSONObject("work"), words, c, imperial) { p -> setBlock(JSONObject(b.toString()).put("work", p)) }
                    OptionalPhase(words.optString("recovery"), b.optJSONObject("recovery"), "recovery", 120.0, 1, words, c,
                                  imperial) { p -> setBlock(JSONObject(b.toString()).apply { if (p == null) remove("recovery") else put("recovery", p) }) }
                    if (blocks.length() > 1) TextButton(onClick = {
                        changed { val a = optJSONArray("blocks") ?: JSONArray(); a.remove(i); put("blocks", a) }
                    }) { Text(words.optString("removeBlock"), color = Palette.statusWarningForeground) }
                }
                TextButton(onClick = {
                    changed {
                        val a = optJSONArray("blocks") ?: JSONArray()
                        a.put(JSONObject().put("repeats", 1).put("work", newPhase("work", 60.0, 4)).put("recovery", newPhase("recovery", 60.0, 1)))
                        put("blocks", a)
                    }
                }) { Text(words.optString("addBlock"), color = Palette.accent) }
                HorizontalDivider()
                OptionalPhase(words.optString("cooldown"), t.optJSONObject("cooldown"), "cooldown", 300.0, 1, words, c,
                              imperial) { p -> changed { if (p == null) remove("cooldown") else put("cooldown", p) } }
                Text(info.optString("summary"), style = NoopType.caption, color = Palette.textSecondary)
            }
        },
        confirmButton = {
            TextButton(enabled = info.optBoolean("valid") && described == revision && !saving, onClick = {
                val edited = t
                saving = true
                scope.launch {
                    val saved = withContext(Dispatchers.IO) { IntervalCore.save(edited) }
                    saving = false
                    if (saved) onSaved(edited)
                }
            }) { Text(words.optString("save")) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(androidx.compose.ui.res.stringResource(com.noop.R.string.l10n_workout_start_cancel_77dfd213)) } },
    )
}

private fun newPhase(kind: String, seconds: Double, zone: Int?): JSONObject =
    JSONObject().put("id", UUID.randomUUID().toString().uppercase()).put("kind", kind).put("seconds", seconds)
        .apply { zone?.let { put("targetZone", it) } }

@Composable
private fun OptionalPhase(title: String, phase: JSONObject?, kind: String, seconds: Double, zone: Int, words: JSONObject,
                          c: Context, imperial: Boolean, set: (JSONObject?) -> Unit) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Text(title, style = NoopType.body, color = Palette.textPrimary, modifier = Modifier.weight(1f))
        Switch(checked = phase != null, onCheckedChange = { on -> set(if (on) newPhase(kind, seconds, zone) else null) })
    }
    if (phase != null) PhaseEditor(phase, words, c, imperial, set)
}

/** How a phase ends (time, distance or pulse with a longest time) and its zone, as iOS's `IntervalPhaseEditor`. */
@Composable
private fun PhaseEditor(p: JSONObject, words: JSONObject, c: Context, imperial: Boolean, set: (JSONObject) -> Unit) {
    fun copy(block: JSONObject.() -> Unit) = set(JSONObject(p.toString()).apply(block))
    val pulse = p.has("untilBpm") && !p.isNull("untilBpm")
    val distance = !pulse && p.has("meters") && !p.isNull("meters")
    fun clock(s: Double) = "%d:%02d".format(s.toInt() / 60, s.toInt() % 60)
    Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        listOf("byTime" to 0, "byDistance" to 1, "byPulse" to 2).forEach { (key, mode) ->
            val on = (mode == 0 && !pulse && !distance) || (mode == 1 && distance) || (mode == 2 && pulse)
            TextButton(onClick = {
                copy {
                    when (mode) {
                        0 -> { remove("meters"); remove("untilBpm"); put("seconds", optDouble("seconds", 60.0).takeIf { !it.isNaN() } ?: 60.0) }
                        1 -> { remove("seconds"); remove("untilBpm"); put("meters", 400.0) }
                        else -> { remove("meters"); put("untilBpm", 120); put("seconds", maxOf(optDouble("seconds", 180.0).takeIf { !it.isNaN() } ?: 180.0, 30.0)) }
                    }
                }
            }) { Text(words.optString(key), color = if (on) Palette.accent else Palette.textSecondary, style = NoopType.caption) }
        }
    }
    when {
        distance -> {
            val m = p.optDouble("meters", 400.0)
            Stepper(UnitFormatter.distanceFromMeters(m, UnitPrefs.distanceSystem(c)),
                    { copy { put("meters", (m - 50).coerceIn(50.0, 20_000.0)) } },
                    { copy { put("meters", (m + 50).coerceIn(50.0, 20_000.0)) } })
        }
        pulse -> {
            val bpm = p.optInt("untilBpm", 120)
            val cap = p.optDouble("seconds", 180.0)
            Stepper("${words.optString("byPulse")} $bpm",
                    { copy { put("untilBpm", (bpm - 5).coerceIn(80, 180)) } },
                    { copy { put("untilBpm", (bpm + 5).coerceIn(80, 180)) } })
            Stepper("${words.optString("maxTime")}: ${clock(cap)}",
                    { copy { put("seconds", (cap - 15).coerceIn(30.0, 1800.0)) } },
                    { copy { put("seconds", (cap + 15).coerceIn(30.0, 1800.0)) } })
        }
        else -> {
            val s = p.optDouble("seconds", 60.0)
            val step = if (s < 60) 5.0 else 15.0
            Stepper(clock(s), { copy { put("seconds", (s - step).coerceIn(5.0, 3600.0)) } },
                    { copy { put("seconds", (s + step).coerceIn(5.0, 3600.0)) } })
        }
    }
    val zone = if (p.has("targetZone") && !p.isNull("targetZone")) p.optInt("targetZone") else null
    val zones = words.optJSONArray("zones")
    Stepper(zone?.let { zones?.optString(it - 1) } ?: words.optString("noZone"),
            { copy { if (zone == null || zone <= 1) remove("targetZone") else put("targetZone", zone - 1) } },
            { copy { put("targetZone", ((zone ?: 0) + 1).coerceAtMost(5)) } })
}

@Composable
private fun Stepper(text: String, minus: () -> Unit, plus: () -> Unit) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Text(text, style = NoopType.body, color = Palette.textPrimary, modifier = Modifier.weight(1f))
        TextButton(onClick = minus) { Text(androidx.compose.ui.res.stringResource(com.noop.R.string.gp_minus)) }
        Spacer(Modifier.width(2.dp))
        TextButton(onClick = plus) { Text(androidx.compose.ui.res.stringResource(com.noop.R.string.gp_plus)) }
    }
}
