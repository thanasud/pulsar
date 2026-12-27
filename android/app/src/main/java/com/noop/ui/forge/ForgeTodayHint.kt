package com.noop.ui.forge

import androidx.compose.foundation.border
import androidx.compose.material.icons.rounded.Check
import androidx.compose.foundation.shape.CircleShape
import android.content.Context
import androidx.compose.animation.animateContentSize
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Bedtime
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.DirectionsWalk
import androidx.compose.material.icons.rounded.Flag
import androidx.compose.material.icons.rounded.Info
import androidx.compose.material.icons.rounded.Hotel
import androidx.compose.material.icons.rounded.Spa
import androidx.compose.material.icons.rounded.LocalFireDepartment
import androidx.compose.material.icons.rounded.MonitorHeart
import androidx.compose.material.icons.rounded.Accessibility
import androidx.compose.material.icons.rounded.SettingsInputAntenna
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.noop.R
import com.noop.core.CoreMomentum
import com.noop.core.CoreRead
import com.noop.core.SwiftCore
import com.noop.ui.AppViewModel
import androidx.compose.ui.text.style.TextOverflow
import com.noop.ui.NoopPrefs
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

/**
 * Fork (DX23876), Forge parity 2026-11: the data's notices on the new design's Today, as Apple's `ForgeNotices`: the
 * Momentum signals worth an entry, each through the week-long cooldown of its topic. The cooldown itself is the shared
 * `TimelineFeed.admit` in the core (`timeline.admit`), so both apps admit the same notices; the log lives under
 * Apple's key and stays opaque here. Analysis migration required: no.
 */
internal object TodayNotices {
    const val LOG_KEY = "forge.timeline.noticeLog"
    const val LESS_OFTEN_KEY = "forge.timeline.lessOften"
    const val MUTED_KEY = "forge.timeline.mutedTopics"

    data class Notice(val key: String, val at: Long, val topic: String, val tone: String, val headline: String,
                      val detail: String, val destination: String?, val actionTitle: String?)

    /** The Momentum kinds that become notices, by topic (`ForgeNotices.topic`); the rest are said elsewhere. */
    fun topic(kind: String): String? = when (kind) {
        "healthAlert", "hrvTrend" -> "bodySignals"
        "strapBattery", "caughtUp" -> "device"
        "restDayNeeded", "planDeviation" -> "load"
        "sleepCatchUp" -> "sleep"
        "milestone", "weightMilestone", "streak", "weeklyTrainingGoal" -> "goals"
        else -> null
    }

    /** Momentum's tone as the severity the cooldown compares: a step up in tone is "clearly worse". */
    fun severity(tone: String): Double = when (tone) {
        "positive" -> 1.0
        "caution" -> 3.0
        "critical" -> 4.0
        else -> 2.0
    }

    /** A reached milestone or a streak is its own news each time, and so is a strap catching up on missed nights. */
    fun isEvent(kind: String): Boolean =
        kind == "milestone" || kind == "weightMilestone" || kind == "streak" || kind == "caughtUp"

    fun key(m: CoreMomentum.Message): String = if (topic(m.kind) == "goals") "${m.kind}|${m.headline}" else m.kind

    private fun list(context: Context, key: String): Set<String> =
        (NoopPrefs.of(context).getString(key, "") ?: "").split(",").filter { it.isNotEmpty() }.toSet()

    /** The admitted notices for [day], each at the moment it first appeared; the log is written back. Blocking. */
    fun notices(context: Context, momentum: List<CoreMomentum.Message>, day: String, nowSec: Long): List<Notice> {
        if (!SwiftCore.available) return emptyList()
        val byKey = LinkedHashMap<String, Notice>()
        val candidates = JSONArray()
        val muted = list(context, MUTED_KEY)
        for (m in momentum) {
            val topic = topic(m.kind) ?: continue
            val k = key(m)
            if (byKey.containsKey(k) || topic in muted) continue
            candidates.put(JSONObject().put("key", k).put("topic", topic).put("severity", severity(m.tone)).put("isEvent", isEvent(m.kind)))
            byKey[k] = Notice(k, nowSec, topic, m.tone, m.headline,
                              listOfNotNull(m.detail, m.actionLine).filter { it.isNotEmpty() }.joinToString(" "),
                              m.destination, m.actionTitle)
        }
        val prefs = NoopPrefs.of(context)
        val args = JSONObject().put("candidates", candidates).put("log", prefs.getString(LOG_KEY, "[]") ?: "[]")
            .put("day", day).put("now", nowSec.toDouble()).put("lessOften", JSONArray(list(context, LESS_OFTEN_KEY).toList()))
        val out = SwiftCore.call("timeline.admit", args.toString())?.let { runCatching { JSONObject(it) }.getOrNull() } ?: return emptyList()
        out.optString("log").takeIf { it.isNotEmpty() && it != prefs.getString(LOG_KEY, null) }?.let {
            prefs.edit().putString(LOG_KEY, it).apply()
        }
        val admitted = out.optJSONArray("admitted") ?: return emptyList()
        return (0 until admitted.length()).mapNotNull { i ->
            val a = admitted.getJSONObject(i)
            byKey[a.getString("key")]?.copy(at = a.optDouble("at", nowSec.toDouble()).toLong())
        }
    }
}

/**
 * The one hint under Today's rings, as Apple's `ForgeTodayHint`: the most pressing thing the day holds, put away with
 * a cross for today, the other candidates one tap away under it. Pure; the card below draws it.
 */
internal object TodayHints {
    const val DISMISSED_KEY = "forge.today.hintDismissed"

    sealed interface Source {
        data class Notice(val notice: TodayNotices.Notice) : Source
        data object WeighIn : Source
        data class Coach(val note: com.noop.core.CoreCoach.Note) : Source
        data object Proposal : Source
    }

    data class Hint(val id: String, val source: Source, val title: String, val detail: String?)

    private val toneRank = mapOf("critical" to 0, "caution" to 1, "neutral" to 2, "positive" to 3)

    /**
     * The day's candidates, most pressing first: a raised warning, then the other notices (care before news), then a
     * missing weigh-in, with a plan waiting for an answer and the newest coach note after the warning. Dismissed ones
     * are left out.
     */
    fun candidates(notices: List<TodayNotices.Notice>, weighIn: Boolean, weighTitle: String, weighDetail: String,
                   dismissed: Set<String>, proposal: Boolean = false, proposalTitle: String = "",
                   coach: com.noop.core.CoreCoach.Note? = null): List<Hint> {
        fun hint(n: TodayNotices.Notice) = Hint(n.key, Source.Notice(n), n.headline, n.detail.ifEmpty { null })
        val out = mutableListOf<Hint>()
        out += notices.filter { it.tone == "critical" }.sortedByDescending { it.at }.map(::hint)
        // A plan waiting for an answer, then the newest coach note, as iOS ranks them.
        if (proposal) out += Hint("hint.proposal", Source.Proposal, proposalTitle, null)
        coach?.let { out += Hint(it.id, Source.Coach(it), it.headline, it.body.ifEmpty { null }) }
        out += notices.filter { it.tone != "critical" }
            .sortedWith(compareBy<TodayNotices.Notice>({ toneRank[it.tone] ?: 9 }, { -it.at })).map(::hint)
        if (weighIn) out += Hint("hint.weighIn", Source.WeighIn, weighTitle, weighDetail)
        return out.filter { it.id !in dismissed }
    }

    /** The coach note the hint shows, so the rail leaves it out (iOS: the day leaves the hint's entry out). */
    @Volatile var lastCoachHintId: String? = null
    @Volatile var lastCoachNote: com.noop.core.CoreCoach.Note? = null
    @Volatile var lastProposal: Boolean = false

    /**
     * The day's admitted notices and whether a weight goal misses its weigh-in (Apple's `weighInDue`), the inputs of
     * [candidates]. Blocking; the hint card and the timeline both read it, so the timeline can leave out the hint's entry.
     */

    /** The Momentum kinds of the last [load], for the evening report's bedtime line (iOS reads `.sleepCatchUp`). */
    @Volatile var lastMomentumKinds: Set<String> = emptySet()

    suspend fun load(context: Context, live: CoreMomentum.Live, day: String): Pair<List<TodayNotices.Notice>, Boolean> {
        CoreRead.open(context)
        val dismissedWorkouts = dismissedTrainingWorkouts(context)
        val momentum = CoreMomentum.feed(context, dismissedWorkouts, live).orEmpty()
        lastMomentumKinds = momentum.map { it.kind }.toSet()
        // The coach's newest note of today and a plan waiting for today's answer, while the coach is on.
        val coachOn = com.noop.ui.BottomBarStyleStore.coachEnabled
        lastCoachNote = if (!coachOn) null else runCatching { com.noop.core.CoreCoach.notes() }.getOrDefault(emptyList())
            .firstOrNull { java.time.Instant.ofEpochSecond(it.date).atZone(java.time.ZoneId.systemDefault()).toLocalDate().toString() == day }
        lastProposal = coachOn && runCatching {
            com.noop.core.CoreCoach.plan(com.noop.ui.UnitPrefs.effortScale(context).raw)?.pending?.any { it.day == day }
        }.getOrNull() == true
        val notices = TodayNotices.notices(context, momentum, day, System.currentTimeMillis() / 1000)
        val weightGoal = com.noop.core.CoreGoals.snapshot(context, dismissedWorkouts)?.longTerm.orEmpty()
            .any { it.kind == "weight" && (it.status == "active" || it.status == "paused") }
        val weighIn = weightGoal && run {
            val last = com.noop.core.CoreBody.snapshot(context, days = 30)?.weighIns?.maxOfOrNull { it.day }
            last == null || last < java.time.LocalDate.now().minusDays(7).toString()
        }
        return notices to weighIn
    }

    /** The dismissed hints of [day] from their stored form ("day|id" lines); other days' lines are ignored. */
    fun dismissed(raw: String, day: String): Set<String> =
        raw.split("\n").mapNotNull { line ->
            val parts = line.split("|", limit = 2)
            if (parts.size == 2 && parts[0] == day) parts[1] else null
        }.toSet()

    /** [raw] with [id] dismissed for [day], keeping only that day's lines so the store never grows. */
    fun dismissing(id: String, day: String, raw: String): String =
        (raw.split("\n").filter { it.startsWith("$day|") } + "$day|$id").joinToString("\n")
}

/** A notice's symbol from its topic and its colour from its tone, as Apple's `noticeLook`. */
@Composable
private fun hintLook(source: TodayHints.Source): Pair<ImageVector, Color> {
    val colors = Forge.colors
    return when (source) {
        TodayHints.Source.WeighIn -> Icons.Rounded.Accessibility to colors.rest
        is TodayHints.Source.Coach -> Icons.Rounded.MonitorHeart to colors.accent
        TodayHints.Source.Proposal -> Icons.Rounded.Flag to colors.accent
        is TodayHints.Source.Notice -> {
            val n = source.notice
            val tint = when (n.tone) {
                "positive" -> colors.charge
                "caution" -> colors.effort
                "critical" -> if (n.key == "healthAlert") ForgeTokens.Color.systemRed.resolve() else colors.effort
                else -> colors.accent
            }
            // The row's own symbol (`momentumIcon`, as iOS's `MomentumSymbol`); the topic only for anything else.
            val icon = momentumIconOrNull(n.key.substringBefore("|")) ?: when (n.topic) {
                "sleep" -> Icons.Rounded.Bedtime
                "load" -> Icons.Rounded.LocalFireDepartment
                "bodySignals" -> Icons.Rounded.MonitorHeart
                "movement" -> Icons.Rounded.DirectionsWalk
                "goals" -> Icons.Rounded.Flag
                "device" -> Icons.Rounded.SettingsInputAntenna
                else -> Icons.Rounded.Info
            }
            icon to tint
        }
    }
}


/**
 * One card for today under the rings, as iOS's `todayCard` (owner 2026-11-28): the advice as a sentence and why (the
 * coach's words while they belong to this advice, the core's fixed reason otherwise), the week against the goal, the
 * coach's suggestion waiting for an answer and every hint of the day, open. It replaces the advice card and the hint
 * card that said the same day twice. Every sentence comes from the core, so both apps say the same in every language.
 */
@Composable
@OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
internal fun ForgeTodayCard(viewModel: AppViewModel, day: String, onCharge: () -> Unit, onGoals: () -> Unit,
                            onPlan: () -> Unit, onWeight: () -> Unit, basisLine: String? = null,
                            onMomentum: () -> Unit = {}) {
    val context = LocalContext.current
    val colors = Forge.colors
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    val guidance = rememberTrainingGuidance()
    val live = rememberMomentumLive(viewModel)
    val revision by com.noop.core.CoreShadow.dataRevision.collectAsState()
    var planRevision by remember { mutableIntStateOf(0) }
    val coachOn = com.noop.ui.BottomBarStyleStore.coachEnabled
    val loaded by produceState<Pair<List<TodayNotices.Notice>, Boolean>>(emptyList<TodayNotices.Notice>() to false, revision, live, day) {
        value = withContext(Dispatchers.IO) { TodayHints.load(context, live, day) }
    }
    val adviceKey = guidance?.advice?.key.orEmpty()
    val words by produceState<Pair<String, String>?>(null, adviceKey, revision) {
        value = withContext(Dispatchers.IO) { com.noop.core.CoreCoach.adviceWords(adviceKey) }
    }
    // The note under the advice is not repeated in the timeline.
    TodayHints.lastCoachHintId = words?.second
    val scale = com.noop.ui.UnitPrefs.effortScale(context).raw
    val proposal by produceState<com.noop.core.CoreCoach.PlanRow?>(null, revision, planRevision, coachOn) {
        value = if (!coachOn) null else withContext(Dispatchers.IO) {
            runCatching { com.noop.core.CoreCoach.plan(scale)?.pending?.firstOrNull { it.day == day } }.getOrNull()
        }
    }
    val hints = TodayHints.candidates(loaded.first, loaded.second, stringResource(R.string.forge_hint_weigh_title),
                                      stringResource(R.string.forge_hint_weigh_detail), emptySet())
    // The day's message from Momentum leads the card (iOS `momentumSection`); one ticked off today gives way to the next.
    val feed = momentumFeed(0, live)
    val doneRaw by MomentumDoneToday.state(context)
    val pending = MomentumDoneToday.open(feed.messages.orEmpty(), doneRaw, day)
    // With a Momentum tile on the new board the tile carries the messages, so they are not said a second time here.
    val momentumOnBoard = ForgeDesign.preview && TodayWidgets.load(context).any { it.kind == TodayWidget.Kind.Momentum }
    val top = if (momentumOnBoard) null else pending.firstOrNull()
    // The message above is not said again below it as a hint.
    // Nor under another key: a notice that says what the message says (the week's missing sessions) is the same fact twice.
    val shownHints = hints.filterNot { h ->
        (h.source as? TodayHints.Source.Notice)?.notice?.key == top?.kind || (top != null && h.title == top.headline)
    }
    if (guidance == null && proposal == null && shownHints.isEmpty() && top == null) return
    // Swiped away for today (owner 2026-11-28, iOS `TodayCardHidden`): away until the advice, the suggestion or a
    // hint is new. The Training tab keeps the advice in its own card.
    val fingerprint = (listOf(guidance?.advice?.key ?: "-", proposal?.id ?: "-") + shownHints.map { it.id } + listOfNotNull(top?.kind)).joinToString("|")
    var hiddenRaw by remember { mutableStateOf(com.noop.ui.NoopPrefs.of(context).getString(TODAY_CARD_HIDDEN, "") ?: "") }
    var justHidden by remember { mutableStateOf(false) }
    if (hiddenRaw == day + "\n" + fingerprint) {
        // Right after a swipe: one line to take it back (iOS `todayCard`). It leaves on its own.
        if (justHidden) {
            LaunchedEffect(Unit) { kotlinx.coroutines.delay(8_000); justHidden = false }
            ForgeCard(Modifier.fillMaxWidth(), contentPadding = ForgeMetrics.space3) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(stringResource(R.string.forge_today_hidden_line), style = Forge.type.caption,
                         color = colors.textSecondary, modifier = Modifier.weight(1f))
                    Spacer(Modifier.width(ForgeMetrics.space2))
                    androidx.compose.material3.TextButton(onClick = {
                        com.noop.ui.NoopPrefs.of(context).edit().remove(TODAY_CARD_HIDDEN).apply()
                        hiddenRaw = ""
                        justHidden = false
                    }) { Text(stringResource(R.string.forge_se_undo), color = colors.accent) }
                }
            }
        }
        return
    }
    fun act(h: TodayHints.Hint) {
        when (val s = h.source) {
            TodayHints.Source.WeighIn -> onWeight()
            is TodayHints.Source.Coach, TodayHints.Source.Proposal -> onPlan()
            is TodayHints.Source.Notice -> when (s.notice.destination) {
                "chargeBreakdown" -> onCharge()
                "goalJourney" -> onGoals()
                "plan" -> onPlan()
                else -> Unit
            }
        }
    }
    val swipe = androidx.compose.material3.rememberSwipeToDismissBoxState(
        confirmValueChange = { value ->
            if (value == androidx.compose.material3.SwipeToDismissBoxValue.EndToStart) {
                val raw = day + "\n" + fingerprint
                com.noop.ui.NoopPrefs.of(context).edit().putString(TODAY_CARD_HIDDEN, raw).apply()
                hiddenRaw = raw
                justHidden = true
                MomentumSwipeHintState.markSeen(context)
            }
            value == androidx.compose.material3.SwipeToDismissBoxValue.EndToStart
        },
    )
    androidx.compose.material3.SwipeToDismissBox(state = swipe, enableDismissFromStartToEnd = false, backgroundContent = {}) {
    val hideLabel = stringResource(R.string.forge_momentum_hide)
    ForgeCard(Modifier.fillMaxWidth()
                  // The swipe has a twin TalkBack offers, as iOS's long press does.
                  .semantics {
                      customActions = listOf(androidx.compose.ui.semantics.CustomAccessibilityAction(hideLabel) {
                          val raw = day + "\n" + fingerprint
                          com.noop.ui.NoopPrefs.of(context).edit().putString(TODAY_CARD_HIDDEN, raw).apply()
                          hiddenRaw = raw
                          justHidden = true
                          MomentumSwipeHintState.markSeen(context)
                          true
                      })
                  }, minimumOpacity = 0.9f) {
        // The size animation lives inside the card: on the card itself it clipped the shadow to a rectangle.
        Column(Modifier.animateContentSize(), verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space4)) {
            top?.let { m ->
                MomentumSection(m, waiting = pending.size - 1, onDone = { MomentumDoneToday.add(context, m.kind, day) },
                                onMore = onMomentum)
            }
            // The advice speaks when it decides something; a plain "steady" day is already said by the message above.
            guidance?.takeIf { top == null || it.advice.stance != "steady" }?.let { g ->
                if (top != null) Box(Modifier.fillMaxWidth().height(ForgeMetrics.hairline).background(colors.divider))
                AdviceSection(g, words?.first, onCoach = onPlan, basisLine = basisLine)
            }
            proposal?.let { p ->
                Column(Modifier.fillMaxWidth().background(colors.systemFill, RoundedCornerShape(10.dp)).padding(12.dp),
                       verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        ForgeCategoryMark(Icons.Rounded.Flag, colors.accent, 32.dp)
                        Spacer(Modifier.width(ForgeMetrics.space3))
                        Column {
                            Text(p.sport.ifEmpty { p.summary }, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = colors.text)
                            Text(stringResource(R.string.forge_hint_proposal), style = Forge.type.caption, color = colors.textSecondary)
                        }
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        androidx.compose.material3.TextButton(onClick = {
                            scope.launch { withContext(Dispatchers.IO) { com.noop.core.CoreCoach.plan(scale, op = "accept", id = p.id) }; planRevision++ }
                        }) { Text(stringResource(R.string.forge_cp_accept), color = colors.accent) }
                        androidx.compose.material3.TextButton(onClick = onPlan) { Text(stringResource(R.string.forge_cp_change), color = colors.text) }
                        androidx.compose.material3.TextButton(onClick = {
                            scope.launch { withContext(Dispatchers.IO) { com.noop.core.CoreCoach.plan(scale, op = "decline", id = p.id) }; planRevision++ }
                        }) { Text(stringResource(R.string.forge_cp_not_this), color = colors.textSecondary) }
                    }
                }
            }
            if (shownHints.isNotEmpty()) {
                if (guidance != null || proposal != null) {
                    Box(Modifier.fillMaxWidth().height(ForgeMetrics.hairline).background(colors.divider))
                }
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    shownHints.forEach { h ->
                        Row(Modifier.fillMaxWidth().clickable(role = Role.Button) { act(h) }, verticalAlignment = Alignment.CenterVertically) {
                            val (icon, tint) = hintLook(h.source)
                            ForgeCategoryMark(icon, tint, 32.dp)
                            Spacer(Modifier.width(ForgeMetrics.space3))
                            Text(h.title, style = Forge.type.subhead.copy(fontWeight = FontWeight.Medium), color = colors.text, maxLines = 2,
                                 modifier = Modifier.weight(1f))
                            Icon(Icons.Rounded.ChevronRight, contentDescription = null, tint = colors.textTertiary, modifier = Modifier.size(16.dp))
                        }
                    }
                }
            }
            MomentumSwipeHint()
        }
    }
    }
}

/**
 * Momentum messages ticked off today with the card's check mark, kept with the day (iOS `MomentumDoneToday`). One state
 * for the process, so a tick on the card also moves the Momentum tile: the card shows the first open message, the tile
 * the rest, both from [open].
 */
internal object MomentumDoneToday {
    private const val KEY = "forge.today.momentumDone"
    private var raw: androidx.compose.runtime.MutableState<String>? = null

    fun state(context: android.content.Context): androidx.compose.runtime.MutableState<String> =
        raw ?: mutableStateOf(com.noop.ui.NoopPrefs.of(context).getString(KEY, "") ?: "").also { raw = it }

    private fun kinds(raw: String, day: String): List<String> =
        raw.split("\n", limit = 2).let { if (it.size == 2 && it[0] == day) it[1].split(",") else emptyList() }

    fun open(messages: List<com.noop.core.CoreMomentum.Message>, raw: String, day: String): List<com.noop.core.CoreMomentum.Message> {
        val done = kinds(raw, day)
        return messages.filter { it.kind !in done }
    }

    fun add(context: android.content.Context, kind: String, day: String) {
        val s = state(context)
        val next = day + "\n" + (kinds(s.value, day) + kind).joinToString(",")
        s.value = next
        com.noop.ui.NoopPrefs.of(context).edit().putString(KEY, next).apply()
    }
}

internal fun topicRes(kind: String): Int = when (kind) {
    "statusOverride", "backOnFeet" -> R.string.forge_mt_status
    "caughtUp" -> R.string.life_mt_strap
    "firstCharge" -> R.string.trends_charge
    "learnedNew" -> R.string.w2_learned_topic
    "calibrating" -> R.string.forge_mt_calibrating
    "planDeviation" -> R.string.forge_mt_plan
    "weeklyTrainingGoal" -> R.string.forge_mt_weekly_goal
    "milestone" -> R.string.forge_mt_goal
    "weightMilestone" -> R.string.forge_mt_weight
    "restDayNeeded" -> R.string.forge_mt_rest_day
    "recoveryRead" -> R.string.forge_charge
    "trainingSuggestion", "trainingAdvice", "trainingNote", "workoutMoment" -> R.string.forge_mt_training
    "morningTalk" -> R.string.forge_mt_morning
    "experimentReminder" -> R.string.forge_mt_experiment
    "stepGoal", "stepsBelowUsual" -> R.string.forge_mt_steps
    "sleepCatchUp", "bedtimeTarget" -> R.string.forge_mt_sleep
    "streak" -> R.string.forge_mt_streak
    "hrvTrend" -> R.string.forge_mt_hrv
    "healthAlert" -> R.string.forge_mt_alert
    "strapBattery" -> R.string.forge_mt_battery
    "cyclePhase" -> R.string.forge_mt_cycle
    else -> R.string.forge_mt_goals
}

/**
 * The day's message from Momentum, as iOS's `momentumSection`: its subject beside the symbol with a check mark that
 * puts it away for today, then what to do in bold and the reasons as one paragraph.
 */
@Composable
private fun MomentumSection(m: com.noop.core.CoreMomentum.Message, waiting: Int, onDone: () -> Unit,
                            onMore: () -> Unit) {
    val colors = Forge.colors
    val tint = when (m.tone) {
        "positive" -> colors.charge
        "caution" -> colors.effort
        "critical" -> ForgeTokens.Color.systemRed.resolve()
        else -> ForgeTokens.StrandPalette.metricAmber.resolve()
    }
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
        ForgeCategoryMark(momentumIcon(m.kind), tint, ForgeTokens.NoopMetrics.space10.dp)
        Text(stringResource(topicRes(m.kind)), style = Forge.type.headline.copy(fontWeight = FontWeight.Medium), color = colors.text,
             modifier = Modifier.weight(1f))
        if (waiting > 0) Text("+" + waiting, style = Forge.type.caption.copy(fontFeatureSettings = "tnum"),
                              color = colors.textSecondary)
        val done = stringResource(R.string.forge_mt_done)
        Box(Modifier.size(ForgeMetrics.minHitTarget).clickable(role = Role.Button, onClickLabel = done, onClick = onDone),
            contentAlignment = Alignment.Center) {
            Box(Modifier.size(ForgeTokens.NoopMetrics.compactControlSize.dp).border(ForgeMetrics.hairline, colors.divider, CircleShape),
                contentAlignment = Alignment.Center) {
                Icon(Icons.Rounded.Check, contentDescription = done, tint = colors.textSecondary, modifier = Modifier.size(18.dp))
            }
        }
    }
    // Calm round (2026-12-18, as iOS): the headline at subheadline weight, the reasons cut at two lines with the way to
    // the whole message on the Momentum page.
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(m.headline, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = colors.text)
        val paragraph = listOfNotNull(m.detail, m.actionLine).filter { it.isNotEmpty() }.joinToString(" ")
        if (paragraph.isNotEmpty()) {
            Column {
                Text(paragraph, style = Forge.type.subhead, color = colors.textSecondary, maxLines = 2,
                     overflow = TextOverflow.Ellipsis)
                Text(stringResource(R.string.forge_cn_more), style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold),
                     color = colors.accent,
                     modifier = Modifier.clickable(role = Role.Button, onClick = onMore).padding(vertical = ForgeMetrics.space1))
            }
        }
    }
}

/** Today's card swiped away for the day: the day and what the card said (iOS `TodayCardHidden.key`). */
private const val TODAY_CARD_HIDDEN = "forge.today.cardHidden"

/** The advice part of the Today card: symbol and sentence, and why. */
@Composable
private fun AdviceSection(g: com.noop.core.CoreTrainingGuidance.Snapshot, coachWords: String?, onCoach: () -> Unit,
                          basisLine: String? = null) {
    val colors = Forge.colors
    val a = g.advice
    val (icon, tint) = when (a.stance) {
        "push" -> Icons.Rounded.LocalFireDepartment to colors.charge
        "easy" -> Icons.Rounded.Spa to colors.effort
        "rest" -> Icons.Rounded.Hotel to colors.rest
        else -> Icons.Rounded.DirectionsWalk to colors.accent
    }
    Row(verticalAlignment = Alignment.CenterVertically) {
        ForgeCategoryMark(icon, tint, 40.dp)
        Spacer(Modifier.width(ForgeMetrics.space3))
        Column {
            Text(stringResource(R.string.forge_tg_overline), style = Forge.type.caption, color = colors.textSecondary)
            Text(a.headline.ifEmpty { stanceTitle(a.stance) }, style = Forge.type.headline, color = colors.text)
        }
    }
    if (coachWords != null) {
        // Two lines at most (calm round, 2026-12-18, as iOS); the coach's whole words are a tap away.
        Text(coachWords.replace("**", ""), style = Forge.type.subhead, color = colors.text, maxLines = 2,
             overflow = TextOverflow.Ellipsis,
             modifier = Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = onCoach))
    } else if (!(a.reason == "steady" && a.state == "ready")) {  // iOS `TrainingGuidanceText.saysItAll`
        Text(a.reasonText.ifEmpty { adviceReason(a) }, style = Forge.type.subhead, color = colors.textSecondary)
    }
    if (a.state == "done") Text(stringResource(R.string.forge_tg_done), style = Forge.type.caption, color = colors.textSecondary)
    if (a.ateTooLittle) Text(stringResource(R.string.forge_tg_ate_too_little), style = Forge.type.caption, color = colors.textSecondary)
    // What the advice stands on: the nights behind it and whether last night was measured, worded by the core
    // (`TrainingGuidanceText.basisLine`), as iOS's line under its advice (Forge round 2026-12-17, item 9).
    basisLine?.let { Text(it, style = Forge.type.caption, color = colors.textTertiary) }
    // The running week against the goal lives on the Training tab, as on iOS (design round 2026-12-05); the card keeps
    // the day's advice and its why.
}
