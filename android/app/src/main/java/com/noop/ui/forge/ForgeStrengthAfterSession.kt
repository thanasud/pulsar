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
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.MoreHoriz
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CheckboxDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.foundation.selection.toggleable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.noop.core.CoreShadow
import com.noop.core.CoreStrengthRound
import com.noop.core.StudioText
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.json.JSONObject

// Fork (DX23876): after a session, as iOS `StrengthAfterSessionCard.swift`: one tap per muscle, what follows from it as
// an offer, and what the routine could keep. One read of the core; an answer is stored at once and the page read again.
//
// Analysis migration required: no.

/** The four answers and the smaller questions' choices: the core's raw value and the catalogue's key. */
private val LOADS = listOf("could_do_more" to "Could do more", "right" to "About right", "hard" to "Hard", "too_much" to "Too much")
private val PAINS: List<Pair<String?, String>> = listOf(null to "Not answered", "none" to "No pain", "some" to "A little", "clear" to "Clear pain")
private val PERFORMANCES = listOf("worse" to "Weaker", "same" to "The same", "better" to "Stronger")
private val LEVELS: List<Pair<Int?, String>> = listOf(null to "Not answered", 0 to "Not at all", 1 to "A little", 2 to "Quite", 3 to "Very")

@Stable
private class AfterSessionState(private val context: android.content.Context, private val workoutId: String,
                                private val scope: CoroutineScope) {
    var page by mutableStateOf<CoreStrengthRound.AfterSession?>(null)
        private set
    /** Offers taken on this page, kept so that they can be taken back here. */
    val taken = mutableStateListOf<CoreStrengthRound.Item>()
    /** The change the routine just took, for "Undo". */
    var routineChange by mutableStateOf<String?>(null)
        private set
    var failed by mutableStateOf(false)
        private set
    var busy by mutableStateOf(false)
        private set
    /** Answers wait for each other; a quick second one is not lost. */
    private val turn = Mutex()
    private var open = 0

    suspend fun load() {
        val dismissed = dismissedTrainingWorkouts(context)
        page = core(context) { CoreStrengthRound.afterSession(workoutId, dismissed) }
    }

    private fun run(change: suspend () -> Boolean) {
        open += 1
        busy = true
        scope.launch {
            turn.withLock {
                failed = !change()
                if (open == 1) load()
                if (!failed) CoreShadow.noteDataChanged()
            }
            open -= 1
            busy = open > 0
        }
    }

    fun answer(answer: JSONObject) = run { core(context) { CoreStrengthRound.answer(answer) } }
    fun accept(dose: CoreStrengthRound.Item) = run {
        core(context) { CoreStrengthRound.acceptDose(dose) }.also { if (it) taken.add(dose) }
    }
    fun takeBack(dose: CoreStrengthRound.Item) = run {
        core(context) { CoreStrengthRound.resetDose(dose) }.also { if (it) taken.remove(dose) }
    }
    fun decline(dose: CoreStrengthRound.Item) = run { core(context) { CoreStrengthRound.declineDose(dose) } }
    fun apply(chosen: Set<String>) = run {
        routineChange = core(context) { CoreStrengthRound.applyStructure(workoutId, chosen) }
        routineChange != null
    }
    fun undoRoutine() = run {
        val id = routineChange
        (id != null && core(context) { CoreStrengthRound.undo(id) }).also { if (it) routineChange = null }
    }
}

/** The questions and the routine's differences, under the head of the session. Nothing while there is nothing to ask. */
@Composable
internal fun StrengthAfterSessionCards(workoutId: String) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val state = remember(workoutId) { AfterSessionState(context.applicationContext, workoutId, scope) }
    LaunchedEffect(state) { state.load() }
    val page = state.page ?: return
    if (page.muscles.isNotEmpty()) MuscleQuestions(page, state)
    if (page.changes.isNotEmpty() || state.routineChange != null) StructureCard(page.changes, state)
    if (state.failed) StrengthNotSaved()
}

@Composable
private fun MuscleQuestions(page: CoreStrengthRound.AfterSession, state: AfterSessionState) {
    var detail by remember { mutableStateOf<CoreStrengthRound.Muscle?>(null) }
    ForgeCard(Modifier.fillMaxWidth()) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            StrengthWords(StudioText.t("How did it feel?"), StudioText.t("One tap for each muscle. Forge sizes your next sets by it."))
            page.muscles.forEachIndexed { i, muscle ->
                if (i > 0) StrengthRule()
                MuscleRow(muscle, onDetail = { detail = muscle }, onAnswer = state::answer)
            }
            Follow(page, state)
        }
    }
    detail?.let { muscle -> MuscleDetailSheet(muscle, onSave = state::answer, onDismiss = { detail = null }) }
}

@Composable
private fun Follow(page: CoreStrengthRound.AfterSession, state: AfterSessionState) {
    val answered = page.muscles.filter { it.load != null }.associate { it.id to it.title }
    val follows = page.follows.filter { it.first in answered }
    if (follows.isEmpty() && page.doses.isEmpty() && state.taken.isEmpty()) return
    StrengthRule()
    Text(StudioText.t("What follows"), style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.text)
    follows.forEach { (_, text) -> Text(text, style = Forge.type.subhead, color = Forge.colors.textSecondary) }
    page.doses.forEach { dose ->
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            StrengthWords(dose.title, dose.line)
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                StrengthButton(StudioText.t("Take it"), Modifier.weight(1f)) { state.accept(dose) }
                StrengthButton(StudioText.t("Not now"), Modifier.weight(1f), tinted = false) { state.decline(dose) }
            }
        }
    }
    state.taken.forEach { dose ->
        val name = page.muscles.firstOrNull { it.id == dose.key }?.title ?: muscleName(dose.key)
        StrengthDoneRow(StudioText.t("Changed: %@", name), StudioText.t("Undo")) { state.takeBack(dose) }
    }
}

/** One muscle: its name, how it did against last time, and four answers. Tapping the chosen one again takes it back. */
@Composable
private fun MuscleRow(muscle: CoreStrengthRound.Muscle, onDetail: () -> Unit, onAnswer: (JSONObject) -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(muscle.title, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.text)
                muscle.measured?.let { Text(it, style = Forge.type.caption, color = Forge.colors.textSecondary) }
            }
            IconButton(onClick = onDetail) {
                Icon(Icons.Rounded.MoreHoriz, StudioText.t("More about %@", muscle.title), tint = Forge.colors.textSecondary)
            }
        }
        // Four in a row, two by two when the text is set large.
        LOADS.chunked(if (LocalDensity.current.fontScale >= 1.3f) 2 else 4).forEach { row ->
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                row.forEach { (raw, key) ->
                    LoadChoice(muscle.title, StudioText.t(key), muscle.load == raw, Modifier.weight(1f)) {
                        onAnswer(muscle.with("load", if (muscle.load == raw) null else raw))
                    }
                }
            }
        }
    }
}

@Composable
private fun LoadChoice(muscle: String, label: String, chosen: Boolean, modifier: Modifier, onClick: () -> Unit) {
    val accent = strengthAccent()
    val described = StudioText.t("%@: %@", muscle, label)
    Box(modifier.heightIn(min = 48.dp)
            .background(if (chosen) accent.copy(alpha = 0.22f) else Forge.colors.inset, RoundedCornerShape(12.dp))
            .clickable(role = Role.Button, onClick = onClick)
            .semantics { contentDescription = described; selected = chosen }.padding(horizontal = 4.dp, vertical = 6.dp),
        contentAlignment = Alignment.Center) {
        Text(label, style = Forge.type.caption.copy(fontWeight = FontWeight.SemiBold), textAlign = TextAlign.Center,
             color = if (chosen) accent else Forge.colors.text)
    }
}

/** What is asked only by the way: the joint, the comparison with last time, pump and soreness. */
@Composable
private fun MuscleDetailSheet(muscle: CoreStrengthRound.Muscle, onSave: (JSONObject) -> Unit, onDismiss: () -> Unit) {
    var answer by remember { mutableStateOf(muscle.answer) }
    fun set(key: String, value: Any?) { answer = JSONObject(answer.toString()).apply { if (value == null) remove(key) else put(key, value) } }
    fun text(key: String): String? = answer.optString(key).ifEmpty { null }
    fun level(key: String): Int? = if (answer.has(key)) answer.optInt(key) else null
    val open = if (muscle.measured == null) "Not answered" else "As logged"
    val performances: List<Pair<String?, String>> = listOf<Pair<String?, String>>(null to open) + PERFORMANCES
    StrengthSheet(muscle.title, onDismiss, onConfirm = { onSave(answer) }) {
        DetailPicker(StudioText.t("Pain in the joint"), PAINS, text("jointPain")) { set("jointPain", it) }
        DetailPicker(StudioText.t("Against last time"), performances, text("performance")) { set("performance", it) }
        ReportNote(StudioText.t("Clear pain in a joint takes sets away. If it stays, let someone look at it."))
        StrengthRule()
        Text(StudioText.t("For your notes"), style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.text)
        DetailPicker(StudioText.t("Pump"), LEVELS, level("pump")) { set("pump", it) }
        DetailPicker(StudioText.t("Sore before the session"), LEVELS, level("soreness")) { set("soreness", it) }
        ReportNote(StudioText.t("Pump and soreness say little about growth, so they never change your sets."))
    }
}

@Composable
private fun <T> DetailPicker(title: String, options: List<Pair<T, String>>, current: T, onPick: (T) -> Unit) = SettingRow(title) {
    MenuPicker(StudioText.t(options.firstOrNull { it.first == current }?.second ?: options.first().second), options,
               { StudioText.t(it.second) }) { onPick(it.first) }
}

/** What was different from the routine, each difference to tick, and the way back. */
@Composable
private fun StructureCard(changes: List<CoreStrengthRound.StructureChange>, state: AfterSessionState) {
    var chosen by remember(changes) { mutableStateOf(changes.filter { it.isSuggested }.map { it.id }.toSet()) }
    ForgeCard(Modifier.fillMaxWidth()) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            if (state.routineChange != null) {
                Text(StudioText.t("Keep this for next time?"), style = Forge.type.headline, color = Forge.colors.text)
                StrengthDoneRow(StudioText.t("Routine updated"), StudioText.t("Undo"), enabled = !state.busy, onAction = state::undoRoutine)
            } else {
                StrengthWords(StudioText.t("Keep this for next time?"),
                              StudioText.t("You trained differently from your routine. Tick what should stay."))
                changes.forEach { change ->
                    val on = change.id in chosen
                    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp)
                            .toggleable(on, role = Role.Checkbox) { chosen = if (on) chosen - change.id else chosen + change.id },
                        verticalAlignment = Alignment.CenterVertically) {
                        Text(change.text, style = Forge.type.subhead, color = Forge.colors.text, modifier = Modifier.weight(1f))
                        Checkbox(on, onCheckedChange = null, colors = CheckboxDefaults.colors(checkedColor = strengthAccent()))
                    }
                }
                StrengthButton(StudioText.t("Update routine"), Modifier.fillMaxWidth(), enabled = chosen.isNotEmpty() && !state.busy) {
                    state.apply(chosen)
                }
            }
        }
    }
}
