@file:OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
package com.noop.ui.forge

import com.noop.core.ChartFigure
import androidx.compose.material.icons.automirrored.rounded.ArrowForward
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInWindow
import android.text.format.DateFormat
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.layout.systemBars
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Notifications
import androidx.compose.material.icons.rounded.Tune
import androidx.compose.material.icons.automirrored.rounded.DirectionsRun
import androidx.compose.material.icons.rounded.EditNote
import androidx.compose.material.icons.rounded.GridView
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.CalendarMonth
import androidx.compose.material.icons.rounded.LocalFireDepartment
import androidx.compose.material.icons.rounded.Air
import androidx.compose.material.icons.rounded.Bedtime
import androidx.compose.material.icons.rounded.DirectionsWalk
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.MonitorHeart
import androidx.compose.material.icons.rounded.WaterDrop
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.produceState
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.background
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.noop.R
import com.noop.core.StudioText
import kotlinx.coroutines.launch
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.rememberCoroutineScope
import com.noop.core.CoreGoals
import com.noop.core.CoreRead
import com.noop.core.CoreScoreDay
import com.noop.ui.AppViewModel
import com.noop.ui.TodayLayoutPrefs
import com.noop.ui.TodaySection
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.roundToInt

/** Date patterns: CLDR skeletons and symbols, not text. */
private const val WEEKDAY_PATTERN = "EEEE"
/** The disclosure mark after a score label; a symbol, not text. */
private const val CHEVRON = " ›"
internal const val DAY_MONTH_SKELETON = "EEEdMMM"
/** The date under the new design's Today title: weekday, day and month. */
private const val WEEKDAY_DAY_MONTH_SKELETON = "EEEMMMd"

/** One day's values as the Today screen shows them; [CoreRead.Day] or nothing. */
data class TodayModel(val date: LocalDate, val day: CoreRead.Day?, val baselines: Map<CoreRead.Metric, Double> = emptyMap())

/** The metrics whose tile shows a change against the week before: the scores and vitals iOS compares to normal. */
internal val baselineMetrics = listOf(CoreRead.Metric.Charge, CoreRead.Metric.Rest, CoreRead.Metric.Hrv,
                                      CoreRead.Metric.RestingHr, CoreRead.Metric.RespRate)

/** A tile's change against its baseline: "±0" inside the rounding step, else an arrow and the signed change. */
fun deltaText(value: Double?, baseline: Double?, decimals: Int): String? {
    if (value == null || baseline == null) return null
    val step = if (decimals == 0) 0.5 else 0.05
    val d = value - baseline
    if (kotlin.math.abs(d) < step) return "±0"
    val number = if (decimals == 0) d.roundToInt().toString() else "%.${decimals}f".format(d)
    return if (d > 0) "↗ +$number" else "↘ $number"
}

/**
 * Fork (DX23876), Android plan E-3: Today on the shared core. The hero card with Charge, Effort and Rest as
 * glowing rings, then the key metrics. Values come from [CoreRead]; a value the store does not have says so.
 */
@Composable
fun ForgeTodayScreen(padding: PaddingValues, width: ForgeWidth, viewModel: AppViewModel) {
    val context = LocalContext.current
    // The logical day, as the classic Today and iOS: past midnight the night still belongs to the evening before,
    // and a calendar date would open an empty new day until morning (#144).
    var date by rememberSaveable { mutableStateOf(com.noop.ui.logicalDayNow().toEpochDay()) }
    // Opens on the figures Today showed last (`ForgeTabCache`) and reads again behind them.
    var model by remember { mutableStateOf(ForgeTabCache.get<TodayModel>("today")?.takeIf { it.date.toEpochDay() == date }) }
    // Read again whenever the core's data changes (a sync, an import, a new steps source) while Today stays open,
    // not only when the day changes: the rings and tiles kept the figures of the moment the page opened.
    val coreRevision by com.noop.core.CoreShadow.dataRevision.collectAsState()
    LaunchedEffect(date, coreRevision) {
        val d = LocalDate.ofEpochDay(date)
        // The first read of the process is the core's first snapshot (`NoopTrace`, W2-7): the store's open included.
        com.noop.NoopTrace.firstSnapshotBegan()
        model = ForgeTabCache.put("today", withContext(Dispatchers.IO) {
            CoreRead.open(context)
            val from = d.minusDays(7).toString(); val to = d.minusDays(1).toString()
            // The day and the five baselines are asked for together: each read waits its turn on the core's store,
            // and one after the other they waited six turns.
            kotlinx.coroutines.coroutineScope {
                val day = async { CoreRead.day(d.toString()) }
                val baselines = baselineMetrics.map { m ->
                    async { CoreRead.series(m, from, to).map { it.value }.takeIf { it.isNotEmpty() }?.let { m to it.average() } }
                }.awaitAll().filterNotNull().toMap()
                TodayModel(d, day.await(), baselines)
            }
        })
        com.noop.NoopTrace.firstSnapshotLoaded()
        // The day is on screen with the next frame: cold start to Today's values ends there, once.
        com.noop.NoopTrace.nextFrame()
        com.noop.NoopTrace.todayValuesShown()
    }
    val today = com.noop.ui.logicalDayNow()
    val shown = LocalDate.ofEpochDay(date)
    var customizing by remember { mutableStateOf<TodayCustomizationDestination?>(null) }
    var layoutRevision by remember { mutableIntStateOf(0) }
    val sections = remember(layoutRevision) {
        TodayLayoutDefaults.visibleSections(TodayLayoutPrefs.orderRaw(context), TodayLayoutPrefs.hiddenRaw(context))
    }
    var quickActions by remember { mutableStateOf(false) }
    var logOpen by remember { mutableStateOf(false) }
    var addingWorkout by remember { mutableStateOf(false) }
    var settingStatus by remember { mutableStateOf(false) }
    var settingsOpen by remember { mutableStateOf(false) }
    var devicesOpen by remember { mutableStateOf(false) }
    // The Strap tile opens the strap's battery page, as iOS's `TabRoute.battery` (2026-11-30).
    var batteryOpen by remember { mutableStateOf(false) }
    var jetLagOpen by remember { mutableStateOf(false) }
    // The metric page a "Your cards" row opens, so each card reaches its own figure (#40).
    var cardMetric by remember { mutableStateOf<CoreRead.Metric?>(null) }
    var startWorkout by remember { mutableStateOf(false) }
    var liveWorkout by remember { mutableStateOf(false) }
    var liveSession by remember { mutableStateOf(false) }
    var arranging by remember { mutableStateOf<String?>(null) }
    var updatesOpen by remember { mutableStateOf(false) }
    // The bell's count follows the inbox as it changes; Today is drawn again only when the number moves.
    val unreadUpdates by remember {
        val inbox = com.noop.ui.UpdateStore.from(context)
        derivedStateOf { inbox.unreadCount }
    }
    var dayPicker by remember { mutableStateOf(false) }
    var editingWidgets by remember { mutableStateOf(false) }
    val more = rememberMoreNavigator()
    // A weight widget's tap opens the weight page here, once (`WeightNavigation`).
    val openWeight by com.noop.widget.WeightNavigation.open.collectAsState()
    LaunchedEffect(openWeight) {
        if (openWeight) {
            com.noop.widget.WeightNavigation.open.value = false
            more.push(MoreRoute.Dest(MoreDest.Weight))
        }
    }
    val openBreathe by com.noop.notif.StressCheckInNotifier.openBreathe.collectAsState()
    LaunchedEffect(openBreathe) {
        if (openBreathe) {
            com.noop.notif.StressCheckInNotifier.openBreathe.value = false
            more.push(MoreRoute.Dest(MoreDest.Breathe))
        }
    }
    val openJournal by com.noop.notif.JournalNavigation.open.collectAsState()
    LaunchedEffect(openJournal) {
        if (openJournal) {
            com.noop.notif.JournalNavigation.open.value = false
            more.push(MoreRoute.Dest(MoreDest.Journal))
        }
    }
    val selectTab = LocalForgeTabSelect.current
    val openMore = LocalForgeOpenMore.current
    val openSettings = LocalForgeOpenSettings.current
    // A help topic's "Show me" lands here (`ForgeHelpRequest`, iOS `RootTabView`'s help funnel): each place it can name.
    var helpSettingsSub by remember { mutableStateOf<ForgeSettingsSub?>(null) }
    var helpSettingsPage by remember { mutableStateOf<ForgeSettingsPage?>(null) }
    val helpTarget = ForgeHelpRequest.target
    val openCoachFromInbox = LocalForgeOpenCoach.current
    // The tour on Today (`HelpTour` in the core): a step is done when the wearer does it, so each of these marks one.
    val coachOn = com.noop.ui.BottomBarStyleStore.coachEnabled
    var tourRevision by remember { mutableIntStateOf(0) }
    val tourScope = rememberCoroutineScope()
    fun markTour(topic: String) {
        tourScope.launch {
            withContext(Dispatchers.IO) { com.noop.core.CoreHelpTour.mark(topic, coachOn) }
            tourRevision++
        }
    }
    LaunchedEffect(editingWidgets) { if (editingWidgets) markTour("editTiles") }
    LaunchedEffect(updatesOpen) { if (updatesOpen) markTour("bell") }
    LaunchedEffect(logOpen, startWorkout) { if (logOpen || startWorkout) markTour("logEntry") }
    // The plus of another tab's header (navigation round 2026-12-17) moves here and opens the Log sheet.
    LaunchedEffect(ForgeLogRequest.pending) { if (ForgeLogRequest.pending) { ForgeLogRequest.pending = false; com.noop.NoopTrace.plusSheetBegan(); logOpen = true } }
    LaunchedEffect(helpTarget) {
        val target = helpTarget ?: return@LaunchedEffect
        ForgeHelpRequest.target = null
        when (target) {
            "todayEdit" -> editingWidgets = true
            "updates" -> updatesOpen = true
            "status" -> settingStatus = true
            "add" -> logOpen = true
            // The devices themselves, as iOS's `router.openDevices()`; the strap's own page is one of them.
            "devices" -> helpSettingsSub = ForgeSettingsSub.Devices
            "momentum" -> more.push(MoreRoute.Dest(MoreDest.Momentum))
            "goals" -> more.push(MoreRoute.Dest(MoreDest.Goals))
            "sleep" -> selectTab(ForgeTab.Sleep)
            // The weekly review leads to the trends, which the new design keeps on the Health tab, as iOS does.
            "trends" -> selectTab(ForgeTab.Health)
            "metricHRV" -> selectTab(ForgeTab.Health)
            "dataSources" -> helpSettingsSub = ForgeSettingsSub.DataSources
            "backupSync" -> helpSettingsSub = ForgeSettingsSub.BackupSync
            "coachSettings" -> helpSettingsPage = ForgeSettingsPage.Coach
            "settingsHelp" -> helpSettingsPage = ForgeSettingsPage.Help
            else -> Unit
        }
    }
    if (quickActions) {
        ForgeQuickActionSheet(viewModel, onDismiss = { quickActions = false }) { action ->
            quickActions = false
            when (action) {
                QuickAction.Battery -> openMore?.invoke() ?: selectTab(ForgeTab.More)
                QuickAction.Live -> more.push(MoreRoute.Dest(MoreDest.Live))
                QuickAction.Workout -> startWorkout = true
                QuickAction.Journal -> more.push(MoreRoute.Dest(MoreDest.Journal))
                QuickAction.Breathe -> more.push(MoreRoute.Dest(MoreDest.Breathe))
                QuickAction.Goals -> more.push(MoreRoute.Dest(MoreDest.Goals))
                QuickAction.Food -> { FoodArrival.requestAdd(); more.push(MoreRoute.Dest(MoreDest.Food)) }
                QuickAction.LiveSession -> liveSession = true
                QuickAction.CustomizeToday ->
                    if (ForgeDesign.preview) editingWidgets = true else customizing = TodayCustomizationDestination.Today
            }
        }
    }
    // The new design's "+" opens the Log sheet, as iOS's `ForgeLogSheet`: each choice goes to a screen that exists.
    // Log by photo (iOS `coachPhoto`): the picked image goes to the coach with one question, then the chat opens.
    val photoQuestion = stringResource(R.string.forge_log_photo_question)
    val photoContext = LocalContext.current
    val photoScope = rememberCoroutineScope()
    val coachPhoto = androidx.activity.compose.rememberLauncherForActivityResult(
        androidx.activity.result.contract.ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) photoScope.launch {
            withContext(Dispatchers.IO) { coachPhotoPng(photoContext, uri)?.let { com.noop.core.CoreCoach.sendPhoto(it, photoQuestion) } }
            selectTab(ForgeTab.Coach)
        }
    }
    if (logOpen) {
        val coachOn = com.noop.ui.BottomBarStyleStore.coachEnabled
        val photos by androidx.compose.runtime.produceState(false, coachOn) {
            value = coachOn && withContext(Dispatchers.IO) { com.noop.core.CoreCoach.acceptsPhotos() }
        }
        ForgeLogSheet(coachOn = coachOn, onDismiss = { logOpen = false }, coachPhotos = photos, repo = viewModel.repo) { choice ->
            logOpen = false
            when (choice) {
                ForgeLogChoice.CoachWrite, ForgeLogChoice.CoachSpeak -> selectTab(ForgeTab.Coach)
                ForgeLogChoice.CoachPhoto -> coachPhoto.launch(androidx.activity.result.PickVisualMediaRequest(
                    androidx.activity.result.contract.ActivityResultContracts.PickVisualMedia.ImageOnly))
                // "Add workout" is for one that already happened; "Start workout" starts a live one, or returns to it.
                ForgeLogChoice.Workout -> addingWorkout = true
                ForgeLogChoice.StartWorkout -> if (viewModel.activeWorkout.value != null) liveWorkout = true else startWorkout = true
                ForgeLogChoice.Weight -> more.push(MoreRoute.Dest(MoreDest.Weight))
                ForgeLogChoice.Status -> settingStatus = true
                ForgeLogChoice.Journal -> more.push(MoreRoute.Dest(MoreDest.Journal))
                ForgeLogChoice.Drink -> more.push(MoreRoute.Dest(MoreDest.Hydration))
                ForgeLogChoice.Food -> { FoodArrival.requestAdd(); more.push(MoreRoute.Dest(MoreDest.Food)) }
                ForgeLogChoice.Sleep -> { SleepArrival.requestAdd(); selectTab(ForgeTab.Sleep) }
                ForgeLogChoice.LabMarkers -> more.push(MoreRoute.Dest(MoreDest.Biomarkers))
                ForgeLogChoice.Breathe -> more.push(MoreRoute.Dest(MoreDest.Breathe))
                ForgeLogChoice.LiveHeartRate -> more.push(MoreRoute.Dest(MoreDest.Live))
                // The sheet already started or ended the fast; the Nutrition page shows its clock.
                ForgeLogChoice.Fasting -> more.push(MoreRoute.Dest(MoreDest.Food))
            }
        }
    }
    if (settingStatus) ForgeActivityStatusSheetHost(onDismiss = { settingStatus = false })
    if (addingWorkout) com.noop.ui.ManualWorkoutDialog(editing = null, onDismiss = { addingWorkout = false },
        onSave = { row, replacing -> viewModel.saveManualWorkout(row, replacing); addingWorkout = false })
    if (liveSession) ForgeLiveSessionCover(viewModel, onClose = { liveSession = false })
    MoreOverlay(more, viewModel, onOpenSettings = { settingsOpen = true })
    ForgeJetLagOverlay(jetLagOpen) { jetLagOpen = false }
    if (batteryOpen) {
        ForgeOverlayPage(onDismiss = { batteryOpen = false }) {
            androidx.activity.compose.BackHandler { batteryOpen = false }
            ForgeSceneBackdrop(ForgeBackdrop.Sky) {
                ForgeStrapBatteryPage(viewModel, onBack = { batteryOpen = false },
                                      onDevices = { batteryOpen = false; devicesOpen = true })
            }
        }
    }
    if (devicesOpen) {
        ForgeOverlayPage(onDismiss = { devicesOpen = false }) {
            ForgeSettings(viewModel, onClose = { devicesOpen = false }, initialPage = ForgeSettingsPage.Strap)
        }
    }
    ForgeMetricDetail(cardMetric, viewModel) { cardMetric = null }
    if (helpSettingsSub != null || helpSettingsPage != null) {
        val close = { helpSettingsSub = null; helpSettingsPage = null }
        ForgeOverlayPage(onDismiss = close) {
            ForgeSettings(viewModel, onClose = close, initialPage = helpSettingsPage, initialSub = helpSettingsSub)
        }
    }
    if (settingsOpen) {
        ForgeOverlayPage(onDismiss = { settingsOpen = false }) { ForgeSettings(viewModel, onClose = { settingsOpen = false }) }
    }
    // The workout picker, then the live workout once one runs, as the Training tab opens them.
    if (startWorkout) {
        com.noop.ui.StartWorkoutSheet(vm = viewModel, onDismiss = {
            startWorkout = false
            if (viewModel.activeWorkout.value != null) liveWorkout = true
        })
    }
    if (liveWorkout) {
        androidx.compose.ui.window.Dialog(onDismissRequest = { liveWorkout = false },
            properties = androidx.compose.ui.window.DialogProperties(usePlatformDefaultWidth = false)) {
            com.noop.ui.LiveWorkoutScreen(vm = viewModel, onClose = { liveWorkout = false })
        }
    }
    if (dayPicker) ForgeDayPicker(shown, onPick = { date = it.toEpochDay() }, onDismiss = { dayPicker = false })
    if (updatesOpen) {
        // On a backdrop of its own and clear of the system bars: drawn bare, Today showed through the inbox and its
        // title sat under the clock.
        ForgeOverlayPage(onDismiss = { updatesOpen = false }) {
            ForgeSceneBackdrop(ForgeBackdrop.Sky) {
                androidx.compose.foundation.layout.Box(Modifier.windowInsetsPadding(WindowInsets.systemBars)) {
                    Column {
                        PageTitle(null, onBack = { updatesOpen = false })
                        // In the Forge colours, as the iPhone's inbox: its links and button were the classic green.
                        ForgeHostedClassic {
                            com.noop.ui.UpdatesInboxScreen(store = com.noop.ui.UpdateStore.from(context), onClose = { updatesOpen = false },
                                                           onDeepLink = { key ->
                                                               updatesOpen = false
                                                               // A coach message opens the coach on the chat it set up;
                                                               // the other message keys ("devices", "backupSync") are help targets.
                                                               if (key == "coach") openCoachFromInbox?.invoke(null)
                                                               else ForgeHelpRequest.target = key
                                                           }, onRestore = {})
                        }
                    }
                }
            }
        }
    }
    arranging?.let { dashboard ->
        ForgeOverlayPage(onDismiss = { arranging = null }) { ForgeDashboardArrange(dashboard) { saved -> arranging = null; if (saved) layoutRevision++ } }
    }
    customizing?.let { destination ->
        ForgeOverlayPage(onDismiss = { customizing = null }) {
            ForgeTodayCustomization(destination) { saved -> customizing = null; if (saved) layoutRevision++ }
        }
    }
    val drawSection: @Composable (TodaySection) -> Unit = { section ->
            when (section) {
                TodaySection.HERO -> Hero(model?.day, width)
                TodaySection.SYNTHESIS -> if (shown == today) {
                    // The status pills sit above the Momentum card, as in `LiquidTodayView.synthesisSection`.
                    Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
                        var breakdown by remember { mutableStateOf(false) }
                        TodayStatusPills(onReadiness = { breakdown = true })
                        ForgeTodayMomentum(viewModel)
                        if (breakdown) ChargeBreakdownHost(viewModel, onDismiss = { breakdown = false })
                    }
                }
                TodaySection.GOALS -> if (shown == today) TodayGoals()
                TodaySection.COACH -> if (shown == today) ForgeTodayCoach(viewModel)
                TodaySection.HEART_RATE -> HeartCard(viewModel, shown, live = shown == today)
                TodaySection.KEY_METRICS -> ForgeKeyMetrics(model, revision = layoutRevision,
                                                            onEdit = { customizing = TodayCustomizationDestination.KeyMetrics })
                TodaySection.ENERGY -> if (shown == today) TodayEnergy()
                // The sections ryanbr's Today drew and Forge Today had dropped (E-3f), as `LiquidTodayView` shows them.
                TodaySection.TRAINING_LOAD -> if (shown == today) TodayTrainingLoadForge { more.push(MoreRoute.Dest(MoreDest.TrainingLoad)) }
                TodaySection.WORKOUTS -> TodayWorkoutsForge(viewModel, onOpenAll = { more.push(MoreRoute.Dest(MoreDest.Workouts)) })
                TodaySection.RECOVERY_VITALS -> TodayRecoveryVitalsForge(viewModel) { more.push(MoreRoute.Dest(MoreDest.Health)) }
                // Each card opens ITS figure's page, as the classic dashboard does: the shell used to throw
                // the card's key away and push Health for every one of them (#40). A card the core keeps no
                // day series for still opens Health, which is where that figure lives.
                TodaySection.YOUR_CARDS -> if (shown == today) TodayYourCardsForge(viewModel,
                    onOpenMetric = { key ->
                        forgeMetricForCardKey(key)?.let { cardMetric = it } ?: more.push(MoreRoute.Dest(MoreDest.Health))
                    }, onOpenSleep = { selectTab(ForgeTab.Sleep) },
                    onOpenStress = { more.push(MoreRoute.Dest(MoreDest.Stress)) },
                    onOpenHydration = { more.push(MoreRoute.Dest(MoreDest.Hydration)) },
                    onOpenCoach = { more.push(MoreRoute.Dest(MoreDest.Coach)) },
                    onCustomise = { customizing = TodayCustomizationDestination.Today })
                TodaySection.MENSTRUAL_CYCLE -> if (shown == today) TodayCycleForge(viewModel)
                TodaySection.JOURNAL -> if (shown == today) TodayJournalForge(viewModel) { more.push(MoreRoute.Dest(MoreDest.Journal)) }
                TodaySection.ADDED_CARDS -> if (shown == today) TodayAddedCardsForge(viewModel,
                    onOpenMetric = { key ->
                        forgeMetricForCardKey(key)?.let { cardMetric = it } ?: more.push(MoreRoute.Dest(MoreDest.Health))
                    }, onOpenSleep = { selectTab(ForgeTab.Sleep) },
                    onOpenStress = { more.push(MoreRoute.Dest(MoreDest.Stress)) })
                // As on iOS: the guided session starts from the quick actions, Data Sources lives in Settings.
                TodaySection.LIVE_SESSION, TodaySection.DATA_SOURCES -> Unit
            }
    }
    val previousLabel = stringResource(R.string.forge_previous_day)
    val nextLabel = stringResource(R.string.forge_next_day)
    var drag by remember { mutableStateOf(0f) }
    val scrollState = rememberScrollState()
    val topScope = rememberCoroutineScope()
    // The three scores for the bar that stays when the rings have scrolled away (iOS `pinnedBar`).
    var pinnedScores by remember { mutableStateOf<List<Double?>?>(null) }
    Box(Modifier.fillMaxSize()) {
    Column(
        Modifier.fillMaxSize()
            // Swipe sideways for another day, as on iOS; screen readers get the same as two actions.
            // Not while arranging the tiles: a tile dragged sideways would turn the day instead.
            .pointerInput(editingWidgets) {
                if (editingWidgets) return@pointerInput
                detectHorizontalDragGestures(
                    onDragStart = { drag = 0f },
                    onDragEnd = {
                        if (drag > 120f) date -= 1
                        else if (drag < -120f && date < com.noop.ui.logicalDayNow().toEpochDay()) date += 1
                    },
                    onHorizontalDrag = { _, amount -> drag += amount },
                )
            }
            .semantics {
                customActions = listOf(
                    CustomAccessibilityAction(previousLabel) { date -= 1; true },
                    CustomAccessibilityAction(nextLabel) {
                        if (date < com.noop.ui.logicalDayNow().toEpochDay()) { date += 1; true } else false
                    },
                )
            }
            .verticalScroll(scrollState).padding(padding)
            .padding(horizontal = ForgeMetrics.todayMargin),
        verticalArrangement = Arrangement.spacedBy(ForgeMetrics.sectionGap),
    ) {
        val style = remember(layoutRevision) { DashboardStylePrefs.style(context) }
        if (ForgeDesign.preview) {
            // The new design's Today, as iOS's `ForgeTodayView`: the header, the rings, a detected activity and the
            // morning's suggestion, the widgets, then the day as a time rail. One Today, whatever the dashboard style.
            NewDesignHeader(shown, isToday = shown == today, backfilling = rememberLive(viewModel) { it.backfilling },
                            onProfile = { openSettings?.invoke() ?: run { settingsOpen = true } }, onQuickActions = { com.noop.NoopTrace.plusSheetBegan(); logOpen = true },
                            viewModel = viewModel,
                            onBattery = { openMore?.invoke() ?: selectTab(ForgeTab.More) },
                            unreadUpdates = unreadUpdates, onUpdates = { updatesOpen = true },
                            onDate = { dayPicker = true }, onPrevious = { date -= 1 },
                            onNext = if (shown < today) ({ date += 1 }) else null)
            // The running-import banner moved to `ForgePullToRefresh`, which wraps all four tabs a source
            // feeds: it used to hang on Today alone, and the page an import was started from is not the
            // page the wearer waits on.
            // The illness early warning above the rings, as iOS's `HealthAlertBanner` on its Today; it belongs to
            // today, so a past day does not repeat it.
            val healthAlert by viewModel.healthAlert.collectAsState()
            // Worded as an observation with the signals that moved and "Doesn't fit" (Forge round 2026-12-17), as iOS.
            if (shown == today) healthAlert?.let { ForgeIllnessHint(it, today.toString()) }
            // When the strap sends only live heart rate, said where the wearer looks (iOS `StrapSyncWarningCard`).
            if (shown == today) StrapSyncWarningCard(viewModel) { devicesOpen = true }
            // Records from before the strap was paired: Keep or Delete, until it is answered (iOS `OlderStrapRecordsCard`).
            if (shown == today) {
                OlderStrapRecordsTicker(viewModel)
                OlderStrapRecordsCard(viewModel, everything = false)
            }
            // A trip's plan while the phone's zone moved, through the conversation ledger (iOS `ForgeJetLagCard`).
            if (shown == today) ForgeJetLagCard { jetLagOpen = true }
            // What NOOP is doing in the first week (`FirstWeekLine` in the core), so a new wearer knows why Charge is
            // still empty. Read again after each analysis pass.
            if (shown == today) {
                val revision by com.noop.core.CoreShadow.dataRevision.collectAsState()
                // The strap's first history download and how far it is (iOS `ForgeFirstSyncLine`, package E).
                val syncLive = rememberLive(viewModel) { it.steady() }
                val firstSync by produceState<String?>(null, syncLive.backfilling, syncLive.historyOldestUnix,
                                                       syncLive.historyNewestUnix, syncLive.historyFrontierUnix) {
                    value = if (!syncLive.backfilling) null else withContext(Dispatchers.IO) {
                        com.noop.core.CoreHelp.firstSyncLine(syncLive.historyOldestUnix, syncLive.historyNewestUnix,
                                                             syncLive.historyFrontierUnix)
                    }
                }
                firstSync?.let { ForgeFirstSyncLine(it) }
                var firstWeekGone by remember { mutableStateOf(false) }
                val firstWeek by produceState<Pair<String, Boolean>?>(null, revision) {
                    value = withContext(Dispatchers.IO) { com.noop.core.CoreHelp.firstWeek() }
                }
                firstWeek?.takeIf { !firstWeekGone }?.let { (line, dismissible) ->
                    ForgeWhatIsComingLine(line, revision, onClose = if (dismissible) ({
                        firstWeekGone = true
                        tourScope.launch(Dispatchers.IO) { com.noop.core.CoreHelp.dismissFirstWeek() }
                    }) else null)
                }
                // The tour keeps the top; today's tip follows the day's card (iOS, design review 2026-11-28).
                ForgeTourCard(coachOn, tourRevision, onChanged = { tourRevision++ })
            }
            // A status the wearer set themselves (ill, injured, on a break) suppresses the training
            // suggestions, so the page says it holds rather than going quiet. Today only: a status is about
            // now, not about the day being looked at.
            // The wearer's status stands under the title (`ForgeStatusChip`), not again here.
            // First run, as iOS's `WearableConnectionStateCard` on Today: nothing recorded or imported yet, and
            // the one next step. The question is the core's (`read.hasAnyDay`), which is iOS's own
            // `repo.days.isEmpty` over the same merge — asking instead whether a Rest or Charge SCORE existed
            // kept this card up for a tester whose strap had been streaming for an hour, because a day of
            // heart rate without a scored night has neither. Null while the store is still being read, so a
            // full history never flashes it, and the answer latches once a day exists: the card has nothing
            // left to say then, and re-reading on every write during a sync would merge the whole history for
            // an answer that cannot change back.
            val firstRunRevision by com.noop.core.CoreShadow.dataRevision.collectAsState()
            var hasDay by remember { mutableStateOf<Boolean?>(null) }
            LaunchedEffect(firstRunRevision) {
                if (hasDay == true) return@LaunchedEffect
                hasDay = withContext(Dispatchers.IO) {
                    CoreRead.open(context)
                    com.noop.core.CoreDailyRows.hasAnyDay()
                }
            }
            // The card's own state line says what the link is doing rather than a fixed "Offline": the strap
            // can be connected and streaming while no day has been scored yet, which is exactly the state a
            // first run is in, and a card that says Offline there contradicts every other screen.
            if (hasDay == false) FirstRunCard(connected = rememberLive(viewModel) { it.connected }) { devicesOpen = true }
            HistoryProgress()
            // Holding a ring arranges the tiles, as on iOS. The rings' own tap claims the touch, so the hold rides
            // on the same click (a long-press detector around them never saw the press).
            // As iOS's rings: Charge carried from the latest scored day and Rest from the latest night while today has
            // none yet (the small hours, a morning before the sync); Effort stays today's.
            val coreRevision by com.noop.core.CoreShadow.dataRevision.collectAsState()
            // All three rings come from the core's `TodaySnapshot` through the one resolver the widgets read too
            // (`TodayScores`), so neither the home screen nor the iPhone can show different rings. Effort is the live
            // score over today's raw heart rate, floored at the stored row (#41).
            // Cached per day, like the day itself: with no score for today yet the rings are carried from the latest
            // scored day and night, and that read started from "—" on every return to the tab.
            // A recalibration moves no stored data but changes what may be carried, so its epochs key the read too, as
            // they key the widgets' (`TodayScores.current`).
            val recalPrefs = com.noop.ui.NoopPrefs.of(context)
            val recalEpochs = recalPrefs.getLong(com.noop.analytics.Baselines.hrvBaselineEpochKey, 0L) to
                recalPrefs.getLong(com.noop.analytics.Baselines.recoveryBaselineEpochKey, 0L)
            // Before the first read of a cold start, today's last known rings (`TodayScores.lastKnown`), so the rings
            // never stand empty while the reads run; "no data" only once a read came back empty (item 5).
            val lastKnown = remember(shown) { if (shown == today) com.noop.ui.TodayScores.lastKnown(context, shown) else null }
            var scoresRead by remember(shown) { mutableStateOf(lastKnown != null) }
            val scores by produceCachedState<com.noop.ui.TodayScores.Scores?>("today.scores.$shown", lastKnown,
                                                                               shown, coreRevision, model?.day,
                                                                               recalEpochs) {
                withContext(Dispatchers.IO) {
                    CoreRead.open(context)
                    com.noop.ui.TodayScores.resolve(context, shown)
                        ?.also { if (shown == today) com.noop.ui.TodayScores.saveLast(context, shown, it) }
                }.also { scoresRead = true }
            }
            // Once the core answered, its rings stand as they are: an empty Charge while calibrating or after a
            // recalibration must not be filled back from the day's row.
            val heroDay = (model?.day ?: CoreRead.Day(shown.toString(), null, null, null, null, null, null, null, null, null,
                                                      null, null, null, null, null)).let { d ->
                scores?.let { d.copy(charge = it.charge, rest = it.rest, effort = it.effort) } ?: d
            }
            androidx.compose.runtime.SideEffect { pinnedScores = listOf(heroDay.charge, heroDay.effort, heroDay.rest) }
            // Under the rings, the one line that says what state today is in, as iOS's `dayAnswer` (plan "lebendig"):
            // ill or injured, last night still being scored, the strap silent, back after days away, or whose night a
            // carried Charge is. Resolved and worded by the core (`today.stateLine`), so both phones say the same line.
            val stateLive = rememberLive(viewModel) { it.connected to it.backfilling }
            val chargeName = stringResource(R.string.trends_charge)
            val restName = stringResource(R.string.forge_rest)
            // The strap clock the warning card ticks (`StrapClock`): the line reads the strap at the card's moment and
            // is read again on each tick, so "No data from your strap since" never disagrees with the card (item 4).
            val strapTick by StrapClock.nowSec.collectAsState()
            var stateLine by remember(shown) { mutableStateOf<String?>(null) }
            LaunchedEffect(shown, coreRevision, recalEpochs, stateLive,
                           scores?.chargeCarriedDay, scores?.restCarriedDay, strapTick) {
                stateLine = if (shown != today) null else withContext(Dispatchers.IO) {
                    CoreRead.open(context)
                    com.noop.core.CoreTodayState.line(context, viewModel.ble.strapLinkFactsJson(),
                                                      stateLive.second, chargeName, restName, strapTick)
                }
            }
            Hero(heroDay, width, onHold = { editingWidgets = true }, viewModel = viewModel, scores = scores,
                 loading = scores == null && !scoresRead, stateLine = stateLine,
                 pastDay = if (shown < today) shown.toString() else null)
            if (shown < today) ForgePastDayFacts(shown.toString(), heroDay.takeIf { model != null }, viewModel)
            if (shown == today) ForgeActivityPrompt()
            // One card for today under the rings, as iOS's `todayCard` (owner 2026-11-28): the advice and why, the week
            // against the goal, the suggestion waiting for an answer and every hint, open.
            if (shown == today) {
                var hintCharge by remember { mutableStateOf(false) }
                ForgeTodayCard(viewModel, today.toString(), onCharge = { hintCharge = true },
                              onGoals = { more.push(MoreRoute.Dest(MoreDest.Goals)) },
                              onPlan = { selectTab(ForgeTab.Coach) },
                              onWeight = { more.push(MoreRoute.Dest(MoreDest.Weight)) },
                              onMomentum = { more.push(MoreRoute.Dest(MoreDest.Momentum)) },
                              basisLine = scores?.basisLine)
                // One quiet goals line under the day's card (decision 2 of 2026-12-17), as iOS's `goalsLine`.
                ForgeTodayGoalsLine { more.push(MoreRoute.Dest(MoreDest.Goals)) }
                if (hintCharge) ChargeBreakdownHost(viewModel, onDismiss = { hintCharge = false })
            }
            if (shown == today) ForgeMorningSuggestion(fetching = rememberLive(viewModel) { it.backfilling })
            // iOS's layout choices: the timeline can be hidden, and the tiles can follow it instead of the rings.
            TodayWidgets.loadLayout(context)
            val showsTimeline by TodayWidgets.showsTimeline.collectAsState()
            val belowTimeline by TodayWidgets.belowTimeline.collectAsState()
            val timelineFirst = showsTimeline != false && belowTimeline == true && !editingWidgets
            if (shown == today && timelineFirst) {
                ForgeTodayTimeline(viewModel, onSleep = { selectTab(ForgeTab.Sleep) },
                                   onOpen = { more.push(MoreRoute.Dest(it)) })
            }
            // A past day has its own figures above; the tiles are today's page (iOS's past day has none either).
            if (shown == today) ForgeTodayWidgetArea(model, viewModel, width, editing = editingWidgets, onEditing = { editingWidgets = it },
                                 onOpenTrainingLoad = { more.push(MoreRoute.Dest(MoreDest.TrainingLoad)) },
                                 onOpenWeight = { more.push(MoreRoute.Dest(MoreDest.Weight)) },
                                 onOpenSleep = { selectTab(ForgeTab.Sleep) },
                                 onOpenAlarms = { more.push(MoreRoute.Dest(MoreDest.Alarms)) },
                                 onOpenTraining = { selectTab(ForgeTab.Training) },
                                 onOpenBreathe = { more.push(MoreRoute.Dest(MoreDest.Breathe)) },
                                 onOpenStrap = { batteryOpen = true },
                                 onOpenInsights = { more.push(MoreRoute.Dest(MoreDest.Insights)) },
                                 onOpenTrends = { ForgeDesign.openTrends = true; selectTab(ForgeTab.Health) },
                                 onOpenHydration = { more.push(MoreRoute.Dest(MoreDest.Hydration)) },
                                 onOpenAgeLess = { more.push(MoreRoute.Dest(MoreDest.AgeLess)) },
                                 onOpenFood = { more.push(MoreRoute.Dest(MoreDest.Food)) },
                                 onOpenDest = { more.push(MoreRoute.Dest(it)) })
            if (shown == today && showsTimeline != false && !timelineFirst) {
                ForgeTodayTimeline(viewModel, onSleep = { selectTab(ForgeTab.Sleep) },
                                   onOpen = { more.push(MoreRoute.Dest(it)) })
            }
        } else if (style != "liquid") {
            // The Trends and Overview styles (Settings › Dashboard) draw their own header and blocks.
            val batteryPct = rememberLive(viewModel) { it.batteryPct }
            val updateStore = remember { com.noop.ui.UpdateStore.from(context) }
            val coachOn = com.noop.ui.NoopPrefs.coachEnabled(context) && com.noop.ui.CoachTodayPrefs.shown(context)
            DashboardHeader(shown, isToday = shown == today,
                            battery = batteryPct?.let { stringResource(R.string.forge_percent, kotlin.math.round(it).toInt()) },
                            unread = updateStore.unreadCount, onBattery = { selectTab(ForgeTab.More) },
                            onQuickActions = { quickActions = true }, onUpdates = { updatesOpen = true },
                            onCoach = if (coachOn) ({ more.push(MoreRoute.Dest(MoreDest.Coach)) }) else null,
                            onArrange = { arranging = style }, onPickDay = { dayPicker = true })
            if (shown == today) ForgeActivityPrompt()
            // Training Load plan, phase 2: today's advice beside the rings (Q5).
            if (shown == today) rememberTrainingGuidance()?.let { ForgeAdviceCard(it, showOffers = false) }
            if (shown == today) ForgeMorningSuggestion(fetching = rememberLive(viewModel) { it.backfilling })
            ForgeStyledDashboard(style, layoutRevision, shown, model?.day, viewModel,
                onSection = { drawSection(it) },
                onHealth = { more.push(MoreRoute.Dest(MoreDest.Health)) },
                onSleep = { selectTab(ForgeTab.Sleep) },
                onStress = { more.push(MoreRoute.Dest(MoreDest.Stress)) },
                onCoach = { more.push(MoreRoute.Dest(MoreDest.Coach)) },
                onActivity = { more.push(MoreRoute.Dest(MoreDest.Workouts)) })
        } else {
        Header(shown, isToday = shown == today, backfilling = rememberLive(viewModel) { it.backfilling },
               onProfile = { settingsOpen = true }, onQuickActions = { quickActions = true })
        // Pinned above the arranged sections, as on iOS (`MorningSuggestionCard` before the `ForEach`); activity
        // detection's prompt first, so a suggestion waiting for an answer cannot be arranged below the fold.
        if (shown == today) ForgeActivityPrompt()
        // Training Load plan, phase 2: today's advice beside the rings (Q5).
        if (shown == today) rememberTrainingGuidance()?.let { ForgeAdviceCard(it, showOffers = false) }
        if (shown == today) ForgeMorningSuggestion(fetching = rememberLive(viewModel) { it.backfilling })
        // Every drawn section in the saved order (`TodayLayoutDefaults`); a hidden one keeps its stored place.
        sections.forEach { drawSection(it) }
        }
        // "All in Today" at the foot of the page (navigation round 2026-12-17, as iOS).
        if (ForgeDesign.preview && shown == today) ForgeAllInFooter(
            AllInTab.today, mapOf("arrangeToday" to { arranging = DashboardStylePrefs.style(context) })) { dest ->
            when (dest) {
                MoreDest.Charge -> com.noop.widget.ScoreNavigation.open.value = "charge"
                MoreDest.Inbox -> updatesOpen = true
                else -> more.push(MoreRoute.Dest(dest))
            }
        }
        Spacer(Modifier.height(ForgeMetrics.space2))
    }
    if (ForgeDesign.preview) ForgePinnedScores(pinnedScores, visible = scrollState.value > 900,
                                               onTop = { topScope.launch { scrollState.animateScrollTo(0) } })
    }
}

/**
 * The three scores in one glass bar while the rings are scrolled away, as iOS's `pinnedBar`; a tap returns to the top.
 */
@Composable
private fun BoxScope.ForgePinnedScores(scores: List<Double?>?, visible: Boolean, onTop: () -> Unit) {
    if (!visible || scores == null) return
    val colors = Forge.colors
    val names = listOf(R.string.trends_charge, R.string.trends_effort, R.string.trends_rest)
    // The colour each ring above is drawn in (iOS `ringDotTint`): Charge in its band's colour, so the dot beside 27
    // is the orange of its ring and not the fixed Charge green.
    val tints = listOf(scores[0]?.let { colors.chargeRing(it) } ?: colors.charge, colors.effort, colors.rest)
    // The bar sits on the page's own picture, opaque down to its foot and fading out under it, so it never covers the
    // top edge of a tile row (iOS `ForgeTodayEdges`, unslop round 2026-12-18). The scene is fixed behind the page, so
    // the strip draws the same part of it again; over a plain canvas or a custom image it is the canvas.
    val scene = LocalSceneGlass.current
    var origin by remember { mutableStateOf(Offset.Zero) }
    val fade = PINNED_BAR_FADE
    Box(Modifier.align(Alignment.TopCenter).fillMaxWidth()
            .onGloballyPositioned { origin = it.positionInWindow() }
            .graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }
            .drawBehind {
                drawRect(colors.canvas)
                if (scene != null) with(scene) { drawScene(origin) }
                val solid = ((size.height - fade.toPx()) / size.height).coerceIn(0f, 1f)
                drawRect(Brush.verticalGradient(0f to Color.Black, solid to Color.Black, 1f to Color.Transparent),
                         blendMode = BlendMode.DstIn)
            }
            .statusBarsPadding().padding(top = 6.dp, bottom = fade),
        contentAlignment = Alignment.TopCenter) {
    Row(Modifier
            .background(colors.surface.copy(alpha = 0.98f), CircleShape)
            .clickable(role = androidx.compose.ui.semantics.Role.Button, onClick = onTop)
            .padding(horizontal = 18.dp, vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(16.dp), verticalAlignment = Alignment.CenterVertically) {
        scores.forEachIndexed { i, v ->
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                Box(Modifier.size(8.dp).background(tints[i], CircleShape))
                Text(v?.let { it.roundToInt().toString() } ?: "–", style = Forge.type.bodyNumber, color = colors.text)
                Text(stringResource(names[i]), style = Forge.type.footnote, color = colors.textSecondary)
            }
        }
    }
    }
}

/** How far under the pinned score bar the tiles fade back in. */
private val PINNED_BAR_FADE = 20.dp

/**
 * The new design's Today header, as iOS's `ForgeLargeHeader(title: "Today")`: the title and its date on one line,
 * as every tab heads itself, the buttons at the end, and the strap's sync line under it while it runs. No
 * wordmark: the new design's headers carry none.
 */
@Composable
private fun NewDesignHeader(date: LocalDate, isToday: Boolean, backfilling: Boolean, onProfile: () -> Unit,
                            onQuickActions: () -> Unit,
                            viewModel: AppViewModel, onBattery: () -> Unit, unreadUpdates: Int = 0,
                            onUpdates: () -> Unit = {}, onDate: () -> Unit, onPrevious: () -> Unit,
                            onNext: (() -> Unit)?) {
    val locale = Locale.getDefault()
    val sceneShadow = if (Forge.sceneInk.dark) Shadow(Color.Black.copy(alpha = 0.55f), Offset(0f, 1f), 8f) else null
    Column(Modifier.fillMaxWidth().padding(top = ForgeMetrics.space4)) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            // The title, and under it the date with the wearer's status (owner 2026-11-28), as iOS's `showsStatus`.
            Column(Modifier.weight(1f)) {
                Text(if (isToday) stringResource(R.string.nav_today)
                     else date.format(DateTimeFormatter.ofPattern(WEEKDAY_PATTERN, locale)).replaceFirstChar { it.titlecase(locale) },
                     style = Forge.type.title2.copy(fontWeight = FontWeight.Bold, shadow = sceneShadow), color = Forge.sceneInk.text,
                     maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            // As iOS's `addMenu`: the plus opens the Add entry sheet at once (owner 2026-12-06), whose first entry starts
            // a workout. The coach sits between the strap and the plus, as iOS's `ForgeCoachButton` (owner, 2026-11-21).
            TodayHeaderButtons(onProfile, onQuickActions, viewModel = viewModel, onBattery = onBattery,
                               coach = { ForgeHeaderCoachButton("today", date.toString()) },
                               // The bell only while something is unread (calm round, 2026-12-18, as iOS); the inbox
                               // stays in the search and behind the help's "Show me".
                               bell = if (unreadUpdates > 0) ({ ForgeHeaderBellButton(unreadUpdates, onUpdates) }) else null,
                               search = rememberOpenSearch(), quickLabelRes = R.string.forge_log_add_entry)
        }
        // The date with the wearer's status on its own line under the title row: beside the header's buttons the
        // chip was cut to "Ak" on a phone (design review 2026-11-28).
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            // The arrows turn the day and the date opens the calendar, as iOS's `ForgeTodayDate`. It used to jump to the
            // timeline, and nothing visible led to yesterday (tester report 2026-12-24).
            DayArrow(androidx.compose.material.icons.Icons.AutoMirrored.Rounded.KeyboardArrowLeft,
                     stringResource(R.string.forge_previous_day), onPrevious)
            Row(Modifier.clickable(role = androidx.compose.ui.semantics.Role.Button, onClick = onDate).heightIn(min = 40.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(date.format(DateTimeFormatter.ofPattern(DateFormat.getBestDateTimePattern(locale, WEEKDAY_DAY_MONTH_SKELETON), locale)),
                     style = Forge.type.subhead.copy(shadow = sceneShadow), color = Forge.sceneInk.secondary, maxLines = 1)
                Icon(androidx.compose.material.icons.Icons.Rounded.CalendarMonth, contentDescription = null,
                     tint = Forge.sceneInk.secondary, modifier = Modifier.size(16.dp))
            }
            if (onNext != null) DayArrow(androidx.compose.material.icons.Icons.AutoMirrored.Rounded.KeyboardArrowRight,
                                         stringResource(R.string.forge_next_day), onNext)
            if (isToday) ForgeStatusChip()
        }
        ForgeSyncLine(backfilling)
    }
}

@Composable
private fun DayArrow(icon: androidx.compose.ui.graphics.vector.ImageVector, label: String, onClick: () -> Unit) {
    Box(Modifier.size(40.dp).clickable(role = androidx.compose.ui.semantics.Role.Button, onClick = onClick),
        contentAlignment = Alignment.Center) {
        Icon(icon, contentDescription = label, tint = Forge.sceneInk.secondary, modifier = Modifier.size(24.dp))
    }
}

@Composable
private fun Header(date: LocalDate, isToday: Boolean, backfilling: Boolean, onProfile: () -> Unit,
                   onQuickActions: () -> Unit) {
    val colors = Forge.colors
    val locale = Locale.getDefault()
    // The iOS header row: the title and its date on the left, the wordmark centred on the same line. Over a dark
    // scene a soft shadow keeps the light ink readable where it crosses the moon or a bright cloud.
    val sceneShadow = if (Forge.sceneInk.dark) Shadow(Color.Black.copy(alpha = 0.55f), Offset(0f, 1f), 8f) else null
    Box(Modifier.fillMaxWidth().padding(top = ForgeMetrics.space8)) {
        Column(Modifier.fillMaxWidth(0.34f)) {
            Text(
                if (isToday) stringResource(R.string.nav_today)
                else date.format(DateTimeFormatter.ofPattern(WEEKDAY_PATTERN, locale)).replaceFirstChar { it.titlecase(locale) },
                style = Forge.type.title2.copy(fontWeight = FontWeight.Bold, shadow = sceneShadow), color = Forge.sceneInk.text,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(date.format(DateTimeFormatter.ofPattern(DateFormat.getBestDateTimePattern(locale, DAY_MONTH_SKELETON), locale)),
                 style = Forge.type.subhead.copy(shadow = sceneShadow), color = Forge.sceneInk.secondary, maxLines = 1)
        }
        // The wordmark with the strap sync line beneath it, as iOS draws `headerMark`.
        Column(Modifier.align(Alignment.TopCenter).padding(top = ForgeMetrics.space2),
               horizontalAlignment = Alignment.CenterHorizontally,
               verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
            ForgeWordmark()
            ForgeSyncLine(backfilling)
        }
        // Profile and quick actions trailing, as on iOS.
        TodayHeaderButtons(onProfile, onQuickActions, Modifier.align(Alignment.TopEnd))
    }
}

@Composable
private fun Hero(day: CoreRead.Day?, width: ForgeWidth, onHold: (() -> Unit)? = null, viewModel: AppViewModel? = null,
                 modifier: Modifier = Modifier, scores: com.noop.ui.TodayScores.Scores? = null, loading: Boolean = false,
                 stateLine: String? = null,
                 /** The past day on screen, so its rings open that day's pages and not today's; null on today. */
                 pastDay: String? = null) {
    val colors = Forge.colors
    // VoiceOver's words beside each figure (item 6): the band word, and whose night a carried figure is.
    val chargeBand = day?.charge?.let { stringResource(chargeBandWord(it)) }
    val restBand = day?.rest?.let { stringResource(RestWord.of(it)) }
    // Today's own Charge only: a carried night sets no Effort target (item 3).
    val ownCharge = if (scores != null) scores.ownCharge else day?.charge
    val effortTarget = todayEffortTarget(ownCharge)
    val effortBand = day?.effort?.let { e -> effortTarget?.let { t -> stringResource(effortTargetWord(e, t)) } }
    // Each ring opens its trend, as iOS's `HeroScoreCell` pushes its `detailRoute`.
    var open by remember { mutableStateOf<CoreRead.Metric?>(null) }
    // A widget ring's tap opens the same page, once (`ScoreNavigation`, iOS `WidgetScoreLink`).
    val widgetScore by com.noop.widget.ScoreNavigation.open.collectAsState()
    LaunchedEffect(widgetScore) {
        val key = widgetScore ?: return@LaunchedEffect
        com.noop.widget.ScoreNavigation.open.value = null
        CoreRead.Metric.entries.firstOrNull { it.key == key }?.let { open = it }
    }
    ForgeCard(modifier.fillMaxWidth(), radius = ForgeMetrics.heroRadius, glass = true, contentPadding = 0.dp) {
        Column(Modifier.fillMaxWidth()) {
            Box(Modifier.fillMaxWidth()) {
                BoxWithConstraints(Modifier.fillMaxWidth().padding(horizontal = HeroRingLayout.horizontalPadding,
                                                                   vertical = HeroRingLayout.verticalPadding)) {
                    val diameter = HeroRingLayout.todayDiameter(maxWidth)
                    Row(Modifier.fillMaxWidth()) {
                        ScoreSlot(R.string.forge_charge, day?.charge, day?.charge?.let { colors.chargeRing(it) } ?: colors.charge,
                                  diameter, OrganicMetric.Charge, Modifier.weight(1f), onHold = onHold,
                                  band = chargeBand, night = scores?.chargeCaption, loading = loading) { open = CoreRead.Metric.Charge }
                        ScoreSlot(R.string.forge_effort, day?.effort, colors.effort, diameter, OrganicMetric.Effort, Modifier.weight(1f),
                              format = rememberEffortFormat(), onHold = onHold, band = effortBand, loading = loading) { open = CoreRead.Metric.Effort }
                        ScoreSlot(R.string.forge_rest, day?.rest, colors.rest, diameter, OrganicMetric.Rest, Modifier.weight(1f), onHold = onHold,
                                  band = restBand, night = scores?.restCaption, loading = loading) { open = CoreRead.Metric.Rest }
                    }
                }
            }
            if (stateLine != null) {
                Text(stateLine, style = Forge.type.caption, color = colors.textSecondary,
                     textAlign = TextAlign.Center,
                     modifier = Modifier.fillMaxWidth().padding(
                         start = ForgeMetrics.space4, end = ForgeMetrics.space4, bottom = ForgeMetrics.space3))
            }
        }
    }
    // The new design opens each score's own page, as iOS's rings push `ForgeRoute.charge`, `.effort` and `.rest`; the
    // trend stays behind each page's History. The shipped design keeps opening the trend.
    var history by remember { mutableStateOf<CoreRead.Metric?>(null) }
    if (ForgeDesign.preview && viewModel != null) when (open) {
        // The new design opens Charge as a page of its own, as iOS's `ForgeChargeDetailView`; the shipped design keeps
        // its breakdown sheet.
        CoreRead.Metric.Charge -> if (ForgeDesign.preview) ForgeOverlayPage(onDismiss = { open = null }) {
            ForgeSceneBackdrop(ForgeBackdrop.Sky) {
                androidx.activity.compose.BackHandler { open = null }
                ForgeScoreDayHost(CoreScoreDay.Kind.Charge, viewModel, onBack = { open = null }, day = pastDay) {
                    ForgeChargePage(viewModel, onBack = { open = null }, onHistory = { history = CoreRead.Metric.Charge })
                }
            }
        } else ChargeBreakdownHost(viewModel, onDismiss = { open = null })
        CoreRead.Metric.Effort -> ForgeOverlayPage(onDismiss = { open = null }) {
            ForgeSceneBackdrop(ForgeBackdrop.Sky) {
                androidx.activity.compose.BackHandler { open = null }
                ForgeScoreDayHost(CoreScoreDay.Kind.Effort, viewModel, onBack = { open = null }, day = pastDay) {
                    ForgeEffortPage(viewModel, day?.effort, ownCharge, onBack = { open = null },
                                    onHistory = { history = CoreRead.Metric.Effort })
                }
            }
        }
        CoreRead.Metric.Rest -> ForgeOverlayPage(onDismiss = { open = null }) {
            ForgeSceneBackdrop(ForgeBackdrop.Sky) {
                androidx.activity.compose.BackHandler { open = null }
                ForgeScoreDayHost(CoreScoreDay.Kind.Rest, viewModel, onBack = { open = null }, day = pastDay) {
                    ForgeRestPage(viewModel, day?.rest, onBack = { open = null }, onHistory = { history = CoreRead.Metric.Rest },
                                  carriedCaption = scores?.restCaption)
                }
            }
        }
        else -> Unit
    } else ForgeMetricDetail(open) { open = null }
    ForgeMetricDetail(history) { history = null }
}

/** The hero's source caption: the names joined with " + ", the translated words resolved; null without any. */
@Composable
internal fun heroSourceLabel(tokens: List<String>): String? {
    if (tokens.isEmpty()) return null
    return tokens.map { token ->
        when (token) {
            "#workoutFiles" -> stringResource(R.string.forge_source_workout_files)
            "#nutrition" -> stringResource(R.string.forge_source_nutrition)
            "#cached" -> stringResource(R.string.forge_source_cached)
            else -> token
        }
    }.joinToString(" + ")
}

@Composable
private fun ScoreSlot(labelRes: Int, score: Double?, tint: Color, diameter: androidx.compose.ui.unit.Dp,
                      metric: OrganicMetric, modifier: Modifier = Modifier, format: (Double) -> String = WHOLE_NUMBER,
                      onHold: (() -> Unit)? = null, band: String? = null, night: String? = null, loading: Boolean = false,
                      onOpen: () -> Unit) {
    val label = stringResource(labelRes)
    // The figure, its band word ("27, low") and whose night a carried figure is; "loading" before the first read.
    val spoken = if (score == null) stringResource(R.string.forge_score_missing, label,
                                                   stringResource(if (loading) R.string.forge_a_loading else R.string.forge_no_data))
                 else listOfNotNull(stringResource(R.string.forge_score_spoken, label, score.roundToInt()), band, night)
                     .joinToString(", ")
    Column(horizontalAlignment = Alignment.CenterHorizontally,
           modifier = modifier.then(
               if (onHold == null) Modifier.clickable(role = Role.Button, onClick = onOpen)
               else @OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
                    Modifier.combinedClickable(role = Role.Button, onClick = onOpen, onLongClick = onHold,
                                               onLongClickLabel = stringResource(R.string.forge_w_edit_today)))
               .semantics(mergeDescendants = true) { contentDescription = spoken }) {
        // The drawn ring may be a little wider than its slot; its glow overlaps the neighbour's, as on iOS.
        Box(Modifier.fillMaxWidth().height(diameter), contentAlignment = Alignment.Center) {
            // Before the first read the ring is loading, not empty: its quiet track without the dash (wave 3).
            OrganicRing(score, tint, diameter, metric, Modifier.requiredSize(diameter), format,
                        loading = ForgeLoadPhase.of(read = !loading, hasValue = score != null) == ForgeLoadPhase.Loading)
        }
        Spacer(Modifier.height(ForgeMetrics.space2))
        // Sentence case, no tracking (calm-chrome round, 2026-12-14, as iOS's ring labels).
        // Over the page's photo: the picture-safe grey, as iOS's `secondaryOnPicture` (Forge round 2026-12-17).
        Text(label + CHEVRON, style = Forge.type.subhead.copy(fontWeight = FontWeight.Medium), color = Forge.secondaryOnPicture, maxLines = 1,
             overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center, modifier = Modifier.fillMaxWidth())
        if (score != null && band != null) {
            Text(band, style = Forge.type.caption, color = Forge.secondaryOnPicture,
                 textAlign = TextAlign.Center,
                 modifier = Modifier.fillMaxWidth().padding(horizontal = ForgeMetrics.space1)
                     .clearAndSetSemantics {})
        }
    }
}

/**
 * The heart rate card, as the iOS Today shows it: live with the last two minutes as a trace while the strap
 * streams (today only), otherwise the day's banked five-minute trace from the core with its latest value. The live
 * rate is collected here, so the once-a-second updates redraw this card and not the whole screen. Hidden when the
 * day has neither.
 */
@Composable
internal fun HeartCard(viewModel: AppViewModel, date: LocalDate, live: Boolean) {
    val colors = Forge.colors
    val context = LocalContext.current
    val bpm by viewModel.bpm.collectAsState()
    val liveTrace = remember { mutableStateListOf<Int>() }
    LaunchedEffect(viewModel) {
        viewModel.bpm.collect { value ->
            if (value == null) liveTrace.clear() else { liveTrace.add(value); if (liveTrace.size > 120) liveTrace.removeAt(0) }
        }
    }
    var day by remember(date) { mutableStateOf<List<CoreRead.HeartPoint>>(emptyList()) }
    LaunchedEffect(date) {
        val zone = java.time.ZoneId.systemDefault()
        val from = date.atStartOfDay(zone).toEpochSecond()
        day = withContext(Dispatchers.IO) {
            CoreRead.open(context)
            CoreRead.heartRate(from, from + 86_400 - 1)
        }
    }
    val streaming = live && bpm != null
    val latest = day.lastOrNull()
    if (!streaming && latest == null) return
    val clockFormat = rememberClockFormatter()
    val at = latest?.let {
        java.time.Instant.ofEpochSecond(it.ts).atZone(java.time.ZoneId.systemDefault()).format(clockFormat)
    }
    val value = if (streaming) bpm!! else latest!!.bpm.roundToInt()
    val spoken = if (streaming) stringResource(R.string.forge_live_hr_spoken, value)
                 else stringResource(R.string.forge_hr_spoken_at, value, at ?: "")
    val points: List<Float> = if (streaming) liveTrace.map { it.toFloat() } else day.map { it.bpm.toFloat() }
    // The whole day opens over the tabs, live or not: the card's trace is only the last two minutes while live.
    var open by remember { mutableStateOf(false) }
    if (open) {
        ForgeOverlayPage(onDismiss = { open = false }) {
            ForgeSceneBackdrop(ForgeBackdrop.Sky) { ForgeDayHeartRatePage(date, onBack = { open = false }) }
        }
    }
    ForgeCard(Modifier.fillMaxWidth().clickable { open = true }.semantics(mergeDescendants = true) { contentDescription = spoken }) {
        ForgeTileHeader(stringResource(R.string.forge_heart_rate), Icons.Rounded.Favorite, colors.heart)
        Spacer(Modifier.height(ForgeMetrics.space2))
        Column {
            ForgeLeadFigure(value.toString(), stringResource(R.string.forge_unit_bpm))
            Text(if (streaming) stringResource(R.string.forge_live) else stringResource(R.string.forge_hr_at, at ?: ""),
                 style = Forge.type.caption, color = colors.textSecondary)
            Spacer(Modifier.height(ForgeMetrics.space3))
            Canvas(Modifier.fillMaxWidth().height(72.dp)) {
                if (points.size < 2) return@Canvas
                val lo = points.min() - 3f; val hi = points.max() + 3f
                // Live: two minutes fill the width from the right. A day: its own span fills it.
                val slots = if (streaming) 120 else points.size
                val step = size.width / (slots - 1)
                val start = size.width - step * (points.size - 1)
                val path = Path()
                points.forEachIndexed { i, v ->
                    val x = start + i * step
                    val y = size.height - (v - lo) / (hi - lo) * size.height
                    if (i == 0) path.moveTo(x, y) else path.lineTo(x, y)
                }
                drawPath(path, colors.heart, style = Stroke(width = 2.dp.toPx(), cap = StrokeCap.Round))
            }
        }
    }
}

/**
 * The hero's ring sizing, as `LiquidHeroRingLayout` on iOS: each ring owns a third of the row and is drawn 8 %
 * larger than its slot, between 100 and 150 dp, inside 8 dp of side padding. Today draws its rings 12 % smaller
 * than that (calm round, 2026-12-18, as iOS), with 18 dp above and below: the card's 14 and the row's own 4 on iOS.
 */
object HeroRingLayout {
    val horizontalPadding = 8.dp
    val verticalPadding = 18.dp
    private const val OVERDRAW = 1.08f
    private const val TODAY_SCALE = 0.88f
    private val minDiameter = 100.dp
    private val maxDiameter = 150.dp

    fun diameter(rowWidth: androidx.compose.ui.unit.Dp): androidx.compose.ui.unit.Dp =
        (rowWidth / 3 * OVERDRAW).coerceIn(minDiameter, maxDiameter)

    /** Today's rings: the shared size, 12 % smaller. The slot that takes the tap shrinks with them. */
    fun todayDiameter(rowWidth: androidx.compose.ui.unit.Dp): androidx.compose.ui.unit.Dp =
        diameter(rowWidth) * TODAY_SCALE
}

/** The Energy card after `EnergyCard`: today's total so far, resting, active and projected; tap opens the detail. */
@Composable
internal fun TodayEnergy(compact: TileSize? = null) {
    val context = LocalContext.current
    // Opens on today's summary as Today last showed it (`ForgeTabCache`), so a return to the tab draws the card at once.
    val keptKey = "today.w.energy.${com.noop.ui.logicalDayNow()}"
    var summary by remember(keptKey) { mutableStateOf(ForgeTabCache.get<com.noop.core.CoreEnergyDetail.Summary>(keptKey)) }
    var open by remember { mutableStateOf(false) }
    // "So far" grows with the day: read again after each analysis pass instead of once when Today opened.
    val coreRevision by com.noop.core.CoreShadow.dataRevision.collectAsState()
    LaunchedEffect(coreRevision, keptKey) {
        summary = ForgeTabCache.put(keptKey, withContext(Dispatchers.IO) {
            CoreRead.open(context); com.noop.core.CoreEnergyDetail.today(context, dismissedTrainingWorkouts(context))
        })
    }
    val s = summary ?: return
    val whole = java.text.NumberFormat.getIntegerInstance(Locale.getDefault())
    fun kcal(v: Double?) = v?.let { whole.format(kotlin.math.round(it).toLong()) } ?: "—"
    if (compact != null) {
        // Over two columns: what the day has burned, its parts in words and as one bar against a usual day. Not what was
        // eaten: the Nutrition tile carries the eating, so the day's intake is not stated twice on one page.
        val resting = s.basal; val active = s.active
        ForgeCardTile(Icons.Rounded.LocalFireDepartment, stringResource(R.string.forge_ew_energy),
                      s.total?.let { kcal(it) }, stringResource(R.string.forge_unit_kcal),
                      if (compact == TileSize.Medium && s.total != null && resting != null && active != null)
                          listOfNotNull(StudioText.t("Resting") + " " + kcal(resting),
                                        s.everyday?.takeIf { it > 0 }?.let { StudioText.t("Everyday") + " " + kcal(it) },
                                        StudioText.t("Active") + " " + kcal(active)).joinToString(" · ")
                      else if (s.total != null) StudioText.t("Burned so far") else null,
                      ForgeTokens.StrandPalette.forgeEnergyActive.resolve(),
                      foot = ForgeEnergyParts.of(s)?.let { ForgeTileFoot.Energy(it) }) { open = true }
        if (open) ForgeOverlayPage(onDismiss = { open = false }) {
            ForgeSceneBackdrop(ForgeBackdrop.Sky) { ForgeEnergyDetailPage(onBack = { open = false }) }
        }
        return
    }
    if (ForgeDesign.preview) {
        // The new design's card, as iOS's ForgeEnergyWidget: the total, one bar of its parts against a usual day, and each
        // part with its figure; before anything is measured one quiet line.
        val activeTint = ForgeTokens.StrandPalette.forgeEnergyActive.resolve()
        ForgeCard(Modifier.fillMaxWidth().clickable { open = true }) {
            ForgeTileHeader(stringResource(R.string.forge_ew_energy), Icons.Rounded.LocalFireDepartment, activeTint)
            Spacer(Modifier.height(ForgeMetrics.space3))
            if (s.total == null) {
                // The flame stands in the header right above; a second one here said it twice (as iOS).
                ForgeTileEmpty(null, stringResource(R.string.forge_ew_nothing), activeTint)
            } else {
                ForgeLeadFigure(kcal(s.total), stringResource(R.string.forge_unit_kcal))
                Text(StudioText.t("Burned so far"), style = Forge.type.caption, color = Forge.colors.textSecondary)
                ForgeEnergyParts.of(s)?.let { parts ->
                    Spacer(Modifier.height(ForgeMetrics.space3))
                    ForgeEnergyBar(parts)
                    parts.usual?.let {
                        Text(StudioText.t("Usual day %@ kcal", kcal(it)), style = Forge.type.caption,
                             color = Forge.colors.textSecondary, textAlign = TextAlign.End,
                             modifier = Modifier.fillMaxWidth().padding(top = 6.dp))
                    }
                }
                Spacer(Modifier.height(ForgeMetrics.space2))
                listOfNotNull(
                    Triple(ForgeTokens.StrandPalette.forgeEnergyResting.resolve(), StudioText.t("Resting"), s.basal),
                    s.everyday?.takeIf { it > 0 }?.let {
                        Triple(ForgeTokens.StrandPalette.forgeEnergyEveryday.resolve(), StudioText.t("Everyday"), it)
                    },
                    Triple(activeTint, StudioText.t("Active"), s.active),
                ).forEachIndexed { i, (tint, label, v) ->
                    if (i > 0) HubDivider(0.dp)
                    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(vertical = 8.dp)) {
                        Box(Modifier.size(8.dp).background(tint, CircleShape))
                        Spacer(Modifier.width(ForgeMetrics.space2))
                        Text(label, style = Forge.type.subhead, color = Forge.colors.textSecondary, modifier = Modifier.weight(1f))
                        Text(kcal(v), style = Forge.type.subhead, color = Forge.colors.text)
                    }
                }
            }
        }
        if (open) ForgeOverlayPage(onDismiss = { open = false }) {
            ForgeSceneBackdrop(ForgeBackdrop.Sky) { ForgeEnergyDetailPage(onBack = { open = false }) }
        }
        return
    }
    ForgeCard(Modifier.fillMaxWidth().clickable { open = true }) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(R.string.forge_ed_title), style = Forge.type.overline, color = Forge.colors.textSecondary,
                 modifier = Modifier.weight(1f))
            Text(stringResource(when (s.confidence) {
                "solid" -> R.string.forge_et_measured
                "building" -> R.string.forge_et_partly
                else -> R.string.forge_et_estimated
            }), style = Forge.type.footnote, color = Forge.colors.textSecondary)
        }
        if (s.total != null) {
            Text(stringResource(R.string.forge_ed_kcal, kcal(s.total)), style = Forge.type.title1, color = Forge.colors.text)
            Text(stringResource(R.string.forge_ed_so_far), style = Forge.type.caption, color = Forge.colors.textSecondary)
        }
        Row(Modifier.fillMaxWidth().padding(top = ForgeMetrics.space2)) {
            listOf(
                stringResource(if (s.basal == null) R.string.forge_ed_basal_day else R.string.forge_et_resting) to kcal(s.basal ?: s.bmr24h),
                stringResource(R.string.forge_ed_active) to kcal(s.active),
                stringResource(R.string.forge_et_projected) to kcal(s.projected),
            ).forEach { (label, value) ->
                Column(Modifier.weight(1f)) {
                    Text(label, style = Forge.type.caption, color = Forge.colors.textSecondary)
                    Text(value, style = Forge.type.headline, color = Forge.colors.text)
                }
            }
        }
    }
    if (open) {
        ForgeOverlayPage(onDismiss = { open = false }) {
            ForgeSceneBackdrop(ForgeBackdrop.Sky) { ForgeEnergyDetailPage(onBack = { open = false }) }
        }
    }
}

/** Today's goals card, read from the shared core; it opens the goals page over the tabs. */
@Composable
internal fun TodayGoals(forge: Boolean = false) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var output by remember { mutableStateOf<CoreGoals.Output?>(null) }
    var revision by remember { mutableIntStateOf(0) }
    var open by remember { mutableStateOf(false) }
    // A goal opened straight from the card, as "detail:<id>" or "lt:<id>"; Back returns to Today.
    var openGoal by remember { mutableStateOf<String?>(null) }
    // New data moves the goals too, as the goals line above the cards follows it. A reading that failed keeps what
    // is shown.
    val coreRevision by com.noop.core.CoreShadow.dataRevision.collectAsState()
    LaunchedEffect(revision, coreRevision) {
        withContext(Dispatchers.IO) {
            CoreRead.open(context)
            CoreGoals.snapshot(context, dismissedTrainingWorkouts(context))
        }?.let { output = it }
    }
    PublishGoalsWidget(output)
    // No goal yet: the invitation, as `GoalsTodaySection` shows `GoalsInviteCard`.
    output?.let { if (!it.hasAnyGoal()) ForgeGoalsInvite(onCreated = { revision++ }, onOtherGoals = { open = true }) }
    ForgeTodayGoalsCard(output, onOpen = { open = true }, onToggle = { action ->
        scope.launch {
            withContext(Dispatchers.IO) { CoreGoals.toggleAction(action.actionId, action.day) }
            revision++
        }
    }, onOpenGoal = { openGoal = it }, forge = forge, onMissedAnswered = { revision++ })
    openGoal?.let { start ->
        ForgeOverlayPage(onDismiss = { openGoal = null; revision++ }) {
            ForgeSceneBackdrop(ForgeBackdrop.Sky) { ForgeGoalsPage(onBack = { openGoal = null; revision++ }, initialPage = start) }
        }
    }
    if (open) {
        ForgeOverlayPage(onDismiss = { open = false; revision++ }) {
            ForgeSceneBackdrop(ForgeBackdrop.Sky) { ForgeGoalsPage(onBack = { open = false; revision++ }) }
        }
    }
}

/** The day's heart rate in five-minute means from midnight to midnight, with its average, lowest and highest. */
@Composable
internal fun ForgeDayHeartRatePage(date: LocalDate, onBack: () -> Unit) {
    val context = LocalContext.current
    val colors = Forge.colors
    var points by remember(date) { mutableStateOf<List<CoreRead.HeartPoint>?>(null) }
    val zone = java.time.ZoneId.systemDefault()
    val from = date.atStartOfDay(zone).toEpochSecond()
    LaunchedEffect(date) {
        // Refreshed every five minutes, so a day still in progress keeps growing while the page is open.
        while (true) {
            points = withContext(Dispatchers.IO) { CoreRead.open(context); CoreRead.heartRate(from, from + 86_400 - 1) }
            kotlinx.coroutines.delay(300_000)
        }
    }
    SettingsColumn {
        PageTitle(stringResource(R.string.forge_heart_rate), onBack)
        val p = points ?: return@SettingsColumn
        if (p.isEmpty()) {
            Text(stringResource(R.string.forge_no_data), style = Forge.type.body, color = Forge.sceneInk.secondary)
            return@SettingsColumn
        }
        ForgeCard(Modifier.fillMaxWidth()) {
            Row(Modifier.fillMaxWidth()) {
                listOf(R.string.forge_hr_avg to p.map { it.bpm }.average(), R.string.forge_hr_low to p.minOf { it.bpm },
                       R.string.forge_hr_high to p.maxOf { it.bpm }).forEach { (label, v) ->
                    Column(Modifier.weight(1f)) {
                        Text(stringResource(label), style = Forge.type.caption, color = colors.textSecondary)
                        Row(verticalAlignment = Alignment.Bottom) {
                            Text(v.roundToInt().toString(), style = Forge.type.title2, color = colors.text)
                            Spacer(Modifier.width(ForgeMetrics.space1))
                            Text(stringResource(R.string.forge_unit_bpm), style = Forge.type.caption, color = colors.textTertiary,
                                 modifier = Modifier.padding(bottom = 3.dp))
                        }
                    }
                }
            }
            Spacer(Modifier.height(ForgeMetrics.space3))
            val grid = colors.divider
            Canvas(Modifier.fillMaxWidth().height(200.dp)
                       .spokenChart(stringResource(R.string.forge_heart_rate), p.map { it.bpm }, ChartFigure.Number(unit = "bpm"))) {
                val lo = p.minOf { it.bpm } - 5; val hi = p.maxOf { it.bpm } + 5
                for (h in listOf(6, 12, 18)) {
                    val x = size.width * h / 24f
                    drawLine(grid, androidx.compose.ui.geometry.Offset(x, 0f), androidx.compose.ui.geometry.Offset(x, size.height))
                }
                val path = Path()
                var last: Long? = null
                p.forEach { pt ->
                    val x = ((pt.ts - from).toFloat() / 86_400f) * size.width
                    val y = (size.height - (pt.bpm - lo) / (hi - lo) * size.height).toFloat()
                    // A gap of more than fifteen minutes (strap off) breaks the line rather than bridging it.
                    if (last == null || pt.ts - last!! > 900) path.moveTo(x, y) else path.lineTo(x, y)
                    last = pt.ts
                }
                drawPath(path, colors.heart, style = Stroke(width = 1.5.dp.toPx(), cap = StrokeCap.Round))
            }
            Row(Modifier.fillMaxWidth()) {
                val clock = rememberClockFormatter()
                listOf(0, 6, 12, 18).forEach { h ->
                    Text(java.time.LocalTime.of(h, 0).format(clock), style = Forge.type.caption, color = colors.textTertiary,
                         modifier = Modifier.weight(1f))
                }
            }
        }
    }
}

/** iOS's `WearableConnectionStateCard` in the new design: the strap waiting for its link and the step to take. */
@Composable
private fun FirstRunCard(connected: Boolean, onConnect: () -> Unit) {
    val colors = Forge.colors
    val cyan = ForgeTokens.Color.systemTeal.resolve()
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(cyan.copy(alpha = 0.12f)).padding(20.dp),
           horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(14.dp)) {
        // The first night's picture above the title, in place of a strap symbol. Decorative only. It shows a strap on
        // the nightstand, so a watch wearer does not get it (as iOS's `StrapOnly`).
        if (!com.noop.ui.rememberWatchActive()) ForgePagePhoto(R.drawable.empty_first_night)
        Text(stringResource(R.string.forge_first_title), style = Forge.type.title2, color = colors.text)
        Text(stringResource(if (connected) R.string.forge_first_connected else R.string.forge_first_offline),
             style = Forge.type.caption, color = colors.textSecondary,
             modifier = Modifier.clip(CircleShape).background(colors.inset).padding(horizontal = 10.dp, vertical = 4.dp))
        // A connected strap with nothing scored yet is waiting, not missing: say that instead of asking the
        // wearer to connect something they are already wearing.
        Text(stringResource(if (connected) R.string.forge_first_detail_connected else R.string.forge_first_detail),
             style = Forge.type.body, color = colors.textSecondary,
             textAlign = androidx.compose.ui.text.style.TextAlign.Center)
        Row(Modifier.fillMaxWidth().clip(CircleShape).background(colors.accent).clickable(role = Role.Button, onClick = onConnect)
                .padding(14.dp), horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(if (connected) R.string.forge_first_action_connected else R.string.forge_first_action),
                 style = Forge.type.headline, color = colors.onAccent)
            Spacer(Modifier.width(8.dp))
            Icon(androidx.compose.material.icons.Icons.AutoMirrored.Rounded.ArrowForward, null, tint = colors.onAccent,
                 modifier = Modifier.size(18.dp))
        }
    }
}

/** The Charge band's word, as the Charge page names it (`forge_cband_*`). */
internal fun chargeBandWord(score: Double): Int = when (ChargeBand.of(score)) {
    ChargeBand.Depleted -> R.string.forge_cband_depleted
    ChargeBand.Low -> R.string.forge_cband_low
    ChargeBand.Moderate -> R.string.forge_cband_moderate
    ChargeBand.Primed -> R.string.forge_cband_primed
    ChargeBand.Peak -> R.string.forge_cband_peak
}

/** Effort against today's target in one word, as iOS's `effortWord`. */
internal fun effortTargetWord(effortStored: Double, target: ClosedFloatingPointRange<Double>): Int = when {
    effortStored < target.start -> R.string.forge_a_below_target
    effortStored > target.endInclusive -> R.string.forge_a_above_target
    else -> R.string.forge_a_within_target
}
