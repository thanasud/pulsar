package com.noop.ui.forge

import android.content.Context
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.History
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.lifecycle.viewModelScope
import com.noop.R
import com.noop.core.CoreOlderStrapData
import com.noop.ui.AppViewModel
import com.noop.ui.Metrics
import com.noop.ui.NoopType
import com.noop.ui.Palette
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

/**
 * Records from before a strap was paired: what Today and Devices both show, and carrying out the answer, as iOS's
 * `OlderStrapRecordsModel`. One holder, so an answer given on one page is gone from the other.
 */
internal object OlderStrapRecordsHolder {
    data class UiState(
        val questions: List<CoreOlderStrapData.Question> = emptyList(),
        val confirm: CoreOlderStrapData.Confirm? = null,
        /** The question whose answer is being carried out. */
        val working: Long? = null,
        /** What the last answer did, until the wearer closes it. */
        val notice: String? = null,
    ) {
        /** Whether Devices has something to show. */
        val any: Boolean get() = notice != null || questions.isNotEmpty()
    }

    private val _state = MutableStateFlow(UiState())
    val state: StateFlow<UiState> = _state
    private val busy = Mutex()

    /** Scoring may reach back months. It runs beside [busy], so an answer given meanwhile is carried out at once. */
    private val scoring = Mutex()

    /** A Keep that stopped is tried again once per start and on the wearer's tap, not every minute. */
    private val stopped = java.util.Collections.synchronizedSet(HashSet<Long>())

    /** Read the state, and carry on what an earlier start left unfinished. */
    suspend fun refresh(context: Context, viewModel: AppViewModel) = withContext(Dispatchers.IO) {
        // A second caller leaves: the first one's result is on the same screen.
        if (busy.tryLock()) {
            try {
                read()?.unfinished?.firstOrNull { it !in stopped }?.let { carryOutKeep(context, it) }
            } finally { busy.unlock() }
        }
        score(context, viewModel)
    }

    /** The answer runs in the app's scope: leaving the page does not stop it. */
    fun keep(context: Context, viewModel: AppViewModel, id: Long) {
        viewModel.viewModelScope.launch(Dispatchers.IO) {
            answering(id) { carryOutKeep(context, id) }
            // A pass under way may have started before these days were filled in, so this one waits for it.
            scoring.withLock { CoreOlderStrapData.scoreKeptDays(context, viewModel.repo, viewModel.deviceId) }
        }
    }

    fun delete(context: Context, viewModel: AppViewModel, id: Long) {
        viewModel.viewModelScope.launch(Dispatchers.IO) {
            answering(id) {
                val outcome = CoreOlderStrapData.delete(id, com.noop.ble.RawHistoryArchive(context))
                read()
                _state.update {
                    it.copy(working = null, notice = outcome?.text?.ifEmpty { null } ?: com.noop.core.StudioText.t(DELETE_FAILED))
                }
            }
        }
    }

    fun closeNotice() { _state.update { it.copy(notice = null) } }

    private fun carryOutKeep(context: Context, id: Long) {
        _state.update { it.copy(working = id, notice = null) }
        val outcome = CoreOlderStrapData.keep(context, id)
        if (outcome?.done == true) stopped.remove(id) else stopped.add(id)
        read()
        _state.update { it.copy(working = null, notice = outcome?.text?.ifEmpty { null }) }
    }

    private suspend fun score(context: Context, viewModel: AppViewModel) {
        if (!scoring.tryLock()) return
        try { CoreOlderStrapData.scoreKeptDays(context, viewModel.repo, viewModel.deviceId) } finally { scoring.unlock() }
    }

    private fun read(): CoreOlderStrapData.State? = CoreOlderStrapData.state()?.also { now ->
        _state.update { it.copy(questions = now.questions, confirm = now.confirm) }
    }

    /** An answer is shown as being carried out at once, and waits for its turn: it is never dropped. */
    private suspend fun answering(id: Long, work: () -> Unit) {
        _state.update { it.copy(working = id, notice = null) }
        busy.withLock {
            _state.update { it.copy(working = id, notice = null) }
            work()
        }
    }

    private const val DELETE_FAILED = "The records could not be deleted. Please try again."
}

/** Keeps the question current while a page with the card is on screen, as iOS's `OlderStrapRecordsTicker`. */
@Composable
internal fun OlderStrapRecordsTicker(viewModel: AppViewModel) {
    val context = LocalContext.current.applicationContext
    LaunchedEffect(Unit) {
        while (true) {
            OlderStrapRecordsHolder.refresh(context, viewModel)
            delay(60_000)
        }
    }
}

/**
 * The question, as iOS's `OlderStrapRecordsCard`. Today ([everything] false) shows it while it waits for an answer or is
 * being carried out; Devices also shows records still arriving and those that stayed out, so it can always be found.
 */
@Composable
internal fun OlderStrapRecordsCard(viewModel: AppViewModel, everything: Boolean) {
    val state by OlderStrapRecordsHolder.state.collectAsState()
    val context = LocalContext.current.applicationContext
    var deleting by remember { mutableStateOf<Long?>(null) }
    val shown = state.questions.filter { everything || it.phase == "ask" || it.phase == "keeping" }
    if (shown.isEmpty() && state.notice == null) return
    Column(verticalArrangement = Arrangement.spacedBy(Metrics.space12)) {
        state.notice?.let { NoticeCard(it) }
        shown.forEach { question ->
            QuestionCard(question, working = state.working,
                         onKeep = { OlderStrapRecordsHolder.keep(context, viewModel, question.id) },
                         onDelete = { deleting = question.id })
        }
    }
    val confirm = state.confirm
    val id = deleting
    if (id != null && confirm != null) {
        DeleteDialog(confirm, onDismiss = { deleting = null }) {
            deleting = null
            OlderStrapRecordsHolder.delete(context, viewModel, id)
        }
    }
}

@Composable
private fun QuestionCard(question: CoreOlderStrapData.Question, working: Long?, onKeep: () -> Unit, onDelete: () -> Unit) {
    CardColumn {
        Row(horizontalArrangement = Arrangement.spacedBy(Metrics.space12), verticalAlignment = Alignment.Top) {
            Icon(Icons.Filled.History, contentDescription = null, tint = Palette.textSecondary)
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(Metrics.space4)) {
                Text(question.title, style = NoopType.headline, color = Palette.textPrimary)
                Text(question.detail, style = NoopType.subhead, color = Palette.textSecondary)
            }
            if (working == question.id) CircularProgressIndicator(Modifier.size(Metrics.space24), color = Palette.accent)
        }
        // The same weight for both: neither answer is suggested.
        if (question.keep != null || question.delete != null) {
            Row(horizontalArrangement = Arrangement.spacedBy(Metrics.space8)) {
                question.keep?.let { label ->
                    OutlinedButton(onClick = onKeep, enabled = working == null) { Text(label, color = Palette.textPrimary) }
                }
                question.delete?.let { label ->
                    OutlinedButton(onClick = onDelete, enabled = working == null) { Text(label, color = Palette.textPrimary) }
                }
            }
        } else if (question.phase == "keeping" && working == null) {
            OutlinedButton(onClick = onKeep) { Text(stringResource(R.string.forge_report_retry), color = Palette.textPrimary) }
        }
    }
}

@Composable
private fun NoticeCard(text: String) {
    CardColumn {
        Row(verticalAlignment = Alignment.Top) {
            Text(text, style = NoopType.subhead, color = Palette.textPrimary, modifier = Modifier.weight(1f))
            IconButton(onClick = { OlderStrapRecordsHolder.closeNotice() }) {
                Icon(Icons.Filled.Close, contentDescription = stringResource(R.string.letter_close), tint = Palette.textSecondary)
            }
        }
    }
}

@Composable
private fun CardColumn(content: @Composable androidx.compose.foundation.layout.ColumnScope.() -> Unit) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .background(Palette.surfaceRaised, RoundedCornerShape(Metrics.cardRadius))
            .padding(Metrics.space14),
        verticalArrangement = Arrangement.spacedBy(Metrics.space12),
        content = content,
    )
}

/** Deleting is for good, so it takes the typed word, as merging two WHOOP entries does. */
@Composable
private fun DeleteDialog(words: CoreOlderStrapData.Confirm, onDismiss: () -> Unit, onDelete: () -> Unit) {
    var typed by remember { mutableStateOf("") }
    val matches = com.noop.ui.confirmWordMatches(typed, words.word)
    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = Palette.surfaceOverlay,
        title = { Text(words.title, style = NoopType.title2, color = Palette.textPrimary) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(Metrics.space12)) {
                Text(words.detail, style = NoopType.subhead, color = Palette.textPrimary)
                Text(words.hint, style = NoopType.footnote, color = Palette.textSecondary)
                OutlinedTextField(
                    value = typed,
                    onValueChange = { typed = it },
                    singleLine = true,
                    placeholder = { Text(words.word, style = NoopType.body, color = Palette.textSecondary) },
                    colors = com.noop.ui.devicesFieldColors(),
                    modifier = Modifier.fillMaxWidth().semantics { contentDescription = words.word },
                )
            }
        },
        confirmButton = {
            TextButton(onClick = onDelete, enabled = matches) {
                Text(words.delete, style = NoopType.body, color = if (matches) Palette.accent else Palette.textSecondary)
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text(words.cancel, style = NoopType.body, color = Palette.textSecondary) }
        },
    )
}
