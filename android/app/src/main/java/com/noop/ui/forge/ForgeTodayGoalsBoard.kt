package com.noop.ui.forge

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Accessibility
import androidx.compose.material.icons.rounded.Air
import androidx.compose.material.icons.rounded.ArrowDownward
import androidx.compose.material.icons.rounded.ArrowUpward
import androidx.compose.material.icons.rounded.Balance
import androidx.compose.material.icons.rounded.BatteryFull
import androidx.compose.material.icons.rounded.Bed
import androidx.compose.material.icons.rounded.Bedtime
import androidx.compose.material.icons.rounded.DirectionsRun
import androidx.compose.material.icons.rounded.DirectionsWalk
import androidx.compose.material.icons.rounded.EventAvailable
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.Layers
import androidx.compose.material.icons.rounded.LocalFireDepartment
import androidx.compose.material.icons.rounded.MenuBook
import androidx.compose.material.icons.rounded.MonitorHeart
import androidx.compose.material.icons.rounded.NightsStay
import androidx.compose.material.icons.rounded.Percent
import androidx.compose.material.icons.rounded.Route
import androidx.compose.material.icons.rounded.Speed
import androidx.compose.material.icons.rounded.Straighten
import androidx.compose.material.icons.rounded.Tag
import androidx.compose.material.icons.rounded.Block
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.CircleNotifications
import androidx.compose.material.icons.rounded.RadioButtonUnchecked
import androidx.compose.material.icons.rounded.Schedule
import androidx.compose.material.icons.rounded.Shield
import androidx.compose.material.icons.rounded.TrackChanges
import androidx.compose.material.icons.rounded.TrendingDown
import androidx.compose.material.icons.rounded.TrendingUp
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.noop.R
import com.noop.core.CoreGoals
import com.noop.core.StudioText
import com.noop.ui.forge.studio.studioSymbol
import java.time.LocalDate
import java.time.format.TextStyle
import java.util.Locale

/**
 * Today's goals card, as iOS's `GoalsTodaySection(forge: true)` (review 2026-12-23): up to three goals, each in its own
 * shape over the full width with both ends named, then today's daily goals as one row of chips, and the week with a new
 * badge as one quiet line at the foot. A weight on its way from 210 to 190 kg is not a share of a circle, so no goal is
 * drawn as a ring. What a goal draws and says is the core's `GoalTodayShape`, the same as on the iPhone.
 */
@Composable
internal fun ForgeBoardGoalsCard(output: CoreGoals.Output, onOpen: () -> Unit, onToggle: (CoreGoals.Action) -> Unit,
                                 onOpenGoal: ((String) -> Unit)?, onMissedAnswered: () -> Unit) {
    val spot = output.spotlight
    val colors = Forge.colors
    @Composable fun hairline() = Box(Modifier.fillMaxWidth().height(ForgeMetrics.hairline).background(colors.divider))
    ForgeCard(Modifier.fillMaxWidth()) {
        Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
            Box(Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = onOpen)) {
                ForgeTileHeader(stringResource(R.string.forge_goals_more_title), Icons.Rounded.TrackChanges, colors.accent)
            }
            spot.rows.forEachIndexed { i, row ->
                if (i > 0) hairline()
                if (row.kind == "period") {
                    output.period.firstOrNull { it.id == row.id }?.let { g ->
                        val tint = if (g.metric == "workouts") ForgeTokens.StrandPalette.forgeTrainingAccent.resolve()
                                   else goalMetricColor(g.metric)
                        val fill = when (g.state) {
                            "noData" -> colors.textTertiary
                            "outOfReach", "protected" -> tint.copy(alpha = 0.55f)
                            else -> tint
                        }
                        GoalShapeRow(goalMetricIcon(g.metric), tint, fill, g.shape?.title ?: goalShortName(g), stateWord(g.state),
                                     periodStateIcon(g.state), stateColor(g.state), g.shape,
                                     if (row.reason == "reachedToday") StudioText.t("Reached today") else goalRemainingLine(g)) {
                            onOpenGoal?.invoke("detail:${g.id}") ?: onOpen()
                        }
                    }
                } else {
                    output.longTerm.firstOrNull { it.id == row.id }?.let { g ->
                        // Today nudges, it does not scold: a long-term goal at risk reads in amber here, as on iOS.
                        val tone = g.statusTone?.let { if (it == "critical") "warning" else it }
                            ?: when (g.health) { "onTrack" -> "positive"; "building", "paused" -> "neutral"; else -> "warning" }
                        val tint = kindColor(g.kind)
                        GoalShapeRow(goalSymbol(g.icon), tint, tint, g.title, g.statusText ?: goalHealthWord(g.health),
                                     toneIcon(tone), toneColor(tone), g.shape,
                                     g.shape?.caption ?: g.nextAction.takeIf { g.statusText == null && it.isNotEmpty() }) {
                            onOpenGoal?.invoke("lt:${g.id}") ?: onOpen()
                        }
                    }
                }
            }
            if (output.today.isNotEmpty()) {
                if (spot.rows.isNotEmpty()) hairline()
                DailyGoals(output, onOpen, onToggle)
            }
            // Daily goals NOOP could not see done, asked the next day (§17j), at most three on Today.
            if (output.missed.isNotEmpty()) {
                ForgeMissedGoalsBlock(output.missed, limit = 3, onAll = onOpen, onAnswered = onMissedAnswered)
            }
            val foot = buildList {
                if (spot.weekTotal > 0) add(stringResource(R.string.forge_goals_week_on_course, spot.weekOnCourse, spot.weekTotal))
                if (spot.monthTotal > 0) {
                    val month = LocalDate.now().month.getDisplayName(TextStyle.FULL_STANDALONE, Locale.getDefault())
                    add(stringResource(R.string.forge_goals_month_on_course, month, spot.monthOnCourse, spot.monthTotal))
                }
                output.motivation?.unseen?.firstOrNull()?.let { add(StudioText.t("New badge: %@", it.title)) }
            }
            if (foot.isNotEmpty()) {
                Text(foot.joinToString(" · "), style = Forge.type.caption, color = colors.textSecondary,
                     modifier = Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = onOpen).padding(vertical = 6.dp))
            }
        }
    }
}

/** One goal: symbol, name and state, the figure with what is left, and the goal's picture (iOS `ForgeGoalShapeRow`). */
@Composable
private fun GoalShapeRow(icon: ImageVector, tint: Color, fill: Color, title: String, state: String, stateIcon: ImageVector,
                         stateTint: Color, shape: CoreGoals.Shape?, caption: String?, onClick: () -> Unit) {
    val colors = Forge.colors
    @Composable fun name(modifier: Modifier) = Row(modifier, verticalAlignment = Alignment.CenterVertically) {
        Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(18.dp))
        Spacer(Modifier.width(ForgeMetrics.space2))
        Text(title, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = colors.text, maxLines = 2,
             overflow = TextOverflow.Ellipsis)
    }
    @Composable fun word() = Row(verticalAlignment = Alignment.CenterVertically) {
        Icon(stateIcon, contentDescription = null, tint = stateTint, modifier = Modifier.size(14.dp))
        Spacer(Modifier.width(4.dp))
        Text(state, style = Forge.type.caption, color = colors.textSecondary)
    }
    Column(Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = onClick)
               .padding(vertical = 2.dp), verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
        if (LocalDensity.current.fontScale >= LARGE_TEXT) {
            name(Modifier.fillMaxWidth())
            word()
        } else {
            Row(verticalAlignment = Alignment.CenterVertically) {
                name(Modifier.weight(1f))
                Spacer(Modifier.width(ForgeMetrics.space2))
                word()
            }
        }
        val figure = shape?.figure
        if (figure != null || caption != null) {
            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                if (figure != null) Text(figure, style = Forge.type.title2.copy(fontSize = 22.sp, fontWeight = FontWeight.Medium),
                                         color = colors.text)
                if (caption != null) Text(caption, style = Forge.type.caption, color = colors.textSecondary)
            }
        }
        if (shape != null) GoalPicture(shape, fill)
    }
}

/** From here on a row's parts stand under each other instead of side by side. */
private const val LARGE_TEXT = 1.5f

/** A goal's own shape with the words at its ends (iOS `ForgeGoalPicture`). The row says the same in words. */
@Composable
private fun GoalPicture(shape: CoreGoals.Shape, tint: Color) {
    val colors = Forge.colors
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Box(Modifier.fillMaxWidth().clearAndSetSemantics {}) {
            when (shape.kind) {
                "way" -> Way(shape, tint)
                "days" -> Days(shape, tint)
                "weeks" -> Weeks(shape, tint)
                "columns" -> Columns(shape, tint)
                "band" -> Band(shape, tint)
                else -> Track(shape, tint)
            }
        }
        if (shape.start != null || shape.end != null) {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
                Text(shape.start.orEmpty(), style = Forge.type.caption, color = colors.textSecondary, modifier = Modifier.weight(1f))
                Text(shape.end.orEmpty(), style = Forge.type.caption, color = colors.textSecondary, textAlign = TextAlign.End,
                     modifier = Modifier.weight(1f))
            }
        }
    }
}

@Composable
private fun quiet(): Color = Forge.colors.textTertiary.copy(alpha = 0.3f)

@Composable
private fun Track(shape: CoreGoals.Shape, tint: Color) {
    val quiet = quiet()
    Canvas(Modifier.fillMaxWidth().height(8.dp)) {
        val pieces = (shape.segments ?: 1).coerceAtLeast(1)
        val gap = 3.dp.toPx()
        val width = (size.width - gap * (pieces - 1)) / pieces
        val done = (shape.fraction ?: 0.0) * pieces
        for (i in 0 until pieces) {
            val x = i * (width + gap)
            val corner = CornerRadius(size.height / 2)
            drawRoundRect(quiet, Offset(x, 0f), Size(width, size.height), corner)
            val share = (done - i).coerceIn(0.0, 1.0).toFloat()
            if (share > 0f) {
                val outline = Path().apply { addRoundRect(RoundRect(x, 0f, x + width, size.height, corner)) }
                clipPath(outline) { drawRect(tint, Offset(x, 0f), Size(width * share, size.height)) }
            }
        }
    }
}

@Composable
private fun Way(shape: CoreGoals.Shape, tint: Color) {
    val quiet = quiet()
    val colors = Forge.colors
    Canvas(Modifier.fillMaxWidth().height(16.dp)) {
        val mid = size.height / 2
        val left = 7.dp.toPx()
        val right = size.width - left
        fun at(share: Double) = left + (right - left) * share.coerceIn(0.0, 1.0).toFloat()
        val line = 4.dp.toPx()
        drawLine(quiet, Offset(left, mid), Offset(right, mid), line, StrokeCap.Round)
        val here = at(shape.fraction ?: 0.0)
        if (shape.fraction != null) drawLine(tint, Offset(left, mid), Offset(here, mid), line, StrokeCap.Round)
        shape.marks.filter { at(it) > here }.forEach { drawCircle(colors.textTertiary, 2.dp.toPx(), Offset(at(it), mid)) }
        drawCircle(colors.surface, 5.dp.toPx(), Offset(right, mid))
        drawCircle(colors.textSecondary, 5.dp.toPx(), Offset(right, mid), style = Stroke(1.5.dp.toPx()))
        if (shape.fraction != null) drawCircle(tint, 6.dp.toPx(), Offset(here, mid))
    }
}

@Composable
private fun Days(shape: CoreGoals.Shape, tint: Color) {
    val colors = Forge.colors
    Row(Modifier.fillMaxWidth()) {
        shape.states.forEachIndexed { i, state ->
            Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally,
                   verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Canvas(Modifier.size(14.dp)) {
                    val r = size.minDimension / 2
                    when (state) {
                        "met", "todayMet" -> drawCircle(tint)
                        "today" -> drawCircle(colors.text, r - 0.75.dp.toPx(), style = Stroke(1.5.dp.toPx()))
                        "missed" -> drawCircle(colors.textTertiary, r - 0.75.dp.toPx(), style = Stroke(1.5.dp.toPx()))
                        "rest" -> drawLine(colors.textTertiary, Offset(r - 4.dp.toPx(), r), Offset(r + 4.dp.toPx(), r),
                                           2.dp.toPx(), StrokeCap.Round)
                        else -> drawCircle(colors.textTertiary.copy(alpha = 0.7f), r - 0.5.dp.toPx(),
                                           style = Stroke(1.dp.toPx(), pathEffect = dash(2f)))
                    }
                }
                shape.labels.getOrNull(i)?.let { Text(it, style = Forge.type.caption, color = colors.textSecondary, maxLines = 1) }
            }
        }
    }
}

private fun DrawScope.dash(length: Float): PathEffect =
    PathEffect.dashPathEffect(floatArrayOf(length.dp.toPx(), length.dp.toPx()))

@Composable
private fun Weeks(shape: CoreGoals.Shape, tint: Color) {
    val quiet = quiet()
    val open = Forge.colors.textTertiary.copy(alpha = 0.7f)
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        shape.states.forEach { state ->
            Canvas(Modifier.weight(1f).height(8.dp)) {
                val corner = CornerRadius(size.height / 2)
                when (state) {
                    "achieved" -> drawRoundRect(tint, cornerRadius = corner)
                    "almost" -> drawRoundRect(tint.copy(alpha = tint.alpha * 0.45f), cornerRadius = corner)
                    "missed" -> drawRoundRect(quiet, cornerRadius = corner)
                    else -> drawRoundRect(open, Offset(0.5.dp.toPx(), 0.5.dp.toPx()),
                                          Size(size.width - 1.dp.toPx(), size.height - 1.dp.toPx()), corner,
                                          Stroke(1.dp.toPx(), pathEffect = dash(2f)))
                }
            }
        }
    }
}

@Composable
private fun Columns(shape: CoreGoals.Shape, tint: Color) {
    val quiet = quiet()
    val colors = Forge.colors
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Canvas(Modifier.fillMaxWidth().height(36.dp)) {
            val count = shape.columns.size.coerceAtLeast(1)
            val gap = (if (count > 14) 2.dp else 4.dp).toPx()
            // A handful of runs reads as columns, not as blocks across the card.
            val room = (size.width - gap * (count - 1)) / count
            val width = if (shape.labels.isEmpty()) minOf(24.dp.toPx(), room) else room
            shape.columns.forEachIndexed { i, share ->
                val height = share?.let { maxOf(3.dp.toPx(), size.height * it.toFloat()) } ?: 2.dp.toPx()
                val color = if (share == null) quiet else if (shape.met.getOrElse(i) { false }) tint else tint.copy(alpha = tint.alpha * 0.4f)
                drawRoundRect(color, Offset(i * (room + gap) + (room - width) / 2, size.height - height), Size(width, height),
                              CornerRadius(minOf(3.dp.toPx(), width / 2)))
            }
            shape.line?.let {
                val y = size.height * (1 - it.toFloat())
                drawLine(colors.textSecondary, Offset(0f, y), Offset(size.width, y), 1.dp.toPx(), pathEffect = dash(3f))
            }
        }
        if (shape.labels.isNotEmpty()) Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            shape.labels.forEach {
                Text(it, style = Forge.type.caption, color = colors.textSecondary, maxLines = 1, textAlign = TextAlign.Center,
                     modifier = Modifier.weight(1f))
            }
        }
    }
}

@Composable
private fun Band(shape: CoreGoals.Shape, tint: Color) {
    val quiet = quiet()
    Canvas(Modifier.fillMaxWidth().height(16.dp)) {
        val mid = size.height / 2
        val edge = 6.dp.toPx()
        fun at(share: Double) = edge + (size.width - 2 * edge) * share.coerceIn(0.0, 1.0).toFloat()
        drawRoundRect(quiet, Offset(0f, mid - 2.dp.toPx()), Size(size.width, 4.dp.toPx()), CornerRadius(2.dp.toPx()))
        val low = shape.bandLow
        val high = shape.bandHigh
        if (low != null && high != null) {
            drawRoundRect(tint.copy(alpha = 0.35f), Offset(at(low), mid - 4.dp.toPx()), Size(at(high) - at(low), 8.dp.toPx()),
                          CornerRadius(4.dp.toPx()))
        }
        shape.latest?.let { drawCircle(tint, 6.dp.toPx(), Offset(at(it), mid)) }
    }
}

/** Today's daily goals: how many are done in words, the goals as one wrapping row of chips (iOS `TodayDailyGoalsBlock`). */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun DailyGoals(output: CoreGoals.Output, onOpen: () -> Unit, onToggle: (CoreGoals.Action) -> Unit) {
    val spot = output.spotlight
    val colors = Forge.colors
    Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
        Row(Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = onOpen).padding(vertical = 4.dp),
            verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(R.string.forge_goals_today), style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold),
                 color = colors.text)
            Spacer(Modifier.width(ForgeMetrics.space2))
            Text(stringResource(R.string.forge_goals_done_count, spot.dailyDone, spot.dailyTotal), style = Forge.type.caption,
                 color = colors.textSecondary)
        }
        val order = spot.rings + spot.checks
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            output.today.sortedBy { order.indexOf(it.id).let { i -> if (i < 0) Int.MAX_VALUE else i } }.forEach { action ->
                DailyChip(action) { onToggle(action) }
            }
        }
    }
}

/** A daily goal as a chip; one ticked by hand toggles with a tap, on a target as tall as a finger needs. */
@Composable
private fun DailyChip(action: CoreGoals.Action, onToggle: () -> Unit) {
    val colors = Forge.colors
    val manual = action.kind == "manual" || action.kind == "journal"
    val done = action.isCompleted
    // What the chip shows is short ("7,328 / 10,000"), so it is spoken with the goal's name and whether it is done.
    val spoken = listOfNotNull(action.title, action.chip.takeIf { it.isNotEmpty() && it != action.title },
                               if (done) StudioText.t("Done") else null).joinToString(", ")
    Box(Modifier.heightIn(min = if (manual) ForgeMetrics.minHitTarget else 36.dp)
            .then(if (manual) Modifier.clickable(role = Role.Checkbox, onClick = onToggle) else Modifier)
            .semantics { contentDescription = spoken }, contentAlignment = Alignment.CenterStart) {
        Row(Modifier.clearAndSetSemantics {}.clip(RoundedCornerShape(14.dp)).background(colors.inset)
                .padding(horizontal = 10.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(if (done) Icons.Rounded.CheckCircle else dailyIcon(action.kind), contentDescription = null,
                 tint = if (done) colors.charge else colors.textSecondary, modifier = Modifier.size(16.dp))
            Spacer(Modifier.width(6.dp))
            Text(action.chip.ifEmpty { action.title }, maxLines = 2, overflow = TextOverflow.Ellipsis, color = colors.text,
                 style = Forge.type.caption.copy(fontWeight = if (done) FontWeight.SemiBold else FontWeight.Normal))
        }
    }
}

/** An open daily goal's symbol; one ticked by hand shows the empty circle it is ticked in. */
private fun dailyIcon(kind: String): ImageVector = when (kind) {
    "steps" -> Icons.Rounded.DirectionsWalk
    "workout" -> Icons.Rounded.DirectionsRun
    "sleep" -> Icons.Rounded.Bedtime
    "activeCalories" -> Icons.Rounded.LocalFireDepartment
    else -> Icons.Rounded.RadioButtonUnchecked
}

private fun periodStateIcon(state: String): ImageVector = when (state) {
    "achieved" -> Icons.Rounded.CheckCircle
    "ahead", "onTrack" -> Icons.Rounded.TrendingUp
    "close", "starting", "noData" -> Icons.Rounded.Schedule
    "behind" -> Icons.Rounded.TrendingDown
    "outOfReach" -> Icons.Rounded.Block
    else -> Icons.Rounded.Shield
}

private fun toneIcon(tone: String): ImageVector = when (tone) {
    "positive" -> Icons.Rounded.TrendingUp
    "warning", "critical" -> Icons.Rounded.CircleNotifications
    "accent" -> Icons.Rounded.Shield
    else -> Icons.Rounded.Schedule
}

/** The colour of a long-term goal's kind, as iOS's icon table names it (`coach.goal.<kind>`). */
@Composable
private fun kindColor(kind: String): Color = when (kind) {
    "run" -> ForgeTokens.Color.systemGreen
    "strength", "recovery" -> ForgeTokens.Color.systemRed
    "sleep" -> ForgeTokens.Color.systemIndigo
    "consistency" -> ForgeTokens.Color.systemOrange
    "weight" -> ForgeTokens.Color.systemTeal
    "stress" -> ForgeTokens.Color.systemYellow
    "custom" -> ForgeTokens.Color.systemPurple
    else -> ForgeTokens.Color.systemBlue
}.resolve()

/** A long-term goal's symbol by the name the iPhone uses. */
private fun goalSymbol(name: String): ImageVector = when (name) {
    "point.topleft.down.to.point.bottomright.curvepath" -> Icons.Rounded.Route
    "number" -> Icons.Rounded.Tag
    "speedometer" -> Icons.Rounded.Speed
    "calendar.badge.checkmark" -> Icons.Rounded.EventAvailable
    "square.3.layers.3d" -> Icons.Rounded.Layers
    "lungs.fill" -> Icons.Rounded.Air
    "bed.double.circle" -> Icons.Rounded.Bed
    "waveform.path.ecg" -> Icons.Rounded.MonitorHeart
    "heart.circle", "heart.circle.fill" -> Icons.Rounded.Favorite
    "shoeprints.fill", "figure.walk.motion" -> Icons.Rounded.DirectionsWalk
    "arrow.down.circle" -> Icons.Rounded.ArrowDownward
    "arrow.up.circle" -> Icons.Rounded.ArrowUpward
    "equal.circle" -> Icons.Rounded.Balance
    "percent" -> Icons.Rounded.Percent
    "ruler" -> Icons.Rounded.Straighten
    "moon.stars.fill" -> Icons.Rounded.NightsStay
    "battery.75" -> Icons.Rounded.BatteryFull
    "book.closed" -> Icons.Rounded.MenuBook
    "figure.arms.open" -> Icons.Rounded.Accessibility
    "" -> Icons.Rounded.TrackChanges
    else -> studioSymbol(name)
}
