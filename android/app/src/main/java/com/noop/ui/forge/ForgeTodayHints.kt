package com.noop.ui.forge

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.Flag
import androidx.compose.material.icons.rounded.MonitorHeart
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.noop.R
import com.noop.core.CoreGoals
import com.noop.core.CoreIllness
import com.noop.core.CoreRead
import com.noop.ui.NoopPrefs
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * Today's illness hint (Forge round 2026-12-17, item 10), as iOS's `ForgeIllnessHintCard`: what moved in the night,
 * worded as an observation by the core (`IllnessHintText`), the "not a diagnosis" line and "Doesn't fit", which puts
 * the hint away for the day and records the answer in the conversation ledger. Shown while the early warning
 * ([alert], the reading's own text) is raised; the words come from the core, not from [alert].
 */
@Composable
internal fun ForgeIllnessHint(alert: String, today: String) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val colors = Forge.colors
    var dismissedDay by remember {
        mutableStateOf(NoopPrefs.of(context).getString(CoreIllness.DISMISSED_DAY_KEY, null))
    }
    if (dismissedDay == today) return
    val hint by produceState<CoreIllness.Hint?>(null, alert, today) {
        value = withContext(Dispatchers.IO) { CoreIllness.hint(context) }
    }
    val h = hint ?: return
    ForgeCard(Modifier.fillMaxWidth(), radius = ForgeMetrics.groupedRadius) {
        Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Rounded.MonitorHeart, contentDescription = null, tint = colors.textSecondary,
                     modifier = Modifier.size(16.dp))
                Spacer(Modifier.width(ForgeMetrics.space2))
                Text(h.title, style = Forge.type.headline, color = colors.text)
            }
            h.signals.forEach { Text(it, style = Forge.type.subhead, color = colors.text) }
            Text(h.note, style = Forge.type.subhead, color = colors.textSecondary)
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(h.notDiagnosis, style = Forge.type.caption, color = colors.textTertiary, modifier = Modifier.weight(1f))
                val hides = stringResource(R.string.forge_a_hides_hint)
                Text(h.doesntFit, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = colors.accent,
                     modifier = Modifier
                         .heightIn(min = ForgeMetrics.minHitTarget)
                         .clickable(role = Role.Button, onClickLabel = hides) {
                             dismissedDay = today
                             scope.launch(Dispatchers.IO) { CoreIllness.doesntFit(context, today) }
                         }
                         .padding(horizontal = ForgeMetrics.space2)
                         .wrapContentHeight(Alignment.CenterVertically))
            }
        }
    }
}

/**
 * Today's one quiet goals line (decision 2 of 2026-12-17), as iOS's `goalsLine`: the goal that needs a look first and
 * how far it got, or today's daily goals, in the core's words (`GoalTodayLine`, `CoreGoals.Output.todayLine`). A tap
 * opens Goals.
 */
@Composable
internal fun ForgeTodayGoalsLine(onOpen: () -> Unit) {
    val context = LocalContext.current
    val colors = Forge.colors
    val revision by com.noop.core.CoreShadow.dataRevision.collectAsState()
    val line by produceState<String?>(null, revision) {
        value = withContext(Dispatchers.IO) {
            CoreRead.open(context)
            CoreGoals.snapshot(context, dismissedTrainingWorkouts(context))?.todayLine
        }
    }
    val text = line ?: return
    val opens = stringResource(R.string.forge_a_opens_goals)
    Row(Modifier.fillMaxWidth().heightIn(min = ForgeMetrics.minHitTarget)
            .clickable(role = Role.Button, onClickLabel = opens, onClick = onOpen)
            .semantics(mergeDescendants = true) { contentDescription = text }
            .padding(horizontal = ForgeMetrics.space1),
        verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Rounded.Flag, contentDescription = null, tint = colors.textSecondary, modifier = Modifier.size(16.dp))
        Spacer(Modifier.width(ForgeMetrics.space2))
        Text(text, style = Forge.type.caption, color = colors.textSecondary,
             modifier = Modifier.weight(1f).padding(vertical = ForgeMetrics.space2).clearAndSetSemantics {})
        Icon(Icons.Rounded.ChevronRight, contentDescription = null, tint = colors.textTertiary, modifier = Modifier.size(16.dp))
    }
}
