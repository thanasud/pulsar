package com.noop.ui.forge

import com.noop.core.StudioText
import android.text.format.DateFormat
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Explore
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.Tune
import androidx.compose.runtime.collectAsState
import androidx.compose.material.icons.automirrored.rounded.ArrowForward
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.CalendarMonth
import androidx.compose.material.icons.rounded.AddCircle
import androidx.compose.material.icons.rounded.Error
import androidx.compose.material.icons.rounded.GridView
import androidx.compose.material.icons.rounded.Lightbulb
import androidx.compose.material.icons.rounded.MonitorHeart
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.ShowChart
import androidx.compose.material3.Icon
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.systemBars
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import kotlinx.coroutines.withContext
import kotlinx.coroutines.Dispatchers
import androidx.compose.runtime.produceState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.zIndex
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.unit.toSize
import androidx.compose.ui.layout.positionInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.foundation.gestures.detectDragGesturesAfterLongPress
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.noop.R
import com.noop.analytics.VitalBands
import com.noop.ui.AppViewModel
import com.noop.ui.NoopPrefs
import com.noop.ui.Sparkline
import com.noop.ui.UnitPrefs
import com.noop.ui.Vital
import com.noop.ui.latestVitals
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.util.Locale

/**
 * Fork (DX23876), Forge parity 2026-11: the Health tab of the new iOS design (`ForgeHealthView`). Last night's
 * vitals against the wearer's own range first, then heart and stress, body and energy, and the long-term views
 * (Trends moved here from its own tab, as on iOS).
 *
 * The vitals come from [latestVitals], the same resolver the Health monitor draws its tiles from and the Kotlin
 * twin of iOS's `BodyVitalSigns.readings`, so the two screens always agree on what is in range.
 */
@OptIn(ExperimentalLayoutApi::class, androidx.compose.foundation.ExperimentalFoundationApi::class)
@Composable
fun ForgeHealthTab(padding: PaddingValues, width: ForgeWidth, viewModel: AppViewModel) {
    val context = LocalContext.current
    val colors = Forge.colors
    val days by viewModel.recentDays.collectAsStateWithLifecycle()
    // The days have answered once (W2-7): until then the vitals are loading, not "No readings yet".
    val daysRead by viewModel.recentDaysRead.collectAsStateWithLifecycle()
    val spo2CandidateByDay by viewModel.spo2CandidateByDay.collectAsStateWithLifecycle()
    val hrvOverCountByDay by viewModel.hrvOverCountByDay.collectAsStateWithLifecycle()
    var settingsOpen by remember { mutableStateOf(false) }
    // Read again when Settings closes, so a unit or SpO₂ choice made there shows without a restart.
    val tempUnit = remember(settingsOpen) { UnitPrefs.temperature(context) }
    val spo2Toggle = remember(settingsOpen) { NoopPrefs.spo2CandidateDisplay(context) }
    val vitals = remember(days, spo2CandidateByDay, hrvOverCountByDay, tempUnit, spo2Toggle) {
        latestVitals(days, tempUnit, spo2CandidateByDay, spo2Toggle, hrvOverCountByDay = hrvOverCountByDay)
            .sortedBy { listOf("hrv", "rhr", "spo2", "resp", "skin").indexOf(it.key).let { i -> if (i < 0) 99 else i } }
    }
    val more = rememberMoreNavigator()
    var trendsOpen by remember { mutableStateOf(false) }
    androidx.compose.runtime.LaunchedEffect(ForgeDesign.openTrends) {
        if (ForgeDesign.openTrends) { ForgeDesign.openTrends = false; trendsOpen = true }
    }
    fun open(dest: MoreDest) = more.push(MoreRoute.Dest(dest))
    var editingTiles by remember { mutableStateOf(false) }
    var chosenTiles by remember { mutableStateOf(VitalTilePrefs.chosen(context)) }
    // The tile the picker swaps ("" adds one), null while the picker is closed.
    var tilePick by remember { mutableStateOf<String?>(null) }
    // A tile opens its own measure, as iOS's `TabRoute.metricSourced`: the vital's own page (`VitalDetailScreen`, the
    // Android side of iOS's `MetricDetailView`), else Explore on that measure, or the measure's own screen. Steps
    // follow the chosen steps source there too.
    var vitalKey by rememberSaveable { mutableStateOf<String?>(null) }
    fun openMeasure(key: String) = when (key) {
        "ageless" -> open(MoreDest.AgeLess); "weight" -> open(MoreDest.Weight); "stress" -> open(MoreDest.Stress)
        in VITAL_PAGES -> vitalKey = VITAL_PAGES.getValue(key)
        else -> {
            com.noop.ui.ExploreLaunch.pendingKey = when (key) {
                "skin" -> "skin_temp"; else -> key
            }
            open(MoreDest.Explore)
        }
    }
    var tileColumns by remember(width) { mutableStateOf(VitalTilePrefs.columns(context, if (width == ForgeWidth.Compact) 2 else 3)) }
    var weeklyOpen by remember { mutableStateOf(false) }
    var cycleOpen by remember { mutableStateOf(false) }
    var cycleLogFirst by remember { mutableStateOf(false) }
    var fullDayOpen by remember { mutableStateOf(false) }
    val selectTab = LocalForgeTabSelect.current

    Column(
        Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(padding)
            .padding(horizontal = ForgeMetrics.screenPadding),
        verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space3),
    ) {
        val openMore = LocalForgeOpenMore.current
        val openSettings = LocalForgeOpenSettings.current ?: openMore
        TabHeader(stringResource(R.string.nav_health), onProfile = { openSettings?.invoke() ?: run { settingsOpen = true } },
                  coach = CoachPage("health", LocalDate.now().toString()), viewModel = viewModel,
                  onSearch = rememberOpenSearch())

        val cycleOn by viewModel.cycleTrackingEnabled.collectAsStateWithLifecycle()
        val periodStarts by viewModel.periodStarts.collectAsStateWithLifecycle()
        // The sections in the wearer's order, arranged by holding one (package 9), as iOS's `healthSection`. The vitals'
        // tiles keep their own hold, which edits the tiles; the vitals' head arranges the page.
        val arrange = rememberPageArrange(com.noop.core.CorePageLayout.HEALTH)
        if (arrange.arranging) {
            ForgeArrangeBoard(arrange)
        } else {
            val sections = arrange.shown
            if ("vitals" !in sections) HealthLiveReadingsRow { open(MoreDest.Live) }
            // The cycle leaves no gap behind its hold while it has nothing to show.
            sections.filter { it != "cycle" || (cycleOn && periodStarts.isNotEmpty()) }.forEach { section ->
                when (section) {
                    "vitals" -> Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
                        Column(Modifier.fillMaxWidth().arrangeHold(arrange).padding(horizontal = ForgeMetrics.space1),
                               verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space1)) {
                            Text(stringResource(R.string.forge_hh_your_vitals), style = Forge.type.headline,
                                 color = Forge.sceneInk.text, modifier = Modifier.semantics { heading() })
                            if (!daysRead) {
                                // Loading is not empty (`ForgeLoadPhase`): a quiet bar where the count will stand.
                                val loadingLabel = stringResource(R.string.forge_a_loading)
                                ForgeLoadingBar(160.dp, 14.dp, Modifier.padding(vertical = 3.dp)
                                    .semantics { contentDescription = loadingLabel })
                            } else Text(vitalRangeHeadline(vitals), style = Forge.type.subhead, color = Forge.sceneInk.secondary)
                        }
                        // No card of its own for a vital outside the range (calm round, 2026-12-18, as iOS): its tile
                        // already says so, and the card showed the same vital a second time above it.
                        HealthLiveReadingsRow { open(MoreDest.Live) }

                        val columns = tileColumns.coerceIn(2, 3)
                        if (editingTiles) VitalsEditHeader(columns, onColumns = { tileColumns = it; VitalTilePrefs.setColumns(context, it) },
                                                           onDone = { editingTiles = false })
                        // The wearer's tiles in their order (iOS `ForgeVitalTileStore`): until edited, the night's vitals as before.
                        val placed = (chosenTiles ?: vitals.map { it.key }).take(VitalTilePrefs.MAX)
                        val editLabel = stringResource(R.string.forge_hv_edit_vitals)
                        val onHold: (() -> Unit)? = if (editingTiles) null else ({ editingTiles = true })
                        fun save(list: List<String>) { chosenTiles = list.distinct().take(VitalTilePrefs.MAX); VitalTilePrefs.setChosen(context, chosenTiles!!) }
                        // Reordering by drag while editing, as iOS's `.draggable` tiles: hold a tile, carry it over another, and the two
                        // trade places at once. Bounds are measured in the window, unclipped, as on Today.
                        val tileBounds = remember { androidx.compose.runtime.mutableStateMapOf<String, androidx.compose.ui.geometry.Rect>() }
                        var carried by remember { mutableStateOf<String?>(null) }
                        var carryOffset by remember { mutableStateOf(androidx.compose.ui.geometry.Offset.Zero) }
                        fun swapUnderCarried() {
                            val key = carried ?: return
                            val from = tileBounds[key] ?: return
                            val centre = from.center + carryOffset
                            val target = tileBounds.entries.firstOrNull { it.key != key && it.value.contains(centre) }?.key ?: return
                            val list = placed.toMutableList()
                            val a = list.indexOf(key); val b = list.indexOf(target)
                            if (a < 0 || b < 0) return
                            list[a] = target; list[b] = key
                            val to = tileBounds[target] ?: return
                            carryOffset -= (to.topLeft - from.topLeft)
                            save(list)
                        }
                        placed.chunked(columns).forEachIndexed { rowIndex, row ->
                            Row(Modifier.fillMaxWidth().height(androidx.compose.foundation.layout.IntrinsicSize.Max).zIndex(if (carried in row) 1f else 0f), horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
                                row.forEachIndexed { col, key ->
                                    val index = rowIndex * columns + col
                                    androidx.compose.runtime.key(key) {
                                    val lifted = carried == key
                                    Box(Modifier.weight(1f).then(Modifier.fillMaxHeight())
                                            .onGloballyPositioned { tileBounds[key] = androidx.compose.ui.geometry.Rect(it.positionInWindow(), it.size.toSize()) }
                                            .zIndex(if (lifted) 1f else 0f)
                                            .graphicsLayer { if (lifted) { translationX = carryOffset.x; translationY = carryOffset.y; scaleX = 1.04f; scaleY = 1.04f } }
                                            .then(if (!editingTiles) Modifier else Modifier.pointerInput(key, placed) {
                                                detectDragGesturesAfterLongPress(
                                                    onDragStart = { carried = key; carryOffset = androidx.compose.ui.geometry.Offset.Zero },
                                                    onDragEnd = { carried = null; carryOffset = androidx.compose.ui.geometry.Offset.Zero },
                                                    onDragCancel = { carried = null; carryOffset = androidx.compose.ui.geometry.Offset.Zero },
                                                    onDrag = { change, amount -> change.consume(); carryOffset += amount; swapUnderCarried() })
                                            })) {
                                        val vital = vitals.firstOrNull { it.key == key }
                                        val tap = { if (editingTiles) tilePick = key else openMeasure(key) }
                                        val interaction = Modifier.fillMaxSize().combinedClickable(
                                            role = Role.Button, onClick = tap, onLongClick = onHold, onLongClickLabel = editLabel)
                                        androidx.compose.runtime.CompositionLocalProvider(LocalForgeLoading provides !daysRead) {
                                            if (vital != null) VitalTile(vital, interaction)
                                            else MeasureTile(viewModel, key, interaction)
                                        }
                                        if (editingTiles) {
                                            RemoveBadge(Modifier.align(Alignment.TopEnd)) { save(placed - key) }
                                            Row(Modifier.align(Alignment.BottomEnd).padding(4.dp)) {
                                                if (index > 0) MoveButton(Icons.AutoMirrored.Rounded.ArrowBack, stringResource(R.string.forge_vt_earlier)) {
                                                    save(placed.toMutableList().apply { add(index - 1, removeAt(index)) })
                                                }
                                                if (index < placed.lastIndex) MoveButton(Icons.AutoMirrored.Rounded.ArrowForward, stringResource(R.string.forge_vt_later)) {
                                                    save(placed.toMutableList().apply { add(index + 1, removeAt(index)) })
                                                }
                                            }
                                        }
                                    }
                                    }
                                }
                                // Outside the editor a last tile takes the rest of its row, as on iOS (design review 2026-11-28);
                                // while editing the grid keeps its columns so a tile can be carried into the gap.
                                if (editingTiles) repeat(columns - row.size) { Spacer(Modifier.weight(1f)) }
                            }
                        }
                        if (editingTiles && placed.size < VitalTilePrefs.MAX) {
                            Row(Modifier.fillMaxWidth().background(colors.surface, androidx.compose.foundation.shape.RoundedCornerShape(22.dp))
                                    .clickable(role = Role.Button) { tilePick = "" }.padding(vertical = 16.dp),
                                horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
                                Icon(Icons.Rounded.AddCircle, contentDescription = null, tint = colors.accent, modifier = Modifier.size(18.dp))
                                Spacer(Modifier.size(6.dp))
                                Text(stringResource(R.string.forge_hv_add), style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = colors.accent)
                            }
                        }
                        // The way back to the Lab switch behind a WHOOP 4.0's blood oxygen (iOS `ForgeSpo2LabNote`).
                        if (!editingTiles) ForgeSpo2LabNote(viewModel)
                        if (!editingTiles) {
                            Box(Modifier.fillMaxWidth().heightIn(min = ForgeTokens.NoopMetrics.controlHeight.dp)
                                .clickable(role = Role.Button, onClickLabel = editLabel) { editingTiles = true },
                                contentAlignment = Alignment.Center) {
                                Text(if (placed.isEmpty()) editLabel else StudioText.t("Hold a tile to edit the grid"),
                                     style = Forge.type.caption, color = Forge.sceneInk.secondary)
                            }
                        }
                        tilePick?.let { replacing ->
                            VitalTilePicker(replacing.ifEmpty { null }, placed, vitals, onPick = { picked ->
                                save(if (replacing.isEmpty()) placed + picked else placed.map { if (it == replacing) picked else it })
                                tilePick = null
                            }, onDismiss = { tilePick = null })
                        }
                        // The daily body and mind measures on the tab itself, as iOS (stress, weight, mood, breathing).
                        if (!editingTiles) ForgeHealthEverydayTiles(viewModel, onWeight = { openMeasure("weight") },
                            onStress = { openMeasure("stress") }, onMood = { openMeasure("mood") },
                            onBreathe = { open(MoreDest.Breathe) })
                    }
                    "cycle" -> Column(Modifier.fillMaxWidth().arrangeHold(arrange)) {
                        // The cycle at a glance, only while cycle tracking is on and a period is logged (iOS `ForgeCycleSummaryCard`).
                        run {
                            if (ForgeDesign.preview) ForgeCycleSummaryCard(viewModel, onOpen = { cycleOpen = true }, onLog = { cycleLogFirst = true; cycleOpen = true })
                            else TodayCycleForge(viewModel)
                        }
                    }
                    "longTerm" -> Column(Modifier.fillMaxWidth().arrangeHold(arrange),
                                         verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
                        // Where the body stands over months, as iOS: AgeLess when it is on, then the last week as rings (the way into
                        // Trends), then the read-backs.
                        Heading(stringResource(R.string.forge_health_long_term))
                        if (MoreDest.AgeLess.shown(context)) AgeLessWideCard { open(MoreDest.AgeLess) }
                        HealthWeekInRings(days) { trendsOpen = true }
                    }
                    "areas" -> Column(Modifier.fillMaxWidth().arrangeHold(arrange)) {
                        // "All in Health" (navigation round 2026-12-17, as iOS's `ForgeHealthAllIn`): everything the tab
                        // holds, one tap each, in place of the Vitals, Body and Mind area pages. The weekly report and
                        // the daily rhythm moved here from the long-term section.
                        ForgeAllInFooter(AllInTab.health) { dest ->
                            when (dest) {
                                MoreDest.HeartDay -> fullDayOpen = true
                                MoreDest.Cycle -> cycleOpen = true
                                MoreDest.Mood -> openMeasure("mood")
                                MoreDest.Trends -> trendsOpen = true
                                MoreDest.WeeklyReport -> weeklyOpen = true
                                else -> open(dest)
                            }
                        }
                    }
                }
            }
            ForgeArrangeFoot(arrange)
        }
        Spacer(Modifier.height(ForgeMetrics.space4))
    }

    if (weeklyOpen) {
        ForgeOverlayPage(onDismiss = { weeklyOpen = false }) {
            ForgeSceneBackdrop(ForgeBackdrop.Canvas) {
                androidx.activity.compose.BackHandler { weeklyOpen = false }
                // A host of its own, so the report keeps its place while a day opens over it.
                ForgeOverlayHost {
                    ForgeWeeklyReportPage(viewModel, onBack = { weeklyOpen = false },
                        onAsk = if (com.noop.ui.BottomBarStyleStore.coachEnabled) { prompt ->
                            com.noop.ui.CoachHandoff.pendingPrompt = prompt; weeklyOpen = false; selectTab(ForgeTab.Coach)
                        } else null)
                }
            }
        }
    }
    // The cycle, from a focus link or the cycle card: the new design's cycle page, the classic tracker otherwise.
    if (cycleOpen && ForgeDesign.preview) {
        ForgeCycleOverlay(viewModel, logFirst = cycleLogFirst, onDismiss = { cycleOpen = false; cycleLogFirst = false })
    } else if (cycleOpen) {
        val v5 by viewModel.v5Signals.collectAsStateWithLifecycle()
        val starts by viewModel.periodStarts.collectAsStateWithLifecycle()
        v5?.cycle?.let { cycle ->
            com.noop.ui.CycleTrackerDialog(result = cycle, starts = starts, onLog = viewModel::logPeriodStart,
                onDelete = viewModel::deletePeriodStart, onDeleteAll = viewModel::deleteAllPeriodStarts,
                onDismiss = { cycleOpen = false })
        } ?: run { cycleOpen = false }
    }
    MoreOverlay(more, viewModel, onOpenSettings = { settingsOpen = true })
    vitalKey?.let { key ->
        // "Ask coach" while the coach is on and may read card figures, as iOS's `CoachCardButton` hides itself
        // otherwise; the page's figures go to the chat, which opens in its tab.
        val coachOn = com.noop.ui.NoopPrefs.coachEnabled(context) && com.noop.ai.AiKeyStore.readConsent(context)
        val purposesOn by produceState(false, coachOn) {
            value = coachOn && withContext(Dispatchers.IO) { com.noop.core.CoreCoach.cardAllowed() }
        }
        val ask: ((String, String) -> Unit)? = if (!purposesOn) null else { title, summary ->
            com.noop.ui.CoachHandoff.pendingCard = title to summary; vitalKey = null; selectTab(ForgeTab.Coach)
        }
        ForgeOverlayPage(onDismiss = { vitalKey = null }) {
            ForgeSceneBackdrop(ForgeBackdrop.Sky) {
                Hosted(null, onBack = { vitalKey = null }) { com.noop.ui.VitalDetailScreen(viewModel, key, ask) }
            }
        }
    }
    if (fullDayOpen) {
        // The whole day's heart rate from the store, as the day-heart card opens it. The Health page's chart holds
        // only the minutes since it opened, which is not what "The whole day, beat by beat" promises.
        ForgeOverlayPage(onDismiss = { fullDayOpen = false }) {
            ForgeSceneBackdrop(ForgeBackdrop.Sky) { com.noop.ui.FullDayChartScreen(vm = viewModel, onBack = { fullDayOpen = false }) }
        }
    }
    if (trendsOpen) {
        // On a backdrop of its own, clear of the system bars, with a way back: drawn bare, the Health tab and the
        // tab bar showed through it.
        ForgeOverlayPage(onDismiss = { trendsOpen = false }) {
            ForgeSceneBackdrop(ForgeBackdrop.Sky) {
                // A host of its own, so Trends keeps its place while a day opens over it.
                ForgeOverlayHost {
                    ForgeTrendsScreen(WindowInsets.systemBars.asPaddingValues(), width, viewModel, onBack = { trendsOpen = false })
                }
            }
        }
    }
    if (settingsOpen) {
        ForgeOverlayPage(onDismiss = { settingsOpen = false }) { ForgeSettings(viewModel, onClose = { settingsOpen = false }) }
    }
}

/**
 * A tab's title and optional date, with the page actions kept together when the header wraps.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun TabHeader(title: String, onProfile: () -> Unit, onSearch: (() -> Unit)? = null, coach: CoachPage? = null,
                      showsDate: Boolean = true, viewModel: com.noop.ui.AppViewModel? = null,
                      onTune: Pair<String, () -> Unit>? = null) {
    FlowRow(
        Modifier.fillMaxWidth().padding(top = ForgeMetrics.space4),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space1),
    ) {
        Column(Modifier.align(Alignment.CenterVertically).padding(end = ForgeMetrics.space1)) {
            Text(title, style = Forge.type.title2.copy(fontWeight = FontWeight.Bold), color = Forge.sceneInk.text,
                 modifier = Modifier.semantics { heading() })
            if (showsDate) {
                val locale = Locale.getDefault()
                val date = com.noop.ui.logicalDayNow().format(DateTimeFormatter.ofPattern(
                    DateFormat.getBestDateTimePattern(locale, "EEEMMMd"), locale))
                Text(date, style = Forge.type.subhead, color = Forge.sceneInk.secondary)
            }
        }
        Row(Modifier.align(Alignment.CenterVertically), verticalAlignment = Alignment.CenterVertically) {
            val openMore = LocalForgeOpenMore.current
            if (viewModel != null && openMore != null) TodayHeaderBattery(viewModel, openMore)
            if (coach != null) ForgeHeaderCoachButton(coach.kind, coach.day)
            if (onSearch != null) {
                Box(Modifier.size(ForgeMetrics.minHitTarget).clickable(role = Role.Button, onClick = onSearch),
                    contentAlignment = Alignment.Center) {
                    HeaderCircle {
                        Icon(Icons.Rounded.Search, contentDescription = stringResource(R.string.forge_more_search),
                             tint = Forge.colors.text, modifier = Modifier.size(HEADER_GLYPH))
                    }
                }
                Spacer(Modifier.size(ForgeMetrics.space1))
            }
            onTune?.let { (label, open) ->
                Box(Modifier.size(ForgeMetrics.minHitTarget).clickable(role = Role.Button, onClick = open),
                    contentAlignment = Alignment.Center) {
                    HeaderCircle {
                        Icon(Icons.Rounded.Tune, contentDescription = label,
                             tint = Forge.colors.text, modifier = Modifier.size(HEADER_GLYPH))
                    }
                }
                Spacer(Modifier.size(ForgeMetrics.space1))
            }
            if (ForgeDesign.preview) HeaderPlusButton()
            HeaderGearButton(stringResource(R.string.forge_qa_profile_settings), onProfile)
        }
    }
}

/** The magnifier's action in the new design: the More page, its search focused. Null in the shipped design. */
@Composable
internal fun rememberOpenSearch(): (() -> Unit)? {
    val openMore = LocalForgeOpenMore.current ?: return null
    return { ForgeDesign.focusSearch = true; openMore() }
}

/** A section's title above its card, as iOS's `ForgeSectionHeading`: bold, sentence case. */
@Composable
private fun Heading(text: String) {
    Text(text, style = Forge.type.headline.copy(fontWeight = FontWeight.Bold), color = Forge.sceneInk.text,
         modifier = Modifier.padding(top = ForgeMetrics.space3))
}

/** One vital: its name, the figure large with the unit small beside it, and its recent course. */
@Composable
private fun VitalTile(v: Vital, modifier: Modifier) {
    val colors = Forge.colors
    // Loading is not empty (`ForgeLoadPhase`, W2-7): before the days' first read a quiet bar, not a dash.
    val phase = ForgeLoadPhase.of(read = !LocalForgeLoading.current, hasValue = v.value != null)
    ForgeCard(modifier, contentPadding = 14.dp) {
        Text(v.label, style = Forge.type.subhead, color = colors.textSecondary, maxLines = 2,
             overflow = TextOverflow.Ellipsis)
        Spacer(Modifier.height(ForgeMetrics.space1))
        if (phase == ForgeLoadPhase.Loading) {
            val loadingLabel = stringResource(R.string.forge_a_loading)
            ForgeLoadingBar(64.dp, 26.dp, Modifier.padding(vertical = 4.dp).semantics { contentDescription = loadingLabel })
        } else Text(
            buildAnnotatedString {
                append(v.value?.let(v.format) ?: "–")
                if (v.value != null && v.unit.isNotEmpty()) {
                    withStyle(Forge.type.footnote.toSpanStyle().copy(color = colors.textSecondary)) { append(" " + v.unit) }
                }
            },
            // The figure at 22 rather than 34, and the course as a thin line in the page's accent rather than each
            // vital's own colour (calm round, 2026-12-18, as iOS's `ForgeMetricTile`).
            style = Forge.type.heroNumber.copy(fontSize = 22.sp), color = colors.text, maxLines = 1,
        )
        Spacer(Modifier.height(ForgeMetrics.space2))
        vitalRecencyText(v)?.let { Text(it, style = Forge.type.caption, color = colors.textSecondary) }
        if (v.value != null && v.sparkline.size > 1) Sparkline(v.sparkline, color = forgeTabTint(ForgeTab.Health), area = ForgeDesign.preview,
                                            endDot = ForgeDesign.preview, lineWidth = 1.5.dp)
        VitalBadge(v)
    }
}

/**
 * The judgement under a vital tile, as iOS's `ForgeBadge`: in the wearer's range or the typical one, off it,
 * or "Estimated" for the strap's blood-oxygen figure. Nothing for an empty tile or the raw optical reading.
 */
@Composable
private fun VitalBadge(v: Vital) {
    if (v.banding.band == VitalBands.Band.NO_DATA) return
    val colors = Forge.colors
    val personal = v.banding.basis == VitalBands.Basis.PERSONAL
    val inRange = v.banding.band == VitalBands.Band.IN_RANGE
    val (text, tint) = when {
        v.isEstimate -> stringResource(R.string.forge_h_badge_estimated) to colors.textSecondary
        inRange -> stringResource(if (personal) R.string.forge_h_badge_in_range else R.string.forge_h_badge_typical) to colors.chargeInk
        else -> stringResource(if (personal) R.string.forge_h_off_baseline else R.string.forge_h_off_typical) to colors.effortInk
    }
    Spacer(Modifier.height(ForgeMetrics.space2))
    // Words in the state's ink without a chip, as iOS's `ForgeBadge`; a long verdict wraps at a large font scale.
    Text(text, style = Forge.type.footnote.copy(fontWeight = FontWeight.SemiBold), color = tint)
}

/** The wearer's vital tiles in order and the tiles per row, as iOS's `ForgeVitalTileStore` keeps them (same keys). */
internal object VitalTilePrefs {
    private const val CHOSEN = "forge.health.vitalTiles"
    private const val COLUMNS = "forge.health.vitalColumns"
    const val MAX = 9
    /** Every tile the grid can show, as iOS's `ForgeVitalTile`: the nightly vitals, then the measures beside them. */
    val vitalKeys = listOf("hrv", "rhr", "spo2", "resp", "skin")
    val measureKeys = listOf("ageless", "vo2max", "weight", "stress", "steps")
    /** Null until the wearer edits the tiles. */
    fun chosen(context: android.content.Context): List<String>? =
        NoopPrefs.of(context).getString(CHOSEN, null)?.split(",")?.filter { it in vitalKeys || it in measureKeys }
    fun setChosen(context: android.content.Context, keys: List<String>) =
        NoopPrefs.of(context).edit().putString(CHOSEN, keys.joinToString(",")).apply()
    fun columns(context: android.content.Context, fallback: Int): Int = NoopPrefs.of(context).getInt(COLUMNS, fallback)
    fun setColumns(context: android.content.Context, n: Int) = NoopPrefs.of(context).edit().putInt(COLUMNS, n).apply()
}

@Composable
private fun measureTitle(key: String): String = when (key) {
    "ageless" -> "AgeLess"; "vo2max" -> stringResource(R.string.forge_vt_vo2); "weight" -> stringResource(R.string.forge_vt_weight)
    "stress" -> stringResource(R.string.forge_vt_stress); else -> stringResource(R.string.forge_vt_steps)
}

/** A measure beside the vitals, its latest value and two months as a line (iOS `ForgeHealthMeasureTile`). */
@Composable
private fun MeasureTile(viewModel: AppViewModel, key: String, modifier: Modifier) {
    val context = LocalContext.current
    val colors = Forge.colors
    val revision by com.noop.core.CoreShadow.dataRevision.collectAsState()
    // Opens on the series the tile read last (`ForgeTabCache`), so a return to the tab draws it at once and a refresh
    // keeps it on screen. Without one, the tile is loading until the series has come back once (W2-7), not
    // "No data yet" (`ForgeLoadPhase`).
    val cacheKey = "health.measure.$key.${viewModel.activeStrapId}"
    val cached = remember(cacheKey) { ForgeTabCache.get<Any>(cacheKey) != null }
    val points by produceCachedState(cacheKey, emptyList<Pair<String?, Double>>(), key, revision) {
        kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
            if (key == "ageless") runCatching { com.noop.core.CoreAgeLess.snapshot(context)?.weeks?.map { null to it.age } }.getOrNull().orEmpty()
            // The measured VO₂max (`MeasuredVO2` in the core: entered, Health Connect), never NOOP's estimate.
            else if (key == "vo2max") runCatching {
                com.noop.core.CoreTile.history("vo2max", manualVO2 = com.noop.core.CoreTile.manualVO2(context)).let { it.days.zip(it.values) }
            }.getOrDefault(emptyList())
            else {
                val (k, src) = when (key) { "weight" -> "weight" to "noop-weight"
                                            "stress" -> "stress" to "my-whoop"; else -> "steps" to "my-whoop" }
                val today = LocalDate.now()
                runCatching { viewModel.repo.resolvedSeries(k, src, today.minusDays(60).toString(), today.toString(), strapDeviceId = viewModel.activeStrapId).points.map { it.day to it.value } }
                    .getOrDefault(emptyList())
            }
        }
    }
    val read = cached || ForgeTabCache.isRead(cacheKey)
    val values = points.map { it.second }
    val last = values.lastOrNull().takeIf { key != "steps" || com.noop.ui.isRunningDay(points.lastOrNull()?.first) }
    val units = UnitPrefs.system(context)
    val text = last?.let { v -> when (key) {
        "weight" -> "%.1f".format(java.util.Locale.getDefault(), com.noop.ui.UnitFormatter.massValue(v, units))
        "stress" -> stressWord(v)
        "steps" -> java.text.NumberFormat.getIntegerInstance().format(Math.round(v))
        "ageless" -> Math.round(v).toString()
        "weight" -> "%.1f".format(java.util.Locale.getDefault(), com.noop.ui.UnitFormatter.mass(v, units))
        else -> "%.1f".format(java.util.Locale.getDefault(), v)
    } }
    val unit = when (key) { "weight" -> com.noop.ui.UnitFormatter.massUnit(units); "ageless" -> stringResource(R.string.forge_vt_years); else -> null }
    val tint = when (key) { "vo2max" -> colors.charge; "weight" -> colors.rest; "stress" -> colors.effort; "ageless" -> colors.accent; else -> colors.charge }
    androidx.compose.runtime.CompositionLocalProvider(LocalForgeLoading provides !read) {
        MetricTile(Icons.Rounded.MonitorHeart, tint, measureTitle(key), text, unit, stringResource(R.string.forge_no_data),
                   modifier,
                   below = values.takeIf { it.size > 1 }?.let { v -> @Composable {
                       KeyTileSpark(v.takeLast(60), forgeTabTint(ForgeTab.Health), lineWidth = 1.5.dp) } })
    }
}

@Composable
private fun MoveButton(icon: androidx.compose.ui.graphics.vector.ImageVector, label: String, onClick: () -> Unit) {
    Box(Modifier.padding(2.dp).size(26.dp).background(Forge.colors.textSecondary, CircleShape).clickable(role = Role.Button, onClick = onClick),
        contentAlignment = Alignment.Center) {
        Icon(icon, label, tint = Forge.colors.surface, modifier = Modifier.size(14.dp))
    }
}

/** The tiles to add or to swap [replacing] for, as iOS's picker: Vitals, then Measures; placed ones are ticked. */
@Composable
private fun VitalTilePicker(replacing: String?, placed: List<String>, vitals: List<Vital>, onPick: (String) -> Unit, onDismiss: () -> Unit) {
    val colors = Forge.colors
    androidx.compose.ui.window.Dialog(onDismissRequest = onDismiss) {
        Column(Modifier.background(colors.surface, androidx.compose.foundation.shape.RoundedCornerShape(20.dp)).padding(20.dp)
                   .verticalScroll(rememberScrollState())) {
            Text(replacing?.let { r -> stringResource(R.string.forge_vt_swap, vitals.firstOrNull { it.key == r }?.label ?: measureTitle(r)) }
                     ?: stringResource(R.string.forge_hv_add), style = Forge.type.headline, color = colors.text)
            listOf(R.string.forge_vt_vitals to VitalTilePrefs.vitalKeys.filter { k -> vitals.any { it.key == k } },
                   R.string.forge_vt_measures to VitalTilePrefs.measureKeys.filter { it != "ageless" || MoreDest.AgeLess.shown(LocalContext.current) })
                .forEach { (header, keys) ->
                    Text(stringResource(header), style = Forge.type.overline, color = colors.textSecondary,
                         modifier = Modifier.padding(top = ForgeMetrics.space4, bottom = ForgeMetrics.space2))
                    keys.forEach { k ->
                        val isPlaced = k in placed
                        Row(Modifier.fillMaxWidth().clickable(enabled = !isPlaced, role = Role.Button) { onPick(k) }.padding(vertical = 10.dp),
                            verticalAlignment = Alignment.CenterVertically) {
                            Text(vitals.firstOrNull { it.key == k }?.label ?: measureTitle(k), style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold),
                                 color = colors.text, modifier = Modifier.weight(1f))
                            Icon(if (isPlaced) Icons.Rounded.CheckCircle else Icons.Rounded.AddCircle, contentDescription = null,
                                 tint = if (isPlaced) colors.textTertiary else colors.accent)
                        }
                    }
                }
            Text(stringResource(R.string.forge_hv_done), style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = colors.accent,
                 modifier = Modifier.align(Alignment.End).clickable(role = Role.Button, onClick = onDismiss).padding(top = ForgeMetrics.space3))
        }
    }
}

/** "Edit Vitals" with Done and the tiles per row, as iOS's editing header. */
@Composable
private fun VitalsEditHeader(columns: Int, onColumns: (Int) -> Unit, onDone: () -> Unit) {
    val colors = Forge.colors
    ForgeCard(Modifier.fillMaxWidth()) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(R.string.forge_hv_edit_vitals), style = Forge.type.headline, color = colors.text, modifier = Modifier.weight(1f))
            Text(stringResource(R.string.forge_hv_done), style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = androidx.compose.ui.graphics.Color.White,
                 modifier = Modifier.background(colors.accent, CircleShape).clickable(role = Role.Button, onClick = onDone)
                     .padding(horizontal = 16.dp, vertical = 8.dp))
        }
        Spacer(Modifier.height(ForgeMetrics.space3))
        Text(stringResource(R.string.forge_hv_per_row), style = Forge.type.footnote.copy(fontWeight = FontWeight.SemiBold), color = colors.textSecondary)
        Spacer(Modifier.height(ForgeMetrics.space1))
        Row(Modifier.fillMaxWidth().background(colors.inset, androidx.compose.foundation.shape.RoundedCornerShape(9.dp)).padding(2.dp)) {
            listOf(2, 3).forEach { n ->
                Text(n.toString(), style = Forge.type.footnote.copy(fontWeight = FontWeight.SemiBold), color = colors.text,
                     textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                     modifier = Modifier.weight(1f).background(if (n == columns) colors.surface else androidx.compose.ui.graphics.Color.Transparent,
                                                               androidx.compose.foundation.shape.RoundedCornerShape(7.dp))
                         .clickable(role = Role.Tab) { onColumns(n) }.padding(vertical = 6.dp))
            }
        }
    }
}

/** The small cross in a tile's corner while editing. */
@Composable
private fun RemoveBadge(modifier: Modifier, onClick: () -> Unit) {
    Box(modifier.padding(4.dp).size(26.dp).background(Forge.colors.textSecondary, CircleShape)
            .clickable(role = Role.Button, onClick = onClick), contentAlignment = Alignment.Center) {
        Icon(Icons.Rounded.Close, stringResource(R.string.forge_hv_remove), tint = Forge.colors.surface, modifier = Modifier.size(14.dp))
    }
}


/**
 * One menu row, iOS's `ForgeRow` value for value: the symbol on its hue's tile ([ForgeMenuIcon], the menu-colour rule
 * of 2026-12-18), 12 to a 16 semibold title over a 13 subtitle, 16 by 12 of padding, a chevron. A divider between two
 * of these starts at [MenuRowLabelInset], under the title.
 */
@Composable
internal fun HealthLinkRow(icon: androidx.compose.ui.graphics.vector.ImageVector, tint: androidx.compose.ui.graphics.Color,
                           title: String, subtitle: String?, onClick: () -> Unit) {
    val colors = Forge.colors
    Row(Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = onClick)
            .padding(horizontal = ForgeMetrics.space4, vertical = ForgeMetrics.space3),
        verticalAlignment = Alignment.CenterVertically) {
        ForgeMenuIcon(icon, tint, MenuTileSize)
        Spacer(Modifier.size(ForgeMetrics.space3))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
            Text(title, style = Forge.type.body.copy(fontSize = 16.sp, fontWeight = FontWeight.SemiBold), color = colors.text)
            // As many lines as it takes: a German sentence does not fit the English one's.
            subtitle?.let { Text(it, style = Forge.type.footnote, color = colors.textSecondary) }
        }
        Spacer(Modifier.size(ForgeMetrics.space2))
        Icon(Icons.Rounded.ChevronRight, contentDescription = null, tint = colors.textTertiary, modifier = Modifier.size(18.dp))
    }
}

/** Vital tiles whose measure has a page of its own, by tile key, to the page's key. */
private val VITAL_PAGES = mapOf("rhr" to "rhr", "hrv" to "hrv", "resp" to "resp", "skin" to "skin",
                                "spo2" to "spo2", "steps" to "steps_est")
