package com.noop.ui.forge

import androidx.compose.ui.semantics.clearAndSetSemantics
import com.noop.core.ChartFigure
import com.noop.core.StudioText
import androidx.compose.ui.draw.clip
import androidx.compose.material.icons.rounded.EventAvailable
import androidx.compose.material.icons.rounded.EventRepeat
import androidx.compose.material3.HorizontalDivider
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.systemBars
import androidx.compose.foundation.layout.asPaddingValues
import kotlin.math.abs
import androidx.compose.foundation.layout.heightIn
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.graphics.vector.ImageVector
import android.text.format.DateFormat
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ChevronLeft
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material.icons.rounded.IosShare
import com.noop.analytics.WeeklyDigestEngine
import com.noop.analytics.WeeklyMetric
import com.noop.analytics.WeeklyMetricSummary
import com.noop.ui.UnitPrefs
import com.noop.ui.effortDisplayFactor
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.horizontalScroll
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.unit.sp
import androidx.compose.ui.geometry.Size
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.ui.unit.Dp
import com.noop.R
import com.noop.core.CoreForgeDisplay
import com.noop.core.CoreRead
import com.noop.core.CoreTrendWindow
import com.noop.core.CoreTrendsPage
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.roundToInt

/** The points of the [days] ending with [today], the window a trend card draws. Whether it moved is the core's. */
private fun lastDays(points: List<CoreRead.Point>, days: Int, today: LocalDate): List<CoreRead.Point> {
    val start = today.minusDays(days - 1L).toString()
    return points.filter { it.day >= start && it.day <= today.toString() }
}

/** A share of change (0.2) as the whole percent a card prints (20). */
private fun wholePercent(share: Double?): Int? = share?.let { (it * 100).roundToInt() }

private const val SHORT_DATE_SKELETON = "dMMM"

private val windows = listOf(7 to R.string.forge_days_7, 30 to R.string.forge_days_30, 90 to R.string.forge_days_90)

/** The Trends ranges as iOS offers them (`TrendsView.Range`): trailing days, null for all history. */
private enum class TrendRange(val days: Int?, val labelRes: Int, val nameRes: Int) {
    Week(7, R.string.forge_tr_w, R.string.forge_tr_week),
    Month(30, R.string.forge_tr_m, R.string.forge_tr_month),
    Quarter(90, R.string.forge_tr_3m, R.string.forge_tr_3months),
    Half(180, R.string.forge_tr_6m, R.string.forge_tr_6months),
    Year(365, R.string.forge_tr_1y, R.string.forge_tr_year),
    // Offered only where the history reaches past a year (`TrendLongView.offersTwoYears`).
    TwoYears(730, R.string.forge_lv_2y_short, R.string.forge_lv_last_2_years),
    All(null, R.string.forge_tr_all, R.string.forge_tr_all_lower),
}

/**
 * The Trends page, which answers one question: how am I developing? (Rebuilt 2026-12-23, as iOS's `ForgeTrendsView`.)
 * One range for the whole page, then the answer in words, the three scores over that range with what happened in it,
 * what changed beyond the usual, this week's HRV, the slow values over a year and the week's pattern
 * ([TrendsPageSections], read and worded by the core in one pass, [CoreTrendsPage]). Under them the calendar, the weeks
 * one by one back to the first day held, and the way to the training history and the year letter.
 */
@Composable
fun ForgeTrendsScreen(padding: PaddingValues, width: ForgeWidth, viewModel: com.noop.ui.AppViewModel,
                      onBack: (() -> Unit)? = null) {
    val context = LocalContext.current
    var rangeName by rememberSaveable { mutableStateOf(TrendRange.Quarter.name) }
    val range = TrendRange.valueOf(rangeName)
    // Strain drawn one day later, so it stands above the Recovery it came before.
    var dayBefore by rememberSaveable { mutableStateOf(false) }
    var weekOffset by rememberSaveable { mutableIntStateOf(0) }
    // The day picked with "Jump to date", shown as its own card in "Week by week"; null for none.
    var jumpDay by rememberSaveable { mutableStateOf<String?>(null) }
    // The year letter asked for from "More" (iOS `openYearLetter`): its message id while open, and the note when the
    // year holds too few days.
    var yearLetterId by rememberSaveable { mutableStateOf<String?>(null) }
    var yearLetterMissing by remember { mutableStateOf(false) }
    var history by remember { mutableStateOf(false) }
    var reportOpen by remember { mutableStateOf(false) }
    // A past day's score page, from the day card or the Charge calendar.
    var scoreDay by remember { mutableStateOf<ForgeScoreDayTarget?>(null) }
    // The measure whose own page is open over Trends, and the name its row wears.
    var measure by remember { mutableStateOf<CoreTrendsPage.Link?>(null) }
    val revision by com.noop.core.CoreShadow.dataRevision.collectAsState()
    val today = LocalDate.now()
    val firstWeekday = if (WeekStartPrefs.sundayFirst(context)) 1 else 2
    // The page and the series open on what was last read in this process (`ForgeTabCache`), so Trends opened again
    // draws its cards at once and reads again behind them. A new range keeps the page on screen until its own is in.
    val question = CoreTrendsPage.Question(
        span = range.days, today = today.toString(), dayBefore = dayBefore, firstWeekday = firstWeekday,
        imperial = UnitPrefs.system(context) == com.noop.ui.UnitSystem.IMPERIAL,
        fahrenheit = UnitPrefs.temperature(context) == com.noop.ui.TemperatureUnit.FAHRENHEIT,
        effortScale = UnitPrefs.effortScale(context).raw)
    val pageKey = "trends.page.$question.${Locale.getDefault().toLanguageTag()}"
    var page by remember { mutableStateOf(ForgeTabCache.get<CoreTrendsPage.Page>(pageKey)) }
    LaunchedEffect(pageKey, revision) {
        ForgeTabCache.get<CoreTrendsPage.Page>(pageKey)?.let { page = it }
        withContext(Dispatchers.IO) { CoreRead.open(context); CoreTrendsPage.read(question) }?.let {
            page = ForgeTabCache.put(pageKey, it)
        }
    }
    val seriesKey = "trends.series.$today"
    var series by remember { mutableStateOf(ForgeTabCache.get<Map<CoreRead.Metric, List<CoreRead.Point>>>(seriesKey)) }
    LaunchedEffect(seriesKey, revision) {
        series = ForgeTabCache.put(seriesKey, withContext(Dispatchers.IO) {
            CoreRead.open(context)
            // The words the parts below ask for while drawing, so none of them waits for the core on the main thread.
            TRENDS_WORDS.forEach { StudioText.t(it) }
            listOf(CoreRead.Metric.Charge, CoreRead.Metric.Effort, CoreRead.Metric.Rest, CoreRead.Metric.Hrv,
                   CoreRead.Metric.RestingHr, CoreRead.Metric.SleepMinutes)
                .associateWith { CoreRead.series(it, "2000-01-01", today.toString()) }
        })
    }
    val all = series
    val hasHistory = all != null && all.values.any { it.isNotEmpty() }
    val digest = if (all != null && hasHistory) rememberWeekDigest(all, today, weekOffset) else null
    val share: @Composable () -> Unit = {
        if (digest != null) TrendsShareMenu(canShareWeek = !digest.isEmpty,
                                            onShareWeek = { shareWeekRecap(context, digest, weekOffset) }, onReport = { reportOpen = true })
    }
    Column(
        Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(padding)
            .padding(horizontal = ForgeMetrics.screenPadding),
        verticalArrangement = Arrangement.spacedBy(ForgeMetrics.sectionGap),
    ) {
        Column(Modifier.padding(top = ForgeMetrics.space4)) {
            // Opened as a page (from Health) it heads itself with a back arrow, as every page does; as a tab, plainly.
            if (onBack != null) PageTitle(stringResource(R.string.nav_trends), onBack, trailing = share)
            else Row(verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.nav_trends), style = Forge.type.title1, color = Forge.sceneInk.text, modifier = Modifier.weight(1f))
                share()
            }
            Text(if (range == TrendRange.TwoYears) stringResource(R.string.forge_lv_last_2_years)
                 else range.days?.let { pluralStringResource(R.plurals.forge_tr_last_days, it, it) } ?: stringResource(R.string.forge_tr_all_history),
                 style = Forge.type.subhead, color = Forge.sceneInk.secondary)
        }
        // The series are kept from the first read on, so none yet means they are being read.
        if (all == null) { ForgePageLoading(cards = 3); return@Column }
        if (digest == null) {
            Text(stringResource(R.string.forge_not_enough_days), style = Forge.type.body, color = Forge.sceneInk.secondary)
            return@Column
        }
        val earliestDay = remember(all) { all.values.mapNotNull { pts -> pts.minOfOrNull { it.day } }.minOrNull() }
        // Two years only where the history reaches past one (the core's `trends.window.jump`).
        val twoYears by produceState(false, earliestDay) {
            value = withContext(Dispatchers.IO) { CoreTrendWindow.jump(null, today.toString(), earliestDay, firstWeekday).twoYears }
        }
        RangeBar(range, twoYears) { rangeName = it.name }
        val shown = page
        if (shown == null) ForgePageLoading(cards = 3)
        else TrendsPageSections(shown, dayBefore, { dayBefore = it }) { measure = it }
        // `TrendsView.yearStrip`: at least a year of Charge, all of it on ALL.
        YearCalendarCard(all[CoreRead.Metric.Charge].orEmpty(), range, today) { day ->
            scoreDay = ForgeScoreDayTarget(com.noop.core.CoreScoreDay.Kind.Charge, day)
        }
        // iOS `weekSection`: the weeks one by one, under everything the range decides.
        WeekReview(all, digest, today, weekOffset, onStep = { weekOffset = it; jumpDay = null }, jumpDay = jumpDay,
                   onJump = { day ->
                       jumpDay = day
                       if (day == null) weekOffset = 0
                   }, onJumpOffset = { weekOffset = it }, onOpen = { scoreDay = it })
        // iOS `moreSection`: the long training history and the year letter, as two rows.
        Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
            SectionHeader(StudioText.t("More"))
            ForgeCard(Modifier.fillMaxWidth(), contentPadding = 0.dp) {
                TrendsMoreRow(Icons.Rounded.EventRepeat, Forge.colors.effort, StudioText.t("Training history"),
                              StudioText.t("Strength, cardio and session load over months and years")) { history = true }
                HorizontalDivider(Modifier.padding(start = MenuRowLabelInset), color = Forge.colors.divider)
                // The year letter on demand (iOS `openYearLetter`): built by the core, kept in the inbox as read, opened.
                val scope = androidx.compose.runtime.rememberCoroutineScope()
                TrendsMoreRow(Icons.Rounded.EventAvailable, Forge.colors.accent, stringResource(R.string.forge_lv_your_year),
                              stringResource(R.string.forge_lv_your_year_sub)) {
                    scope.launch {
                        val id = withContext(Dispatchers.IO) { openYearLetter(context) }
                        if (id != null) yearLetterId = id else yearLetterMissing = true
                    }
                }
            }
        }
        Spacer(Modifier.height(ForgeMetrics.space2))
    }
    if (history) {
        ForgeOverlayPage(onDismiss = { history = false }) {
            ForgeSceneBackdrop(ForgeBackdrop.Sky) { ForgeTrainingHistoryPage(onClose = { history = false }) }
        }
    }
    ForgeScoreDayOverlay(scoreDay, viewModel) { scoreDay = null }
    if (reportOpen) {
        ForgeOverlayPage(onDismiss = { reportOpen = false }) {
            ForgeSceneBackdrop(ForgeBackdrop.Sky) {
                Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())
                           .padding(WindowInsets.systemBars.asPaddingValues())
                           .padding(horizontal = ForgeMetrics.screenPadding),
                       verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
                    PageTitle(StudioText.t("Export trends report"), onBack = { reportOpen = false })
                    ForgeExportReportCard(viewModel)
                }
            }
        }
    }
    ForgeMeasurePage(measure, viewModel, title = page?.title(measure).orEmpty()) { measure = null }
    yearLetterId?.let { id ->
        com.noop.ui.CoachLetterDialog(com.noop.ui.UpdateStore.from(context), id, onTalk = null,
                                      onDismiss = { yearLetterId = null })
    }
    if (yearLetterMissing) {
        androidx.compose.material3.AlertDialog(
            onDismissRequest = { yearLetterMissing = false },
            confirmButton = {
                androidx.compose.material3.TextButton(onClick = { yearLetterMissing = false }) {
                    Text(stringResource(R.string.forge_library_ok))
                }
            },
            title = { Text(stringResource(R.string.forge_lv_not_enough_title)) },
            text = { Text(pluralStringResource(R.plurals.forge_lv_not_enough_body, YEAR_SO_FAR_MINIMUM_DAYS, YEAR_SO_FAR_MINIMUM_DAYS)) },
        )
    }
}

/** The name a measure's row wears, for a page that opens on its key alone. */
private fun CoreTrendsPage.Page.title(link: CoreTrendsPage.Link?): String? =
    measures.firstOrNull { it.link == link }?.title ?: changes.firstOrNull { it.link == link }?.title

/** The catalogue texts this page asks for while drawing. */
private val TRENDS_WORDS = listOf(
    "Week", "Month", "3 mo.", "6 mo.", "Year", "All", "Share", "Export trends report", "More", "Training history",
    "Strength, cardio and session load over months and years", "Week by week", "By day", "HRV", "Resting heart rate",
    "From here calculated by Forge", "Your usual range", "7-day average",
)

/** The page's two exports in one place (iOS `shareMenu`): the week shown under "Week by week", and the report. */
@Composable
private fun TrendsShareMenu(canShareWeek: Boolean, onShareWeek: () -> Unit, onReport: () -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        IconButton(onClick = { open = true }) { Icon(Icons.Rounded.IosShare, StudioText.t("Share"), tint = Forge.colors.accent) }
        androidx.compose.material3.DropdownMenu(open, { open = false }) {
            androidx.compose.material3.DropdownMenuItem({ Text(stringResource(R.string.forge_tr_share_recap)) }, enabled = canShareWeek,
                                                        onClick = { open = false; onShareWeek() })
            androidx.compose.material3.DropdownMenuItem({ Text(StudioText.t("Export trends report")) }, onClick = { open = false; onReport() })
        }
    }
}

/** One row of the "More" card: a tinted symbol, a title, a line under it and a chevron (iOS `ForgeRow`). */
@Composable
private fun TrendsMoreRow(icon: ImageVector, tint: Color, title: String, subtitle: String, onClick: () -> Unit) {
    val colors = Forge.colors
    Row(Modifier.fillMaxWidth().clickable(onClick = onClick).padding(horizontal = 16.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically) {
        ForgeMenuIcon(icon, tint, MenuTileSize)
        Spacer(Modifier.width(ForgeMetrics.space3))
        Column(Modifier.weight(1f)) {
            Text(title, style = Forge.type.body, color = colors.text)
            Text(subtitle, style = Forge.type.footnote, color = colors.textSecondary)
        }
        Icon(Icons.Rounded.ChevronRight, null, tint = colors.textTertiary, modifier = Modifier.size(18.dp))
    }
}

/** The week [offset] weeks from this one, from the stored days; kept until the days, the week or the Strain scale change. */
@Composable
private fun rememberWeekDigest(all: Map<CoreRead.Metric, List<CoreRead.Point>>, today: LocalDate, offset: Int): com.noop.analytics.WeeklyDigest {
    val factor = effortDisplayFactor(UnitPrefs.effortScale(LocalContext.current))
    val anchor = today.plusWeeks(offset.toLong()).toString()
    // The whole history goes through it, so it runs for another week or other figures and not for every redraw.
    return remember(all, anchor, factor) {
        fun map(m: CoreRead.Metric) = all[m].orEmpty().associate { it.day to it.value }
        WeeklyDigestEngine.build(mapOf(
            WeeklyMetric.CHARGE to map(CoreRead.Metric.Charge), WeeklyMetric.EFFORT to map(CoreRead.Metric.Effort),
            WeeklyMetric.REST to map(CoreRead.Metric.Rest), WeeklyMetric.RHR to map(CoreRead.Metric.RestingHr),
            WeeklyMetric.HRV to map(CoreRead.Metric.Hrv)), anchor, factor)
    }
}

private fun weekTitle(context: android.content.Context, offset: Int): String = when (offset) {
    0 -> context.getString(R.string.forge_tr_this_week)
    -1 -> context.getString(R.string.forge_tr_last_week)
    else -> context.getString(R.string.forge_tr_weeks_ago, -offset)
}

/** "Share recap": iOS shares the shown week as an image; Android hands the same recap to the share sheet as text. */
private fun shareWeekRecap(context: android.content.Context, digest: com.noop.analytics.WeeklyDigest, offset: Int) {
    val text = buildString {
        appendLine("NOOP · ${weekTitle(context, offset)} (${weekRange(digest.weekStart, digest.weekEnd)})")
        listOf(R.string.forge_charge to WeeklyMetric.CHARGE, R.string.forge_effort to WeeklyMetric.EFFORT,
               R.string.forge_rest to WeeklyMetric.REST).forEach { (label, metric) ->
            digest.summary(metric)?.thisWeek?.takeIf { it.n > 0 }?.let { appendLine("${context.getString(label)}: ${it.mean.roundToInt()}") }
        }
    }.trim()
    val send = android.content.Intent(android.content.Intent.ACTION_SEND).setType("text/plain").putExtra(android.content.Intent.EXTRA_TEXT, text)
    context.startActivity(android.content.Intent.createChooser(send, context.getString(R.string.forge_tr_share_recap)))
}

/** The weeks one by one (`TrendsView.weeklyDigestNav`): the stepper, the rings and the week day by day. */
@Composable
private fun WeekReview(all: Map<CoreRead.Metric, List<CoreRead.Point>>, digest: com.noop.analytics.WeeklyDigest, today: LocalDate,
                       offset: Int, onStep: (Int) -> Unit, jumpDay: String?, onJump: (String?) -> Unit, onJumpOffset: (Int) -> Unit,
                       onOpen: (ForgeScoreDayTarget) -> Unit) {
    val context = LocalContext.current
    val colors = Forge.colors
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    val earliest = remember(all, today) {
        all.values.flatten().minOfOrNull { it.day }?.let(LocalDate::parse) ?: today
    }
    val minOffset = -(java.time.temporal.ChronoUnit.WEEKS.between(earliest, today)).toInt()
    Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
        SectionHeader(StudioText.t("Week by week"))
        Row(verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = { onStep(maxOf(minOffset, offset - 1)) }, enabled = offset > minOffset) {
                Icon(Icons.Rounded.ChevronLeft, stringResource(R.string.forge_tr_prev_week),
                     tint = if (offset > minOffset) colors.accent else colors.textTertiary)
            }
            Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
                Text(weekTitle(context, offset), style = Forge.type.headline, color = Forge.sceneInk.text)
                val daysLine = joinDot(weekRange(digest.weekStart, digest.weekEnd),
                                       stringResource(R.string.forge_tr_days_of_7, digest.daysWithData))
                Text(daysLine,
                     style = Forge.type.subhead, color = Forge.sceneInk.secondary, maxLines = 2)
            }
            IconButton(onClick = { onStep(minOf(0, offset + 1)) }, enabled = offset < 0) {
                Icon(Icons.Rounded.ChevronRight, stringResource(R.string.forge_tr_next_week),
                     tint = if (offset < 0) colors.accent else colors.textTertiary)
            }
        }
        JumpRow(earliest, today, jumpDay, onJump = { day ->
            onJump(day)
            if (day != null) {
                val firstWeekday = if (WeekStartPrefs.sundayFirst(context)) 1 else 2
                scope.launch {
                    onJumpOffset(withContext(Dispatchers.IO) {
                        CoreTrendWindow.jump(day, today.toString(), earliest.toString(), firstWeekday).offset
                    })
                }
            }
        })
        jumpDay?.let { day -> DayCard(all, day) { onOpen(ForgeScoreDayTarget(it, day)) } }
        if (digest.isEmpty) {
            ForgeCard(Modifier.fillMaxWidth()) {
                Text(stringResource(R.string.forge_tr_no_readings), style = Forge.type.headline, color = colors.text)
                Text(stringResource(R.string.forge_tr_no_readings_note), style = Forge.type.subhead, color = colors.textSecondary)
            }
            return@Column
        }
        ForgeCard(Modifier.fillMaxWidth(), radius = ForgeMetrics.heroRadius, contentPadding = 0.dp) {
            // Today's ring layout, as iOS's `DigestOrganicRingRow` sizes them with `LiquidHeroRingLayout`.
            BoxWithConstraints(Modifier.fillMaxWidth().padding(horizontal = HeroRingLayout.horizontalPadding,
                                                               vertical = ForgeMetrics.space4)) {
                val diameter = HeroRingLayout.diameter(maxWidth)
                Row(Modifier.fillMaxWidth()) {
                    val charge = digest.summary(WeeklyMetric.CHARGE)
                    WeekRing(R.string.forge_charge, charge,
                             charge?.thisWeek?.takeIf { it.n > 0 }?.mean?.let { colors.chargeRing(it) } ?: colors.charge,
                             OrganicMetric.Charge, diameter, colors.charge, Modifier.weight(1f))
                    WeekRing(R.string.forge_effort, digest.summary(WeeklyMetric.EFFORT), colors.effort, OrganicMetric.Effort,
                             diameter, colors.effort, Modifier.weight(1f), rememberEffortFormat())
                    WeekRing(R.string.forge_rest, digest.summary(WeeklyMetric.REST), colors.rest, OrganicMetric.Rest,
                             diameter, colors.rest, Modifier.weight(1f))
                }
            }
        }
        // iOS `TrendsWeekByDay`: how the week got to its means, one row of seven bars each for the three scores.
        WeekByDay(all, digest.weekStart)
    }
}

/**
 * "Jump to date" (iOS `jumpRow`): any day from the first one held to today. The week above moves to the week that
 * holds it (`TrendLongView.weekOffset`) and the day shows as its own card; "Today" goes back.
 */
@OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
@Composable
private fun JumpRow(earliest: LocalDate, today: LocalDate, jumpDay: String?, onJump: (String?) -> Unit) {
    val colors = Forge.colors
    var open by remember { mutableStateOf(false) }
    Row(verticalAlignment = Alignment.CenterVertically) {
        Row(Modifier.clip(RoundedCornerShape(8.dp)).clickable { open = true }.padding(horizontal = 4.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Rounded.EventAvailable, null, tint = colors.accent, modifier = Modifier.size(18.dp))
            Spacer(Modifier.width(ForgeMetrics.space2))
            Text(stringResource(R.string.forge_lv_jump), style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold),
                 color = colors.accent)
        }
        Spacer(Modifier.weight(1f))
        if (jumpDay != null) {
            androidx.compose.material3.TextButton(onClick = { onJump(null) }) {
                Text(stringResource(R.string.forge_lv_today), color = colors.accent)
            }
        }
    }
    if (!open) return
    val zone = java.time.ZoneOffset.UTC
    val first = earliest.atStartOfDay(zone).toInstant().toEpochMilli()
    val last = today.atStartOfDay(zone).toInstant().toEpochMilli()
    val state = androidx.compose.material3.rememberDatePickerState(
        initialSelectedDateMillis = (jumpDay?.let(LocalDate::parse) ?: today).atStartOfDay(zone).toInstant().toEpochMilli(),
        selectableDates = object : androidx.compose.material3.SelectableDates {
            override fun isSelectableDate(utcTimeMillis: Long) = utcTimeMillis in first..last
        },
    )
    androidx.compose.material3.DatePickerDialog(
        onDismissRequest = { open = false },
        confirmButton = {
            androidx.compose.material3.TextButton(onClick = {
                open = false
                state.selectedDateMillis?.let { ms ->
                    onJump(java.time.Instant.ofEpochMilli(ms).atZone(zone).toLocalDate().toString())
                }
            }) { Text(stringResource(R.string.forge_library_ok)) }
        },
        dismissButton = {
            androidx.compose.material3.TextButton(onClick = { open = false }) { Text(stringResource(R.string.forge_th_cancel)) }
        },
    ) { androidx.compose.material3.DatePicker(state) }
}

/** The picked day as it was stored (iOS `dayCard`): its three scores, the night and the two heart signals. */
@Composable
private fun DayCard(all: Map<CoreRead.Metric, List<CoreRead.Point>>, key: String,
                    onOpen: (com.noop.core.CoreScoreDay.Kind) -> Unit) {
    val colors = Forge.colors
    val locale = Locale.getDefault()
    val effortFormat = rememberEffortFormat()
    fun value(m: CoreRead.Metric) = all[m].orEmpty().firstOrNull { it.day == key }?.value
    val sleep = value(CoreRead.Metric.SleepMinutes)?.takeIf { it > 0 }?.roundToInt()
    val figures = listOf(
        stringResource(R.string.forge_charge) to value(CoreRead.Metric.Charge)?.roundToInt()?.toString(),
        stringResource(R.string.forge_effort) to value(CoreRead.Metric.Effort)?.let(effortFormat),
        stringResource(R.string.forge_rest) to value(CoreRead.Metric.Rest)?.roundToInt()?.toString(),
        stringResource(R.string.forge_lv_sleep) to sleep?.let { "${it / 60}:${"%02d".format(it % 60)} h" },
        StudioText.t("HRV") to value(CoreRead.Metric.Hrv)?.roundToInt()?.let { "$it ${stringResource(R.string.forge_unit_ms)}" },
        StudioText.t("Resting heart rate") to value(CoreRead.Metric.RestingHr)?.roundToInt()?.let { "$it ${stringResource(R.string.forge_unit_bpm)}" },
    )
    val date = LocalDate.parse(key)
    ForgeCard(Modifier.fillMaxWidth()) {
        Text(date.format(DateTimeFormatter.ofPattern(DateFormat.getBestDateTimePattern(locale, JUMP_DAY_SKELETON), locale)),
             style = Forge.type.headline, color = colors.text)
        Spacer(Modifier.height(ForgeMetrics.space3))
        if (figures.all { it.second == null }) {
            Text(stringResource(R.string.forge_lv_nothing_recorded), style = Forge.type.body, color = colors.textSecondary)
            return@ForgeCard
        }
        // The scores and the night open their page on that day.
        val pages = listOf(com.noop.core.CoreScoreDay.Kind.Charge, com.noop.core.CoreScoreDay.Kind.Effort,
                           com.noop.core.CoreScoreDay.Kind.Rest, com.noop.core.CoreScoreDay.Kind.Rest, null, null)
        figures.zip(pages).chunked(3).forEach { row ->
            Row(Modifier.fillMaxWidth().padding(bottom = ForgeMetrics.space3)) {
                row.forEach { (figure, page) ->
                    val (label, v) = figure
                    Column(Modifier.weight(1f).semantics(mergeDescendants = true) {}
                               .then(if (page == null) Modifier else Modifier.clickable(role = Role.Button) { onOpen(page) })) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(v ?: "–", style = Forge.type.headline, color = colors.text, maxLines = 1)
                            if (page != null) Icon(Icons.Rounded.ChevronRight, null, tint = colors.textTertiary,
                                                   modifier = Modifier.size(16.dp))
                        }
                        Text(label, style = Forge.type.caption, color = colors.textSecondary, maxLines = 2)
                    }
                }
            }
        }
    }
}

/**
 * The week day by day (iOS `TrendsWeekByDay`): seven bars from the week's first day for Charge, Effort and Rest. A
 * day without a score is a small mark on the baseline, never a zero bar.
 */
@Composable
private fun WeekByDay(all: Map<CoreRead.Metric, List<CoreRead.Point>>, weekStart: String) {
    val context = LocalContext.current
    val colors = Forge.colors
    val locale = Locale.getDefault()
    val start = runCatching { LocalDate.parse(weekStart) }.getOrNull() ?: return
    val keys = (0..6).map { start.plusDays(it.toLong()) }
    val factor = effortDisplayFactor(UnitPrefs.effortScale(context))
    val effortMax = 100.0 * factor
    fun row(m: CoreRead.Metric) = all[m].orEmpty().associate { it.day to it.value }.let { by -> keys.map { by[it.toString()] } }
    ForgeCard(Modifier.fillMaxWidth()) {
        Text(StudioText.t("By day"), style = Forge.type.headline, color = colors.text)
        Spacer(Modifier.height(ForgeMetrics.space3))
        listOf(
            Triple(stringResource(R.string.forge_charge), colors.charge, row(CoreRead.Metric.Charge) to 100.0),
            Triple(stringResource(R.string.forge_effort), colors.effort, row(CoreRead.Metric.Effort).map { v -> v?.let { it * factor } } to effortMax),
            Triple(stringResource(R.string.forge_rest), colors.rest, row(CoreRead.Metric.Rest) to 100.0),
        ).forEach { (name, tint, data) ->
            val (values, max) = data
            Row(Modifier.fillMaxWidth().padding(bottom = ForgeMetrics.space3).semantics(mergeDescendants = true) {
                    contentDescription = name + ": " + values.joinToString(", ") { it?.roundToInt()?.toString() ?: "–" }
                }, verticalAlignment = Alignment.Bottom) {
                Text(name, style = Forge.type.caption, color = colors.textSecondary, maxLines = 1,
                     modifier = Modifier.width(58.dp))
                Spacer(Modifier.width(ForgeMetrics.space2))
                Row(Modifier.weight(1f).height(34.dp), horizontalArrangement = Arrangement.spacedBy(6.dp),
                    verticalAlignment = Alignment.Bottom) {
                    values.forEach { v ->
                        Box(Modifier.weight(1f).fillMaxHeight(), contentAlignment = Alignment.BottomCenter) {
                            if (v != null) {
                                val fraction = (v / max).coerceIn(0.04, 1.0).toFloat()
                                Box(Modifier.fillMaxWidth().fillMaxHeight(fraction)
                                        .background(tint.copy(alpha = 0.85f), RoundedCornerShape(3.dp)))
                            } else {
                                Box(Modifier.fillMaxWidth().height(3.dp).background(colors.divider, RoundedCornerShape(50)))
                            }
                        }
                    }
                }
            }
        }
        Row(Modifier.fillMaxWidth()) {
            Spacer(Modifier.width(58.dp + ForgeMetrics.space2))
            Row(Modifier.weight(1f), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                keys.forEach { d ->
                    Text(d.dayOfWeek.getDisplayName(java.time.format.TextStyle.NARROW, locale),
                         style = Forge.type.caption, color = colors.textTertiary, textAlign = TextAlign.Center,
                         modifier = Modifier.weight(1f))
                }
            }
        }
    }
}

private fun joinDot(a: String, b: String) = "$a · $b"
private fun withUnit(value: String, unit: String) = if (unit.isEmpty()) value else "$value $unit"
private fun signedValue(d: Double, format: (Double) -> String) = (if (d >= 0) "+" else "−") + format(kotlin.math.abs(d))

/** The week-over-week chip: an arrow and the change; below one percent "<1%", as the digest card says it. */
private fun weekChip(pct: Double): String {
    val arrow = if (pct >= 0) "↗" else "↘"
    val size = if (kotlin.math.abs(pct) < 1) "<1%" else "${if (pct >= 0) "+" else "−"}${kotlin.math.abs(pct).roundToInt()}%"
    return "$arrow $size"
}

private fun weekRange(start: String, end: String): String {
    val locale = Locale.getDefault()
    val f = DateTimeFormatter.ofPattern(DateFormat.getBestDateTimePattern(locale, SHORT_DATE_SKELETON), locale)
    return "${LocalDate.parse(start).format(f)}–${LocalDate.parse(end).format(f)}"
}

/** One week mean as Today's organic ring, its label above and its week-over-week change as a chip below. */
@Composable
private fun WeekRing(labelRes: Int, s: WeeklyMetricSummary?, tint: Color, metric: OrganicMetric, diameter: Dp,
                     labelTint: Color, modifier: Modifier = Modifier, format: (Double) -> String = WHOLE_NUMBER) {
    val colors = Forge.colors
    Column(modifier, horizontalAlignment = Alignment.CenterHorizontally) {
        // The label keeps its domain's colour; only the ring follows the value (`DigestOrganicRingRow.cell`).
        Text(stringResource(labelRes), style = Forge.type.overline, color = labelTint, maxLines = 1)
        Box(Modifier.fillMaxWidth().height(diameter), contentAlignment = Alignment.Center) {
            OrganicRing(s?.thisWeek?.takeIf { it.n > 0 }?.mean, tint, diameter, metric, Modifier.requiredSize(diameter), format)
        }
        val pct = s?.weekOverWeek?.pctChange
        if (s != null && pct != null && s.weekOverWeek.current.n > 0 && s.weekOverWeek.previous.n > 0) {
            val chip = when {
                s.isRoughComparison || s.wowGoodness == 0 -> colors.textTertiary
                s.wowGoodness > 0 -> colors.recoveryStops.last().second
                else -> colors.recoveryStops.first().second
            }
            Text(weekChip(pct), style = Forge.type.captionNumber,
                 color = chip, maxLines = 1,
                 modifier = Modifier.background(chip.copy(alpha = 0.14f), RoundedCornerShape(percent = 50))
                     .padding(horizontal = 8.dp, vertical = 2.dp))
        } else Text(" ", style = Forge.type.captionNumber)
    }
}

/** The range pills (iOS `ForgeTrendsView.rangePicker`): one capsule, the chosen range filled in the accent. */
@Composable
private fun RangeBar(range: TrendRange, twoYears: Boolean, onPick: (TrendRange) -> Unit) {
    val colors = Forge.colors
    Row(Modifier.fillMaxWidth().background(colors.surface.copy(alpha = 0.72f), RoundedCornerShape(percent = 50)).padding(3.dp),
        horizontalArrangement = Arrangement.spacedBy(2.dp)) {
        TrendRange.entries.filter { it != TrendRange.TwoYears || twoYears }.forEach { r ->
            val selected = r == range
            Box(Modifier.weight(1f).heightIn(min = 34.dp)
                    .background(if (selected) colors.accent else Color.Transparent, RoundedCornerShape(percent = 50))
                    .clip(RoundedCornerShape(percent = 50))
                    .clickable(role = Role.Tab) { onPick(r) }
                    .semantics { this.selected = selected },
                contentAlignment = Alignment.Center) {
                Text(rangeShort(r), style = Forge.type.footnote.copy(fontWeight = if (selected) FontWeight.Bold else FontWeight.SemiBold),
                     color = if (selected) colors.onAccent else colors.textSecondary, maxLines = 1)
            }
        }
    }
}

/** The pill's word for a range, as iOS's `rangeShort`. */
@Composable
private fun rangeShort(r: TrendRange): String = when (r) {
    TrendRange.Week -> StudioText.t("Week")
    TrendRange.Month -> StudioText.t("Month")
    TrendRange.Quarter -> StudioText.t("3 mo.")
    TrendRange.Half -> StudioText.t("6 mo.")
    TrendRange.Year -> StudioText.t("Year")
    TrendRange.TwoYears -> stringResource(R.string.forge_lv_2y_short)
    TrendRange.All -> StudioText.t("All")
}

/**
 * One metric over the range as iOS's `ChartCard`: the title and the trailing caption, the window's average on the right
 * (`trailing: avg`), the line with its mean, the axis dates, and the trend chip (the recent half against the earlier
 * half). A score passes [fixedRange] to keep its whole scale, as the Charge chart's `valueRange: 0...106` does.
 */
@Composable
private fun RangeCard(title: String, subtitle: String, unit: String, points: List<CoreRead.Point>, range: TrendRange,
                      today: LocalDate, tint: Color, higherIsBetter: Boolean?, tall: Boolean,
                      format: (Double) -> String = WHOLE_NUMBER, fixedRange: ClosedFloatingPointRange<Double>? = null,
                      basis: CoreDataBasis.Line? = null, loading: Boolean = false) {
    val colors = Forge.colors
    val locale = Locale.getDefault()
    // `TrendsView.periodChange` through the core (`TrendWindow.halves`): the later half of the shown readings against
    // the earlier half, split by date with the coverage rule, so a half holding almost nothing shows no chip.
    val move by produceState<CoreTrendWindow.Change?>(null, points) {
        value = withContext(Dispatchers.IO) { CoreTrendWindow.halves(points) }
    }
    ForgeCard(Modifier.fillMaxWidth()) {
        Row(verticalAlignment = Alignment.Top) {
            Column(Modifier.weight(1f)) {
                Text(title, style = Forge.type.overline, color = colors.textSecondary, maxLines = 1,
                     overflow = TextOverflow.Ellipsis)
                Text(subtitle, style = Forge.type.subhead, color = colors.textSecondary)
            }
            if (points.isNotEmpty()) {
                // The figure is the window's average, as iOS says in words beside it.
                Column(horizontalAlignment = Alignment.End) {
                    Text(withUnit(format(points.map { it.value }.average()), unit), style = Forge.type.title2, color = colors.text)
                    Text(stringResource(R.string.forge_hr_avg), style = Forge.type.caption, color = colors.textSecondary)
                }
            }
        }
        if (loading) {
            ForgeLinesLoading(modifier = Modifier.padding(top = ForgeMetrics.space2))
            return@ForgeCard
        }
        if (points.size < 2) {
            Spacer(Modifier.height(ForgeMetrics.space2))
            // Nothing stored at all says what is missing and when it fills (iOS `DataBasisWording.emptyState`).
            Text(if (points.isEmpty() && basis != null) basis.emptyState else stringResource(R.string.forge_not_enough_days),
                 style = Forge.type.body, color = colors.textTertiary)
            if (points.isNotEmpty()) basis?.line?.let {
                Text(it, style = Forge.type.caption, color = colors.textTertiary)
            }
            return@ForgeCard
        }
        Spacer(Modifier.height(ForgeMetrics.space4))
        val values = points.map { it.value }
        val lo = fixedRange?.start ?: (floor(values.min() / 5) * 5)
        val hi = fixedRange?.endInclusive ?: (ceil(values.max() / 5) * 5 + if (values.max() == values.min()) 5 else 0)
        val first = range.days?.let { today.minusDays(it - 1L) } ?: LocalDate.parse(points.first().day)
        val span = (today.toEpochDay() - first.toEpochDay() + 1).toInt()
        Row(Modifier.fillMaxWidth().height(if (tall) 200.dp else 150.dp)) {
            // As wide as its longest label, at least 32 dp: a fixed 32 dp broke five-digit steps ("1094" over "0").
            Column(Modifier.widthIn(min = 32.dp).fillMaxHeight().clearAndSetSemantics { }, verticalArrangement = Arrangement.SpaceBetween) {
                Text(format(hi), style = Forge.type.caption, color = colors.textTertiary, maxLines = 1, softWrap = false)
                Text(format((hi + lo) / 2), style = Forge.type.caption, color = colors.textTertiary, maxLines = 1, softWrap = false)
                Text(format(lo), style = Forge.type.caption, color = colors.textTertiary, maxLines = 1, softWrap = false)
            }
            LineChart(points, span, lo, hi, values.average(), tint, Modifier.weight(1f).fillMaxSize(), title = title,
                      figure = ChartFigure.Number(if (values.max() - values.min() < 10) 1 else 0, unit))
        }
        val f = DateTimeFormatter.ofPattern(DateFormat.getBestDateTimePattern(locale, SHORT_DATE_SKELETON), locale)
        Row(Modifier.fillMaxWidth().padding(start = 32.dp, top = ForgeMetrics.space1), verticalAlignment = Alignment.CenterVertically) {
            Text(first.format(f), style = Forge.type.caption, color = colors.textTertiary)
            Spacer(Modifier.weight(1f))
            Text(today.format(f), style = Forge.type.caption, color = colors.textTertiary)
        }
        // How much data stands behind the line (iOS: "Weekly averages · 42 nights behind this").
        basis?.line?.let {
            Text(it, style = Forge.type.caption, color = colors.textTertiary, modifier = Modifier.padding(start = 32.dp))
        }
        move?.absolute?.takeIf { kotlin.math.abs(it) > 0.0001 }?.let { d ->
            val chip = when {
                higherIsBetter == null -> colors.textTertiary
                (d > 0) == higherIsBetter -> colors.recoveryStops.last().second
                else -> colors.recoveryStops.first().second
            }
            Spacer(Modifier.height(ForgeMetrics.space2))
            Text(stringResource(R.string.forge_tr_trend).uppercase(), style = Forge.type.footnote, color = colors.textTertiary)
            Text(signedValue(d, format), style = Forge.type.captionNumber, color = chip,
                 modifier = Modifier.background(chip.copy(alpha = 0.14f), RoundedCornerShape(percent = 50))
                     .padding(horizontal = 8.dp, vertical = 2.dp))
        }
    }
}

@Composable
private fun WindowPicker(days: Int, onPick: (Int) -> Unit) {
    val colors = Forge.colors
    Row(Modifier.fillMaxWidth().background(colors.heroFill, RoundedCornerShape(percent = 50)).padding(4.dp)) {
        windows.forEach { (d, label) ->
            val selected = d == days
            Box(
                Modifier.weight(1f).height(ForgeMetrics.minHitTarget - 4.dp)
                    .background(if (selected) colors.surfaceTop else Color.Transparent, RoundedCornerShape(percent = 50))
                    .clickable(role = Role.Tab) { onPick(d) },
                contentAlignment = Alignment.Center,
            ) {
                Text(stringResource(label), style = Forge.type.headline,
                     color = if (selected) colors.text else colors.textSecondary, maxLines = 1)
            }
        }
    }
}

/** The colour a change is drawn in: good, bad, or neutral when neither direction is better. */
@Composable
private fun changeColor(change: Int, higherIsBetter: Boolean?): Color = when {
    higherIsBetter == null || change == 0 -> Forge.colors.textSecondary
    (change > 0) == higherIsBetter -> Forge.colors.recoveryStops.last().second
    else -> Forge.colors.recoveryStops.first().second
}

private fun signed(change: Int) = if (change > 0) "+$change%" else "$change%"

@Composable
private fun TrendCard(titleRes: Int, unit: String, current: List<CoreRead.Point>, average: Double?, change: Int?, days: Int,
                      tint: Color, higherIsBetter: Boolean, tall: Boolean, hours: Boolean = false, loading: Boolean = false) {
    // A duration in minutes reads as hours and minutes ("6:53 h"), as its Today tile shows it.
    val hoursUnit = stringResource(R.string.forge_goals_u_h)
    val axis: (Double) -> String = { v -> if (hours) TodayTimeline.hoursMinutes(v) else v.roundToInt().toString() }
    val colors = Forge.colors
    val locale = Locale.getDefault()
    ForgeCard(Modifier.fillMaxWidth()) {
        Text(stringResource(titleRes), style = Forge.type.overline, color = colors.textSecondary,
             maxLines = 1, overflow = TextOverflow.Ellipsis)
        Spacer(Modifier.height(ForgeMetrics.space1))
        val avg = average
        if (loading) {
            ForgeLinesLoading(modifier = Modifier.padding(vertical = ForgeMetrics.space2))
            return@ForgeCard
        }
        if (avg == null || current.size < 2) {
            Text(stringResource(R.string.forge_not_enough_days), style = Forge.type.body, color = colors.textTertiary)
            return@ForgeCard
        }
        val avgText = if (hours) stringResource(R.string.forge_pair_words, TodayTimeline.hoursMinutes(avg), hoursUnit)
                      else stringResource(R.string.forge_value_unit, avg.roundToInt(), unit)
        Text(stringResource(R.string.forge_average_value, avgText), style = Forge.type.title2,
             color = colors.text, maxLines = 1)
        change?.let {
            Text(stringResource(R.string.forge_vs_previous, signed(it), days), style = Forge.type.caption,
                 color = changeColor(it, higherIsBetter), maxLines = 1)
        }
        Spacer(Modifier.height(ForgeMetrics.space4))
        val values = current.map { it.value }
        val lo = floor(values.min() / 5) * 5
        val hi = ceil(values.max() / 5) * 5 + if (values.max() == values.min()) 5 else 0
        Row(Modifier.fillMaxWidth().height(if (tall) 200.dp else 150.dp)) {
            // As wide as its longest label, at least 32 dp: a fixed 32 dp broke five-digit steps ("1094" over "0").
            Column(Modifier.widthIn(min = 32.dp).fillMaxHeight().clearAndSetSemantics { }, verticalArrangement = Arrangement.SpaceBetween) {
                Text(axis(hi), style = Forge.type.caption, color = colors.textTertiary, maxLines = 1, softWrap = false)
                Text(axis((hi + lo) / 2), style = Forge.type.caption, color = colors.textTertiary,
                     maxLines = 1, softWrap = false)
                Text(axis(lo), style = Forge.type.caption, color = colors.textTertiary, maxLines = 1, softWrap = false)
            }
            LineChart(current, days, lo, hi, avg, tint, Modifier.weight(1f).fillMaxSize(), title = stringResource(titleRes),
                      figure = if (hours) ChartFigure.Duration else ChartFigure.Number(if (hi - lo < 10) 1 else 0, unit))
        }
        val f = DateTimeFormatter.ofPattern(DateFormat.getBestDateTimePattern(locale, SHORT_DATE_SKELETON), locale)
        Row(Modifier.fillMaxWidth().padding(start = 32.dp, top = ForgeMetrics.space1)) {
            Text(LocalDate.now().minusDays(days - 1L).format(f), style = Forge.type.caption, color = colors.textTertiary)
            Spacer(Modifier.weight(1f))
            Text(LocalDate.now().format(f), style = Forge.type.caption, color = colors.textTertiary)
        }
    }
}

@Composable
internal fun LineChart(points: List<CoreRead.Point>, days: Int, lo: Double, hi: Double, average: Double?, tint: Color,
                      modifier: Modifier, title: String? = null, figure: ChartFigure = ChartFigure.Number(),
                      spoken: (Double) -> Double = { it }) {
    val colors = Forge.colors
    val first = LocalDate.now().minusDays(days - 1L)
    // Without a title the card around it already says the figures (a Today tile), and the line stays quiet.
    val said = if (title == null) Modifier else Modifier.spokenChart(title, points.map { spoken(it.value) }, figure)
    Canvas(modifier.then(said)) {
        fun x(p: CoreRead.Point): Float {
            val i = LocalDate.parse(p.day).toEpochDay() - first.toEpochDay()
            return if (days <= 1) size.width / 2 else i.toFloat() / (days - 1) * size.width
        }
        fun y(v: Double): Float = size.height - ((v - lo) / (hi - lo)).toFloat() * size.height
        listOf(lo, (lo + hi) / 2, hi).forEach { v ->
            drawLine(colors.divider.copy(alpha = 0.35f), Offset(0f, y(v)), Offset(size.width, y(v)), strokeWidth = 1f)
        }
        // A caller with nothing to draw there passes none: a dashed rule is a CLAIM about the wearer's
        // usual, and a card that already states that usual in words must not re-derive it from the
        // plotted points and risk the picture and the sentence disagreeing.
        average?.let {
            drawLine(tint.copy(alpha = 0.6f), Offset(0f, y(it)), Offset(size.width, y(it)), strokeWidth = 2f,
                     pathEffect = PathEffect.dashPathEffect(floatArrayOf(8f, 8f)))
        }
        val line = Path()
        points.forEachIndexed { i, p -> if (i == 0) line.moveTo(x(p), y(p.value)) else line.lineTo(x(p), y(p.value)) }
        val fill = Path().apply {
            addPath(line)
            lineTo(x(points.last()), size.height)
            lineTo(x(points.first()), size.height)
            close()
        }
        drawPath(fill, Brush.verticalGradient(listOf(tint.copy(alpha = 0.28f), tint.copy(alpha = 0f))))
        drawPath(line, tint, style = Stroke(width = 5f, cap = StrokeCap.Round))
        if (days <= 30) points.forEach { drawCircle(tint, radius = 6f, center = Offset(x(it), y(it.value))) }
        val lastPoint = points.last()
        drawCircle(colors.surface, radius = 9f, center = Offset(x(lastPoint), y(lastPoint.value)))
        drawCircle(tint, radius = 6f, center = Offset(x(lastPoint), y(lastPoint.value)))
    }
}

/**
 * One metric's trend on its own page, opened from a key-metric tile on Today (iOS opens the metric's detail from the
 * same tile): the window picker and the metric's trend card over the last six months, from the shared core.
 */
@Composable
internal fun ForgeMetricTrendPage(metric: CoreRead.Metric, titleRes: Int, unit: String, tint: Color, higherIsBetter: Boolean,
                                  onAskCoach: ((title: String, summary: String) -> Unit)? = null, onBack: () -> Unit) {
    val hours = metric == CoreRead.Metric.SleepMinutes
    val context = LocalContext.current
    var days by rememberSaveable { mutableIntStateOf(30) }
    var points by remember { mutableStateOf<List<CoreRead.Point>?>(null) }
    LaunchedEffect(metric) {
        points = withContext(Dispatchers.IO) {
            CoreRead.open(context)
            val today = LocalDate.now()
            CoreRead.series(metric, today.minusDays(179).toString(), today.toString())
        }
    }
    val today = LocalDate.now()
    val all = points.orEmpty()
    val current = remember(all, days) { lastDays(all, days, today) }
    val average = current.map { it.value }.average().takeIf { current.isNotEmpty() }
    // Both judged in the core: the shown days against the days before (`WhatChanged.change`, with the coverage rule
    // of decision 2026-11-15) and the verdict word (`MetricDetailTrend.rangeVerdict`, as the Health detail reads it).
    val change by produceState<Int?>(null, all, days) {
        value = withContext(Dispatchers.IO) { wholePercent(CoreTrendWindow.span(all, days, today.toString())?.relative) }
    }
    val verdict by produceState<String?>(null, current) {
        value = current.lastOrNull()?.let { latest ->
            withContext(Dispatchers.IO) { CoreForgeDisplay.rangeVerdict(latest.value, current.map { it.value }) }
        }
    }
    SettingsColumn {
        PageTitle(stringResource(titleRes), onBack)
        WindowPicker(days) { days = it }
        TrendCard(titleRes, unit, current, average, change, days, tint, higherIsBetter, tall = true, hours = hours,
                  loading = points == null)
        // The verdict in a word, as iOS's metric detail says it: where the latest value sits against the person's own
        // spread over the shown window (needs a week of readings).
        verdict?.let { v ->
            val inRange = v == "in"
            val word = when (v) {
                "above" -> R.string.forge_range_above
                "below" -> R.string.forge_range_below
                else -> R.string.forge_h_badge_in_range
            }
            val colors = Forge.colors
            Text(stringResource(word), style = Forge.type.footnote.copy(fontWeight = FontWeight.SemiBold), color = colors.text,
                 modifier = Modifier.background((if (inRange) colors.charge else colors.effort).copy(alpha = 0.28f), CircleShape)
                     .padding(horizontal = 12.dp, vertical = 5.dp))
        }
        // "Ask coach" (`TodayView`'s card context): what the page shows, as the line the coach reads.
        val title = stringResource(titleRes)
        val latest = current.lastOrNull()
        if (onAskCoach != null && latest != null) {
            val summary = "$title: ${latest.value.roundToInt()} $unit (${latest.day})." +
                (average?.let { " ${days}d average: ${it.roundToInt()} $unit." } ?: "") +
                (change?.let { " Change against the ${days} days before: $it %." } ?: "")
            androidx.compose.material3.TextButton(onClick = { onAskCoach(title, summary) }) {
                Text(stringResource(R.string.forge_ask_coach), style = Forge.type.headline, color = tint)
            }
        }
    }
}

/** A Trends card hosted on Today (Today's "Added cards"): the metric over the trailing 30 days from the core. */
@Composable
internal fun ForgeHostedTrend(metric: CoreRead.Metric) {
    val context = LocalContext.current
    var points by remember(metric) { mutableStateOf<List<CoreRead.Point>?>(null) }
    LaunchedEffect(metric) {
        points = withContext(Dispatchers.IO) {
            CoreRead.open(context)
            CoreRead.series(metric, LocalDate.now().minusDays(29).toString(), LocalDate.now().toString())
        }
    }
    val colors = Forge.colors
    val (title, unit, tint, better) = when (metric) {
        CoreRead.Metric.Hrv -> listOf(stringResource(R.string.forge_tr_hrv), stringResource(R.string.forge_unit_ms), colors.accent, true)
        CoreRead.Metric.RestingHr -> listOf(stringResource(R.string.forge_tr_rhr), stringResource(R.string.forge_unit_bpm), colors.heart, false)
        else -> listOf(stringResource(R.string.forge_effort), "", colors.effort, null)
    }
    RangeCard(title as String, stringResource(R.string.forge_tr_trailing_days, 30), unit as String, points.orEmpty(), TrendRange.Month,
              LocalDate.now(), tint as Color, better as Boolean?, tall = false, loading = points == null)
}

/** How much stored data stands behind a measure (`basis.lines`, the iPhone's `DataBasisWording`). */
internal object CoreDataBasis {
    data class Item(val id: String, val key: String, val dayKeys: List<String> = emptyList(), val windowDays: Int? = null,
                    val weeks: Int? = null, val readings: Int? = null)
    data class Line(val line: String?, val emptyLine: String, val emptyState: String, val nothingRecent: String?)
    data class Lines(val items: Map<String, Line>, val heart: String?)

    /** The wearer's week start as the core counts weeks: 1 Sunday, 2 Monday. */
    fun firstWeekday(context: android.content.Context): Int =
        if (com.noop.ui.NoopPrefs.of(context).getString("training.weekStartsOn", null) == "sunday") 1 else 2

    fun lines(context: android.content.Context, today: LocalDate, items: List<Item>): Lines? {
        val args = org.json.JSONObject().put("today", today.toString()).put("firstWeekday", firstWeekday(context))
            .put("items", org.json.JSONArray(items.map { i ->
                org.json.JSONObject().put("id", i.id).put("key", i.key).put("dayKeys", org.json.JSONArray(i.dayKeys)).apply {
                    i.windowDays?.let { put("windowDays", it) }
                    i.weeks?.let { put("weeks", it) }
                    i.readings?.let { put("readings", it) }
                }
            }))
        val o = com.noop.core.SwiftCore.call("basis.lines", args.toString())
            ?.let { runCatching { org.json.JSONObject(it) }.getOrNull() } ?: return null
        fun org.json.JSONObject.s(k: String) = if (!has(k) || isNull(k)) null else optString(k)
        val raw = o.optJSONObject("items") ?: return null
        val map = raw.keys().asSequence().associateWith { k ->
            val l = raw.getJSONObject(k)
            Line(l.s("line"), l.optString("emptyLine"), l.optString("emptyState"), l.s("nothingRecent"))
        }
        return Lines(map, o.s("heart"))
    }
}

/** The worn view of the Trends calendar from the core (`trends.wearCalendar`), words included. */
internal object CoreWearCalendar {
    /** How strongly a worn but quiet day is filled (iOS `ForgeWearStrip.wornOpacity`). */
    const val WORN_ALPHA = 0.38f

    data class Calendar(val states: String, val firstDay: LocalDate?, val title: String, val caption: String,
                        val summary: String, val chargeLabel: String, val wornLabel: String, val viewLabel: String,
                        val legendNotWorn: String, val legendWorn: String, val legendActive: String) {
        /** 'n', 'w' or 'a' for a day in the calendar, null before its first day or after its last. */
        fun state(day: LocalDate): Char? {
            val first = firstDay ?: return null
            val i = (day.toEpochDay() - first.toEpochDay()).toInt()
            return states.getOrNull(i)
        }
    }

    fun read(span: Int): Calendar? {
        val o = com.noop.core.SwiftCore.call("trends.wearCalendar", org.json.JSONObject().put("span", span).toString())
            ?.let { runCatching { org.json.JSONObject(it) }.getOrNull() } ?: return null
        return Calendar(o.optString("states"),
                        if (o.isNull("firstDay") || !o.has("firstDay")) null else runCatching { LocalDate.parse(o.getString("firstDay")) }.getOrNull(),
                        o.optString("title"), o.optString("caption"), o.optString("summary"), o.optString("chargeLabel"),
                        o.optString("wornLabel"), o.optString("viewLabel"), o.optString("legendNotWorn"),
                        o.optString("legendWorn"), o.optString("legendActive"))
    }
}

/**
 * The year calendar of Charge as iOS draws it (`YearHeatStrip` in `TrendsView.yearStrip`): weeks as columns, Monday
 * first, each day tinted by its Charge on the recovery scale, days without one as a faint square; at least a year,
 * all history on ALL, scrolled to the newest week. The legend runs from depleted to peaked.
 */
@Composable
private fun YearCalendarCard(charge: List<CoreRead.Point>, range: TrendRange, today: LocalDate, onOpen: (String) -> Unit) {
    val colors = Forge.colors
    val byDay = remember(charge) { charge.associate { it.day to it.value } }
    val first = charge.minOfOrNull { it.day }?.let(LocalDate::parse)
    val span = maxOf(range.days ?: (first?.let { (today.toEpochDay() - it.toEpochDay() + 1).toInt() } ?: 365), 365)
    val start = today.minusDays(span - 1L)
    val monday = start.minusDays((start.dayOfWeek.value - 1).toLong())
    val weeks = ((today.toEpochDay() - monday.toEpochDay()) / 7 + 1).toInt()
    val scored = (0 until span).count { byDay.containsKey(start.plusDays(it.toLong()).toString()) }
    val chargeTitle = if (range == TrendRange.All && span > 365) stringResource(R.string.forge_tr_charge_all)
                      else stringResource(R.string.forge_tr_charge_year)
    val locale = Locale.getDefault()
    // The second view: which days the strap was worn and which of those were active (iOS `ForgeWearStrip`), from the
    // core's `WearCalendar`. Read once the view is chosen.
    var worn by androidx.compose.runtime.saveable.rememberSaveable { mutableStateOf(false) }
    val revision by com.noop.core.CoreShadow.dataRevision.collectAsState()
    val wear by produceState<CoreWearCalendar.Calendar?>(null, span, revision) {
        value = withContext(Dispatchers.IO) { runCatching { CoreWearCalendar.read(span) }.getOrNull() }
    }
    val wc = wear
    val title = if (worn && wc != null) wc.title else chargeTitle
    // The day tapped in the Charge view, named under the legend with the way to its page.
    var tapped by remember { mutableStateOf<String?>(null) }
    ForgeCard(Modifier.fillMaxWidth()) {
        // The caption under the title, as on the iPhone: beside it, a long worn caption squeezed the title into a
        // break in the middle of the word.
        Column {
            Text(stringResource(R.string.forge_tr_calendar), style = Forge.type.overline, color = colors.textSecondary)
            Text(title, style = Forge.type.headline, color = colors.text, maxLines = 1)
            Text(if (worn && wc != null) wc.caption else stringResource(R.string.forge_tr_n_days, scored),
                 style = Forge.type.footnote, color = colors.textTertiary)
        }
        if (wc != null) {
            Spacer(Modifier.height(ForgeMetrics.space2))
            ForgeSegmented(listOf(wc.chargeLabel, wc.wornLabel), if (worn) 1 else 0,
                           Modifier.fillMaxWidth().semantics { contentDescription = wc.viewLabel }) { worn = it == 1 }
        }
        Spacer(Modifier.height(ForgeMetrics.space3))
        val cell = 12.dp; val gap = 3.dp; val label = 12.dp
        val scroll = rememberScrollState()
        LaunchedEffect(scroll.maxValue) { scroll.scrollTo(scroll.maxValue) }
        val inset = colors.inset
        val text = colors.textTertiary
        val textPx = with(androidx.compose.ui.platform.LocalDensity.current) { 9.sp.toPx() }
        Row {
        // Monday, Wednesday, Friday and Sunday on the left, as iOS labels its rows.
        Box(Modifier.width(22.dp).height(label + (cell + gap) * 7)) {
            listOf(0, 2, 4, 6).forEach { d ->
                Text(java.time.DayOfWeek.of(d + 1).getDisplayName(java.time.format.TextStyle.SHORT, locale).trimEnd('.'),
                     style = Forge.type.caption, color = colors.textTertiary, maxLines = 1,
                     modifier = Modifier.offset(y = label + (cell + gap) * d - 2.dp))
            }
        }
        Box(Modifier.weight(1f).horizontalScroll(scroll)) {
            Canvas(Modifier.width((cell + gap) * weeks).height(label + (cell + gap) * 7)
                       .pointerInput(worn, start, today) {
                           if (worn) return@pointerInput
                           detectTapGestures { at ->
                               val stride = (cell + gap).toPx()
                               val row = ((at.y - label.toPx()) / stride).let { if (it < 0) -1 else it.toInt() }
                               val day = monday.plusWeeks((at.x / stride).toLong()).plusDays(row.toLong())
                               if (row in 0..6 && !day.isBefore(start) && !day.isAfter(today)) tapped = day.toString()
                           }
                       }) {
                val c = cell.toPx(); val g = gap.toPx(); val top = label.toPx()
                val paint = android.graphics.Paint().apply { color = text.toArgb(); textSize = textPx; isAntiAlias = true }
                for (w in 0 until weeks) {
                    val weekStart = monday.plusWeeks(w.toLong())
                    if (weekStart.dayOfMonth <= 7) {
                        drawContext.canvas.nativeCanvas.drawText(
                            weekStart.month.getDisplayName(java.time.format.TextStyle.SHORT, locale), w * (c + g), textPx, paint)
                    }
                    for (d in 0 until 7) {
                        val day = weekStart.plusDays(d.toLong())
                        if (day.isBefore(start) || day.isAfter(today)) continue
                        val fill = if (worn && wc != null) {
                            // Worn days in the page's accent, never traffic-light colours: wearing is not good or bad.
                            when (wc.state(day)) {
                                'a' -> colors.accent
                                'w' -> colors.accent.copy(alpha = CoreWearCalendar.WORN_ALPHA)
                                'n' -> inset
                                else -> null
                            }
                        } else byDay[day.toString()]?.let { colors.chargeRing(it) } ?: inset
                        fill ?: continue
                        drawRoundRect(fill,
                                      topLeft = Offset(w * (c + g), top + d * (c + g)), size = Size(c, c),
                                      cornerRadius = androidx.compose.ui.geometry.CornerRadius(c * 0.25f, c * 0.25f))
                    }
                }
            }
        }
        }
        Spacer(Modifier.height(ForgeMetrics.space3))
        if (worn && wc != null) {
            Row(Modifier.semantics(mergeDescendants = true) { contentDescription = wc.summary },
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                listOf(inset to wc.legendNotWorn, colors.accent.copy(alpha = CoreWearCalendar.WORN_ALPHA) to wc.legendWorn,
                       colors.accent to wc.legendActive).forEach { (fill, label) ->
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Box(Modifier.size(10.dp).background(fill, RoundedCornerShape(2.5.dp)))
                        Spacer(Modifier.width(6.dp))
                        Text(label, style = Forge.type.caption, color = colors.textSecondary, maxLines = 1)
                    }
                }
            }
            return@ForgeCard
        }
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(R.string.forge_tr_depleted), style = Forge.type.footnote, color = colors.textTertiary)
            Spacer(Modifier.width(ForgeMetrics.space2))
            Box(Modifier.weight(1f).height(6.dp).background(
                Brush.horizontalGradient(colors.recoveryStops.map { it.second }), RoundedCornerShape(percent = 50)))
            Spacer(Modifier.width(ForgeMetrics.space2))
            Text(stringResource(R.string.forge_tr_peaked), style = Forge.type.footnote, color = colors.textTertiary)
        }
        tapped?.let { day -> ForgeCalendarDayRow(day, byDay[day]) { onOpen(day) } }
            ?: ForgeScoreDayHint()
    }
}

/** The PDF report export in the Forge card: a short blurb, the range, and one accent capsule (iOS `exportReportRow`). */
@Composable
private fun ForgeExportReportCard(vm: com.noop.ui.AppViewModel) {
    val context = LocalContext.current
    val colors = Forge.colors
    val days by vm.recentDays.collectAsStateWithLifecycle()
    var range by rememberSaveable { mutableStateOf(com.noop.ui.ReportRange.Days90) }
    var stressByDay by remember { mutableStateOf<Map<String, Double>>(emptyMap()) }
    LaunchedEffect(Unit) {
        val rows = runCatching { vm.repo.metricSeries("my-whoop", "stress", "0000-01-01", "9999-12-31") }.getOrDefault(emptyList())
        stressByDay = rows.associate { it.day to it.value }
    }
    val ranges = com.noop.ui.ReportRange.entries.toList()
    ForgeCard(Modifier.fillMaxWidth()) {
        Text(stringResource(R.string.l10n_trends_report_trends_report_pdf_481e8a5f), style = Forge.type.title2.copy(fontWeight = FontWeight.Bold), color = colors.text)
        Spacer(Modifier.height(ForgeMetrics.space1))
        Text(stringResource(R.string.l10n_trends_report_a_clean_shareable_one_page_pdf_a3c4f889), style = Forge.type.subhead, color = colors.textSecondary)
        Spacer(Modifier.height(ForgeMetrics.space3))
        ForgeSegmented(ranges.map { it.label }, ranges.indexOf(range), Modifier.fillMaxWidth()) { range = ranges[it] }
        Spacer(Modifier.height(ForgeMetrics.space3))
        Box(Modifier.fillMaxWidth().height(48.dp).background(colors.accent, CircleShape)
                .clickable(role = androidx.compose.ui.semantics.Role.Button) {
                    com.noop.ui.TrendsReportShare.export(context, days, range, stressByDay)
                }, contentAlignment = Alignment.Center) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                androidx.compose.material3.Icon(Icons.Rounded.IosShare, contentDescription = null, tint = Color.White, modifier = Modifier.size(18.dp))
                Spacer(Modifier.width(8.dp))
                Text(stringResource(R.string.l10n_trends_report_export_pdf_3dd7d56a), style = Forge.type.headline, color = Color.White)
            }
        }
    }
}

/** The jump-to-date card's date: weekday, day, month and year in the wearer's locale order. */
private const val JUMP_DAY_SKELETON = "EEEEdMMMMyyyy"
