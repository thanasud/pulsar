package com.noop.ui.forge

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
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.ExpandMore
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.noop.R
import com.noop.core.CoreRead
import com.noop.core.CoreTrendsPage
import java.time.LocalDate

/**
 * The Trends page's own parts, as iOS's `TrendsPageSections` draws them: the answer in one line, the three scores over
 * the range, what changed, the week's HRV, the slow values and the week's pattern. Every word and figure is the core's
 * ([CoreTrendsPage]).
 */
@Composable
internal fun TrendsPageSections(page: CoreTrendsPage.Page, dayBefore: Boolean, onDayBefore: (Boolean) -> Unit,
                                onOpen: (CoreTrendsPage.Link) -> Unit) {
    TrendsAnswer(page)
    TrendsThreadCard(page, dayBefore, onDayBefore, onOpen)
    TrendsChanges(page, onOpen)
    // The week's HRV reading of the HRV page, here as well (issue 143).
    if (page.hrvNights.isNotEmpty()) ForgeHrvWeekCard(page.hrvNights, Forge.colors.accent, onForgePage = true)
    TrendsSlow(page, onOpen)
    TrendsWeekday(page)
}

/** The scores' colours in the order the core lists them: Recovery, Strain, Sleep. */
@Composable
private fun scoreTints(): List<Color> = listOf(Forge.colors.charge, Forge.colors.effort, Forge.colors.rest)

@Composable
private fun figure(size: Int): TextStyle = Forge.type.title1.copy(fontSize = size.sp)

@Composable
private fun TrendsRowDivider() = HorizontalDivider(Modifier.padding(start = ForgeMetrics.cardPadding), color = Forge.colors.divider)

@Composable
private fun RowChevron() = Icon(Icons.Rounded.ChevronRight, null, tint = Forge.colors.textTertiary, modifier = Modifier.size(18.dp))

@Composable
private fun Caption(text: String) = Text(text, style = Forge.type.caption, color = Forge.colors.textTertiary)

@Composable
private fun TrendsAnswer(page: CoreTrendsPage.Page) {
    Column(Modifier.fillMaxWidth().padding(horizontal = ForgeMetrics.space1),
           verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
        Text(page.headline, style = Forge.type.title2, color = Forge.sceneInk.text, modifier = Modifier.semantics { heading() })
        if (page.headlineNote.isNotEmpty()) {
            Text(page.headlineNote, style = Forge.type.subhead, color = Forge.sceneInk.secondary)
        }
    }
}

/** The three scores over the range, or how far Strain and Recovery stood apart week by week. */
@Composable
private fun TrendsThreadCard(page: CoreTrendsPage.Page, dayBefore: Boolean, onDayBefore: (Boolean) -> Unit,
                             onOpen: (CoreTrendsPage.Link) -> Unit) {
    var showsBalance by rememberSaveable { mutableStateOf(false) }
    // Another range has other points; an index of the old one would name the wrong day.
    var point by remember(page) { mutableStateOf<Int?>(null) }
    var week by remember(page) { mutableStateOf<Int?>(null) }
    ForgeCard(Modifier.fillMaxWidth()) {
        Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space4)) {
            ForgeSegmented(listOf(page.words.overTime, page.words.balance), if (showsBalance) 1 else 0, Modifier.fillMaxWidth()) {
                showsBalance = it == 1
            }
            if (!showsBalance) OverTime(page, point, { point = it }, dayBefore, onDayBefore, onOpen)
            else Balance(page, week) { week = it }
        }
    }
}

@Composable
private fun OverTime(page: CoreTrendsPage.Page, selected: Int?, onSelect: (Int?) -> Unit, dayBefore: Boolean,
                     onDayBefore: (Boolean) -> Unit, onOpen: (CoreTrendsPage.Link) -> Unit) {
    val colors = Forge.colors
    val tints = scoreTints()
    Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space1)) {
        // One line of fixed place: what is drawn, or the point under the finger with what happened on it.
        if (selected != null && selected in page.points.indices) {
            val shown = page.points[selected]
            val happened = page.markers.filter { selected in it.index..it.endIndex }.map { it.label }
            Readout(shown.`when`, (listOf(shown.read) + happened).joinToString(" · "))
        } else Readout(page.range, page.averaging)
        TrendsThreadChart(page, tints, selected, onSelect)
    }
    page.importDay?.let { day -> runCatching { LocalDate.parse(day) }.getOrNull() }?.let { ForgeImportedHistoryEndNote(it) }
    page.scaleNote?.let { Caption(it) }
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
        page.averages.forEachIndexed { i, average ->
            Column(Modifier.weight(1f).heightIn(min = ForgeMetrics.minHitTarget)
                       .clickable(role = Role.Button) { onOpen(average.link) }.semantics(mergeDescendants = true) {},
                   verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.size(8.dp).background(tints[i], CircleShape))
                    Spacer(Modifier.width(6.dp))
                    Text(average.name, style = Forge.type.caption, color = colors.textSecondary, maxLines = 1,
                         overflow = TextOverflow.Ellipsis)
                }
                Text(average.value, style = figure(26), color = colors.text, maxLines = 1)
                average.change?.let { change ->
                    val said = page.words.changed.getOrNull(i) ?: change
                    Text(change, style = Forge.type.captionNumber, color = colors.textSecondary, maxLines = 1,
                         modifier = Modifier.semantics { contentDescription = said })
                }
                Caption(average.basis)
            }
        }
    }
    HorizontalDivider(color = colors.divider)
    Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
        Text(page.nextMorning, style = Forge.type.subhead, color = colors.text)
        page.nextMorningBasis?.let { Caption(it) }
        if (page.offersDayBefore) {
            Row(Modifier.fillMaxWidth().heightIn(min = ForgeMetrics.minHitTarget)
                    .toggleable(dayBefore, role = Role.Switch, onValueChange = onDayBefore),
                verticalAlignment = Alignment.CenterVertically) {
                Text(page.words.dayBefore, style = Forge.type.subhead, color = colors.text, modifier = Modifier.weight(1f))
                Spacer(Modifier.width(ForgeMetrics.space3))
                Switch(checked = dayBefore, onCheckedChange = null, colors = forgeSwitchColors())
            }
        }
    }
}

@Composable
private fun Balance(page: CoreTrendsPage.Page, selected: Int?, onSelect: (Int?) -> Unit) {
    val colors = Forge.colors
    if (page.balance.isEmpty()) {
        Text(page.words.balanceWaits, style = Forge.type.subhead, color = colors.textSecondary)
        return
    }
    Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
        Readout(selected?.let { page.balance.getOrNull(it) }?.read ?: page.words.weeks, null)
        TrendsBalanceChart(page, selected, onSelect)
    }
    Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
        page.zones.forEach { zone ->
            Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.size(8.dp).background(balanceTint(zone.zone), CircleShape))
                Spacer(Modifier.width(ForgeMetrics.space2))
                Text(zone.label, style = Forge.type.subhead, color = colors.text, modifier = Modifier.weight(1f))
                Text(zone.count.toString(), style = Forge.type.subhead, color = colors.text)
            }
        }
    }
    Caption(page.balanceNote)
}

/** What the chart shows, or what the finger rests on. TalkBack hears it from the chart itself. */
@Composable
private fun Readout(first: String, second: String?) {
    Column(Modifier.clearAndSetSemantics {}, verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Text(first, style = Forge.type.overline, color = Forge.colors.textSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
        Text(second ?: " ", style = Forge.type.captionNumber, color = Forge.colors.text, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

/** What left the wearer's usual range, then every measure before and now, folded away. */
@Composable
private fun TrendsChanges(page: CoreTrendsPage.Page, onOpen: (CoreTrendsPage.Link) -> Unit) {
    val colors = Forge.colors
    var showsAll by rememberSaveable { mutableStateOf(false) }
    Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
        SectionHeader(page.words.whatChanged)
        ForgeCard(Modifier.fillMaxWidth(), contentPadding = 0.dp) {
            page.noChange?.let {
                Text(it, style = Forge.type.subhead, color = colors.textSecondary, modifier = Modifier.padding(ForgeMetrics.cardPadding))
            }
            page.changes.forEachIndexed { i, change ->
                if (i > 0) TrendsRowDivider()
                MeasureRow(change.title, change.now, null, change.sentence, change.history, change.reference, change.spoken) { onOpen(change.link) }
            }
            if (page.measures.isEmpty()) return@ForgeCard
            TrendsRowDivider()
            Row(Modifier.fillMaxWidth().clickable(role = Role.Button) { showsAll = !showsAll }
                    .semantics { stateDescription = if (showsAll) page.words.expanded else page.words.collapsed }
                    .heightIn(min = ForgeMetrics.minHitTarget).padding(horizontal = ForgeMetrics.cardPadding, vertical = ForgeMetrics.space3),
                verticalAlignment = Alignment.CenterVertically) {
                Text(page.words.allMeasures, style = Forge.type.subhead, color = colors.text, modifier = Modifier.weight(1f))
                Icon(Icons.Rounded.ExpandMore, null, tint = colors.textTertiary, modifier = Modifier.size(20.dp).rotate(if (showsAll) 180f else 0f))
            }
            if (showsAll) page.measures.forEach { measure ->
                TrendsRowDivider()
                Row(Modifier.fillMaxWidth().clickable(role = Role.Button) { onOpen(measure.link) }.semantics(mergeDescendants = true) {}
                        .padding(horizontal = ForgeMetrics.cardPadding, vertical = ForgeMetrics.space3),
                    verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(measure.title, style = Forge.type.subhead, color = colors.text)
                        Caption(measure.basis)
                    }
                    Spacer(Modifier.width(ForgeMetrics.space2))
                    Text(listOfNotNull(measure.before, measure.now).joinToString(" → "), style = Forge.type.captionNumber,
                         color = colors.text, textAlign = TextAlign.End)
                    Spacer(Modifier.width(ForgeMetrics.space2))
                    RowChevron()
                }
            }
        }
    }
}

/** The values that move by the month, over the last twelve whatever range is chosen. */
@Composable
private fun TrendsSlow(page: CoreTrendsPage.Page, onOpen: (CoreTrendsPage.Link) -> Unit) {
    if (page.slow.isEmpty()) return
    Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
        SectionHeader(page.words.longTerm)
        ForgeCard(Modifier.fillMaxWidth(), contentPadding = 0.dp) {
            page.slow.forEachIndexed { i, slow ->
                if (i > 0) TrendsRowDivider()
                MeasureRow(slow.title, slow.value, slow.`when`, slow.sentence, slow.months, null, slow.spoken) { onOpen(slow.link) }
            }
        }
    }
}

/** One measure: its name, its figure, the sentence about it and its small line. Read aloud as one sentence. */
@Composable
private fun MeasureRow(title: String, value: String, note: String?, sentence: String, line: List<Double?>, reference: Double?,
                       spoken: String, onClick: () -> Unit) {
    val colors = Forge.colors
    Row(Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = onClick).clearAndSetSemantics { contentDescription = spoken }
            .padding(ForgeMetrics.cardPadding), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, style = Forge.type.subhead, color = colors.textSecondary)
            Text(value, style = figure(22), color = colors.text)
            if (note != null) Caption(note)
            Text(sentence, style = Forge.type.caption, color = colors.textSecondary)
        }
        Spacer(Modifier.width(ForgeMetrics.space3))
        TrendsRowLine(line, reference, Modifier.width(84.dp).height(40.dp))
        Spacer(Modifier.width(ForgeMetrics.space2))
        RowChevron()
    }
}

/** The mean of each weekday for one score, the highest and the lowest day in its colour. */
@Composable
private fun TrendsWeekday(page: CoreTrendsPage.Page) {
    val colors = Forge.colors
    var chosen by rememberSaveable { mutableIntStateOf(0) }
    val week = page.weekdays.getOrNull(chosen) ?: return
    val tint = scoreTints()[chosen]
    Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
        SectionHeader(page.words.patterns)
        ForgeCard(Modifier.fillMaxWidth()) {
            Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space4)) {
                ForgeSegmented(page.weekdays.map { it.name }, chosen, Modifier.fillMaxWidth()) { chosen = it }
                Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(page.words.byWeekday, style = Forge.type.caption, color = colors.textSecondary)
                    Text(week.sentence, style = Forge.type.headline, color = colors.text)
                }
                val description = listOf(page.words.byWeekday, week.name, week.spoken).joinToString(". ")
                Row(Modifier.fillMaxWidth().clearAndSetSemantics { contentDescription = description },
                    horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space2), verticalAlignment = Alignment.Bottom) {
                    week.days.forEach { day ->
                        val ink = if (day.marked) colors.text else colors.textTertiary
                        Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally,
                               verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space1)) {
                            Text(day.text, style = Forge.type.captionNumber, color = ink, maxLines = 1)
                            day.value?.let { value ->
                                Box(Modifier.fillMaxWidth().height((WEEKDAY_BAR * (value.coerceIn(0.0, 100.0) / 100)).coerceAtLeast(2.0).dp)
                                        .background(if (day.marked) tint else tint.copy(alpha = 0.35f),
                                                    RoundedCornerShape(3.dp)))
                            }
                            Text(day.label, style = Forge.type.caption, color = ink, maxLines = 1)
                        }
                    }
                }
            }
        }
    }
}

/** The height of a weekday bar at 100. */
private const val WEEKDAY_BAR = 64.0

/**
 * A measure's own page for a catalogue key, as iOS's `TabRoute.metricSourced` opens it: the page Android has for the
 * measure, the weight page for the weight, otherwise Explore on it. Trends and Today's "What changed" both open it.
 */
@Composable
internal fun ForgeMeasurePage(link: CoreTrendsPage.Link?, viewModel: com.noop.ui.AppViewModel, title: String = "", onDismiss: () -> Unit) {
    if (link == null) return
    val metric = when (link.key) {
        "recovery" -> CoreRead.Metric.Charge
        "strain" -> CoreRead.Metric.Effort
        "rest", "sleep_performance" -> CoreRead.Metric.Rest
        "hrv" -> CoreRead.Metric.Hrv
        "rhr" -> CoreRead.Metric.RestingHr
        "sleep_total_min" -> CoreRead.Metric.SleepMinutes
        "resp_rate" -> CoreRead.Metric.RespRate
        "steps" -> CoreRead.Metric.Steps
        else -> null
    }
    when {
        metric != null -> ForgeMetricDetail(metric, viewModel, onDismiss)
        link.key == "weight" -> ForgeOverlayPage(onDismiss) {
            ForgeSceneBackdrop(ForgeBackdrop.Sky) { ForgeWeightPage(onBack = onDismiss) }
        }
        link.key == "vo2max" || link.key == "vo2max_est" -> ForgeOverlayPage(onDismiss) {
            ForgeSceneBackdrop(ForgeBackdrop.Sky) {
                Hosted(null, onBack = onDismiss) { com.noop.ui.VitalDetailScreen(viewModel, "vo2max_est") }
            }
        }
        else -> {
            // Set before Explore is composed, which takes it once.
            remember(link) {
                com.noop.ui.ExploreLaunch.pendingKey = link.key
                com.noop.ui.ExploreLaunch.pendingTitle = title
                link
            }
            ForgeOverlayPage(onDismiss) {
                ForgeSceneBackdrop(ForgeBackdrop.Sky) {
                    Hosted(stringResource(R.string.nav_explore), onBack = onDismiss) { com.noop.ui.TrendsExploreScreen(viewModel) }
                }
            }
        }
    }
}
