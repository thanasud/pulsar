package com.noop.ui.forge

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.noop.R
import com.noop.core.CoreGoals
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * "Still open from the last days", as iOS's `MissedGoalsBlock` (goals plan §17j, Forge row): a daily goal NOOP could not
 * see done is asked about the next day, for up to three days, one question per goal. Which goals, which day and the
 * words are the core's (`GoalMissedQuestions` through the goals snapshot); an answer is written by the core
 * (`goals.answerMissed`): the journal entry for a journal-linked goal, the late tick for any other on Yes.
 *
 * The question leaves the list at once and the answer is written when the undo bar goes, as on iOS (decision 7).
 * On Today it shows at most [limit] questions with a link to the rest ([onAll]). The iPhone's "Add the workout" for a
 * workout goal opens the manual workout sheet, which Android does not have yet; a workout goal is answered Yes or No.
 */
@Composable
internal fun ForgeMissedGoalsBlock(missed: List<CoreGoals.Missed>, limit: Int? = null, onAll: (() -> Unit)? = null,
                                   onAnswered: () -> Unit = {}) {
    val context = LocalContext.current
    val undo = rememberForgeUndoState()
    var answering by remember { mutableStateOf(emptySet<String>()) }
    val open = missed.filter { it.id !in answering }
    if (open.isEmpty() && undo.notice == null) return
    val colors = Forge.colors
    fun answer(item: CoreGoals.Missed, yes: Boolean) {
        answering = answering + item.id
        val label = "${item.title}, ${context.getString(if (yes) R.string.w2_missed_yes else R.string.w2_missed_no)}"
        undo.offer(context.getString(R.string.w2_missed_answered, label),
                   failure = context.getString(R.string.w2_missed_not_saved),
                   undo = { answering = answering - item.id },
                   commit = {
                       val ok = withContext(Dispatchers.IO) { CoreGoals.answerMissed(item.actionId, item.day, yes).ok }
                       if (ok) onAnswered()
                       ok
                   })
    }
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
        if (open.isNotEmpty()) {
            val shown = limit?.let { open.take(it) } ?: open
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.w2_missed_title), style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold),
                     color = colors.text, modifier = Modifier.weight(1f))
                if (limit != null && open.size > limit && onAll != null) {
                    Text(stringResource(R.string.w2_missed_all, open.size), style = Forge.type.caption, color = colors.accent,
                         modifier = Modifier.clickable(role = Role.Button, onClick = onAll).padding(4.dp))
                }
            }
            shown.forEach { item -> MissedRow(item, onNo = { answer(item, false) }, onYes = { answer(item, true) }) }
        }
        ForgeUndoBarHost(undo)
    }
}

/** One question on one row: the goal and the day on the left, a round cross for No and a round check for Yes. */
@Composable
private fun MissedRow(item: CoreGoals.Missed, onNo: () -> Unit, onYes: () -> Unit) {
    val colors = Forge.colors
    Row(Modifier.fillMaxWidth().padding(vertical = 2.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(item.title, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = colors.text,
                 maxLines = 2, overflow = TextOverflow.Ellipsis)
            Text(item.question, style = Forge.type.caption, color = colors.textSecondary)
            item.journalNote?.let { Text(it, style = Forge.type.caption, color = colors.textTertiary) }
        }
        Spacer(Modifier.width(8.dp))
        Box(Modifier.size(44.dp).clip(CircleShape).background(colors.inset)
                .clickable(role = Role.Button, onClickLabel = stringResource(R.string.w2_missed_no), onClick = onNo),
            contentAlignment = Alignment.Center) {
            Icon(Icons.Rounded.Close, contentDescription = stringResource(R.string.w2_missed_no), tint = colors.textSecondary,
                 modifier = Modifier.size(18.dp))
        }
        Spacer(Modifier.width(12.dp))
        Box(Modifier.size(44.dp).clip(CircleShape).background(colors.accent.copy(alpha = 0.14f))
                .border(1.5.dp, colors.accent.copy(alpha = 0.5f), CircleShape)
                .clickable(role = Role.Button, onClickLabel = stringResource(R.string.w2_missed_yes), onClick = onYes),
            contentAlignment = Alignment.Center) {
            Icon(Icons.Rounded.Check, contentDescription = stringResource(R.string.w2_missed_yes), tint = colors.accent,
                 modifier = Modifier.size(18.dp))
        }
    }
}
