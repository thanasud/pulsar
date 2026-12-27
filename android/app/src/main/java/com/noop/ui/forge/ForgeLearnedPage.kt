package com.noop.ui.forge

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.MoreVert
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.noop.R
import com.noop.core.CoreLearned
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

/** How long "Undo" stays, as on iOS (`LearnedAboutYouView.undoSeconds`). */
private const val UNDO_MILLIS = 5_000L

/** A line the wearer just marked, hidden at once, with its undo still open. */
private data class LearnedPending(val id: String, val mark: String, val takenBack: Boolean = false)

/**
 * The page's store writes, one after another so a quick "Undo" never lands before its mark, and outside the page's
 * own scope so a mark made just before leaving is still written.
 */
private object LearnedWrites {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val lock = Mutex()
    fun run(block: () -> Unit) {
        scope.launch { lock.withLock { block() } }
    }
}

/**
 * "What Forge learned about you" (plan "lebendig", step 3), as iOS `LearnedAboutYouView`: what the wearer's answers
 * taught the app, one line each, from the shared core (`CoreLearned`). Each line has "Not true" and "Forget", which act
 * at once with five seconds to undo instead of asking first. Only what was answered and stored is listed.
 */
@Composable
internal fun ForgeLearnedPage(onBack: () -> Unit) {
    val context = LocalContext.current
    val colors = Forge.colors
    val scope = rememberCoroutineScope()
    var sections by remember { mutableStateOf<List<CoreLearned.Section>?>(null) }
    var hidden by remember { mutableStateOf(setOf<String>()) }
    var pending by remember { mutableStateOf<LearnedPending?>(null) }
    var timer by remember { mutableStateOf<Job?>(null) }

    fun finishWindow() {
        timer?.cancel()
        pending = null
        LearnedWrites.run { CoreLearned.commit() }
    }
    fun act(id: String, mark: String, takenBack: Boolean = false) {
        if (pending != null) finishWindow()
        hidden = hidden + id
        val next = LearnedPending(id, mark, takenBack)
        pending = next
        LearnedWrites.run { CoreLearned.mark(id, mark) }
        timer = scope.launch {
            delay(UNDO_MILLIS)
            if (pending == next) finishWindow()
        }
    }
    fun undo(p: LearnedPending) {
        timer?.cancel()
        pending = null
        hidden = hidden - p.id
        LearnedWrites.run { CoreLearned.mark(p.id, null) }
    }

    LaunchedEffect(Unit) {
        sections = withContext(Dispatchers.IO) { CoreLearned.lines(context) } ?: emptyList()
    }
    // The footer's "How accurate is Forge?" opens over this page, as a pushed page does on the iPhone.
    var accuracyOpen by rememberSaveable { mutableStateOf(false) }
    BackHandler(enabled = accuracyOpen) { accuracyOpen = false }
    // Leaving the page ends the undo window: what a mark asks of the coach's memory runs now.
    DisposableEffect(Unit) {
        onDispose {
            timer?.cancel()
            if (pending != null) LearnedWrites.run { CoreLearned.commit() }
        }
    }

    val shown = sections?.mapNotNull { s ->
        val lines = s.lines.filter { it.id !in hidden }
        if (lines.isEmpty()) null else s.copy(lines = lines)
    }

    if (accuracyOpen) {
        ForgeAccuracyPage(onBack = { accuracyOpen = false })
        return
    }
    Box(Modifier.fillMaxSize()) {
        SettingsColumn {
            PageTitle(stringResource(R.string.learned_title), onBack)
            Text(stringResource(R.string.learned_intro), style = Forge.type.subhead, color = colors.textSecondary,
                 modifier = Modifier.padding(horizontal = ForgeMetrics.space1))
            when {
                shown == null -> ForgePageLoading()
                shown.isEmpty() -> {
                    ForgePagePhoto(R.drawable.empty_learned)
                    ForgeCard(Modifier.fillMaxWidth(), radius = ForgeMetrics.groupedRadius) {
                        Text(stringResource(R.string.learned_empty_title),
                             style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold), color = colors.text)
                        Spacer(Modifier.size(ForgeMetrics.space1))
                        Text(stringResource(R.string.learned_empty_body), style = Forge.type.subhead, color = colors.textSecondary)
                    }
                }
                else -> {
                    shown.forEach { section ->
                        SectionHeader(section.title)
                        ForgeCard(Modifier.fillMaxWidth(), radius = ForgeMetrics.groupedRadius, contentPadding = 0.dp) {
                            section.lines.forEachIndexed { i, line ->
                                LearnedRow(line, onMark = { act(line.id, it) },
                                           onTakeBack = { act(line.id, CoreLearned.FORGOTTEN, takenBack = true) })
                                if (i < section.lines.lastIndex) HubDivider(inset = ForgeMetrics.space4)
                            }
                        }
                    }
                    Text(stringResource(R.string.learned_footnote), style = Forge.type.footnote, color = colors.textSecondary,
                         modifier = Modifier.padding(horizontal = ForgeMetrics.space1))
                }
            }
            // The page's footer: what Forge's figures rest on (wave 2).
            if (shown != null) {
                TextButton(onClick = { accuracyOpen = true }) {
                    Text(stringResource(R.string.w2_accuracy_title),
                         style = Forge.type.footnote.copy(fontWeight = FontWeight.SemiBold), color = colors.accent)
                }
            }
            // Room under the last card for the undo bar.
            if (pending != null) Spacer(Modifier.size(ForgeMetrics.space6 * 2))
        }
        pending?.let { p ->
            UndoBar(p, onUndo = { undo(p) },
                    modifier = Modifier.align(Alignment.BottomCenter).navigationBarsPadding()
                        .padding(horizontal = ForgeMetrics.screenPadding, vertical = ForgeMetrics.space3))
        }
    }
}

@Composable
private fun LearnedRow(line: CoreLearned.Line, onMark: (String) -> Unit, onTakeBack: () -> Unit) {
    val colors = Forge.colors
    var menu by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth().padding(start = ForgeMetrics.space4, end = ForgeMetrics.space1,
                                        top = ForgeMetrics.space3, bottom = ForgeMetrics.space3),
        verticalAlignment = Alignment.Top) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space1)) {
            Text(line.text, style = Forge.type.body, color = colors.text)
            line.note?.let { Text(it, style = Forge.type.footnote, color = colors.textSecondary) }
        }
        if (line.actions == listOf(CoreLearned.UNDO)) {
            // The wearer's own verdict ("Less of this", a letter that did not fit): one plain "Undo", in sight.
            TextButton(onClick = onTakeBack) {
                Text(stringResource(R.string.learned_undo),
                     style = Forge.type.footnote.copy(fontWeight = FontWeight.SemiBold), color = colors.accent)
            }
        } else if (line.actions.isNotEmpty()) {
            Box {
                IconButton(onClick = { menu = true }) {
                    Icon(Icons.Rounded.MoreVert, contentDescription = stringResource(R.string.learned_correct),
                         tint = colors.textSecondary)
                }
                DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                    if (CoreLearned.NOT_TRUE in line.actions) {
                        DropdownMenuItem(text = { Text(stringResource(R.string.learned_not_true)) },
                                         onClick = { menu = false; onMark(CoreLearned.NOT_TRUE) })
                    }
                    if ("forget" in line.actions) {
                        DropdownMenuItem(text = { Text(stringResource(R.string.learned_forget)) },
                                         onClick = { menu = false; onMark(CoreLearned.FORGOTTEN) })
                    }
                }
            }
        } else {
            Spacer(Modifier.width(ForgeMetrics.space3))
        }
    }
}

@Composable
private fun UndoBar(p: LearnedPending, onUndo: () -> Unit, modifier: Modifier = Modifier) {
    val colors = Forge.colors
    ForgeCard(modifier.fillMaxWidth(), radius = ForgeMetrics.groupedRadius, fill = colors.surfaceTop,
              contentPadding = 0.dp) {
        Row(Modifier.fillMaxWidth().padding(start = ForgeMetrics.space4, end = ForgeMetrics.space1),
            verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(when {
                     p.takenBack -> R.string.d_learned_taken_back
                     p.mark == CoreLearned.NOT_TRUE -> R.string.learned_marked_not_true
                     else -> R.string.learned_forgotten
                 }),
                 style = Forge.type.footnote, color = colors.text, modifier = Modifier.weight(1f))
            TextButton(onClick = onUndo) {
                Text(stringResource(R.string.learned_undo),
                     style = Forge.type.footnote.copy(fontWeight = FontWeight.SemiBold), color = colors.accent)
            }
        }
    }
}
