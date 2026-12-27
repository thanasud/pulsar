package com.noop.ui.forge

import androidx.compose.runtime.produceState
import androidx.compose.ui.semantics.semantics
import androidx.compose.material.icons.rounded.FitnessCenter
import androidx.compose.material.icons.rounded.HelpOutline
import androidx.compose.material.icons.rounded.DragHandle
import androidx.compose.material.icons.rounded.TrendingDown
import androidx.compose.material.icons.rounded.TrendingUp
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.CalendarMonth
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.ContentCopy
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.GridView
import androidx.compose.material.icons.rounded.Info
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Tune
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.noop.R
import com.noop.core.CorePlans
import com.noop.core.StudioText
import com.noop.ui.NoopPrefs
import kotlinx.coroutines.launch
import java.time.DayOfWeek
import java.time.format.TextStyle
import java.util.Locale

/** How many findings the card spells out before it counts the rest. */
private const val SHOWN_FINDINGS = 3

/**
 * Training plans on Android, feature for feature with the Apple app's plan list, plan page, builder and
 * ready-made plans.
 *
 * Every number and every verdict comes from `CorePlans`: which plan may be followed, what a week adds up
 * to, what stands out about it, how a plan is built. These screens ask and draw. The one thing written
 * here is the wording of a finding, from the figures the core carried, so it reads in the wearer's own
 * language.
 */

// MARK: - Library

@Composable
internal fun ForgePlanLibrary(onBack: () -> Unit, onOpen: (String) -> Unit, onBuild: () -> Unit,
                              onTemplates: () -> Unit, onNewPlan: () -> Unit) {
    val context = LocalContext.current
    var snapshot by remember { mutableStateOf<CorePlans.Snapshot?>(null) }
    var read by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        snapshot = core(context) { CorePlans.snapshot() }
        read = true
    }
    BackHandler { onBack() }
    SettingsColumn {
        PageTitle(stringResource(R.string.forge_plan_plans), onBack)
        val plans = snapshot?.plans.orEmpty()
            .sortedWith(compareByDescending<CorePlans.Plan> { it.isActive }.thenBy { it.title.lowercase() })
        // "No plan yet" is only said once the plans were read.
        if (!read) {
            ForgePageLoading(cards = 1)
        } else if (plans.isEmpty()) {
            ForgeCard(Modifier.fillMaxWidth()) {
                Text(stringResource(R.string.forge_plan_none_title), style = Forge.type.headline,
                     color = Forge.colors.text)
                Text(stringResource(R.string.forge_plan_none_detail), style = Forge.type.subhead,
                     color = Forge.colors.textSecondary)
            }
        } else {
            ForgeCard(Modifier.fillMaxWidth(), radius = ForgeMetrics.groupedRadius, contentPadding = 0.dp) {
                plans.forEachIndexed { index, plan ->
                    PlanRow(plan) { onOpen(plan.id) }
                    if (index < plans.lastIndex) HubDivider()
                }
            }
        }
        PanelButton(stringResource(R.string.forge_plan_build), Icons.Rounded.AutoAwesome, onBuild)
        PanelButton(stringResource(R.string.forge_plan_ready_made), Icons.Rounded.GridView, onTemplates)
        PanelButton(stringResource(R.string.forge_plan_empty), Icons.Rounded.Add, onNewPlan)
    }
}

@Composable
private fun PlanRow(plan: CorePlans.Plan, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 56.dp).clickable(onClick = onClick)
            .padding(horizontal = ForgeMetrics.cardPadding, vertical = ForgeMetrics.space3),
        verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(plan.title.ifEmpty { stringResource(R.string.forge_plan_unnamed) },
                 style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.text)
            val subtitle = planSubtitle(plan)
            if (subtitle.isNotEmpty()) {
                Text(subtitle, style = Forge.type.caption, color = Forge.colors.textSecondary)
            }
        }
        if (plan.isActive) {
            Text(stringResource(R.string.forge_plan_following), style = Forge.type.caption,
                 color = Forge.colors.charge, fontWeight = FontWeight.SemiBold)
        }
    }
}

@Composable
private fun planSubtitle(plan: CorePlans.Plan): String {
    val parts = mutableListOf<String>()
    if (plan.dayCount > 0) parts += pluralStringResource(R.plurals.forge_plan_days_a_week, plan.dayCount, plan.dayCount)
    val block = plan.block
    if (block != null) {
        parts += when {
            block.isFinished -> stringResource(R.string.forge_plan_block_finished)
            block.week != null -> stringResource(R.string.forge_plan_block_week, block.week, block.weeks)
            else -> stringResource(R.string.forge_plan_block_weeks, block.weeks)
        }
    }
    plan.lighterWeek?.let { parts += it }
    // A plan that IS being followed never reads "Resting": the badge beside it says the opposite,
    // and one of the two would be wrong.
    if (parts.isEmpty()) return if (plan.isActive) "" else stringResource(R.string.forge_plan_resting)
    return parts.joinToString(" · ")
}

// MARK: - One plan

@Composable
internal fun ForgePlanDetail(planId: String, onBack: () -> Unit, onEdit: (CorePlans.Plan) -> Unit,
                             onNewGoal: () -> Unit = {}, onAdjust: (String) -> Unit = {}) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var plan by remember { mutableStateOf<CorePlans.Plan?>(null) }
    var review by remember { mutableStateOf<CorePlans.Review?>(null) }
    var runs by remember { mutableStateOf<List<CorePlans.BlockRun>>(emptyList()) }
    var read by remember { mutableStateOf(false) }
    var replaced by remember { mutableStateOf<String?>(null) }
    var confirmingDelete by remember { mutableStateOf(false) }
    var reload by remember { mutableStateOf(0) }
    // The board's words, for "Adjust plan" and the plan's waiting questions (strength planner).
    var boardTexts by remember { mutableStateOf<Map<String, String>>(emptyMap()) }
    var checks by remember { mutableStateOf<PlanChecks?>(null) }

    LaunchedEffect(planId, reload) {
        if (boardTexts.isEmpty()) boardTexts = core(context) { CorePlans.boardTexts() }
        checks = core(context) { PlanChecks.load(context) }
        val snapshot = core(context) { CorePlans.snapshot() }
        plan = snapshot?.plans?.firstOrNull { it.id == planId }
        read = true
        replaced = snapshot?.plans?.firstOrNull {
            it.isActive && it.id != planId && it.kind == plan?.kind
        }?.title
        review = core(context) { CorePlans.review(planId) }
        runs = core(context) {
            // Protein per kilogram only against a weight the wearer set, as on the iPhone.
            val profile = com.noop.ui.ProfileStore.from(context)
            CorePlans.blockRuns(planId, if (profile.hasWeight) profile.weightKg else null)
        }
    }
    BackHandler { onBack() }

    val current = plan
    SettingsColumn {
        PageTitle(current?.title?.ifEmpty { stringResource(R.string.forge_plan_unnamed) }
                      ?: stringResource(R.string.forge_plan_plans), onBack)
        if (current == null) {
            if (!read) ForgePageLoading()
            return@SettingsColumn
        }

        // Being followed, or not, and the one button that changes it.
        ForgeCard(Modifier.fillMaxWidth()) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(kindName(current.kind), style = Forge.type.caption, color = Forge.colors.textSecondary,
                     modifier = Modifier.weight(1f))
                if (current.isActive) {
                    Icon(Icons.Rounded.CheckCircle, contentDescription = null, tint = Forge.colors.charge,
                         modifier = Modifier.size(16.dp))
                    Spacer(Modifier.width(6.dp))
                    Text(stringResource(R.string.forge_plan_following), style = Forge.type.caption,
                         color = Forge.colors.charge, fontWeight = FontWeight.SemiBold)
                }
            }
            Spacer(Modifier.height(ForgeMetrics.space2))
            Text(if (current.isActive) stringResource(R.string.forge_plan_active_detail)
                 else stringResource(R.string.forge_plan_resting_detail),
                 style = Forge.type.subhead, color = Forge.colors.textSecondary)
            Spacer(Modifier.height(ForgeMetrics.space3))
            if (current.isActive) {
                PanelButton(stringResource(R.string.forge_plan_let_rest), Icons.Rounded.CalendarMonth) {
                    scope.launch { core(context) { CorePlans.deactivate(planId) }; reload++ }
                }
            } else {
                Row(Modifier.fillMaxWidth().background(ForgeTokens.StrandPalette.forgeTrainingAccent.resolve(), RoundedCornerShape(12.dp))
                        .clickable { scope.launch { core(context) { CorePlans.activate(planId) }; reload++ } }
                        .padding(vertical = ForgeMetrics.space3),
                    horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Rounded.PlayArrow, contentDescription = null, tint = ForgeTokens.StrandPalette.forgeOnTrainingAccent.resolve())
                    Spacer(Modifier.width(8.dp))
                    Text(stringResource(R.string.forge_plan_follow), style = Forge.type.headline,
                         color = ForgeTokens.StrandPalette.forgeOnTrainingAccent.resolve())
                }
                replaced?.let {
                    Spacer(Modifier.height(ForgeMetrics.space2))
                    Text(stringResource(R.string.forge_plan_replaces, it), style = Forge.type.caption,
                         color = Forge.colors.textTertiary)
                }
            }
            // A strength plan opens on the board with the answers it was made from (L1).
            if (current.kind == "strength") {
                Spacer(Modifier.height(ForgeMetrics.space2))
                PanelButton(boardTexts["adjust_plan"] ?: "", Icons.Rounded.Tune) { onAdjust(planId) }
            }
        }
        // The questions the plan being followed waits on: a lighter week, the first week's weights, sore spots.
        checks?.takeIf { current.isActive && current.kind == "strength" && !it.isEmpty }?.let {
            PlanChecksCards(it, boardTexts) { reload++ }
        }

        if (current.weekReview.isNotEmpty()) {
            ForgeCard(Modifier.fillMaxWidth()) {
                Text(stringResource(R.string.forge_plan_last_week), style = Forge.type.caption.copy(fontWeight = FontWeight.SemiBold),
                     color = Forge.colors.textSecondary)
                current.weekReview.forEach { Text(it, style = Forge.type.subhead, color = Forge.colors.text) }
            }
        }
        if (current.goalLine != null || current.ifThenLine != null) {
            ForgeCard(Modifier.fillMaxWidth()) {
                current.goalLine?.let { Text(it, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.text) }
                current.ifThenLine?.let { Text(it, style = Forge.type.subhead, color = Forge.colors.text) }
            }
        }
        // A lighter week taken on a plan without a block: the sessions are eased, and the page says so (iPhone too).
        if (current.block == null) current.lighterWeekDetail?.let { line ->
            ForgeCard(Modifier.fillMaxWidth()) { Text(line, style = Forge.type.subhead, color = Forge.colors.textSecondary) }
        }
        current.block?.let { block ->
            BlockCard(block)
            // Q46: the three ways on from a finished block, as the iPhone's block card offers them.
            if (block.isFinished && current.isActive) {
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
                    androidx.compose.material3.OutlinedButton(onClick = {
                        scope.launch { core(context) { CorePlans.restartBlock(current.id) }; reload++ }
                    }) { Text(stringResource(R.string.forge_plan_carry_on)) }
                    androidx.compose.material3.OutlinedButton(onClick = { onEdit(current) }) {
                        Text(stringResource(R.string.forge_plan_adjust))
                    }
                    androidx.compose.material3.OutlinedButton(onClick = onNewGoal) {
                        Text(stringResource(R.string.forge_plan_new_goal))
                    }
                }
            }
        }
        runs.firstOrNull { it.endedOn == null }?.let { RunCard(stringResource(R.string.forge_plan_this_block), it) }

        if (current.notes != null || current.sessionsPerWeek != null || current.cardioMinutesPerWeek != null) {
            ForgeCard(Modifier.fillMaxWidth()) {
                current.notes?.let {
                    Text(it, style = Forge.type.subhead, color = Forge.colors.textSecondary)
                }
                current.sessionsPerWeek?.let {
                    Text(pluralStringResource(R.plurals.forge_plan_target_sessions, it, it), style = Forge.type.subhead,
                         color = Forge.colors.textSecondary)
                }
                current.cardioMinutesPerWeek?.let {
                    Text(stringResource(R.string.forge_plan_target_cardio, it), style = Forge.type.subhead,
                         color = Forge.colors.textSecondary)
                }
            }
        }

        review?.takeIf { current.routines.isNotEmpty() }?.let { PlanReviewCard(it, current.routines.associate { r -> r.id to r.title }) }

        if (current.routines.isNotEmpty()) {
            Section(stringResource(R.string.forge_plan_routines), null) {
                ForgeCard(Modifier.fillMaxWidth(), radius = ForgeMetrics.groupedRadius, contentPadding = 0.dp) {
                    current.routines.forEachIndexed { index, routine ->
                        Row(Modifier.fillMaxWidth().padding(horizontal = ForgeMetrics.cardPadding,
                                                            vertical = ForgeMetrics.space3),
                            verticalAlignment = Alignment.CenterVertically) {
                            Text(routine.title, style = Forge.type.subhead, color = Forge.colors.text,
                                 modifier = Modifier.weight(1f))
                            Text(weekdayLabel(routine.weekdays), style = Forge.type.caption,
                                 color = Forge.colors.textSecondary)
                        }
                        if (index < current.routines.lastIndex) HubDivider()
                    }
                }
            }
        }

        val finished = runs.filter { it.endedOn != null }
        if (finished.isNotEmpty()) {
            Section(stringResource(R.string.forge_plan_earlier_blocks), null) {
                Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.gap)) {
                    finished.forEach { RunCard("${it.startedOn} – ${it.endedOn}", it) }
                }
            }
        }

        PanelButton(stringResource(R.string.forge_plan_edit), Icons.Rounded.Edit) { onEdit(current) }
        PanelButton(stringResource(R.string.forge_plan_duplicate), Icons.Rounded.ContentCopy) {
            val title = context.getString(R.string.forge_plan_copy_of, current.title)
            scope.launch { core(context) { CorePlans.duplicate(planId, title) }; onBack() }
        }
        TextButton(onClick = { confirmingDelete = true }, modifier = Modifier.fillMaxWidth()) {
            Text(stringResource(R.string.forge_plan_delete), color = ForgeTokens.Color.systemRed.resolve())
        }
        if (confirmingDelete) {
            ForgeCard(Modifier.fillMaxWidth()) {
                Text(stringResource(R.string.forge_plan_delete_detail), style = Forge.type.subhead,
                     color = Forge.colors.textSecondary)
                Spacer(Modifier.height(ForgeMetrics.space3))
                Row(horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
                    TextButton(onClick = { confirmingDelete = false }) {
                        Text(stringResource(R.string.forge_plan_cancel), color = Forge.colors.text)
                    }
                    TextButton(onClick = {
                        scope.launch { core(context) { CorePlans.delete(planId) }; onBack() }
                    }) {
                        Text(stringResource(R.string.forge_plan_delete),
                             color = ForgeTokens.Color.systemRed.resolve())
                    }
                }
            }
        }
    }
}

@Composable
private fun BlockCard(block: CorePlans.Block) {
    ForgeCard(Modifier.fillMaxWidth()) {
        Text(when {
                 block.isFinished -> stringResource(R.string.forge_plan_block_finished)
                 block.week != null -> stringResource(R.string.forge_plan_block_week, block.week, block.weeks)
                 else -> stringResource(R.string.forge_plan_block_weeks, block.weeks)
             },
             style = Forge.type.headline, color = Forge.colors.text)
        Spacer(Modifier.height(ForgeMetrics.space1))
        Text(when {
                 block.isFinished -> stringResource(R.string.forge_plan_block_finished_detail)
                 block.isDeload -> stringResource(R.string.forge_plan_block_deload_detail,
                                                  (block.deloadFactor * 100).toInt())
                 block.week == null -> stringResource(R.string.forge_plan_block_waiting)
                 else -> stringResource(R.string.forge_plan_block_running)
             },
             style = Forge.type.subhead, color = Forge.colors.textSecondary)
    }
}

/** A block's load in the wearer's unit, in whole numbers. */
@Composable
private fun planLoad(kg: Double): String {
    val units = com.noop.ui.UnitPrefs.system(androidx.compose.ui.platform.LocalContext.current)
    val value = java.text.NumberFormat.getIntegerInstance(java.util.Locale.getDefault())
        .format(com.noop.ui.UnitFormatter.mass(kg, units))
    return "$value ${com.noop.ui.UnitFormatter.massUnit(units)}"
}

/** A block's own figures, taken from the workout log rather than from anything stored about it. */
@Composable
private fun RunCard(title: String, run: CorePlans.BlockRun) {
    ForgeCard(Modifier.fillMaxWidth()) {
        Text(title, style = Forge.type.headline, color = Forge.colors.text)
        Spacer(Modifier.height(ForgeMetrics.space1))
        Text(run.plannedSessions?.let {
                 stringResource(R.string.forge_plan_sessions_of, run.doneSessions, it)
             } ?: pluralStringResource(R.plurals.forge_plan_sessions, run.doneSessions, run.doneSessions),
             style = Forge.type.subhead, color = Forge.colors.textSecondary)
        Text(stringResource(R.string.forge_plan_work_sets, run.workSets), style = Forge.type.subhead,
             color = Forge.colors.textSecondary)
        if (run.loadKg > 0) {
            Text(stringResource(R.string.forge_plan_load_moved, planLoad(run.loadKg)),
                 style = Forge.type.subhead, color = Forge.colors.textSecondary)
        }
        if (run.unpricedWorkSets > 0) {
            Text(stringResource(R.string.forge_plan_unpriced, run.unpricedWorkSets),
                 style = Forge.type.caption, color = Forge.colors.textTertiary)
        }
        run.deltaWorkSets?.let { delta ->
            if (delta != 0) {
                Text(if (delta > 0) stringResource(R.string.forge_plan_more_sets_than_before, delta)
                     else stringResource(R.string.forge_plan_fewer_sets_than_before, -delta),
                     style = Forge.type.caption, color = Forge.colors.textTertiary)
            }
        }
        run.strength?.let { BlockStrengthSection(it) }
    }
}

/** The strength half of a block's report (Q27), as the iPhone's `strengthSection`. */
@Composable
private fun BlockStrengthSection(s: CorePlans.BlockStrength) {
    val colors = Forge.colors
    val green = ForgeTokens.StrandPalette.forgeTrainingAccent.resolve()
    Spacer(Modifier.height(ForgeMetrics.space2))
    Box(Modifier.fillMaxWidth().height(ForgeMetrics.hairline).background(colors.divider))
    Spacer(Modifier.height(ForgeMetrics.space2))
    Row(verticalAlignment = Alignment.CenterVertically) {
        androidx.compose.material3.Icon(when (s.direction) {
                "stronger" -> androidx.compose.material.icons.Icons.Rounded.TrendingUp
                "weaker" -> androidx.compose.material.icons.Icons.Rounded.TrendingDown
                "same" -> androidx.compose.material.icons.Icons.Rounded.DragHandle
                else -> androidx.compose.material.icons.Icons.Rounded.HelpOutline
            }, contentDescription = null, tint = if (s.direction == "stronger") green else colors.textSecondary,
            modifier = Modifier.size(24.dp))
        Spacer(Modifier.width(ForgeMetrics.space2))
        Column {
            Text(s.title, style = Forge.type.caption, color = colors.textSecondary)
            Text(s.headline, style = Forge.type.subhead.copy(fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold),
                 color = colors.text)
        }
    }
    s.lifts.forEach { l ->
        Row(Modifier.fillMaxWidth().padding(top = 4.dp).semantics(mergeDescendants = true) {},
            verticalAlignment = Alignment.CenterVertically) {
            androidx.compose.material3.Icon(androidx.compose.material.icons.Icons.Rounded.FitnessCenter, null,
                tint = colors.textTertiary, modifier = Modifier.size(14.dp))
            Spacer(Modifier.width(ForgeMetrics.space2))
            Text(l.name, style = Forge.type.subhead, color = colors.text, maxLines = 1, modifier = Modifier.weight(1f))
            Text(l.text, style = Forge.type.caption, color = if (l.direction == "stronger") green else colors.textSecondary)
        }
    }
    Spacer(Modifier.height(ForgeMetrics.space2))
    Text(s.suggestion, style = Forge.type.caption, color = colors.text)
    s.protein?.let { Text(it, style = Forge.type.caption, color = colors.textSecondary, modifier = Modifier.padding(top = 4.dp)) }
}

// MARK: - What a week adds up to

/**
 * Sets a week per region, how long a session takes, and what stood out.
 *
 * Every sentence is written from the figures `PlanReview` carried, so the screen says what was compared
 * rather than a verdict nobody can check. It warns and never blocks.
 */
@Composable
internal fun PlanReviewCard(review: CorePlans.Review, routineTitles: Map<String, String>,
                            volumeRange: IntRange? = null, volumeNote: String? = null,
                            regionRanges: Map<String, IntRange> = emptyMap()) {
    Section(stringResource(R.string.forge_plan_a_week), null) {
        ForgeCard(Modifier.fillMaxWidth()) {
            review.setsByRegion.entries.filter { it.value > 0 }.sortedByDescending { it.value }
                .forEach { (region, sets) ->
                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        Text(regionName(region), style = Forge.type.subhead, color = Forge.colors.text,
                             modifier = Modifier.weight(1f))
                        Text(stringResource(R.string.forge_plan_sets, formatSets(sets)),
                             style = Forge.type.subhead, color = Forge.colors.textSecondary)
                    }
                    // As iOS's `VolumeBar`: the usual range as a green band, the week's sets as a bar.
                    (regionRanges[region] ?: volumeRange)?.let { r -> VolumeBar(sets, r) }
                }
            volumeNote?.let {
                Spacer(Modifier.height(ForgeMetrics.space2))
                Text(it, style = Forge.type.caption, color = Forge.colors.textSecondary)
            }
            val minutes = review.minutesByRoutine.values.sorted()
            if (minutes.isNotEmpty()) {
                Spacer(Modifier.height(ForgeMetrics.space2))
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text(stringResource(R.string.forge_plan_time_a_session), style = Forge.type.subhead,
                         color = Forge.colors.text, modifier = Modifier.weight(1f))
                    val low = minutes.first()
                    val high = minutes.last()
                    Text(if (low == high) stringResource(R.string.forge_plan_minutes, low)
                         else stringResource(R.string.forge_plan_minutes_range, low, high),
                         style = Forge.type.subhead, color = Forge.colors.textSecondary)
                }
            }
        }
        if (review.findings.isNotEmpty()) {
            ForgeCard(Modifier.fillMaxWidth()) {
                // At most three, biggest step first, as on the iPhone: a wall of near-identical
                // sentences is how a warning stops being read.
                review.findings.take(SHOWN_FINDINGS).forEach { finding ->
                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Top) {
                        Icon(Icons.Rounded.Info, contentDescription = null, tint = Forge.colors.textTertiary,
                             modifier = Modifier.size(16.dp))
                        Spacer(Modifier.width(ForgeMetrics.space2))
                        Text(findingSentence(finding, routineTitles), style = Forge.type.subhead,
                             color = Forge.colors.textSecondary)
                    }
                    Spacer(Modifier.height(ForgeMetrics.space2))
                }
                if (review.findings.size > SHOWN_FINDINGS) {
                    Text(stringResource(R.string.forge_plan_more_findings,
                                        review.findings.size - SHOWN_FINDINGS),
                         style = Forge.type.caption, color = Forge.colors.textTertiary)
                }
            }
        }
    }
}

@Composable
private fun findingSentence(finding: CorePlans.Finding, routineTitles: Map<String, String>): String =
    when (finding.kind) {
        "regionUntrained" ->
            stringResource(R.string.forge_plan_finding_untrained, regionName(finding.region.orEmpty()))
        "regionAboveUsual" ->
            stringResource(R.string.forge_plan_finding_above_usual, regionName(finding.region.orEmpty()),
                           (finding.weeklySets ?: 0.0).toInt(), (finding.usualWeeklySets ?: 0.0).toInt())
        "heavyDaysBackToBack" ->
            stringResource(R.string.forge_plan_finding_back_to_back,
                           dayName(finding.firstWeekday ?: 1), dayName(finding.secondWeekday ?: 1))
        "sessionLongerThanAsked" ->
            stringResource(R.string.forge_plan_finding_over_time,
                           routineTitles[finding.routineId] ?: stringResource(R.string.forge_plan_one_session),
                           finding.minutes ?: 0, finding.askedMinutes ?: 0)
        else -> ""
    }

// MARK: - Wording

@Composable
private fun kindName(kind: String): String = when (kind) {
    "conditioning" -> stringResource(R.string.forge_plan_kind_conditioning)
    "mobility" -> stringResource(R.string.forge_plan_kind_mobility)
    else -> stringResource(R.string.forge_plan_kind_strength)
}

private fun dayName(weekday: Int): String =
    DayOfWeek.of(weekday.coerceIn(1, 7)).getDisplayName(TextStyle.FULL, Locale.getDefault())

private fun weekdayLabel(weekdays: List<Int>): String =
    if (weekdays.isEmpty()) ""
    else weekdays.sorted().joinToString(" ") {
        DayOfWeek.of(it.coerceIn(1, 7)).getDisplayName(TextStyle.SHORT, Locale.getDefault())
    }

private fun formatSets(value: Double): String =
    if (value % 1.0 == 0.0) value.toInt().toString() else String.format(Locale.getDefault(), "%.1f", value)

// MARK: - Building one

// The builder is the guided way and the board in ForgePlanBoard.kt.

/** The ready-made plans. Picking one writes it resting, so the week does not change until it is followed. */
@Composable
internal fun ForgePlanTemplates(onBack: () -> Unit, onSaved: (String) -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val weightStepKg = remember(context) { TrainingStepPrefs.weightIncrementKg(context) }
    var templates by remember { mutableStateOf<List<CorePlans.Template>>(emptyList()) }
    var busy by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { templates = core(context) { CorePlans.snapshot() }?.templates.orEmpty() }
    BackHandler { onBack() }
    SettingsColumn {
        PageTitle(stringResource(R.string.forge_plan_ready_made), onBack)
        templates.forEach { template ->
            ForgeCard(Modifier.fillMaxWidth().clickable(enabled = !busy) {
                scope.launch {
                    busy = true
                    val id = core(context) { CorePlans.useTemplate(template.id, weightStepKg) }
                    busy = false
                    if (id != null) onSaved(id)
                }
            }) {
                Text(template.title, style = Forge.type.headline, color = Forge.colors.text)
                Text(template.summary, style = Forge.type.subhead, color = Forge.colors.textSecondary)
                val source = if (template.sourceName != null && template.sourceAttribution != null)
                    " · ${template.sourceName}, ${template.sourceAttribution}" else ""
                Text(pluralStringResource(R.plurals.forge_plan_days_a_week, template.daysPerWeek,
                                          template.daysPerWeek) + source,
                     style = Forge.type.caption, color = Forge.colors.textTertiary)
            }
        }
        Text(stringResource(R.string.forge_plan_template_footer), style = Forge.type.caption,
             color = Forge.colors.textTertiary)
    }
}

/** A plan's own settings. Nothing here starts a plan: that happens on its page, deliberately. */
@Composable
internal fun ForgePlanEditor(plan: CorePlans.Plan?, onClose: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var title by remember { mutableStateOf(plan?.title.orEmpty()) }
    var notes by remember { mutableStateOf(plan?.notes.orEmpty()) }
    var kind by remember { mutableStateOf(plan?.kind ?: "strength") }
    var sessions by remember { mutableStateOf(plan?.sessionsPerWeek ?: 0) }
    var cardio by remember { mutableStateOf(plan?.cardioMinutesPerWeek ?: 0) }
    var hasBlock by remember { mutableStateOf(plan?.block != null) }
    var weeks by remember { mutableStateOf(plan?.block?.weeks ?: 8) }
    var progression by remember { mutableStateOf(plan?.block?.progression ?: "none") }
    // The lifter's experience while the sets rise with the answers (iOS `RisingSetsSection`); "" while they do not.
    var rising by remember { mutableStateOf(plan?.block?.risingSets.orEmpty()) }
    BackHandler { onClose() }
    SettingsColumn {
        PageTitle(if (plan == null) stringResource(R.string.forge_plan_new)
                  else stringResource(R.string.forge_plan_edit), onClose, trailing = {
            TextButton(enabled = title.isNotBlank(), onClick = {
                scope.launch {
                    core(context) {
                        CorePlans.save(id = plan?.id, title = title.trim(), kind = kind,
                                       notes = notes.trim(), targets = true,
                                       sessionsPerWeek = sessions.takeIf { it > 0 },
                                       cardioMinutesPerWeek = cardio.takeIf { it > 0 },
                                       blockWeeks = if (hasBlock) weeks else null,
                                       blockProgression = progression, clearBlock = !hasBlock,
                                       risingSets = if (kind == "strength") rising else "")
                    }
                    onClose()
                }
            }) { Text(stringResource(R.string.forge_plan_save), color = Forge.colors.charge,
                      style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold)) }
        })
        OutlinedTextField(value = title, onValueChange = { title = it }, singleLine = true,
                          label = { Text(stringResource(R.string.forge_plan_name)) },
                          colors = OutlinedTextFieldDefaults.colors(
                              focusedContainerColor = Forge.colors.surface,
                              unfocusedContainerColor = Forge.colors.surface,
                              focusedTextColor = Forge.colors.text, unfocusedTextColor = Forge.colors.text),
                          modifier = Modifier.fillMaxWidth())
        OutlinedTextField(value = notes, onValueChange = { notes = it },
                          label = { Text(stringResource(R.string.forge_plan_notes)) },
                          colors = OutlinedTextFieldDefaults.colors(
                              focusedContainerColor = Forge.colors.surface,
                              unfocusedContainerColor = Forge.colors.surface,
                              focusedTextColor = Forge.colors.text, unfocusedTextColor = Forge.colors.text),
                          modifier = Modifier.fillMaxWidth())
        ChoiceCard(stringResource(R.string.forge_plan_kind),
                   listOf("strength" to stringResource(R.string.forge_plan_kind_strength),
                          "conditioning" to stringResource(R.string.forge_plan_kind_conditioning),
                          "mobility" to stringResource(R.string.forge_plan_kind_mobility)),
                   kind) { kind = it }
        ForgeCard(Modifier.fillMaxWidth()) {
            Text(stringResource(R.string.forge_plan_asks_of_a_week), style = Forge.type.headline,
                 color = Forge.colors.text)
            Spacer(Modifier.height(ForgeMetrics.space2))
            StepperRow(if (sessions > 0) pluralStringResource(R.plurals.forge_plan_target_sessions, sessions, sessions)
                       else stringResource(R.string.forge_plan_no_session_target),
                       sessions > 0, sessions < 14, { sessions-- }, { sessions++ })
            HubDivider()
            StepperRow(if (cardio > 0) stringResource(R.string.forge_plan_target_cardio, cardio)
                       else stringResource(R.string.forge_plan_no_cardio_target),
                       cardio > 0, cardio < 1_200, { cardio -= 15 }, { cardio += 15 })
        }
        ForgeCard(Modifier.fillMaxWidth()) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.forge_plan_run_for_weeks), style = Forge.type.subhead,
                     color = Forge.colors.text, modifier = Modifier.weight(1f))
                Switch(checked = hasBlock, onCheckedChange = { hasBlock = it })
            }
            if (hasBlock) {
                HubDivider()
                StepperRow(stringResource(R.string.forge_plan_weeks_last_lighter, weeks),
                           weeks > 2, weeks < 52, { weeks-- }, { weeks++ })
                HubDivider()
                Text(stringResource(R.string.forge_plan_over_the_block), style = Forge.type.caption,
                     color = Forge.colors.textSecondary)
                listOf("none" to stringResource(R.string.forge_plan_block_earned),
                       "weeklyLoad" to stringResource(R.string.forge_plan_block_weight_step),
                       "weeklyVolume" to stringResource(R.string.forge_plan_block_one_more_set))
                    .forEach { (value, label) -> ChoiceRow(label, progression == value) {
                        progression = value
                        // One rule at a time: a fixed set more each week would be added on top of the rising ones.
                        if (value == "weeklyVolume") rising = ""
                    } }
            }
        }
        if (hasBlock && kind == "strength") RisingSetsCard(rising) {
            rising = it
            if (it.isNotEmpty() && progression == "weeklyVolume") progression = "none"
        }
    }
}

/** Sets that rise with the answers after a session: the switch, how long the wearer has lifted, and where it is from. */
@Composable
private fun RisingSetsCard(experience: String, onPick: (String) -> Unit) {
    val levels = listOf("beginner" to "New to this", "intermediate" to "A while", "advanced" to "Years")
    ForgeCard(Modifier.fillMaxWidth()) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                ToggleRow(StudioText.t("Sets that rise when you cope"), null, experience.isNotEmpty()) { onPick(if (it) "intermediate" else "") }
            }
            ExplainerInfoButton(StudioText.t("Where this comes from"), StudioText.t(RISING_SOURCE)) {}
        }
        Text(StudioText.t(RISING_LINE), style = Forge.type.caption, color = Forge.colors.textSecondary)
        if (experience.isNotEmpty()) SettingRow(StudioText.t("How long have you been lifting?")) {
            MenuPicker(StudioText.t(levels.firstOrNull { it.first == experience }?.second ?: "A while"), levels,
                       { StudioText.t(it.second) }) { onPick(it.first) }
        }
    }
}

// MARK: - Small shared pieces

@Composable
internal fun StepperRow(label: String, canDown: Boolean, canUp: Boolean, down: () -> Unit, up: () -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 44.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(label, style = Forge.type.subhead, color = Forge.colors.text, modifier = Modifier.weight(1f))
        StepperButton("−", canDown, down)
        Spacer(Modifier.width(ForgeMetrics.space2))
        StepperButton("+", canUp, up)
    }
}

@Composable
private fun StepperButton(label: String, enabled: Boolean, onClick: () -> Unit) {
    Box(Modifier.size(36.dp)
            .background(Forge.colors.surfaceTop, CircleShape)
            .clickable(enabled = enabled, onClick = onClick),
        contentAlignment = Alignment.Center) {
        Text(label, style = Forge.type.headline,
             color = if (enabled) Forge.colors.text else Forge.colors.textTertiary)
    }
}

@Composable
private fun ChoiceCard(title: String, options: List<Pair<String, String>>, selected: String,
                       onPick: (String) -> Unit) {
    ForgeCard(Modifier.fillMaxWidth()) {
        Text(title, style = Forge.type.headline, color = Forge.colors.text)
        Spacer(Modifier.height(ForgeMetrics.space2))
        options.forEach { (value, label) -> ChoiceRow(label, value == selected) { onPick(value) } }
    }
}

@Composable
private fun ChoiceRow(label: String, selected: Boolean, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 44.dp).clickable(onClick = onClick),
        verticalAlignment = Alignment.CenterVertically) {
        Text(label, style = Forge.type.subhead,
             color = if (selected) Forge.colors.text else Forge.colors.textSecondary,
             fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
             modifier = Modifier.weight(1f))
        if (selected) {
            Icon(Icons.Rounded.CheckCircle, contentDescription = null, tint = Forge.colors.charge,
                 modifier = Modifier.size(18.dp))
        }
    }
}

/**
 * Keeps a session that has been done as a routine, so it can be done again without typing it in.
 *
 * What was performed becomes the prescription, which the core works out; this asks for a name and the
 * plan it should join. Nothing is written until the button is pressed.
 */
@Composable
internal fun KeepSessionAsRoutineCard(workoutId: String, suggestedTitle: String) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var plans by remember { mutableStateOf<List<CorePlans.Plan>>(emptyList()) }
    var planId by remember { mutableStateOf<String?>(null) }
    var title by remember { mutableStateOf(suggestedTitle) }
    var saved by remember { mutableStateOf(false) }
    var failed by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    LaunchedEffect(workoutId) {
        val snapshot = core(context) { CorePlans.snapshot() }
        plans = snapshot?.plans.orEmpty()
        if (planId == null) planId = snapshot?.activeStrength?.id ?: plans.firstOrNull()?.id
    }
    if (plans.isEmpty()) return

    ForgeCard(Modifier.fillMaxWidth()) {
        Text(stringResource(R.string.forge_keep_routine_title), style = Forge.type.headline,
             color = Forge.colors.text)
        Text(stringResource(R.string.forge_keep_routine_detail), style = Forge.type.subhead,
             color = Forge.colors.textSecondary)
        Spacer(Modifier.height(ForgeMetrics.space3))
        when {
            saved -> Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Rounded.CheckCircle, contentDescription = null, tint = Forge.colors.charge,
                     modifier = Modifier.size(18.dp))
                Spacer(Modifier.width(ForgeMetrics.space2))
                Text(stringResource(R.string.forge_keep_routine_saved), style = Forge.type.subhead,
                     color = Forge.colors.charge)
            }
            else -> {
                OutlinedTextField(value = title, onValueChange = { title = it }, singleLine = true,
                                  label = { Text(stringResource(R.string.forge_training_routine_name)) },
                                  colors = OutlinedTextFieldDefaults.colors(
                                      focusedContainerColor = Forge.colors.surface,
                                      unfocusedContainerColor = Forge.colors.surface,
                                      focusedTextColor = Forge.colors.text,
                                      unfocusedTextColor = Forge.colors.text),
                                  modifier = Modifier.fillMaxWidth())
                if (plans.size > 1) {
                    Spacer(Modifier.height(ForgeMetrics.space2))
                    plans.forEach { plan ->
                        ChoiceRow(plan.title.ifEmpty { stringResource(R.string.forge_plan_unnamed) },
                                  plan.id == planId) { planId = plan.id }
                    }
                }
                Spacer(Modifier.height(ForgeMetrics.space2))
                PanelButton(stringResource(R.string.forge_keep_routine_save), Icons.Rounded.Add) {
                    if (!busy && title.isNotBlank()) {
                        busy = true
                        scope.launch {
                            val done = core(context) {
                                CorePlans.routineFromWorkout(workoutId, title.trim(), planId)
                            }
                            busy = false
                            saved = done
                            failed = !done
                        }
                    }
                }
                if (failed) {
                    Text(stringResource(R.string.forge_keep_routine_failed), style = Forge.type.caption,
                         color = ForgeTokens.Color.systemRed.resolve())
                }
            }
        }
    }
}

/** One group's weekly sets against its range (Q22), as iOS's `VolumeBar`. */
@Composable
private fun VolumeBar(sets: Double, range: IntRange) {
    val track = Forge.colors.inset
    val band = Forge.colors.charge.copy(alpha = 0.3f)
    val bar = TrainingLane.Strength.color
    androidx.compose.foundation.Canvas(Modifier.fillMaxWidth().height(10.dp).padding(top = 2.dp)) {
        val top = maxOf(range.last * 1.25, sets)
        val w = size.width; val h = size.height
        val r = androidx.compose.ui.geometry.CornerRadius(h / 2, h / 2)
        drawRoundRect(track, cornerRadius = r)
        drawRoundRect(band, topLeft = androidx.compose.ui.geometry.Offset((w * range.first / top).toFloat(), 0f),
                      size = androidx.compose.ui.geometry.Size((w * (range.last - range.first) / top).toFloat(), h), cornerRadius = r)
        drawRoundRect(bar, topLeft = androidx.compose.ui.geometry.Offset(0f, h * 0.2f),
                      size = androidx.compose.ui.geometry.Size(maxOf(6f, (w * minOf(sets, top) / top).toFloat()), h * 0.6f),
                      cornerRadius = r)
    }
}
