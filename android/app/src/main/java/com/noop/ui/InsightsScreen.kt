package com.noop.ui

import com.noop.core.StudioText
import com.noop.R
import androidx.compose.ui.res.stringResource
import android.content.Context
import androidx.compose.foundation.border
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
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
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Science
import androidx.compose.material.icons.filled.Stop
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.noop.data.DailyMetric
import com.noop.data.JournalEntry
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.time.LocalDate
import java.time.temporal.ChronoUnit
import java.util.Locale
import kotlin.math.abs
import kotlin.math.roundToInt
import kotlin.math.sqrt

// MARK: - Insights
//
// The "interrogate what affects what" screen, ported from the macOS InsightsView.
// Two halves:
//
//  1. BEHAVIOUR EFFECTS, split logged journal answers (the days each behaviour was
//     logged "yes" vs the days it was logged "no" — a day it was not logged at all
//     is in neither group) and compare a chosen outcome metric (Charge / HRV /
//     Rest / RHR) between the two groups. Ranked by effect size (Cohen's d), with
//     significant effects first. Each card carries a plain-English sentence, the
//     with/without means, group counts, a significance pill, and the magnitude word.
//     Tint is sign-aware: a behaviour that moves the outcome the "good" way (respecting
//     higherIsBetter) reads positive/green, the "bad" way reads critical/red.
//
//  2. METRIC RELATIONSHIPS, a curated set of Pearson correlations between daily series
//     (HRV ↔ charge, rest ↔ charge, RHR ↔ charge, charge → next-day charge),
//     each rendered as a one-line insight with r and a plain-English reading.
//
// Data note vs macOS: the Swift app computes these via the StrandAnalytics package
// (BehaviorInsights / CorrelationEngine) over a metricSeries store. On Android the
// analytics package isn't ported, and the guaranteed outcome source is the cached
// DailyMetric rows (vm.recentDays). So the outcome series here are read straight off
// those rows (recovery / avgHrv / sleep-efficiency / restingHr) and the simple, honest
// math (group means + Cohen's d, Pearson r) is computed inline below. No fabricated
// values: a behaviour or relationship only appears when there is real overlapping data.

// MARK: - Outcome (segmented selection)

/** One interrogable outcome metric: how to read it off a DailyMetric, its label,
 *  units, and whether higher is the "good" direction (drives sign-aware tint). */
private enum class Outcome(
    val label: String,
    val outcomeName: String,
    val higherIsBetter: Boolean,
    /** The Bevel colour world the outcome belongs to, drives the card wash so the
     *  Behaviour Effects section sits in one world (Charge→green, HRV/Rest→indigo,
     *  RHR→Stress teal), mirroring the Swift Outcome.domain. */
    val domain: DomainTheme,
    val pick: (DailyMetric, com.noop.analytics.RestTraitLookup) -> Double?,
    val format: (Double) -> String,
) {
    Recovery(
        label = uiString(R.string.l10n_insights_screen_charge_d4e1aee4), outcomeName = StudioText.t("Charge"), higherIsBetter = true, domain = DomainTheme.Charge,
        pick = { d, _ -> d.recovery }, format = { "${it.roundToInt()}%" },
    ),
    Hrv(
        label = "HRV", outcomeName = "HRV", higherIsBetter = true, domain = DomainTheme.Rest,
        pick = { d, _ -> d.avgHrv }, format = { "${it.roundToInt()} ms" },
    ),
    Sleep(
        label = uiString(R.string.l10n_insights_screen_rest_b79e5f48), outcomeName = StudioText.t("Rest"), higherIsBetter = true, domain = DomainTheme.Rest,
        pick = { d, traits -> com.noop.analytics.RestScorer.restFromDaily(d, traits) }, format = { "${it.roundToInt()}%" },
    ),
    Rhr(
        label = uiString(R.string.l10n_insights_screen_rhr_04edf9b3), outcomeName = "Resting HR", higherIsBetter = false, domain = DomainTheme.Stress,
        pick = { d, _ -> d.restingHr?.toDouble() }, format = { "${it.roundToInt()} bpm" },
    ),
}

// MARK: - Computed shapes (plain data; behaviour effects come from the analytics package)

/** A curated metric relationship plus its correlation from the core (`CoreStats`). */
private data class Relationship(
    val id: String,
    val title: String,
    val blurb: String,
    val r: Double,
    val n: Int,
    /** Clear under the app's one significance rule (Q53): the curated pairs are one family. */
    val clear: Boolean,
)

/** The fully-computed insight inputs for the current data, recomputed off recentDays. */
private data class InsightModel(
    /** behaviour question → set of days it was answered "yes". */
    val behaviours: Map<String, Set<String>>,
    /** Per behaviour, the days it was logged NO — the only legitimate control group. A day with no
     *  journal row for the question is in neither map and takes part in no comparison. */
    val controls: Map<String, Set<String>>,
    /** day → value, per outcome. */
    val outcomeByDay: Map<Outcome, Map<String, Double>>,
    /** ordered (day, value) per outcome for correlations. */
    val seriesByOutcome: Map<Outcome, List<Pair<String, Double>>>,
)

// MARK: - Screen

/**
 * Insights, behaviour effects + metric relationships over cached history.
 *
 * Loads the journal (all days) and the per-day outcome series from `vm.recentDays`,
 * then presents the ranked behaviour effects for the selected outcome and the curated
 * Pearson relationships. Empty/sparse states explain what's missing rather than faking
 * numbers, matching the macOS data-display contract.
 */
@Composable
fun InsightsScreen(vm: AppViewModel, onOpenInsightsHub: () -> Unit = {}, journalHidden: Boolean = false) {
    val days by vm.recentDays.collectAsStateWithLifecycle()
    val ctx = androidx.compose.ui.platform.LocalContext.current
    val scope = androidx.compose.runtime.rememberCoroutineScope()

    // The journal page (journal plan 2026-12-07): every rule in the core, the same page as the iPhone's.
    val journal = rememberJournalBookState()
    var dayOffset by remember { mutableStateOf(0) }
    // #656: honour a day the Today journal widget deep-linked to, within the days the page can still edit.
    val pendingJournalDay by vm.pendingJournalDayOffset.collectAsStateWithLifecycle()
    androidx.compose.runtime.LaunchedEffect(pendingJournalDay) {
        pendingJournalDay?.let { dayOffset = it.toInt().coerceIn(0, JournalBookState.DAYS_BACK); vm.requestJournalDay(null) }
    }
    // #860 item 4: re-stamp today's journal day on every resume, so a page left open overnight moves to the new day.
    var currentDayKey by remember { mutableStateOf(journalToday()) }
    val lifecycleOwner = androidx.lifecycle.compose.LocalLifecycleOwner.current
    androidx.compose.runtime.DisposableEffect(lifecycleOwner) {
        val observer = androidx.lifecycle.LifecycleEventObserver { _, event ->
            if (event == androidx.lifecycle.Lifecycle.Event.ON_RESUME) {
                val key = journalToday()
                if (key != currentDayKey) currentDayKey = key
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }

    // The experiment's yes and no days per journal key (an entry id, or a feeling with its end), read through the
    // core so an import's wording and an answer made here count as the same entry. Re-read after every write.
    var answersSeq by remember { mutableStateOf(0) }
    var behaviours by remember { mutableStateOf<Map<String, Set<String>>>(emptyMap()) }
    var controls by remember { mutableStateOf<Map<String, Set<String>>>(emptyMap()) }
    androidx.compose.runtime.LaunchedEffect(journal.revision, currentDayKey, answersSeq) {
        val answers = withContext(kotlinx.coroutines.Dispatchers.IO) {
            com.noop.core.CoreJournal.answers(ctx, "2000-01-01", currentDayKey)
        }
        val yes = mutableMapOf<String, MutableSet<String>>()
        val no = mutableMapOf<String, MutableSet<String>>()
        for ((day, key, answeredYes) in answers) (if (answeredYes) yes else no).getOrPut(key) { mutableSetOf() }.add(day)
        behaviours = yes
        controls = no
    }

    // --- Personal-experiment state (LOCAL ONLY, SharedPreferences, parity with the
    //     Swift @AppStorage keys). `experimentSeq` bumps after a save so the snapshot
    //     and compliance refresh immediately, matching the journal card's pattern. ---
    var experimentSeq by remember { mutableStateOf(0) }
    var experimentBehaviour by remember { mutableStateOf(loadExperimentString(ctx, EXP_BEHAVIOUR)) }
    var experimentOutcomeName by remember { mutableStateOf(loadExperimentString(ctx, EXP_OUTCOME)) }
    var experimentStartedDay by remember { mutableStateOf(loadExperimentString(ctx, EXP_STARTED)) }
    var experimentDurationDays by remember { mutableStateOf(loadExperimentInt(ctx, EXP_DURATION, ExperimentLength.TwoWeeks.days)) }
    var experimentBaselineDays by remember { mutableStateOf(loadExperimentInt(ctx, EXP_BASELINE, ExperimentLength.TwoWeeks.days)) }
    // Keys, not wordings: an experiment saved under an old question text resolves to the entry it means.
    var savedExperimentKey by remember { mutableStateOf("") }
    androidx.compose.runtime.LaunchedEffect(experimentBehaviour) {
        savedExperimentKey = withContext(kotlinx.coroutines.Dispatchers.IO) {
            com.noop.core.CoreJournal.label(ctx, experimentBehaviour.trim())?.first ?: experimentBehaviour.trim()
        }
    }

    // Build outcome day-maps + ordered series off the cached daily metrics. Cheap and
    // recomputed only when `days` changes (not on every recomposition).
    val restTraits by vm.restTraits.collectAsStateWithLifecycle()
    val model = remember(days, restTraits, behaviours, controls) { buildModel(days, restTraits, behaviours, controls) }
    // Curated relationships (independent of the selected outcome).
    // Off the main thread; null until the first answer, so the section loads instead of saying there is too little.
    val relationships by androidx.compose.runtime.produceState<List<Relationship>?>(null, model) {
        value = withContext(kotlinx.coroutines.Dispatchers.IO) { computeRelationships(model) }
    }

    // --- Activity Cost (#439): the core reads the sessions and the Charge history and ranks them. ---
    val activityCosts by androidx.compose.runtime.produceState(emptyList<com.noop.core.CoreActivityCost.Cost>(), days) {
        val dismissed = com.noop.ui.forge.dismissedTrainingWorkouts(ctx)
        value = com.noop.ui.forge.core(ctx) { com.noop.core.CoreActivityCost.costs(dismissed) }
    }

    // LIQUID SKY BACKDROP (the pilot pattern — LiquidScreenSky.kt): the same two Appearance gates every other
    // screen honours. Read once; SharedPreferences isn't reactive.
    val skyCtx = androidx.compose.ui.platform.LocalContext.current
    val showDayCycleBackground = remember { NoopPrefs.showDayCycleBackground(skyCtx) }
    val skyBehindCards = remember { NoopPrefs.skyBehindCards(skyCtx) }
    LazyScreenScaffold(
        title = uiString(R.string.l10n_insights_screen_insights_b4510362),
        subtitle = uiString(R.string.l10n_insights_screen_interrogate_what_affects_what),
        topBackground = screenBackdropSlot(showDayCycleBackground, skyBehindCards),
        fullBleedBackground = screenBackdropFullBleed(showDayCycleBackground, skyBehindCards),
    ) {

        // --- "What moves you" deep-link into the v5 Insights Hub. Mirrors the Swift InsightsView.whatMovesYouLink. ---
        // Opened from the journal page (`journalHidden`, navigation round 2026-12-17) the day card, the reminder and
        // the way to What works are that page's, so they are not drawn twice.
        if (!journalHidden) {
        item { WhatMovesYouLink(onOpen = onOpenInsightsHub) }

        item { Spacer(Modifier.height(Metrics.sectionGap - 20.dp)) }

        // --- The journal page: the day check, the entries by category, sets and the two taps a day needs ---
        item { JournalDayCard(journal, dayOffset, onDayOffset = { dayOffset = it }, dayAnchor = currentDayKey) }
        // The journal's undo bar (decision 7, 2026-12-17), under the day it acts on: a removed intake waits on it.
        item { com.noop.ui.forge.ForgeUndoBarHost(journal.undo) }

        item { com.noop.ui.forge.JournalNotificationsCard() }

        item { Spacer(Modifier.height(Metrics.sectionGap - 20.dp)) }
        }

        // --- What the journal went with: the stored comparisons of the daily analysis pass ---
        item {
            SectionHeader(title = stringResource(R.string.jb_what_it_went_with),
                overline = stringResource(R.string.jb_your_journal))
        }
        item { JournalEffectsSection(journal) }

        item { Spacer(Modifier.height(Metrics.sectionGap - 20.dp)) }

        // --- Caffeine window (#526): the intakes logged in the journal and on this card, and a rough on-device
        //     "still active" hint. Twin of the iPhone's CaffeineLogCard. ---
        item { CaffeineLogCard(journalRevision = journal.revision) }

        item { Spacer(Modifier.height(Metrics.sectionGap - 20.dp)) }

        // --- Personal experiment (LOCAL ONLY n-of-1 protocol) ------------------
        item {
        run {
            // Candidates are the journal keys the wearer has answers for, plus the saved one.
            val candidates = experimentCandidates(behaviours, savedExperimentKey)
            val expOutcome = Outcome.entries.firstOrNull { it.outcomeName == experimentOutcomeName } ?: Outcome.Recovery
            val resolvedBehaviour = resolveExperimentBehaviour(candidates, savedExperimentKey)
            val snapshot = remember(model, behaviours, controls, experimentStartedDay, experimentOutcomeName, experimentDurationDays, experimentBaselineDays, experimentSeq) {
                buildExperimentSnapshot(
                    model = model,
                    behaviours = behaviours,
                    controls = controls,
                    startedDay = experimentStartedDay,
                    outcome = expOutcome,
                    behaviour = resolvedBehaviour,
                    durationDays = experimentDurationDays,
                    baselineDays = experimentBaselineDays,
                )
            }

            ExperimentSection(
                snapshot = snapshot,
                candidates = candidates,
                resolvedBehaviour = resolvedBehaviour,
                outcome = expOutcome,
                length = ExperimentLength.fromDays(experimentDurationDays),
                name = { journalName(journal, it) },
                onBehaviour = {
                    experimentBehaviour = it
                    saveExperimentString(ctx, EXP_BEHAVIOUR, it)
                },
                onOutcome = {
                    experimentOutcomeName = it.outcomeName
                    saveExperimentString(ctx, EXP_OUTCOME, it.outcomeName)
                },
                onLength = {
                    experimentDurationDays = it.days
                    saveExperimentInt(ctx, EXP_DURATION, it.days)
                },
                onStart = {
                    val behaviour = resolvedBehaviour
                    if (behaviour != null) {
                        experimentBehaviour = behaviour
                        saveExperimentString(ctx, EXP_BEHAVIOUR, behaviour)
                        experimentBaselineDays = experimentDurationDays
                        saveExperimentInt(ctx, EXP_BASELINE, experimentDurationDays)
                        val today = journalDayKey(0L)
                        experimentStartedDay = today
                        saveExperimentString(ctx, EXP_STARTED, today)
                    }
                },
                onEnd = {
                    experimentStartedDay = ""
                    saveExperimentString(ctx, EXP_STARTED, "")
                },
                onMark = { answeredYes ->
                    val behaviour = snapshot?.behavior
                    if (behaviour != null) {
                        scope.launch {
                            val today = journalDayKey(0L)
                            withContext(kotlinx.coroutines.Dispatchers.IO) {
                                com.noop.core.CoreJournal.answer(ctx, today, behaviour, answeredYes)
                            }
                            com.noop.notif.JournalReminder.noteLogged(ctx, today)
                            journal.reload(JournalBookState.day(dayOffset))
                            answersSeq++
                            experimentSeq++
                        }
                    }
                },
            )
        }
        }

        item { Spacer(Modifier.height(Metrics.sectionGap - 20.dp)) }

        // --- Activity Cost (what each activity costs your recovery) ------------
        item { ActivityCostSection(activityCosts) }

        item { Spacer(Modifier.height(Metrics.sectionGap - 20.dp)) }

        // --- Metric relationships ---------------------------------------------
        item { RelationshipsSection(relationships) }
    }
}

// MARK: - "What moves you" deep-link
//
// A single NoopCard row into the v5 Insights Hub, the ranked, lag-aware "which of your habits actually
// move your Charge" feed plus the personal alcohol/caffeine dose-response. Charge-world wash (chargeColor
// tint), an accent auto_awesome glyph in a soft rounded chip, a short lag-aware blurb, and a trailing
// chevron. One combined accessibility label so screen readers announce it as a single link. Mirrors the
// Swift InsightsView.whatMovesYouLink.

@Composable
private fun WhatMovesYouLink(onOpen: () -> Unit) {
    // liquidPress: the tappable card settles inward on press (the iOS LiquidPressStyle feel). The SAME
    // interactionSource drives the clickable + the press, and indication is nulled so only the liquid
    // settle reads (no ripple). Same onOpen nav + same combined accessibility label.
    val interaction = remember { MutableInteractionSource() }
    NoopCard(
        tint = Palette.chargeColor,
        modifier = Modifier
            .clickable(interactionSource = interaction, indication = null, onClick = onOpen)
            .liquidPress(interaction)
            .semantics {
                contentDescription =
                    uiString(R.string.l10n_insights_screen_what_moves_you_ranked_patterns_in_7d89e628)
            },
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(30.dp)
                    .clip(RoundedCornerShape(9.dp))
                    .background(Palette.accent.copy(alpha = 0.14f)),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    Icons.Filled.AutoAwesome,
                    contentDescription = null,
                    tint = Palette.accent,
                    modifier = Modifier.size(16.dp),
                )
            }
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                // WHOOP tappable-card title: UPPERCASE tracked WHITE label + a trailing "›" chevron
                // glyph (mirrors the iOS "WHAT MOVES YOU ›" overline). The descriptive line sits beneath.
                Overline(uiString(R.string.l10n_insights_screen_what_moves_you), color = Palette.textPrimary)
                Text(
                    uiString(R.string.l10n_insights_screen_ranked_lag_aware_which_of_your_e0e91b39),
                    style = NoopType.footnote,
                    color = Palette.textTertiary,
                )
            }
            Icon(
                Icons.Filled.ChevronRight,
                contentDescription = null,
                tint = Palette.accent,
                modifier = Modifier.size(14.dp),
            )
        }
    }
}

// MARK: - Activity Cost section (#439)
//
// "What each activity costs your recovery": one ranked NoopCard per sport that cleared the engine's
// minSessions gate, each carrying next-morning Charge vs rest baseline, days-to-baseline, the sample
// count + confidence pill, and the engine's plain-English sentence. Sign-aware tint: a positive cost
// (recovery dipped) reads warm/critical, a recovery-POSITIVE delta reads green. Mirrors the Swift
// InsightsView.activityCostSection exactly.

@Composable
private fun ActivityCostSection(costs: List<com.noop.core.CoreActivityCost.Cost>) {
    Column(verticalArrangement = Arrangement.spacedBy(Metrics.gap)) {
        SectionHeader(stringResource(R.string.forge_in_activity_cost), overline = stringResource(R.string.forge_in_cost_overline))
        if (costs.isEmpty()) {
            NoopCard {
                Text(
                    uiString(R.string.l10n_insights_screen_tag_a_few_sessions_of_the_97927401),
                    style = NoopType.subhead,
                    color = Palette.textSecondary,
                )
            }
        } else {
            // Fade + rise the ranked cost cards in sequence (mirrors iOS .staggeredAppear(index:)).
            costs.forEachIndexed { i, cost ->
                Box(modifier = Modifier.staggeredAppear(i)) { ActivityCostCard(cost) }
            }
        }
    }
}

@Composable
private fun ActivityCostCard(cost: com.noop.core.CoreActivityCost.Cost) {
    // Sign-aware accent: a POSITIVE delta means the next morning sat BELOW baseline (it cost you) →
    // warm/critical; a negative delta means you woke higher → green. Near-zero reads neutral gold so
    // "barely moves" doesn't shout either way.
    val costing = cost.moves && cost.delta > 0
    val lifting = cost.moves && cost.delta < 0
    val accent: Color = when {
        costing -> Palette.statusCritical
        lifting -> Palette.statusPositive
        else -> Palette.chargeColor
    }
    val solid = cost.solid
    val pointsLabel = (if (cost.delta >= 0) "−" else "+") + abs(cost.delta).roundToInt()

    NoopCard(tint = accent) {
        Column(verticalArrangement = Arrangement.spacedBy(Metrics.gap)) {
            Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Icon(
                    sportIcon(cost.sport),
                    contentDescription = null,
                    tint = accent,
                    modifier = Modifier.size(18.dp),
                )
                Spacer(Modifier.width(8.dp))
                Text(
                    cost.name,
                    style = NoopType.headline,
                    color = Palette.textPrimary,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                StatePill(
                    if (solid) "SOLID" else "BUILDING",
                    tone = if (solid) StrandTone.Positive else StrandTone.Accent,
                    showsDot = false,
                )
            }
            Text(cost.sentence, style = NoopType.subhead, color = Palette.textSecondary)
            // 2×2 StatTile grid so tile heights stay uniform on phone widths (matches SummarySection).
            Row(horizontalArrangement = Arrangement.spacedBy(Metrics.gap)) {
                StatTile(
                    modifier = Modifier.weight(1f),
                    label = uiString(R.string.l10n_insights_screen_next_morning_61d1ea83),
                    value = "${cost.nextMorning.roundToInt()}",
                    caption = "Charge · $pointsLabel pts",
                    accent = accent,
                )
                StatTile(
                    modifier = Modifier.weight(1f),
                    label = uiString(R.string.l10n_insights_screen_rest_baseline_b3ac52a5),
                    value = "${cost.baseline.roundToInt()}",
                    caption = StudioText.t("untouched days"),
                    accent = Palette.textPrimary,
                )
            }
            Row(horizontalArrangement = Arrangement.spacedBy(Metrics.gap)) {
                StatTile(
                    modifier = Modifier.weight(1f),
                    label = uiString(R.string.l10n_insights_screen_bounce_back_be2d66a4),
                    value = cost.daysToBaseline?.let { "${it}d" } ?: "—",
                    caption = if (cost.daysToBaseline != null) StudioText.t("to baseline") else StudioText.t("not within 7d"),
                    accent = Palette.chargeColor,
                )
                StatTile(
                    modifier = Modifier.weight(1f),
                    label = uiString(R.string.l10n_insights_screen_sessions_e11e37a9),
                    value = "${cost.sessions}",
                    caption = if (solid) "solid" else "building",
                    accent = Palette.textPrimary,
                )
            }
        }
    }
}

// MARK: - Personal experiment section
//
// A LOCAL-ONLY n-of-1 protocol mirroring the Swift InsightsView experiment section:
// pick ONE behaviour you actually log, one outcome, and a short window, then compare
// the outcome on days you logged the behaviour (the intervention) against your
// behaviour-ABSENT days before the start (the baseline). The absent-day baseline
// matches the with/without model the journal's stored effects use, so "Baseline" vs
// "Intervention" is an honest present-vs-absent contrast, not a raw pre/post window.
// Nothing leaves the device: state is SharedPreferences and "Mark done" writes a
// normal journal answer.

/** One experiment window length (and the matching baseline span). */
private enum class ExperimentLength(val days: Int, val label: String) {
    OneWeek(7, "7d"),
    TwoWeeks(14, "14d"),
    FourWeeks(28, "28d");

    companion object {
        fun fromDays(d: Int): ExperimentLength = entries.firstOrNull { it.days == d } ?: TwoWeeks
    }
}

/** A snapshot of the running experiment, computed off the cached outcome day-maps. */
private data class ExperimentSnapshot(
    val behavior: String,
    val outcome: Outcome,
    val startDay: String,
    val durationDays: Int,
    val daysElapsed: Int,
    val baselineMean: Double?,
    val baselineCount: Int,
    val interventionMean: Double?,
    val interventionCount: Int,
    val loggedToday: Boolean,
    /** 0…100 percent. */
    val compliance: Double,
    val confidence: ExperimentConfidence,
) {
    val progress: Float get() = (daysElapsed.toFloat() / durationDays.coerceAtLeast(1)).coerceIn(0f, 1f)
    val phaseLabel: String get() =
        if (daysElapsed >= durationDays) "COMPLETE" else "DAY $daysElapsed/$durationDays"
    val phaseTone: StrandTone get() =
        if (daysElapsed >= durationDays) StrandTone.Positive else StrandTone.Accent
    val delta: Double? get() {
        val i = interventionMean ?: return null
        val b = baselineMean ?: return null
        return i - b
    }
    val deltaCaption: String get() =
        if (delta == null) StudioText.t("needs baseline + logged days") else StudioText.t("vs behaviour-free baseline")
}

private data class ExperimentConfidence(val label: String, val tone: StrandTone)

@Composable
private fun ExperimentSection(
    snapshot: ExperimentSnapshot?,
    candidates: List<String>,
    resolvedBehaviour: String?,
    outcome: Outcome,
    length: ExperimentLength,
    name: (String) -> String,
    onBehaviour: (String) -> Unit,
    onOutcome: (Outcome) -> Unit,
    onLength: (ExperimentLength) -> Unit,
    onStart: () -> Unit,
    onEnd: () -> Unit,
    onMark: (Boolean) -> Unit,
) {
    Column(verticalArrangement = Arrangement.spacedBy(Metrics.gap)) {
        SectionHeader(
            stringResource(R.string.forge_in_personal_experiment),
            overline = stringResource(R.string.forge_in_protocol),
            trailing = snapshot?.phaseLabel ?: stringResource(R.string.forge_in_setup),
        )
        NoopCard {
            if (snapshot != null) {
                ActiveExperimentCard(snapshot, name, onMark = onMark, onEnd = onEnd)
            } else {
                ExperimentSetupCard(
                    candidates = candidates,
                    resolvedBehaviour = resolvedBehaviour,
                    outcome = outcome,
                    length = length,
                    name = name,
                    onBehaviour = onBehaviour,
                    onOutcome = onOutcome,
                    onLength = onLength,
                    onStart = onStart,
                )
            }
        }
    }
}

@Composable
private fun ExperimentSetupCard(
    candidates: List<String>,
    resolvedBehaviour: String?,
    outcome: Outcome,
    length: ExperimentLength,
    name: (String) -> String,
    onBehaviour: (String) -> Unit,
    onOutcome: (Outcome) -> Unit,
    onLength: (ExperimentLength) -> Unit,
    onStart: () -> Unit,
) {
    Column(verticalArrangement = Arrangement.spacedBy(Metrics.gap)) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.Top,
        ) {
            Column(modifier = Modifier.weight(1f)) {
                Text(uiString(R.string.l10n_insights_screen_run_a_clean_personal_test_4da69781), style = NoopType.headline, color = Palette.textPrimary)
                Spacer(Modifier.height(4.dp))
                Text(
                    uiString(R.string.l10n_insights_screen_pick_one_behaviour_you_log_one_bd34090e),
                    style = NoopType.subhead,
                    color = Palette.textSecondary,
                )
            }
            Spacer(Modifier.width(12.dp))
            StatePill("LOCAL ONLY", tone = StrandTone.Neutral, showsDot = false)
        }

        if (candidates.isEmpty()) {
            Text(
                uiString(R.string.l10n_insights_screen_log_at_least_one_behaviour_above_cf7c65a6),
                style = NoopType.subhead,
                color = Palette.textTertiary,
            )
        } else {
            ExperimentField(StudioText.t("Behaviour")) {
                ExperimentBehaviourPicker(
                    candidates = candidates,
                    selection = resolvedBehaviour ?: candidates.first(),
                    name = name,
                    onSelect = onBehaviour,
                )
            }
            ExperimentField(StudioText.t("Outcome")) {
                SegmentedPillControl(
                    items = Outcome.entries.toList(),
                    selection = outcome,
                    label = { it.label },
                    onSelect = onOutcome,
                )
            }
            ExperimentField(StudioText.t("Window")) {
                SegmentedPillControl(
                    items = ExperimentLength.entries.toList(),
                    selection = length,
                    label = { it.label },
                    onSelect = onLength,
                )
            }

            // Unified button system (mirrors iOS NoopButton("Start experiment", flask, .primary, fullWidth)).
            NoopButton(
                text = uiString(R.string.l10n_insights_screen_start_experiment_45a4b379),
                leadingIcon = Icons.Filled.Science,
                kind = NoopButtonKind.Primary,
                fullWidth = true,
                enabled = resolvedBehaviour != null,
                onClick = onStart,
                modifier = Modifier.semantics { contentDescription = uiString(R.string.l10n_insights_screen_start_experiment_45a4b379) },
            )
        }
    }
}

@Composable
private fun ActiveExperimentCard(
    snapshot: ExperimentSnapshot,
    name: (String) -> String,
    onMark: (Boolean) -> Unit,
    onEnd: () -> Unit,
) {
    Column(verticalArrangement = Arrangement.spacedBy(Metrics.gap)) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.Top,
        ) {
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    name(snapshot.behavior),
                    style = NoopType.headline,
                    color = Palette.textPrimary,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
                Spacer(Modifier.height(4.dp))
                Text(
                    uiString(R.string.l10n_insights_screen_started_snapshot_startday_testing_snapshot_outcome_1839ef40, snapshot.startDay, snapshot.outcome.outcomeName),
                    style = NoopType.footnote,
                    color = Palette.textTertiary,
                )
            }
            Spacer(Modifier.width(12.dp))
            StatePill(
                snapshot.phaseLabel,
                tone = snapshot.phaseTone,
                pulsing = snapshot.daysElapsed < snapshot.durationDays,
            )
        }

        Text(
            experimentReading(snapshot),
            style = NoopType.body,
            color = Palette.textSecondary,
        )

        // Baseline / Intervention / Change / Compliance measures.
        Row(horizontalArrangement = Arrangement.spacedBy(Metrics.gap)) {
            ExperimentMeasure(
                modifier = Modifier.weight(1f),
                label = uiString(R.string.l10n_insights_screen_baseline_e6ab7982),
                value = snapshot.baselineMean?.let { snapshot.outcome.format(it) } ?: "—",
                caption = StudioText.t("%lld days without it", snapshot.baselineCount),
                tint = Palette.textSecondary,
            )
            ExperimentMeasure(
                modifier = Modifier.weight(1f),
                label = uiString(R.string.l10n_insights_screen_intervention_e9b90c40),
                value = snapshot.interventionMean?.let { snapshot.outcome.format(it) } ?: "—",
                caption = StudioText.t("%lld logged days", snapshot.interventionCount),
                tint = Palette.accent,
            )
        }
        Row(horizontalArrangement = Arrangement.spacedBy(Metrics.gap)) {
            ExperimentMeasure(
                modifier = Modifier.weight(1f),
                label = uiString(R.string.l10n_insights_screen_change_64fbd995),
                value = formatExperimentDelta(snapshot.delta, snapshot.outcome),
                caption = snapshot.deltaCaption,
                tint = experimentDeltaColor(snapshot),
            )
            ExperimentMeasure(
                modifier = Modifier.weight(1f),
                label = uiString(R.string.l10n_insights_screen_compliance_68f0ae49),
                value = "${snapshot.compliance.roundToInt()}%",
                caption = if (snapshot.loggedToday) StudioText.t("logged today") else StudioText.t("not logged today"),
                tint = if (snapshot.loggedToday) Palette.statusPositive else Palette.statusWarning,
            )
        }

        // Progress bar + day count + confidence pill.
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            // LiquidTube: a genuine SINGLE-value goal bar (day N of the window), so it liquid-fills to
            // `snapshot.progress` in the accent tint. Static (animated = false) — a scrolling explorer must
            // not carry a live Canvas clock. Same fraction, same tint, same accessibility label as the
            // hand-drawn track it replaces.
            LiquidTube(
                frac = snapshot.progress.toDouble(),
                tint = Palette.accent,
                height = 6.dp,
                animated = false,
                modifier = Modifier
                    .fillMaxWidth()
                    .semantics {
                        contentDescription =
                            uiString(R.string.l10n_insights_screen_experiment_progress_snapshot_dayselapsed_of_snapshot_ff62b228, snapshot.daysElapsed, snapshot.durationDays)
                    },
            )
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    uiString(R.string.l10n_insights_screen_snapshot_dayselapsed_of_snapshot_durationdays_days_9a611f12, snapshot.daysElapsed, snapshot.durationDays),
                    style = NoopType.footnote,
                    color = Palette.textTertiary,
                    modifier = Modifier.weight(1f),
                )
                StatePill(snapshot.confidence.label, tone = snapshot.confidence.tone, showsDot = false)
            }
        }

        // Mark done / Skip / End, all routed through the unified NoopButton (mirrors iOS
        // NoopButtonStyle(.primary / .secondary / .destructive) with leading icons).
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            NoopButton(
                text = uiString(R.string.l10n_insights_screen_mark_done_0911cce7),
                leadingIcon = Icons.Filled.CheckCircle,
                kind = NoopButtonKind.Primary,
                enabled = !snapshot.loggedToday,
                onClick = { onMark(true) },
                modifier = Modifier
                    .weight(1f)
                    .semantics { contentDescription = uiString(R.string.l10n_insights_screen_mark_done_today_471eb94a) },
            )
            NoopButton(
                text = uiString(R.string.l10n_insights_screen_skip_3da47453),
                leadingIcon = Icons.Filled.Close,
                kind = NoopButtonKind.Secondary,
                onClick = { onMark(false) },
                modifier = Modifier
                    .weight(1f)
                    .semantics { contentDescription = uiString(R.string.l10n_insights_screen_skip_today_ed6a16a5) },
            )
            NoopButton(
                text = uiString(R.string.l10n_insights_screen_end_a2bb9d34),
                leadingIcon = Icons.Filled.Stop,
                kind = NoopButtonKind.Destructive,
                onClick = onEnd,
                modifier = Modifier.semantics { contentDescription = uiString(R.string.l10n_insights_screen_end_experiment_0ed6d57f) },
            )
        }
    }
}

/** A labelled inset well wrapping one setup control. */
@Composable
private fun ExperimentField(title: String, content: @Composable () -> Unit) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(8.dp))
            .background(Palette.surfaceInset)
            .border(1.dp, Palette.hairline, RoundedCornerShape(8.dp))
            .padding(12.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Overline(title, color = Palette.textTertiary)
        content()
    }
}

/** One inset measure cell: label, big number, caption. */
@Composable
private fun ExperimentMeasure(
    label: String,
    value: String,
    caption: String,
    tint: Color,
    modifier: Modifier = Modifier,
) {
    Column(
        modifier = modifier
            .heightIn(min = 92.dp)
            .clip(RoundedCornerShape(8.dp))
            .background(Palette.surfaceInset)
            .border(1.dp, Palette.hairline, RoundedCornerShape(8.dp))
            .padding(12.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Text(label, style = NoopType.caption, color = Palette.textTertiary, maxLines = 1)
        Text(
            value,
            style = NoopType.number(22f),
            color = tint,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        Text(caption, style = NoopType.footnote, color = Palette.textTertiary, maxLines = 2)
    }
}

/** A menu-style behaviour picker (mirrors the Swift Picker(.menu) style). */
@Composable
private fun ExperimentBehaviourPicker(
    candidates: List<String>,
    selection: String,
    name: (String) -> String,
    onSelect: (String) -> Unit,
) {
    var expanded by remember { mutableStateOf(false) }
    // liquidPress on the tappable picker row (same interactionSource on the clickable + press; indication
    // nulled so only the liquid settle reads). Same expand-on-tap + same accessibility label.
    val interaction = remember { MutableInteractionSource() }
    Box {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(6.dp))
                .background(Palette.surfaceBase)
                .border(1.dp, Palette.hairline, RoundedCornerShape(6.dp))
                .clickable(interactionSource = interaction, indication = null) { expanded = true }
                .liquidPress(interaction)
                .padding(horizontal = 12.dp, vertical = 8.dp)
                .semantics { contentDescription = uiString(R.string.l10n_insights_screen_experiment_behaviour_selection_bcb29b58, name(selection)) },
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                name(selection),
                style = NoopType.subhead,
                color = Palette.textPrimary,
                modifier = Modifier.weight(1f),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text("▾", style = NoopType.subhead, color = Palette.textTertiary)
        }
        DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
            candidates.forEach { q ->
                DropdownMenuItem(
                    text = { Text(name(q), style = NoopType.subhead, color = Palette.textPrimary) },
                    onClick = {
                        onSelect(q)
                        expanded = false
                    },
                )
            }
        }
    }
}

// MARK: - Experiment computation (mirrors Swift activeExperimentSnapshot)

/** The journal keys the wearer has answers for, plus the saved one (as on the iPhone, keys rather than wordings). */
private fun experimentCandidates(behaviours: Map<String, Set<String>>, saved: String): List<String> {
    val raw = behaviours.keys.sorted() + listOfNotNull(saved.trim().takeIf { it.isNotEmpty() })
    val seen = HashSet<String>()
    return raw.filter { it.isNotEmpty() && seen.add(it) }
}

/** The saved behaviour if still eligible, else the first candidate (or null when empty). */
private fun resolveExperimentBehaviour(candidates: List<String>, saved: String): String? {
    val savedTrim = saved.trim()
    if (savedTrim.isNotEmpty() && candidates.contains(savedTrim)) return savedTrim
    return candidates.firstOrNull()
}

/** The days each side of a Personal Experiment is read over. */
internal data class ExperimentDaySplit(val baseline: List<String>, val intervention: List<String>)

/**
 * Which days the experiment card compares, the twin of the core's `PersonalExperiment.snapshot` the
 * Apple card reads (Refs #2923).
 *
 * Baseline = the latest EXPLICIT NO days BEFORE the start, the same control set the journal comparisons in
 * the core use. A day the wearer never answered enters NEITHER side: silence is not evidence that
 * the behaviour was absent. Taking every day that was not a logged YES padded the baseline with
 * unanswered days, let the confidence label be reached without a single NO day, and made this card
 * disagree with Behaviour Effects about one behaviour on one screen.
 *
 * Intervention = the first `durationDays` outcome days from the start, keeping the logged ones.
 * `internal` so the parity test can assert it against the numbers the Swift suite pins.
 */
internal fun experimentDaySplit(
    outcomeDays: Set<String>,
    loggedDays: Set<String>,
    controlDays: Set<String>,
    startedDay: String,
    today: String,
    durationDays: Int,
    baselineDays: Int,
): ExperimentDaySplit = ExperimentDaySplit(
    baseline = outcomeDays
        .filter { it < startedDay && it in controlDays && it !in loggedDays }
        .sorted()
        .takeLast(baselineDays.coerceAtLeast(1)),
    intervention = outcomeDays
        .filter { it >= startedDay && it <= today }
        .sorted()
        .take(durationDays.coerceAtLeast(1))
        .filter { it in loggedDays },
)

private fun buildExperimentSnapshot(
    model: InsightModel,
    behaviours: Map<String, Set<String>>,
    controls: Map<String, Set<String>>,
    startedDay: String,
    outcome: Outcome,
    behaviour: String?,
    durationDays: Int,
    baselineDays: Int,
): ExperimentSnapshot? {
    if (startedDay.isEmpty() || behaviour == null) return null

    val today = journalDayKey(0L)
    val duration = durationDays.coerceAtLeast(1)
    val outcomeDays = model.outcomeByDay[outcome] ?: emptyMap()
    val loggedDays = behaviours[behaviour] ?: emptySet()
    val controlDays = controls[behaviour] ?: emptySet()

    val split = experimentDaySplit(
        outcomeDays = outcomeDays.keys,
        loggedDays = loggedDays,
        controlDays = controlDays,
        startedDay = startedDay,
        today = today,
        durationDays = duration,
        baselineDays = baselineDays,
    )
    val baselineKeys = split.baseline
    val interventionKeys = split.intervention

    val baselineValues = baselineKeys.mapNotNull { outcomeDays[it] }
    val interventionValues = interventionKeys.mapNotNull { outcomeDays[it] }
    val daysElapsed = (dayDistance(startedDay, today) + 1).coerceIn(1, duration)
    val complianceFraction = interventionKeys.size.toDouble() / daysElapsed.coerceAtLeast(1)
    val confidence = experimentConfidence(baselineValues.size, interventionValues.size, complianceFraction)

    return ExperimentSnapshot(
        behavior = behaviour,
        outcome = outcome,
        startDay = startedDay,
        durationDays = duration,
        daysElapsed = daysElapsed,
        baselineMean = mean(baselineValues),
        baselineCount = baselineValues.size,
        interventionMean = mean(interventionValues),
        interventionCount = interventionValues.size,
        loggedToday = today in loggedDays,
        compliance = complianceFraction * 100,
        confidence = confidence,
    )
}

private fun experimentConfidence(
    baselineCount: Int,
    interventionCount: Int,
    compliance: Double,
): ExperimentConfidence {
    val paired = minOf(baselineCount, interventionCount)
    return when {
        paired >= 10 && compliance >= 0.65 -> ExperimentConfidence("STRONGER SIGNAL", StrandTone.Positive)
        paired >= 5 -> ExperimentConfidence("EARLY SIGNAL", StrandTone.Accent)
        else -> ExperimentConfidence("LOW SIGNAL", StrandTone.Warning)
    }
}

private fun experimentReading(s: ExperimentSnapshot): String {
    val delta = s.delta
        ?: return StudioText.t("Collect a few logged intervention days before reading the effect. " +
            "Baseline and imported metrics stay in place.")
    val absStr = formatExperimentDelta(abs(delta), s.outcome, includeSign = false)
    if (abs(delta) < 0.05) {
        return StudioText.t("%@ is flat against baseline on logged intervention days.", s.outcome.outcomeName)
    }
    val movedGood = if (s.outcome.higherIsBetter) delta > 0 else delta < 0
    return if (movedGood) StudioText.t("%@ is %@ better than baseline on days you logged this behaviour.", s.outcome.outcomeName, absStr)
    else StudioText.t("%@ is %@ worse than baseline on days you logged this behaviour.", s.outcome.outcomeName, absStr)
}

private fun experimentDeltaColor(s: ExperimentSnapshot): Color {
    val delta = s.delta
    if (delta == null || abs(delta) < 0.05) return Palette.textTertiary
    val movedGood = if (s.outcome.higherIsBetter) delta > 0 else delta < 0
    return if (movedGood) Palette.statusPositive else Palette.statusCritical
}

private fun formatExperimentDelta(delta: Double?, outcome: Outcome, includeSign: Boolean = true): String {
    if (delta == null) return "—"
    val prefix = if (!includeSign) "" else if (delta > 0) "+" else if (delta < 0) "−" else ""
    val v = abs(delta).roundToInt()
    return when (outcome) {
        Outcome.Recovery, Outcome.Sleep -> "$prefix$v%"
        Outcome.Hrv -> "$prefix$v ms"
        Outcome.Rhr -> "$prefix$v bpm"
    }
}

/** Whole-day distance between two yyyy-MM-dd keys (0 if either is unparseable). */
private fun dayDistance(start: String, end: String): Int {
    return try {
        ChronoUnit.DAYS.between(LocalDate.parse(start), LocalDate.parse(end)).toInt()
    } catch (_: Exception) {
        0
    }
}

private fun mean(values: List<Double>): Double? =
    if (values.isEmpty()) null else values.sum() / values.size

// MARK: - Experiment persistence (SharedPreferences, parity with Swift @AppStorage keys)

private const val EXP_PREFS = "noop_prefs"
private const val EXP_BEHAVIOUR = "noop.experiment.behaviour"
private const val EXP_OUTCOME = "noop.experiment.outcome"
private const val EXP_STARTED = "noop.experiment.startedDay"
private const val EXP_DURATION = "noop.experiment.durationDays"
private const val EXP_BASELINE = "noop.experiment.baselineDays"

private fun loadExperimentString(context: Context, key: String): String =
    context.getSharedPreferences(EXP_PREFS, Context.MODE_PRIVATE).getString(key, "") ?: ""

private fun saveExperimentString(context: Context, key: String, value: String) {
    context.getSharedPreferences(EXP_PREFS, Context.MODE_PRIVATE).edit().putString(key, value).apply()
}

private fun loadExperimentInt(context: Context, key: String, default: Int): Int =
    context.getSharedPreferences(EXP_PREFS, Context.MODE_PRIVATE).getInt(key, default)

private fun saveExperimentInt(context: Context, key: String, value: Int) {
    context.getSharedPreferences(EXP_PREFS, Context.MODE_PRIVATE).edit().putInt(key, value).apply()
}

// MARK: - Metric relationships section

@Composable
private fun RelationshipsSection(rels: List<Relationship>?) {
    Column(verticalArrangement = Arrangement.spacedBy(Metrics.gap)) {
        SectionHeader(stringResource(R.string.forge_in_metric_relationships), overline = stringResource(R.string.forge_in_pearson))

        if (rels == null) {
            com.noop.ui.forge.ForgePageLoading(1)
        } else if (rels.isEmpty()) {
            NoopCard {
                Text(
                    uiString(R.string.l10n_insights_screen_not_enough_overlapping_history_to_correlate_a552dbd4),
                    style = NoopType.subhead,
                    color = Palette.textTertiary,
                )
            }
        } else {
            // Every curated relationship terminates in Charge, so the card sits in the
            // Charge (green) colour world via a faint wash.
            NoopCard(tint = DomainTheme.Charge.color) {
                Column {
                    rels.forEachIndexed { idx, rel ->
                        RelationshipRow(rel)
                        if (idx < rels.size - 1) {
                            HorizontalDivider(color = Palette.hairline)
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun RelationshipRow(rel: Relationship) {
    val strength = correlationColor(rel.r)
    val sentence = relationshipSentence(rel)

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(vertical = 11.dp)
            .clearAndSetSemantics { contentDescription = sentence },
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Text(
                rel.title,
                style = NoopType.headline,
                color = Palette.textPrimary,
                modifier = Modifier.weight(1f),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                String.format(Locale.US, "r = %+.2f", rel.r),
                style = NoopType.number(16f),
                color = strength,
            )
            StatePill(
                if (rel.clear) stringResource(R.string.forge_in_clear_pattern) else stringResource(R.string.forge_in_still_exploring),
                tone = if (rel.clear) StrandTone.Accent else StrandTone.Neutral,
                showsDot = false,
            )
        }

        // r bar, centred zero, fills left (negative) / right (positive) by |r|.
        RBar(r = rel.r, color = strength)

        Text(sentence, style = NoopType.subhead, color = Palette.textSecondary)
        Text(rel.blurb, style = NoopType.footnote, color = Palette.textTertiary)
    }
}

/**
 * A centred correlation bar: a faint inset track with a centre tick at zero, and a
 * coloured fill that grows left (negative r) or right (positive r) proportional to |r|.
 * Mirrors the macOS RBar (minus the desktop hover tooltip, the exact r value is already
 * printed beside the title, so the bar is never an unexplained coloured shape on phone).
 */
@Composable
private fun RBar(r: Double, color: Color) {
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .height(8.dp)
            .clip(CircleShape)
            .drawBehind {
                val half = size.width / 2f
                val mag = (abs(r).coerceAtMost(1.0)).toFloat() * half
                // Inset track.
                drawLine(
                    color = Palette.surfaceInset,
                    start = Offset(size.height / 2f, size.height / 2f),
                    end = Offset(size.width - size.height / 2f, size.height / 2f),
                    strokeWidth = size.height,
                    cap = StrokeCap.Round,
                )
                // Centre tick.
                drawLine(
                    color = Palette.hairlineStrong,
                    start = Offset(half, 0f),
                    end = Offset(half, size.height),
                    strokeWidth = 1f,
                )
                // Value fill from centre outward.
                if (mag > 0f) {
                    val start = if (r >= 0) Offset(half, size.height / 2f)
                    else Offset(half - mag, size.height / 2f)
                    val end = if (r >= 0) Offset(half + mag, size.height / 2f)
                    else Offset(half, size.height / 2f)
                    drawLine(
                        color = color,
                        start = start,
                        end = end,
                        strokeWidth = size.height,
                        cap = StrokeCap.Round,
                    )
                }
            },
    )
}

// MARK: - Model building + math (simple, honest, no external analytics)

/** Build the per-outcome day maps + ordered series from cached daily metrics. */
private fun buildModel(
    days: List<DailyMetric>,
    restTraits: com.noop.analytics.RestTraitLookup,
    behaviours: Map<String, Set<String>>,
    controls: Map<String, Set<String>>,
): InsightModel {
    val outcomeByDay = mutableMapOf<Outcome, Map<String, Double>>()
    val seriesByOutcome = mutableMapOf<Outcome, List<Pair<String, Double>>>()
    for (o in Outcome.entries) {
        // Oldest → newest; one value per day (DailyMetric PK is (deviceId, day)).
        val series = days.mapNotNull { d -> o.pick(d, restTraits)?.let { d.day to it } }
        seriesByOutcome[o] = series
        outcomeByDay[o] = series.toMap()
    }
    return InsightModel(behaviours, controls, outcomeByDay, seriesByOutcome)
}

/**
 * The curated metric relationships, through the core's one correlation and significance rule (`CoreStats`), the
 * pairs as one family. "Charge → next-day charge" reads the next calendar day, as the iPhone does.
 */
private fun computeRelationships(model: InsightModel): List<Relationship> {
    fun series(o: Outcome) = model.seriesByOutcome[o] ?: emptyList()
    val specs = listOf(
        Triple("hrv-rec", "HRV ↔ Charge", StudioText.t("Heart-rate variability as the engine behind your charge score.")) to
            com.noop.core.CoreStats.Item.Series(series(Outcome.Hrv), series(Outcome.Recovery)),
        Triple("sleep-rec", StudioText.t("Rest ↔ Charge"), StudioText.t("How closely a good night tracks next-morning charge.")) to
            com.noop.core.CoreStats.Item.Series(series(Outcome.Sleep), series(Outcome.Recovery)),
        Triple("rhr-rec", StudioText.t("Resting HR ↔ Charge"), StudioText.t("A lower resting heart rate usually means a higher charge.")) to
            com.noop.core.CoreStats.Item.Series(series(Outcome.Rhr), series(Outcome.Recovery)),
        Triple("rec-lag", StudioText.t("Charge → Next-day charge"), StudioText.t("How much one day's charge carries into the next.")) to
            com.noop.core.CoreStats.Item.Series(series(Outcome.Recovery), series(Outcome.Recovery), lag = 1),
    )
    val results = com.noop.core.CoreStats.correlate(specs.map { it.second })
    return specs.zip(results).mapNotNull { (spec, c) ->
        c?.let { Relationship(spec.first.first, spec.first.second, spec.first.third, it.r, it.n, it.clear) }
    }
}

// MARK: - Text + colour helpers

private fun relationshipSentence(rel: Relationship): String {
    val m = abs(rel.r)
    val r = String.format(Locale.getDefault(), "%.2f", rel.r)
    // One whole sentence per strength and direction: a translated adjective cannot be glued to a noun in every language.
    val id = when {
        rel.r == 0.0 -> R.string.insights_rel_none_flat
        m < 0.1 -> if (rel.r > 0) R.string.insights_rel_none_positive else R.string.insights_rel_none_negative
        m < 0.3 -> if (rel.r > 0) R.string.insights_rel_weak_positive else R.string.insights_rel_weak_negative
        m < 0.5 -> if (rel.r > 0) R.string.insights_rel_moderate_positive else R.string.insights_rel_moderate_negative
        m < 0.7 -> if (rel.r > 0) R.string.insights_rel_strong_positive else R.string.insights_rel_strong_negative
        else -> if (rel.r > 0) R.string.insights_rel_very_strong_positive else R.string.insights_rel_very_strong_negative
    }
    return uiString(id, r, rel.n)
}

/** Tint a correlation by strength, keyed on the recovery gradient so strong positive
 *  reads mint and strong negative reads red. Maps r∈[-1,1] → 0…1 of the scale. */
private fun correlationColor(r: Double): Color =
    Palette.sample(Palette.recoveryStops, ((r + 1.0) / 2.0).toFloat())
