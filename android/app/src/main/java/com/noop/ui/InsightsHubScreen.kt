package com.noop.ui

import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.material.icons.filled.ArrowDownward
import androidx.compose.material.icons.filled.ArrowUpward
import com.noop.core.StudioText
import com.noop.ui.forge.ForgeTokens
import com.noop.ui.forge.resolve
import com.noop.R
import androidx.compose.ui.res.stringResource
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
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
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Coffee
import androidx.compose.material.icons.filled.LocalBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.noop.analytics.DoseCurvePoint
import com.noop.analytics.DoseResponse
import com.noop.analytics.DosedBehavior
import com.noop.core.CoreJournal
import com.noop.analytics.ScoreConfidence
import com.noop.data.DailyMetric
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import java.util.Locale
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

// MARK: - Insights Hub (v5)
//
// The headline n-of-1 "what actually moves YOUR recovery" surface — the Compose twin of
// Strand/Screens/InsightsHubView.swift. Two halves, both pure association on the user's
// own logged days, never advice / cause / diagnosis:
//
//  1. WHAT MOVES YOUR CHARGE — the stored journal comparisons from the core. Each row keeps the
//     strongest honest lag ({0,+1,+2}) so it reads "shows up the next morning"; carries the
//     sign-aware sentence, with/without means, a lead/lag chip, the effect-size word, and a
//     Solid / Building / Calibrating confidence pill (not a bare "significant" stamp).
//
//  2. ALCOHOL / CAFFEINE DOSE-RESPONSE — the core's personal dose curve that SHRINKS
//     toward a documented population prior until enough nights accrue. Plots the shrunk curve,
//     states "each extra drink ≈ −N for you" (honest when prior-dominated, or when YOUR data
//     contradicts the prior), and an evening "damage forecast" — "a 2nd drink tonight ≈ −X
//     Charge tomorrow" — driven by a small dose stepper on the latest Charge. Never a nudge
//     to drink or abstain.
//
// SELF-CONTAINED: owns its own InsightsHubViewModel, which reads what the daily analysis pass stored
// in the shared core (journal.effects, journal.dose). No maths here.

@Composable
fun InsightsHubScreen(vm: AppViewModel) {
    val days by vm.recentDays.collectAsState()
    val hub = remember { InsightsHubViewModel() }
    val state by hub.state.collectAsState()

    // Re-derive whenever the cached days change underneath (journal + dose are read via repo).
    val context = androidx.compose.ui.platform.LocalContext.current
    androidx.compose.runtime.LaunchedEffect(days) { hub.load(context.applicationContext, vm, days) }

    var outcome by remember { mutableStateOf(InsightsOutcome.Recovery) }
    val ranked = remember(state, outcome) { hub.rankFor(state, outcome) }

    // PERF (#707): lazy scaffold — each section (and its standalone Spacer, a real child of the eager
    // `spacedBy(20.dp)` Column) becomes one `item { }`, so the LazyColumn's matching `spacedBy(20.dp)`
    // reproduces identical spacing and only on-screen sections compose + are semantics-walked.
    LazyScreenScaffold(title = uiString(R.string.l10n_insights_hub_screen_insights_b4510362), subtitle = StudioText.t("Patterns in your own data: association, not cause.")) {
        if (!state.loaded) {
            item {
            NoopCard {
                Text(uiString(R.string.l10n_insights_hub_screen_reading_your_journal_and_outcomes_4a59af69), style = NoopType.subhead, color = Palette.textTertiary)
            }
            }
            return@LazyScreenScaffold
        }

        // --- What moves your Charge -------------------------------------------
        item { MoversSection(outcome = outcome, onOutcome = { outcome = it }, ranked = ranked) }

        item { Spacer(Modifier.height(Metrics.sectionGap - 20.dp)) }

        // --- Dose-response (alcohol / caffeine) -------------------------------
        item { DoseSection(state.doseCards) }

        item { Spacer(Modifier.height(Metrics.sectionGap - 20.dp)) }

        // --- Method / honesty note --------------------------------------------
        item {
        NoopCard {
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Overline(StudioText.t("How to read this"), color = Palette.textTertiary)
                Text(
                    uiString(R.string.l10n_insights_hub_screen_everything_here_is_a_pattern_in_ed2162a6),
                    style = NoopType.footnote,
                    color = Palette.textTertiary,
                )
            }
        }
        }
    }
}

// MARK: - What moves your Charge

@Composable
private fun MoversSection(
    outcome: InsightsOutcome,
    onOutcome: (InsightsOutcome) -> Unit,
    ranked: List<InsightsHubViewModel.Mover>,
) {
    Column(verticalArrangement = Arrangement.spacedBy(Metrics.gap)) {
        // Header then the outcome selector on its own row below it — on a ~360dp phone the pill
        // control can't share a row with the weighted header without compressing (matches macOS).
        // The Forge page heads the section without the overline, as iOS's Forge `SectionHeader` does.
        SectionHeader(StudioText.t("What moves your %@", outcome.shownName))
        SegmentedPillControl(
            items = InsightsOutcome.entries.toList(),
            selection = outcome,
            label = { it.shownLabel },
            onSelect = onOutcome,
        )

        if (ranked.isEmpty()) {
            NoopCard {
                Text(
                    uiString(R.string.l10n_insights_hub_screen_not_enough_overlap_between_your_journal_0ebdd7a2, outcome.shownName),
                    style = NoopType.subhead,
                    color = Palette.textTertiary,
                )
            }
        } else {
            // Fade + rise the ranked mover cards in sequence (mirrors iOS .staggeredAppear(index:)).
            ranked.forEachIndexed { i, r ->
                Box(modifier = Modifier.staggeredAppear(i)) { ForgeMoverCard(r, outcome) }
            }
        }
    }
}

// MARK: - Dose-response

@Composable
private fun DoseSection(cards: List<DoseCardData>) {
    Column(verticalArrangement = Arrangement.spacedBy(Metrics.gap)) {
        SectionHeader(stringResource(R.string.forge_ih_dose_response), overline = stringResource(R.string.forge_ih_curve))
        if (cards.isEmpty()) {
            NoopCard {
                Text(
                    uiString(R.string.l10n_insights_hub_screen_log_alcohol_or_late_caffeine_with_dec9dadf),
                    style = NoopType.subhead,
                    color = Palette.textSecondary,
                )
            }
        } else {
            // Fade + rise the dose-response cards in sequence (mirrors iOS .staggeredAppear(index:)).
            cards.forEachIndexed { i, card ->
                Box(modifier = Modifier.staggeredAppear(i)) { DoseResponseCard(card) }
            }
        }
    }
}

@Composable
private fun DoseResponseCard(card: DoseCardData) {
    val r = card.response
    val domain = if (card.outcomeName == "HRV") DomainTheme.Rest else DomainTheme.Charge
    // The evening preview dose, defaulting to a 2nd drink so the headline reads as a 2nd-drink forecast.
    var previewDose by remember(card.id) { mutableStateOf(2) }

    NoopCard(tint = domain.color) {
        Column(verticalArrangement = Arrangement.spacedBy(Metrics.gap)) {
            // Header.
            Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Icon(card.icon, contentDescription = null, tint = domain.color, modifier = Modifier.size(18.dp))
                Spacer(Modifier.width(8.dp))
                Text(card.title, style = NoopType.headline, color = Palette.textPrimary, modifier = Modifier.weight(1f))
                ConfidencePill(r.confidence)
            }

            Text(doseSentence(r, card.outcomeName), style = NoopType.body, color = Palette.textSecondary)

            // The prior-shrunk curve.
            DoseCurveChart(
                points = r.curve,
                accent = domain.color,
                modifier = Modifier
                    .fillMaxWidth()
                    .height(132.dp)
                    .clearAndSetSemantics { contentDescription = curveDescription(card, r) },
            )

            if (r.priorDominated) {
                HonestyBanner(
                    StudioText.t("Based mostly on typical patterns, not yet yours. Log a few more %@ days and this becomes yours.",
                                 card.unitLabel.lowercase(Locale.getDefault())),
                    accent = Palette.textTertiary,
                )
            } else if (r.contradictsPrior) {
                HonestyBanner(
                    StudioText.t("In your data so far, this doesn’t move your %@ the way it typically does.", card.outcomeName),
                    accent = Palette.statusPositive,
                )
            }

            HorizontalDivider(color = Palette.hairline)

            DamageForecast(card, previewDose = previewDose, onPreviewDose = { previewDose = it }, domain = domain)
        }
    }
}

@Composable
private fun DamageForecast(
    card: DoseCardData,
    previewDose: Int,
    onPreviewDose: (Int) -> Unit,
    domain: DomainTheme,
) {
    val r = card.response
    val fromDose = 1
    val delta = r.delta(fromDose, previewDose)
    val projected = card.latestOutcome?.let { max(0.0, min(card.outcomeCeiling, it + delta)) }
    val stepLabel = if (previewDose <= 1) StudioText.t("no extra") else card.stepLabel(previewDose)

    Column(verticalArrangement = Arrangement.spacedBy(Metrics.gap)) {
        // Overline then the dose stepper on its own row — the choices (0…max+) overflow a ~360dp
        // phone if they share a row with the overline (matches the macOS fix).
        Overline(card.forecastOverline, modifier = Modifier.fillMaxWidth())
        SegmentedPillControl(
            items = card.doseChoices,
            selection = previewDose,
            label = { card.doseChoiceLabel(it) },
            onSelect = onPreviewDose,
        )

        Text(
            forecastSentence(card, previewDose, delta, stepLabel),
            style = NoopType.subhead,
            color = Palette.textSecondary,
        )

        val perUnitCaption = StudioText.t(if (r.priorDominated) "typical" else "your data")
        val projectedCaption = if (projected != null) StudioText.t("projected · %@", stepLabel) else StudioText.t("needs a recent day")
        val tiles: @Composable (Modifier) -> Unit = { tile ->
            StatTile(
                modifier = tile,
                label = uiString(R.string.l10n_insights_hub_screen_per_extra_card_unitnoun_a92a5e91, card.unitNoun),
                value = signed(r.perUnit, card.outcomeSuffix),
                caption = perUnitCaption,
                accent = if (r.perUnit < 0) Palette.statusCritical else Palette.statusPositive,
            )
            StatTile(
                modifier = tile,
                label = uiString(R.string.l10n_insights_hub_screen_tomorrow_s_card_outcomename_ad70b7f9, card.outcomeName),
                value = projected?.let { "${it.roundToInt()}${card.outcomeSuffix}" } ?: "—",
                caption = projectedCaption,
                accent = domain.color,
            )
        }
        // Side by side only where both captions fit on their one line, as iOS; else each tile takes the full width.
        val measurer = rememberTextMeasurer()
        BoxWithConstraints(Modifier.fillMaxWidth()) {
            // The tile pads its text by 14 dp on each side.
            val room = with(LocalDensity.current) { ((maxWidth - Metrics.gap) / 2 - 28.dp).toPx() }
            val fits = listOf(perUnitCaption, projectedCaption).all {
                measurer.measure(it, NoopType.footnote, maxLines = 1).size.width <= room
            }
            if (fits) Row(horizontalArrangement = Arrangement.spacedBy(Metrics.gap)) { tiles(Modifier.weight(1f)) }
            else Column(verticalArrangement = Arrangement.spacedBy(Metrics.gap)) { tiles(Modifier.fillMaxWidth()) }
        }
    }
}

@Composable
private fun HonestyBanner(text: String, accent: Color) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(8.dp))
            .background(Palette.surfaceInset)
            .padding(10.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.Top,
    ) {
        Box(modifier = Modifier.size(8.dp).clip(CircleShape).drawBehind { drawCircle(accent) })
        Text(text, style = NoopType.footnote, color = Palette.textSecondary)
    }
}

/** The confidence-lifecycle pill: Solid (positive/gold) / Building (accent) / Calibrating (neutral). */
@Composable
private fun ConfidencePill(c: ScoreConfidence) {
    val (label, tone) = when (c) {
        ScoreConfidence.SOLID -> StudioText.t("Solid") to StrandTone.Positive
        ScoreConfidence.BUILDING -> StudioText.t("Building") to StrandTone.Accent
        ScoreConfidence.CALIBRATING -> StudioText.t("Calibrating") to StrandTone.Neutral
    }
    StatePill(label, tone = tone, showsDot = false)
}

// MARK: - Dose curve chart
//
// A compact line+area chart of the prior-shrunk curve: dose on x (0…max), modelled outcome
// DELTA on y, symmetric around a dashed zero line so the sign reads honestly. Drawn with the
// Compose Canvas idiom so it sits in the design system with no extra dependency.

@Composable
private fun DoseCurveChart(points: List<DoseCurvePoint>, accent: Color, modifier: Modifier = Modifier) {
    val zeroColor = Palette.hairlineStrong
    Canvas(modifier = modifier) {
        if (points.isEmpty()) return@Canvas
        val w = size.width
        val h = size.height
        val maxAbs = max(1.0, points.maxOf { abs(it.outcomeDelta) })
        fun yFor(d: Double): Float {
            val t = (d / maxAbs + 1) / 2          // 0 (most negative) … 1 (most positive)
            return (h - t * h).toFloat()
        }
        val n = max(1, points.size - 1)
        fun xFor(i: Int): Float = i.toFloat() / n * w
        val zeroY = yFor(0.0)

        // Zero baseline (dashed).
        drawLine(
            color = zeroColor,
            start = Offset(0f, zeroY),
            end = Offset(w, zeroY),
            strokeWidth = 1f,
            pathEffect = PathEffect.dashPathEffect(floatArrayOf(6f, 6f)),
        )

        // Filled area between the curve and the zero line.
        val area = Path().apply {
            moveTo(xFor(0), zeroY)
            points.forEachIndexed { i, pt -> lineTo(xFor(i), yFor(pt.outcomeDelta)) }
            lineTo(xFor(points.size - 1), zeroY)
            close()
        }
        drawPath(
            area,
            brush = Brush.verticalGradient(listOf(accent.copy(alpha = 0.22f), accent.copy(alpha = 0.03f))),
        )

        // The curve line.
        val line = Path().apply {
            points.forEachIndexed { i, pt ->
                val x = xFor(i)
                val y = yFor(pt.outcomeDelta)
                if (i == 0) moveTo(x, y) else lineTo(x, y)
            }
        }
        drawPath(line, color = accent, style = Stroke(width = 2.5.dp.toPx(), cap = StrokeCap.Round))

        // Dose markers.
        points.forEachIndexed { i, pt ->
            drawCircle(accent, radius = 2.5.dp.toPx(), center = Offset(xFor(i), yFor(pt.outcomeDelta)))
        }
    }
}

// MARK: - Outcome

internal enum class InsightsOutcome(
    val label: String,
    val outcomeName: String,
    val key: String,
    val higherIsBetter: Boolean,
    val domain: DomainTheme,
    val pick: (DailyMetric, com.noop.analytics.RestTraitLookup) -> Double?,
    val format: (Double) -> String,
) {
    Recovery("Charge", "Charge", "recovery", true, DomainTheme.Charge, { d, _ -> d.recovery }, { "${it.roundToInt()}%" }),
    Hrv("HRV", "HRV", "hrv", true, DomainTheme.Rest, { d, _ -> d.avgHrv }, { "${it.roundToInt()} ms" }),
    Sleep("Rest", "Rest", "sleep_performance", true, DomainTheme.Rest, { d, traits -> com.noop.analytics.RestScorer.restFromDaily(d, traits) }, { "${it.roundToInt()}%" }),
    Rhr("RHR", "Resting HR", "rhr", false, DomainTheme.Stress, { d, _ -> d.restingHr?.toDouble() }, { "${it.roundToInt()} bpm" });

    /** The picker's word in the wearer's language, as iOS `Outcome.label` (HRV and RHR stay as they are). */
    val shownLabel: String get() = if (this == Hrv || this == Rhr) label else StudioText.t(label)
    /** The outcome's name in copy, as iOS `Outcome.outcomeName`. */
    val shownName: String get() = if (outcomeName == "HRV") outcomeName else StudioText.t(outcomeName)
}

// MARK: - Dose card view-data

internal data class DoseCardData(
    val behavior: DosedBehavior,
    val response: DoseResponse,
    val latestOutcome: Double?,
) {
    val id: String get() = behavior.raw
    val outcomeName: String get() = response.outcome
    val title: String get() = StudioText.t(if (behavior == DosedBehavior.ALCOHOL) "Alcohol" else "Caffeine")
    val icon get() = if (behavior == DosedBehavior.ALCOHOL) Icons.Filled.LocalBar else Icons.Filled.Coffee
    val unitNoun: String get() = StudioText.t(if (behavior == DosedBehavior.ALCOHOL) "drink" else "100 mg")
    val unitLabel: String get() = StudioText.t(if (behavior == DosedBehavior.ALCOHOL) "drink" else "caffeine")
    val outcomeSuffix: String get() = if (outcomeName == "HRV") " ms" else "%"
    val outcomeCeiling: Double get() = if (outcomeName == "HRV") 400.0 else 100.0
    val forecastOverline: String
        get() = StudioText.t(if (behavior == DosedBehavior.ALCOHOL) "Tonight’s forecast" else "Caffeine forecast")

    /** The steps the evening stepper offers (0 to MAX_DOSE drinks or hundreds of mg). */
    val doseChoices: List<Int> get() = (0..DoseResponse.MAX_DOSE).toList()

    fun doseChoiceLabel(d: Int): String {
        val top = d >= DoseResponse.MAX_DOSE
        return when (behavior) {
            DosedBehavior.ALCOHOL -> if (top) "$d+" else "$d"
            DosedBehavior.CAFFEINE -> if (top) "${d * 100}+" else "${d * 100}"
        }
    }

    /** The whole step phrase for forecast copy. */
    fun stepLabel(d: Int): String {
        val top = d >= DoseResponse.MAX_DOSE
        return when (behavior) {
            DosedBehavior.ALCOHOL -> if (top) StudioText.t("%lld+ drinks", d) else StudioText.t("%lld drinks", d)
            DosedBehavior.CAFFEINE -> if (top) StudioText.t("%lld+ mg caffeine", d * 100) else StudioText.t("%lld mg caffeine", d * 100)
        }
    }
}

// MARK: - View-model
//
// Reads what the daily analysis pass stored (journal plan 2026-12-07): the comparisons for the feed and the per-unit
// fits for the dose cards, through the shared core as the iPhone does. Nothing is computed here.

internal class InsightsHubViewModel {

    /** One stored comparison as a card: the entry's name and the row. */
    data class Mover(val name: String, val row: CoreJournal.Effect, val symbol: String? = null,
                     val lookKey: String = "")

    data class Snapshot(
        val loaded: Boolean = false,
        val movers: List<Mover> = emptyList(),
        val doseCards: List<DoseCardData> = emptyList(),
    )

    private val _state = MutableStateFlow(Snapshot())
    val state: StateFlow<Snapshot> = _state.asStateFlow()

    suspend fun load(context: android.content.Context, vm: AppViewModel, days: List<DailyMetric>) {
        val (effects, names, doses) = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
            Triple(CoreJournal.effects(context), CoreJournal.entries(context).associateBy { it.id }, CoreJournal.dose(context))
        }
        fun entry(key: String) = names[key] ?: names[key.substringBefore('.')]
        fun name(key: String): String = entry(key)?.name ?: key
        val movers = effects.filter { it.shown && it.kind == "occurrence" }.map {
            Mover(name(it.behaviourId), it, entry(it.behaviourId)?.symbol, it.behaviourId + " " + name(it.behaviourId))
        }

        // The wearer's latest Charge and HRV, the anchor of the evening what-if.
        val restTraits = vm.restTraits.value
        fun latest(outcome: InsightsOutcome): Double? =
            days.mapNotNull { d -> outcome.pick(d, restTraits)?.let { d.day to it } }.maxByOrNull { it.first }?.second
        val cards = doses.mapNotNull { d ->
            val behavior = DosedBehavior.entries.firstOrNull { it.raw == d.behavior } ?: return@mapNotNull null
            val confidence = ScoreConfidence.entries.firstOrNull { it.raw == d.confidence } ?: ScoreConfidence.CALIBRATING
            val response = DoseResponse(behavior, d.outcome, d.perUnit, d.userSlope, d.priorSlope, d.weight, d.nUser,
                d.priorDominated, d.contradictsPrior, confidence, d.curve.map { DoseCurvePoint(it.first, it.second) })
            DoseCardData(behavior, response, latest(if (d.outcome == "HRV") InsightsOutcome.Hrv else InsightsOutcome.Recovery))
        }
        _state.value = Snapshot(loaded = true, movers = movers, doseCards = cards)
    }

    /** The movers for an outcome, clear ones first, then by size. */
    fun rankFor(snapshot: Snapshot, outcome: InsightsOutcome): List<Mover> =
        snapshot.movers.filter { it.row.outcome == outcome.key }
            .sortedWith(compareByDescending<Mover> { it.row.stage == "clear" }.thenByDescending { abs(it.row.cohensD ?: 0.0) })
}

// MARK: - Copy helpers

private fun forecastSentence(card: DoseCardData, previewDose: Int, delta: Double, stepLabel: String): String {
    if (previewDose <= 1) {
        return StudioText.t("No extra tonight. Your %@ forecast stays where it is.", card.outcomeName)
    }
    // Whole-phrase variants per direction and basis, as iOS `forecastSentence`.
    val mag = "${abs(delta).roundToInt()}${card.outcomeSuffix}"
    val lower = delta <= 0
    return if (card.response.priorDominated) {
        StudioText.t(if (lower) "A %@ tonight tends to line up with about %@ lower on tomorrow’s %@ for you, based on typical patterns."
                     else "A %@ tonight tends to line up with about %@ higher on tomorrow’s %@ for you, based on typical patterns.",
                     stepLabel, mag, card.outcomeName)
    } else {
        StudioText.t(if (lower) "A %@ tonight tends to line up with about %@ lower on tomorrow’s %@ for you, based on %lld of your %@ days."
                     else "A %@ tonight tends to line up with about %@ higher on tomorrow’s %@ for you, based on %lld of your %@ days.",
                     stepLabel, mag, card.outcomeName, card.response.nUser, card.unitLabel.lowercase(Locale.getDefault()))
    }
}

/** The dose card's read in the Forge words (iOS `ForgeEffectWording.dose`). */
private fun doseSentence(r: DoseResponse, outcome: String): String {
    val amount = String.format(Locale.getDefault(), "%.1f", abs(r.perUnit))
    if (r.contradictsPrior && !r.priorDominated) {
        return StudioText.t("In your data so far, this does not move %@ the way it typically does.", outcome)
    }
    val key = when {
        r.priorDominated && r.perUnit <= 0 -> "Each extra unit typically lines up with about %@ lower %@. A typical pattern, not yet yours."
        r.priorDominated -> "Each extra unit typically lines up with about %@ higher %@. A typical pattern, not yet yours."
        r.perUnit <= 0 -> "Each extra unit lines up with about %@ lower %@ for you."
        else -> "Each extra unit lines up with about %@ higher %@ for you."
    }
    return StudioText.t(key, amount, outcome)
}

private fun curveDescription(card: DoseCardData, r: DoseResponse): String =
    "Dose-response curve. Each extra ${card.unitNoun} lines up with about " +
        "${signed(r.perUnit, card.outcomeSuffix)} on ${card.outcomeName}, " +
        if (r.priorDominated) "typical patterns." else "your own data."

private fun signed(v: Double, suffix: String): String {
    val mag = abs(v)
    val rounded = (mag * 10).roundToInt() / 10.0
    val sign = if (v < 0) "−" else if (v > 0) "+" else ""
    val body = if (rounded == rounded.toLong().toDouble()) "${rounded.toLong()}" else String.format(Locale.US, "%.1f", rounded)
    return "$sign$body$suffix"
}

/**
 * A ranked effect as a coach card (iOS `forgeMoverCard`): the behaviour's symbol on its colour, its name with when it
 * shows and how many days stand behind it, the difference large beside a verdict badge, the reading in words, and the
 * with and without figures under a hairline with the confidence pill.
 */
@Composable
private fun ForgeMoverCard(r: InsightsHubViewModel.Mover, outcome: InsightsOutcome) {
    val e = r.row
    val delta = e.shownDelta ?: 0.0
    val good: Boolean? = if (delta == 0.0) null else (delta > 0) == outcome.higherIsBetter
    val verdict = when (good) {
        null -> Palette.textSecondary
        true -> DomainTheme.Charge.color
        false -> DomainTheme.Effort.color
    }
    val amount = String.format(Locale.getDefault(), "%.1f", abs(delta))
    val advice = when (good) {
        null -> null
        true -> StudioText.t("Something worth keeping.")
        false -> StudioText.t("Worth trying a few days without it.")
    }
    val line = when {
        delta == 0.0 -> StudioText.t("No different on days with this.")
        delta > 0 -> StudioText.t("%@ higher on days with this.", amount)
        else -> StudioText.t("%@ lower on days with this.", amount)
    }
    val lag = when (e.lag) {
        0 -> StudioText.t("same day")
        1 -> StudioText.t("next morning")
        else -> StudioText.t("%lld mornings later", e.lag)
    }
    val counts = if (e.nWith == 1) StudioText.t("1 day with, %lld without", e.nWithout)
                 else StudioText.t("%lld days with, %lld without", e.nWith, e.nWithout)
    val confidence = when (e.stage) {
        "clear" -> ScoreConfidence.SOLID
        "tendency" -> ScoreConfidence.BUILDING
        else -> ScoreConfidence.CALIBRATING
    }
    NoopCard {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Box(Modifier.size(32.dp).clip(RoundedCornerShape(8.dp)).background(behaviourTint(r.lookKey)), contentAlignment = Alignment.Center) {
                    Icon(journalSymbol(r.symbol), contentDescription = null, tint = Color.White, modifier = Modifier.size(16.dp))
                }
                Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(r.name, style = NoopType.headline, color = Palette.textPrimary)
                    Text(stringResource(R.string.forge_ih_lag_counts, lag, counts), style = NoopType.footnote, color = Palette.textSecondary)
                }
            }
            if (delta != 0.0) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                        Icon(if (delta > 0) Icons.Filled.ArrowUpward else Icons.Filled.ArrowDownward, contentDescription = null,
                             tint = Palette.textPrimary, modifier = Modifier.size(20.dp))
                        Text(amount, style = NoopType.number(26f, FontWeight.Medium), color = Palette.textPrimary)
                    }
                    Text(outcome.shownName, style = NoopType.subhead.copy(fontWeight = FontWeight.SemiBold), color = verdict,
                         modifier = Modifier.clip(RoundedCornerShape(percent = 50)).background(verdict.copy(alpha = 0.12f))
                             .padding(horizontal = 8.dp, vertical = 4.dp))
                }
            }
            Text(listOfNotNull(line, advice).joinToString(" "), style = NoopType.subhead, color = Palette.textSecondary)
            HorizontalDivider(color = Palette.hairline)
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    listOf(StudioText.t("With %@", e.meanWith?.let { outcome.format(it) } ?: "—"),
                           StudioText.t("Without %@", e.meanWithout?.let { outcome.format(it) } ?: "—")).joinToString("  ·  "),
                    style = NoopType.footnote, color = Palette.textTertiary, maxLines = 1, modifier = Modifier.weight(1f),
                )
                ConfidencePill(confidence)
            }
        }
    }
}

/** A behaviour's colour by what it is about (iOS `BehaviourLook.of`), matched on its id and its name. */
@Composable
internal fun behaviourTint(question: String): Color {
    val q = question.lowercase(Locale.ROOT)
    fun has(vararg words: String) = words.any { q.contains(it) }
    return when {
        has("caffeine", "coffee", "koffein", "kaffee") -> Palette.metricAmber
        has("alcohol", "alkohol", "wine", "beer", "drink") -> Palette.metricRose
        has("stress") -> Palette.metricCyan
        has("screen", "phone", "bildschirm") -> ForgeTokens.Color.systemIndigo.resolve()
        has("sauna", "hot") -> DomainTheme.Effort.color
        has("meal", "eat", "food", "essen", "dinner") -> ForgeTokens.Color.systemOrange.resolve()
        has("exercise", "workout", "train", "sport", "run") -> DomainTheme.Charge.color
        has("sick", "ill", "krank", "unwell") -> ForgeTokens.Color.systemRed.resolve()
        has("travel", "reise", "flight") -> ForgeTokens.Color.systemBlue.resolve()
        has("meditat", "breath", "atem", "relax") -> ForgeTokens.Color.systemTeal.resolve()
        has("sun", "outside", "outdoor", "daylight") -> ForgeTokens.Color.systemYellow.resolve()
        has("water", "hydrat", "wasser") -> ForgeTokens.Color.systemCyan.resolve()
        has("sleep", "nap", "bed", "schlaf") -> DomainTheme.Rest.color
        else -> Palette.metricPurple
    }
}
