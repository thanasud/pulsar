package com.noop.ui.forge

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.produceState
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.material3.Icon
import androidx.compose.material.icons.Icons
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.clickable
import androidx.compose.foundation.background
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.Bolt
import androidx.compose.material.icons.rounded.Gesture
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.animation.animateContentSize
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.noop.R
import com.noop.core.CoreMomentum
import com.noop.core.CoreRead
import com.noop.core.CoreShadow
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * Today's host inputs for Momentum, as iOS's `DashboardMomentum.LiveInput` reads them from `AppModel`: the health
 * alert the banner shows, the strap's runtime left on this discharge (Classic Today's `BatteryEstimator` read, none
 * while charging or disconnected) and the cycle phase while cycle tracking is on.
 */
@Composable
internal fun rememberMomentumLive(viewModel: com.noop.ui.AppViewModel): CoreMomentum.Live {
    val alert by viewModel.healthAlert.collectAsState()
    val signals by viewModel.v5Signals.collectAsState()
    val cycleOn by viewModel.cycleTrackingEnabled.collectAsState()
    val live = rememberLive(viewModel) { it.steady() }
    val hours by produceState<Double?>(null, live.connected, live.charging, live.batteryPct, live.whoop5Detected) {
        value = if (!live.connected || live.charging == true) null else withContext(Dispatchers.IO) {
            runCatching {
                val now = System.currentTimeMillis() / 1000
                val samples = viewModel.repo.batterySamples(viewModel.activeStrapId, now - 14L * 86_400, now, limit = 2_000)
                    .mapNotNull { s -> s.soc?.let { s.ts to it } }
                val rated = if (live.whoop5Detected) com.noop.analytics.BatteryEstimator.ratedLifeHoursWhoop5
                            else com.noop.analytics.BatteryEstimator.ratedLifeHoursWhoop4
                com.noop.analytics.BatteryEstimator.estimate(samples, rated)?.hoursRemaining?.takeIf { it.isFinite() && it > 0 }
            }.getOrNull()
        }
    }
    val cycle = signals?.cycle?.takeIf { cycleOn }
    // The one resolved phase (logged period first), the one the cycle page and the iPhone name.
    return CoreMomentum.Live(healthAlert = alert, strapHoursRemaining = hours, cyclePhase = cycle?.resolved,
                             cycleDayLow = cycle?.resolvedCycleDay ?: cycle?.cycleDayLow,
                             cycleDayHigh = cycle?.resolvedCycleDay ?: cycle?.cycleDayHigh)
}

internal data class MomentumFeedState(val loaded: Boolean = false, val messages: List<CoreMomentum.Message>? = null)

/** Distinguishes an unresolved feed, a failed read and an honestly empty result. */
@Composable
internal fun momentumFeed(retry: Int, live: CoreMomentum.Live = CoreMomentum.Live()): MomentumFeedState {
    val context = LocalContext.current
    val revision by CoreShadow.dataRevision.collectAsState()
    val lifecycleOwner = LocalLifecycleOwner.current
    var foregroundRefresh by remember { mutableIntStateOf(0) }
    LaunchedEffect(lifecycleOwner) {
        lifecycleOwner.lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            foregroundRefresh++
            var day = withContext(Dispatchers.IO) { CoreMomentum.logicalDay() }
            while (true) {
                delay(60_000)
                val currentDay = withContext(Dispatchers.IO) { CoreMomentum.logicalDay() }
                if (currentDay != null && currentDay != day) {
                    day = currentDay
                    foregroundRefresh++
                }
            }
        }
    }
    var state by remember { mutableStateOf(MomentumFeedState()) }
    LaunchedEffect(revision, retry, foregroundRefresh, live) {
        // Only a retry after a failed read goes back to "loading". Every other reload keeps what is on
        // screen until the new answer is in: the data revision ticks with each synced batch, and
        // resetting here blanked the Momentum page every few seconds while a strap synced (tester
        // report, 2026-11-23).
        if (state.messages == null) state = state.copy(loaded = false)
        val messages = withContext(Dispatchers.IO) {
            CoreRead.open(context)
            CoreMomentum.feed(context, dismissedTrainingWorkouts(context), live)
        }
        state = MomentumFeedState(loaded = true, messages = messages)
        // Once a day the coach words the rows itself (`MomentumWords`); the feed is read again when it did.
        if (messages != null && com.noop.ui.BottomBarStyleStore.coachEnabled &&
            withContext(Dispatchers.IO) { com.noop.core.CoreCoach.wordMomentum(context) }) {
            val worded = withContext(Dispatchers.IO) { CoreMomentum.feed(context, dismissedTrainingWorkouts(context), live) }
            if (worded != null) state = MomentumFeedState(loaded = true, messages = worded)
        }
    }
    LaunchedEffect(state.messages?.firstOrNull()?.kind) {
        state.messages?.firstOrNull()?.let { CoreMomentum.noteShown(context, it.kind) }
    }
    return state
}

@Composable
internal fun ForgeTodayMomentum(viewModel: com.noop.ui.AppViewModel) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var retry by remember { mutableIntStateOf(0) }
    val state = momentumFeed(retry, rememberMomentumLive(viewModel))
    var hideFailed by remember { mutableStateOf(false) }
    var page by rememberSaveable { mutableStateOf<String?>(null) }
    val top = state.messages?.firstOrNull()
    var tileHidden by remember { mutableStateOf(emptySet<String>()) }
    LaunchedEffect(state.messages) { tileHidden = withContext(Dispatchers.IO) { CoreMomentum.tileHidden(context) } }
    if (ForgeDesign.preview) {
        // The new design's tile, as iOS's ForgeMomentumWidget: the first open message on the card itself with its check
        // mark, and under it how many more there are, which opens the page. With this tile on the board the card under
        // the rings leaves Momentum to it, so every message has one place.
        val amber = ForgeTokens.StrandPalette.metricAmber.resolve()
        val day = com.noop.ui.logicalDayNow().toString()
        val doneRaw by MomentumDoneToday.state(context)
        val open = MomentumDoneToday.open(state.messages.orEmpty(), doneRaw, day)
        val rows = open.filter { it.kind !in tileHidden }
        ForgeCard(Modifier.fillMaxWidth()) {
            Box(Modifier.fillMaxWidth().clickable { page = "momentum" }) {
                ForgeTileHeader(stringResource(R.string.forge_mw_title), Icons.Rounded.AutoAwesome, amber)
            }
            Spacer(Modifier.height(ForgeMetrics.space3))
            val first = rows.firstOrNull()
            if (first == null) {
                // "Nothing stands out" only for a feed that was read; not yet read or not readable says so.
                val line = when {
                    !state.loaded -> R.string.forge_momentum_loading
                    state.messages == null -> R.string.forge_momentum_unavailable
                    state.messages.isNotEmpty() -> R.string.forge_mw_all_seen
                    else -> R.string.forge_mw_none
                }
                ForgeTileEmpty(if (state.messages.isNullOrEmpty()) Icons.Rounded.AutoAwesome else Icons.Rounded.CheckCircle,
                               stringResource(line), amber)
            } else {
                fun hide(kind: String) {
                    tileHidden = tileHidden + kind
                    scope.launch { withContext(Dispatchers.IO) { CoreMomentum.hideOnTile(context, kind) } }
                }
                MomentumFirst(first, more = rows.size - 1, amber, onOpen = { page = "momentum" },
                              onDone = { MomentumDoneToday.add(context, first.kind, day) }, onHide = ::hide,
                              onAnswered = { retry++ })
            }
        }
    } else if (top != null) {
        Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
            MomentumMessageCard(top, compact = true, onOpen = { page = "momentum" }, onHide = {
                scope.launch {
                    hideFailed = !withContext(Dispatchers.IO) { CoreMomentum.snooze(context, top.kind) }
                }
            })
            if (hideFailed) Text(stringResource(R.string.forge_momentum_hide_failed),
                style = Forge.type.caption, color = Forge.colors.textSecondary)
        }
    }
    fun close() { page = null; retry++ }
    page?.let { selected ->
        ForgeOverlayPage(onDismiss = ::close) {
            ForgeSceneBackdrop(ForgeBackdrop.Sky) {
                when (selected) {
                    "goalJourney" -> { BackHandler { page = "momentum" }; ForgeGoalsPage(onBack = { page = "momentum" }) }
                    "plan" -> { BackHandler { page = "momentum" }; ForgeCoachPlanPage(onBack = { page = "momentum" }) }
                    "chargeBreakdown" -> {
                        ForgeMomentumPage(onBack = ::close, onDestination = { page = it })
                        ChargeBreakdownHost(viewModel, onDismiss = { page = "momentum" })
                    }
                    "liveSession" -> {
                        BackHandler { page = "momentum" }
                        Hosted(stringResource(R.string.nav_live), onBack = { page = "momentum" }) { com.noop.ui.LiveScreen(viewModel) }
                    }
                    else -> ForgeMomentumPage(onBack = ::close, onDestination = { page = it })
                }
            }
        }
    }
}

@Composable
fun ForgeMomentumPage(onBack: () -> Unit, onDestination: (String) -> Unit) {
    var retry by remember { mutableIntStateOf(0) }
    val scope = rememberCoroutineScope()
    val coachOn = com.noop.ui.BottomBarStyleStore.coachEnabled
    var coachOpen by remember { mutableStateOf(false) }
    val state = momentumFeed(retry)
    val messages = state.messages
    SettingsColumn {
        PageTitle(stringResource(R.string.forge_momentum_title), onBack)
        Text(stringResource(R.string.forge_momentum_subtitle), style = Forge.type.subhead, color = Forge.sceneInk.secondary)
        when {
            !state.loaded -> ForgeCard(Modifier.fillMaxWidth()) {
                Text(stringResource(R.string.forge_momentum_loading), style = Forge.type.headline, color = Forge.colors.text)
            }
            messages == null -> ForgeCard(Modifier.fillMaxWidth()) {
                Text(stringResource(R.string.forge_momentum_unavailable), style = Forge.type.body, color = Forge.colors.textSecondary)
                TextButton(onClick = { retry++ }) { Text(stringResource(R.string.forge_report_retry)) }
            }
            messages.isEmpty() -> ForgeCard(Modifier.fillMaxWidth()) {
                Text(stringResource(R.string.forge_momentum_empty), style = Forge.type.headline, color = Forge.colors.text)
                Text(stringResource(R.string.forge_momentum_quiet), style = Forge.type.body, color = Forge.colors.textSecondary)
            }
            // The page keeps every row in full (owner 2026-11-28); putting one away happens on Today's tile.
            else -> messages.forEach { m ->
                MomentumMessageCard(m, onDestination = onDestination, onAnswered = { retry++ },
                    // A question about this row takes its words and figures along, as a metric card's does.
                    onAskCoach = if (!coachOn) null else ({
                        scope.launch {
                            val card = withContext(Dispatchers.IO) { com.noop.core.CoreCoach.momentumContext(m) }
                            if (card != null) { com.noop.ui.CoachHandoff.pendingCard = card; coachOpen = true }
                        }
                    }))
            }
        }
    }
    if (coachOpen) {
        ForgeOverlayPage(onDismiss = { coachOpen = false }) {
            ForgeSceneBackdrop(ForgeBackdrop.Sky) {
                ForgeCoachDestination(stringResource(R.string.nav_coach), onBack = { coachOpen = false }, onOpen = {})
            }
        }
    }
}

/** The first open message, the hint that it can be swiped away, and how many more there are (iOS `ForgeMomentumWidget`).
 *  Swiping it away or ticking it brings the next one up. */
@OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
@Composable
private fun MomentumFirst(first: CoreMomentum.Message, more: Int, amber: androidx.compose.ui.graphics.Color, onOpen: () -> Unit,
                          onDone: () -> Unit, onHide: (String) -> Unit, onAnswered: () -> Unit = {}) {
    val context = LocalContext.current
    Column(Modifier.animateContentSize(), verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
        androidx.compose.runtime.key(first.kind) {
            val swipe = androidx.compose.material3.rememberSwipeToDismissBoxState(
                confirmValueChange = { value ->
                    if (value == androidx.compose.material3.SwipeToDismissBoxValue.EndToStart) {
                        MomentumSwipeHintState.markSeen(context)
                        onHide(first.kind)
                    }
                    value == androidx.compose.material3.SwipeToDismissBoxValue.EndToStart
                },
            )
            androidx.compose.material3.SwipeToDismissBox(state = swipe, enableDismissFromStartToEnd = false, backgroundContent = {}) {
                // Not a link, as on iOS: the tile's head opens the Momentum page.
                MomentumRow(first, amber, onDone = onDone, onAnswered = onAnswered)
            }
        }
        MomentumSwipeHint()
        if (more > 0) {
            HubDivider(0.dp)
            Box(Modifier.fillMaxWidth().heightIn(min = 32.dp).clickable(role = androidx.compose.ui.semantics.Role.Button, onClick = onOpen),
                contentAlignment = Alignment.CenterStart) {
                Text(com.noop.core.StudioText.t("%lld more", more), style = Forge.type.subhead, color = Forge.colors.textSecondary)
            }
        }
    }
}

/** The message on the card itself: its mark and subject, the headline, the reason, the figure where the headline lacks
 *  it, and the check that puts it away for today. */
@Composable
private fun MomentumRow(m: CoreMomentum.Message, amber: androidx.compose.ui.graphics.Color, onDone: () -> Unit,
                        onAnswered: () -> Unit = {}) {
    val colors = Forge.colors
    val tint = when (m.tone) {
        "positive" -> colors.charge
        "caution" -> colors.effort
        "critical" -> colors.heart
        else -> amber
    }
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(verticalAlignment = Alignment.Top) {
            Box(Modifier.width(28.dp).height(36.dp), contentAlignment = Alignment.Center) {
                Icon(momentumIcon(m.kind), contentDescription = null, tint = tint, modifier = Modifier.size(22.dp))
            }
            Spacer(Modifier.width(ForgeMetrics.space3))
            Column(Modifier.weight(1f)) {
                Text(stringResource(topicRes(m.kind)), style = Forge.type.caption, color = colors.textSecondary)
                Text(m.headline, style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold), color = colors.text)
            }
            val done = stringResource(R.string.forge_mt_done)
            Box(Modifier.size(44.dp).clickable(role = androidx.compose.ui.semantics.Role.Button, onClickLabel = done, onClick = onDone),
                contentAlignment = Alignment.Center) {
                Box(Modifier.size(36.dp).background(colors.textSecondary.copy(alpha = 0.12f), CircleShape), contentAlignment = Alignment.Center) {
                    Icon(Icons.Rounded.Check, contentDescription = done, tint = colors.text, modifier = Modifier.size(18.dp))
                }
            }
        }
        if (m.detail.isNotEmpty()) Text(m.detail, style = Forge.type.caption, color = colors.textSecondary, maxLines = 3,
                                        overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
        m.compactDelta?.let { ForgeStateChip(it, tint) }
        MomentumAnswers(m, tint, onAnswered)
    }
}

/** The answers under a lively moment (iOS `MomentumAnswers`): the morning talk's "How did you sleep?" and a workout's
 *  "How did it feel?". A tap marks the answer at once, stores it through the core and reads the feed again. */
@Composable
internal fun MomentumAnswers(m: CoreMomentum.Message, tint: androidx.compose.ui.graphics.Color, onAnswered: () -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        MomentumAnswerRow(m, tint, onAnswered)
        MomentumOnward(m, tint)
    }
}

/** Where the morning talk's one way on leads (plan "lebendig"): the shell opens it, as iOS `NavRouter.request`. */
internal object MomentumRequest {
    val pending = mutableStateOf<String?>(null)
    /** Before a message id: that letter, from its tapped notification. */
    const val LETTER = "letter:"
}

/** The morning talk's one way on: today's letter, or yesterday's open journal once answered (iOS `MomentumAnswers`). */
@Composable
private fun MomentumOnward(m: CoreMomentum.Message, tint: androidx.compose.ui.graphics.Color) {
    val destination = m.destination ?: return
    val title = m.actionTitle ?: return
    if (destination != "morningLetter" && destination != "journalYesterday") return
    androidx.compose.material3.TextButton(onClick = { MomentumRequest.pending.value = destination },
        modifier = Modifier.heightIn(min = ForgeMetrics.minHitTarget)) {
        Text(title, style = Forge.type.caption, color = tint)
    }
}

@Composable
private fun MomentumAnswerRow(m: CoreMomentum.Message, tint: androidx.compose.ui.graphics.Color, onAnswered: () -> Unit) {
    val key = m.answerKey ?: return
    if (m.answers.isEmpty()) return
    val scope = rememberCoroutineScope()
    var chosen by remember(m.kind, key, m.answered) { mutableStateOf(m.answered) }
    // A 1 to 10 rating fills the row in equal steps; three words keep their own width (iOS MomentumAnswers).
    val scale = m.answers.size > 3
    Row(Modifier.then(if (scale) Modifier.fillMaxWidth() else Modifier),
        horizontalArrangement = Arrangement.spacedBy(if (scale) 4.dp else 8.dp)) {
        m.answers.forEach { answer ->
            val on = chosen == answer.value
            Box(Modifier.then(if (scale) Modifier.weight(1f) else Modifier).clip(CircleShape)
                    .background(if (on) tint else tint.copy(alpha = 0.12f), CircleShape)
                    .clickable(role = androidx.compose.ui.semantics.Role.Button) {
                        chosen = answer.value
                        scope.launch {
                            withContext(Dispatchers.IO) { CoreMomentum.answer(m.kind, key, answer.value) }
                            onAnswered()
                        }
                    }
                    .semantics { selected = on }
                    .padding(horizontal = if (scale) 0.dp else 12.dp, vertical = 7.dp),
                contentAlignment = Alignment.Center) {
                Text(answer.title, style = Forge.type.caption, color = if (on) Forge.colors.surface else tint)
            }
        }
    }
}

/** Whether the wearer has swiped a Momentum card away once (iOS `MomentumSwipeHint.seenKey`). One state for the whole
 *  process, so a swipe on the tile also quiets the line under Today's card. */
internal object MomentumSwipeHintState {
    private const val KEY = "forge.momentum.swipeHintSeen"
    private var seen: androidx.compose.runtime.MutableState<Boolean>? = null

    fun state(context: android.content.Context): androidx.compose.runtime.MutableState<Boolean> =
        seen ?: mutableStateOf(com.noop.ui.NoopPrefs.of(context).getBoolean(KEY, false)).also { seen = it }

    fun markSeen(context: android.content.Context) {
        state(context).value = true
        com.noop.ui.NoopPrefs.of(context).edit().putBoolean(KEY, true).apply()
    }
}

/** One line under a swipeable Momentum card until the wearer has swiped one away once (owner 2026-12-06, iOS
 *  `MomentumSwipeHint`): the swipe had no visible sign, so it was only found by accident. */
@Composable
internal fun MomentumSwipeHint() {
    val context = LocalContext.current
    if (MomentumSwipeHintState.state(context).value) return
    val colors = Forge.colors
    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.clearAndSetSemantics {}) {
        Icon(Icons.Rounded.Gesture, contentDescription = null,
             tint = colors.textSecondary, modifier = Modifier.size(14.dp))
        Spacer(Modifier.width(ForgeMetrics.space2))
        Text(stringResource(R.string.forge_momentum_swipe_hint), style = Forge.type.caption, color = colors.textSecondary)
    }
}
