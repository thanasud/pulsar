package com.noop.ui.forge

import androidx.compose.ui.semantics.heading
import androidx.compose.material.icons.rounded.ShowChart
import androidx.compose.foundation.layout.offset
import androidx.compose.material.icons.rounded.AutoFixHigh
import androidx.compose.material.icons.rounded.LocalFireDepartment
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.horizontalScroll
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
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.CalendarMonth
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.DirectionsRun
import androidx.compose.material.icons.rounded.EventNote
import androidx.compose.material.icons.rounded.ListAlt
import androidx.compose.material.icons.rounded.FitnessCenter
import androidx.compose.material.icons.rounded.Flag
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.BarChart
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.MoreHoriz
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.setValue
import androidx.compose.runtime.getValue
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.noop.R
import com.noop.core.CoreTraining
import com.noop.data.WorkoutRow

/*
 * Fork (DX23876), Forge parity 2026-11: the Training tab's cards in the new design, rebuilt from iOS's
 * `ForgeTrainingView`: today's planned routine with its Start, "Your week" over the week's training goals, the
 * routines as a sideways row of cards, the recent activities as one grouped list with Effort on the right, the
 * grouped analysis rows under Key metrics and the Tools group.
 */

/**
 * A sport's colour, as iOS's `AppleInspiredColors.role(forSport:)` picks it in the new design: walks mint, runs green,
 * rides yellow, water sports cyan, strength teal, combat and intervals pink, mind and body purple, ball games indigo,
 * snow and climbing teal, anything else grey.
 */
@Composable
internal fun forgeSportTint(sport: String): Color {
    val s = sport.lowercase()
    fun has(vararg t: String) = t.any { s.contains(it) }
    val c = ForgeTokens.Color
    return when {
        has("walk", "hik", "stroll", "rucking") -> c.systemMint
        has("run", "jog", "sprint") -> c.systemGreen
        has("cycl", "bike", "biking", "spin") -> c.systemYellow
        has("swim", "row", "paddl", "kayak", "canoe", "surf", "water", "sail", "dive", "diving") -> c.systemCyan
        has("strength", "weight", "lift", "bodybuild", "functional", "crossfit", "powerlift", "calisthen") -> c.systemTeal
        has("hiit", "interval", "box", "kick", "martial", "muay", "judo", "jiu", "karate", "wrestl", "mma") -> c.systemPink
        has("yoga", "pilates", "stretch", "barre", "ballet", "danc", "mobility", "meditat", "tai chi") -> c.systemPurple
        has("ball", "tennis", "padel", "squash", "golf", "hockey", "cricket", "rugby", "lacrosse", "badminton",
            "racquet", "pickle", "volley", "soccer", "football") -> c.systemIndigo
        has("ski", "snowboard", "skat", "climb", "boulder") -> c.systemTeal
        else -> c.systemGray
    }.resolve()
}

/** A light capsule chip, as iOS's `ForgeChip`: prominent ones read in the accent colour. */
@Composable
internal fun ForgeCapsuleChip(title: String, icon: ImageVector? = null, prominent: Boolean = false, onClick: () -> Unit) {
    val colors = Forge.colors
    val ink = if (prominent) colors.accent else colors.text
    Row(Modifier.heightIn(min = 36.dp).background(colors.inset, CircleShape)
            .clickable(role = Role.Button, onClick = onClick).padding(horizontal = 14.dp),
        verticalAlignment = Alignment.CenterVertically) {
        if (icon != null) {
            Icon(icon, contentDescription = null, tint = ink, modifier = Modifier.size(16.dp))
            Spacer(Modifier.width(6.dp))
        }
        Text(title, style = Forge.type.subhead.copy(fontWeight = FontWeight.Medium), color = ink, maxLines = 1)
    }
}

/** A section head with a link on the right, as iOS's `sectionHeader(_:link:route:)`. */
@Composable
internal fun TrainingSectionHead(title: String, link: String?, onLink: () -> Unit = {}) {
    Row(Modifier.fillMaxWidth().padding(horizontal = ForgeMetrics.space1).padding(top = ForgeMetrics.space3),
        verticalAlignment = Alignment.Bottom) {
        Text(title, style = Forge.type.title2, color = Forge.sceneInk.text, modifier = Modifier.weight(1f))
        if (link != null) Text(link, style = Forge.type.subhead, color = Forge.colors.effort,
                               modifier = Modifier.clickable(role = Role.Button, onClick = onLink).padding(vertical = 4.dp))
    }
}

/**
 * The strength plan as one card, as iOS's `ForgeStrengthPlanCard`: "Today" over the routine due today (the plan's name
 * without one), its size and the plan's progress, a chevron to the plan and one menu for what changes today's session.
 * Starting lives in the tab's one big button (owner 2026-12-05: two start buttons on one screen).
 */
@Composable
internal fun TrainingPlannedToday(routine: CoreTraining.Routine?, plan: com.noop.core.CorePlans.Plan?,
                                  onOpenPlan: (() -> Unit)? = null, onAsk: ((String) -> Unit)? = null,
                                  onSkip: ((String?) -> Unit)? = null) {
    val colors = Forge.colors
    val tint = ForgeTokens.StrandPalette.forgeTrainingAccent.resolve()
    val context = androidx.compose.ui.platform.LocalContext.current
    var texts by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf<Map<String, String>>(emptyMap()) }
    var menu by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf(false) }
    var skipMenu by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf(false) }
    if (onSkip != null) androidx.compose.runtime.LaunchedEffect(Unit) { texts = core(context) { com.noop.core.CorePlans.boardTexts() } }
    val progress: String? = plan?.let { pl ->
        val block = pl.block
        when {
            block?.isFinished == true -> stringResource(R.string.forge_plan_block_finished)
            block?.week != null && block.weeks > 0 -> stringResource(R.string.forge_plan_block_week, block.week, block.weeks)
            else -> pl.days.count { it.value.isNotEmpty() }.let { pluralStringResource(R.plurals.forge_tr_training_days_week, it, it) }
        }
    }
    val caption = routine?.let { r ->
        val exercises = pluralStringResource(R.plurals.forge_nx_exercises, r.exerciseIds.size, r.exerciseIds.size)
        progress?.let { "$exercises · $it" } ?: exercises
    } ?: progress
    val shorter = stringResource(R.string.forge_tr_coach_shorter_prompt)
    val other = stringResource(R.string.forge_tr_coach_other_prompt)
    ForgeCard(Modifier.fillMaxWidth()) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Row(Modifier.weight(1f).clickable(enabled = plan != null && onOpenPlan != null, role = Role.Button) { onOpenPlan?.invoke() },
                verticalAlignment = Alignment.CenterVertically) {
                if (routine != null && routine.muscles.values.any { it > 0 }) {
                    MiniMusclePreview(routine.muscles, height = 52.dp)
                } else if (plan != null) {
                    ForgePagePhoto(R.drawable.strength_plan_photo, modifier = Modifier.width(56.dp), height = 44.dp)
                } else {
                    ForgeCategoryMark(Icons.Rounded.FitnessCenter, colors.effort, 44.dp)
                }
                Spacer(Modifier.width(ForgeMetrics.space3))
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(if (routine != null) stringResource(R.string.forge_tr_card_today) else stringResource(R.string.forge_tr_strength_plan),
                         style = Forge.type.footnote.copy(fontWeight = FontWeight.SemiBold), color = tint)
                    Text(routine?.title ?: plan?.title?.ifEmpty { null } ?: stringResource(R.string.forge_tr_strength_plan),
                         style = Forge.type.headline, color = colors.text)
                    caption?.let { Text(it, style = Forge.type.caption, color = colors.textSecondary) }
                }
                if (plan != null) Icon(Icons.Rounded.ChevronRight, contentDescription = null, tint = colors.textTertiary,
                                       modifier = Modifier.size(18.dp))
            }
            if (routine != null && (onAsk != null || onSkip != null)) {
                Spacer(Modifier.width(ForgeMetrics.space2))
                Box {
                    Box(Modifier.size(44.dp).clip(CircleShape).background(tint.copy(alpha = 0.12f))
                            .clickable(role = Role.Button) { menu = true },
                        contentAlignment = Alignment.Center) {
                        Icon(Icons.Rounded.MoreHoriz, contentDescription = texts["not_today"], tint = tint)
                    }
                    androidx.compose.material3.DropdownMenu(menu, { menu = false }) {
                        if (onAsk != null) {
                            androidx.compose.material3.DropdownMenuItem(text = { Text(stringResource(R.string.forge_tr_coach_shorter)) },
                                                                         onClick = { menu = false; onAsk(shorter) })
                            androidx.compose.material3.DropdownMenuItem(text = { Text(stringResource(R.string.forge_tr_coach_other)) },
                                                                         onClick = { menu = false; onAsk(other) })
                        }
                        if (onSkip != null) androidx.compose.material3.DropdownMenuItem(text = { Text(texts["not_today"] ?: "") },
                                                                                          onClick = { menu = false; skipMenu = true })
                    }
                    if (onSkip != null) androidx.compose.material3.DropdownMenu(skipMenu, { skipMenu = false }) {
                        listOf("noTime", "tired", "pain", "notFeelingIt", "ill", "travel").forEach { reason ->
                            androidx.compose.material3.DropdownMenuItem(text = { Text(texts["skip.$reason"] ?: reason) },
                                                                         onClick = { skipMenu = false; onSkip(reason) })
                        }
                        androidx.compose.material3.DropdownMenuItem(text = { Text(texts["no_reason"] ?: "") },
                                                                     onClick = { skipMenu = false; onSkip(null) })
                    }
                }
            }
        }
    }
}

/** The sessions of the last 30 days, grouped by training week with each week's total, as iOS's `history`, Effort on
 *  the right. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun TrainingRecentList(workouts: List<WorkoutRow>, viewModel: com.noop.ui.AppViewModel,
                                onEdit: (WorkoutRow, Boolean) -> Unit, onOpen: (WorkoutRow) -> Unit) {
    val colors = Forge.colors
    val now = System.currentTimeMillis() / 1000
    val rows = workouts.filter { it.startTs in (now - 30 * 86_400)..now }.sortedByDescending { it.startTs }
    if (rows.isEmpty()) {
        Text(stringResource(R.string.forge_tr_recent_empty), style = Forge.type.body, color = colors.textSecondary,
             modifier = Modifier.padding(horizontal = ForgeMetrics.space1))
        return
    }
    val effortFormat = rememberEffortFormat()
    val titles = rememberSessionTitles(rows)
    val zone = java.time.ZoneId.systemDefault()
    val locale = java.util.Locale.getDefault()
    val dayFormat = java.time.format.DateTimeFormatter.ofPattern(android.text.format.DateFormat.getBestDateTimePattern(locale, "EEEdMMM"), locale)
    val clock = rememberClockFormatter()
    val distanceSystem = com.noop.ui.UnitPrefs.distanceSystem(androidx.compose.ui.platform.LocalContext.current)
    val context = androidx.compose.ui.platform.LocalContext.current
    val firstDay = if (com.noop.ui.NoopPrefs.of(context).getString("training.weekStartsOn", null) == "sunday")
        java.time.DayOfWeek.SUNDAY else java.time.DayOfWeek.MONDAY
    val weekStartOf = { day: java.time.LocalDate -> day.with(java.time.temporal.TemporalAdjusters.previousOrSame(firstDay)) }
    val thisWeek = weekStartOf(java.time.LocalDate.now(zone))
    val shortDay = java.time.format.DateTimeFormatter.ofPattern(android.text.format.DateFormat.getBestDateTimePattern(locale, "dMMM"), locale)
    rows.groupBy { weekStartOf(java.time.Instant.ofEpochSecond(it.startTs).atZone(zone).toLocalDate()) }
        .toSortedMap(compareByDescending<java.time.LocalDate> { it })
        .forEach { (start, week) ->
    val total = week.sumOf { it.durationS ?: (it.endTs - it.startTs).coerceAtLeast(0).toDouble() } / 60
    Row(Modifier.fillMaxWidth().padding(horizontal = 6.dp).padding(top = ForgeMetrics.space2)
            .semantics(mergeDescendants = true) { heading() }, verticalAlignment = Alignment.Bottom) {
        val name = when (start) {
            thisWeek -> com.noop.core.StudioText.t("This week")
            thisWeek.minusWeeks(1) -> com.noop.core.StudioText.t("Last week")
            else -> start.format(shortDay) + " – " + start.plusDays(6).format(shortDay)
        }
        Text(name, style = Forge.type.overline, color = colors.textSecondary, modifier = Modifier.weight(1f))
        Text((if (week.size == 1) com.noop.core.StudioText.t("1 workout")
              else com.noop.core.StudioText.t("%lld workouts", week.size)) + " · " +
                 com.noop.core.StudioText.t("%lld min", Math.round(total).toInt()),
             style = Forge.type.caption, color = colors.textTertiary)
    }
    ForgeCard(Modifier.fillMaxWidth(), contentPadding = 0.dp) {
        week.forEachIndexed { i, row ->
            if (i > 0) Box(Modifier.padding(start = 64.dp).fillMaxWidth().height(ForgeMetrics.hairline).background(colors.divider))
            val start = java.time.Instant.ofEpochSecond(row.startTs).atZone(zone)
            val minutes = ((row.durationS ?: (row.endTs - row.startTs).coerceAtLeast(0).toDouble()) / 60).toInt()
            var menu by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf(false) }
            Box {
            // Holding a row opens nothing, as iOS: holding is for arranging pages (package 9), the button is the menu.
            Row(Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = { onOpen(row) })
                    .padding(start = 14.dp, end = 4.dp, top = 12.dp, bottom = 12.dp)
                    .semantics(mergeDescendants = true) { }, verticalAlignment = Alignment.CenterVertically) {
                val tint = forgeSportTint(row.sport)
                Box(Modifier.size(28.dp), contentAlignment = Alignment.Center) { // the list rows' one mark (iOS, review 2026-11-28)
                    Icon(com.noop.ui.sportIcon(row.sport), contentDescription = null, tint = tint, modifier = Modifier.size(22.dp))
                }
                Spacer(Modifier.width(ForgeMetrics.space3))
                Column(Modifier.weight(1f)) {
                    // Two lines each, as iOS, so a long name or a distance is not cut (design critique 2026-11-28).
                    Text(sessionName(row, titles), style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold),
                         color = colors.text, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    val distance = row.distanceM?.takeIf { it > 0 }?.let { " · " + com.noop.ui.UnitFormatter.distanceFromMeters(it, distanceSystem) }.orEmpty()
                    Text(stringResource(R.string.forge_lw_when, start.format(dayFormat), start.format(clock),
                                        stringResource(R.string.forge_tw_min, minutes)) + distance,
                         style = Forge.type.caption, color = colors.textSecondary, maxLines = 2, overflow = TextOverflow.Ellipsis)
                }
                row.strain?.let { e ->
                    Spacer(Modifier.width(ForgeMetrics.space2))
                    Column(horizontalAlignment = Alignment.End) {
                        Text(effortFormat(e), style = Forge.type.headline, color = colors.text)
                        Text(stringResource(R.string.forge_effort), style = Forge.type.caption, color = colors.textSecondary)
                    }
                }
                // Visible, as in the classic list (owner, 2026-11-21): the redesign had no way to delete from here.
                // The menu hangs from the button, as iOS's; a long press on the row opens the same one there.
                Box {
                    ForgeWorkoutMoreButton { menu = true }
                    ForgeWorkoutMenu(viewModel, row, expanded = menu, onDismiss = { menu = false }, onEdit = onEdit)
                }
            }
            }
        }
    }
        }
}

/** One row of a grouped list: a coloured icon tile, title and subtitle, the chevron, as iOS's `ForgeRow`. */
@Composable
internal fun TrainingGroupRow(icon: ImageVector, tint: Color, title: String, subtitle: String, divider: Boolean, onClick: () -> Unit) {
    val colors = Forge.colors
    if (divider) Box(Modifier.padding(start = MenuRowLabelInset).fillMaxWidth().height(ForgeMetrics.hairline).background(colors.divider))
    // The symbol on its tile, as every menu row (ForgeMenuIcon, the menu-colour rule of 2026-12-18).
    HealthLinkRow(icon, tint, title, subtitle, onClick)
}

/** The analysis tiles, two by two with iOS's captions (`ForgeTrainingView.analysis`). Goals, which Android offers from
 *  here as well, keeps its row below them. */
@Composable
internal fun TrainingAnalysisGroup(onLoad: () -> Unit, onFitness: () -> Unit, onStrength: () -> Unit, onCardio: () -> Unit,
                                   onGoals: () -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.gap)) {
        Row(horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.gap)) {
            AnalysisTile(Icons.Rounded.BarChart, ForgeTokens.Color.systemRed.resolve(), stringResource(R.string.forge_w_training_load),
                         com.noop.core.StudioText.t("How much you train"), Modifier.weight(1f), onLoad)
            AnalysisTile(Icons.Rounded.ShowChart, Forge.colors.charge, com.noop.core.StudioText.t("Fitness & progress"),
                         com.noop.core.StudioText.t("What your training builds"), Modifier.weight(1f), onFitness)
        }
        Row(horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.gap)) {
            AnalysisTile(Icons.Rounded.FitnessCenter, ForgeTokens.Color.systemOrange.resolve(), stringResource(R.string.forge_th_strength),
                         com.noop.core.StudioText.t("Sets, volume and records"), Modifier.weight(1f), onStrength)
            AnalysisTile(Icons.Rounded.DirectionsRun, ForgeTokens.Color.systemGreen.resolve(), stringResource(R.string.forge_tl_cardio),
                         com.noop.core.StudioText.t("Pace, distance and endurance"), Modifier.weight(1f), onCardio)
        }
        ForgeCard(Modifier.fillMaxWidth(), contentPadding = 0.dp) {
            TrainingGroupRow(Icons.Rounded.Flag, ForgeTokens.Color.systemBlue.resolve(), stringResource(R.string.forge_tr_goals),
                             stringResource(R.string.forge_tr_goals_sub), false, onGoals)
        }
    }
}

@Composable
private fun AnalysisTile(icon: androidx.compose.ui.graphics.vector.ImageVector, tint: androidx.compose.ui.graphics.Color,
                         title: String, caption: String, modifier: Modifier, onClick: () -> Unit) {
    val colors = Forge.colors
    ForgeCard(modifier.clickable(role = Role.Button, onClick = onClick).semantics(mergeDescendants = true) { }) {
        Column(Modifier.fillMaxWidth().heightIn(min = 136.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(34.dp))
            Spacer(Modifier.height(ForgeMetrics.space3))
            Text(title, style = Forge.type.headline, color = colors.text, maxLines = 2, overflow = TextOverflow.Ellipsis)
            Text(caption, style = Forge.type.caption, color = colors.textSecondary, minLines = 2, maxLines = 2,
                 overflow = TextOverflow.Ellipsis)
        }
    }
}
