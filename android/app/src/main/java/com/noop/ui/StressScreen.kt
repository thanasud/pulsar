package com.noop.ui

import com.noop.R
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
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
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Air
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import com.noop.core.SwiftCore
import com.noop.core.CoreStress
import com.noop.core.CoreRead
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.repeatOnLifecycle
import com.noop.analytics.Baselines
import com.noop.analytics.DaytimeStress
import com.noop.analytics.HrvFreqDomain
import com.noop.analytics.StressIndex
import com.noop.data.DailyMetric
import com.noop.data.RrInterval
import com.noop.widget.StressPoint
import com.noop.widget.StressTrace
import com.noop.widget.StressWidgetProducer
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.util.Locale
import kotlin.math.roundToInt
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import androidx.compose.foundation.clickable
import androidx.compose.material3.Icon
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.offset
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.heading
import kotlin.math.abs
import androidx.compose.ui.unit.sp
import androidx.compose.ui.draw.shadow
import com.noop.core.StudioText

// MARK: - Stress Monitor (ported from Strand/Screens/StressView.swift)
//
// A Whoop-style "Stress Monitor": one 0–3 number, a band (LOW/MEDIUM/HIGH), and a
// single plain-English line on *why*. The score is a transparent proxy for autonomic
// load, DERIVED from how today's resting HR / HRV sit against a personal 30-day
// baseline (a stored "stress" series, if present, takes priority):
//
//   zRHR = (todayRHR − meanRHR) / sdRHR        // positive when RHR is UP
//   zHRV = (meanHRV − todayHRV) / sdHRV        // positive when HRV is DOWN
//   raw  = zRHR + zHRV                          // combined autonomic load
//   stress = 3 / (1 + e^(−raw))                // 0 calm · 1.5 baseline · 3 high
//
// Bands: 0–1 LOW · 1–2 MEDIUM · 2–3 HIGH. Everything is computed live from
// `recentDays` (+ the stored series) so the math is fully inspectable — see the
// "How this is computed" card at the bottom.
//
// Source priority for today's value:
//   1. A persisted daily `stress` value from the metricSeries store ("my-whoop").
//   2. Otherwise the z-score derivation above.
// Both the hero number and the full trend line share ONE baseline so the line is
// internally comparable.

@Composable
fun StressScreen(vm: AppViewModel, onBreathe: () -> Unit = {}, forge: Boolean = false,
                 onAskCoach: ((title: String, summary: String) -> Unit)? = null) {
    val days by vm.recentDays.collectAsStateWithLifecycle()
    // A Health Connect watch is the active device: it reads heart rate only every few minutes, so its hour-by-hour
    // view is an estimate (said under it) and the advanced card is left to a strap, as on iOS.
    val watch = vm.watchActive()

    // #698: the liquid day-of-sky backdrop is gated on the same "Day-cycle background" setting as Today,
    // so turning it off falls back to the flat theme canvas on every liquid screen alike.
    val context = LocalContext.current
    val showDayCycleBackground = remember { NoopPrefs.showDayCycleBackground(context) }
    val skyBehindCards = remember { NoopPrefs.skyBehindCards(context) }

    // Stored daily "stress" values (0–3), keyed by day. Loaded once per device; the
    // metricSeries store is the Android analogue of the macOS `repo.series(key:source:)`.
    // We pull a wide range so the whole history is covered.
    var stored by remember { mutableStateOf<Map<String, Double>>(emptyMap()) }
    var storedLoaded by remember { mutableStateOf(false) }
    androidx.compose.runtime.LaunchedEffect(Unit) {
        val rows = StressLoadCancellation.read {
            vm.repo.metricSeries("my-whoop", "stress", "0000-01-01", "9999-12-31")
        }.orEmpty()
        stored = rows.associate { it.day to it.value.coerceIn(0.0, 3.0) }
        storedLoaded = true
    }

    // Today's intraday stress read (hourly timeline + sustained-high flag), from the day's
    // banked HR + R-R via the SAME 0–3 proxy the daily score uses. Null until the read
    // completes; DaytimeStress.Result.EMPTY when the day has no usable intraday HR.
    var daytime by remember { mutableStateOf<DaytimeStress.Result?>(null) }
    var daytimeUsesPersonalBaseline by remember { mutableStateOf(false) }
    // ADDITIVE, on-demand advanced readouts, computed live from the SAME day's R-R the daytime
    // timeline already reads. These do NOT feed the 0..3 score or the timeline; they are two extra,
    // clearly-labelled HRV lenses surfaced in their own card. Each stays null when its engine's
    // span/beat gate is not met. Faithful twin of the iOS StressView readouts.
    var stressIndex by remember { mutableStateOf<StressIndex.Components?>(null) }
    var freqHrv by remember { mutableStateOf<HrvFreqDomain.Bands?>(null) }
    // #2144: on the SAME interval the Today card and the widget score on, and gated the same way.
    // This used to read once, on open, which is why the screen happened to be the fresher of the two
    // when the report was filed: it had simply been opened later. Refreshing only the card would have
    // moved the disagreement rather than ended it, since a screen left open would then be the stale
    // one. Both surfaces now age at the same rate, which is the actual ask in the report.
    val lifecycleOwner = androidx.lifecycle.compose.LocalLifecycleOwner.current
    androidx.compose.runtime.LaunchedEffect(vm.activeStrapId, lifecycleOwner) {
        // Guarded on a witness as WIDE as the read it stands in front of. `loadDaytimeCore` fetches
        // hrSamplesUnion, rrIntervalsUnion and gravitySamplesUnion, so a gate keyed on the active strap
        // alone is narrower than what it guards: a backfill landing today's rows under an alias id
        // (#908, a strap re-added through the device manager) moves the read's answer without moving
        // the gate, and this screen then holds the pre-backfill curve for as long as it stays open.
        // That is the screen half of #2710.
        //
        // `loadDaytimeCore` is the expensive read on this screen, three windowed row fetches plus the
        // two HRV engines, and repeating it was free when it happened once on open. On a timer it is
        // not: with the strap disconnected, or simply quiet, nothing about today's heart rate has moved
        // and re-reading produces a result identical to the one already on screen. One indexed count
        // and max per source id answers that for the price of neither.
        var lastHrFingerprint: String? = null
        lifecycleOwner.lifecycle.repeatOnLifecycle(androidx.lifecycle.Lifecycle.State.STARTED) {
            while (true) {
                val nowSeconds = System.currentTimeMillis() / 1000L
                val window = stressLocalDayWindowContaining(nowSeconds, ZoneId.systemDefault())
                // The core's union fingerprint when the core scores the day (parity plan 1.3), Room's otherwise.
                val fingerprint = StressLoadCancellation.read {
                    withContext(Dispatchers.IO) { if (CoreRead.isOpen) CoreStress.fingerprint() else null }
                        ?: vm.repo.hrUnionFingerprint(vm.activeStrapId, window.fromEpochSecond, nowSeconds)
                }
                // A failed fingerprint reads as "cannot tell", which loads rather than skips: being
                // wrong about this costs one pass, being wrong the other way freezes the screen.
                if (fingerprint == null || fingerprint != lastHrFingerprint) {
                    lastHrFingerprint = fingerprint
                    // TWO phases, so the chart is not held behind work it does not use (#2181). The
                    // scoring pass publishes first and the line can draw; the two optional HRV lenses,
                    // which live in their own card and include a Lomb-Scargle periodogram over the whole
                    // day of beats, fill in after. Both phases run on Dispatchers.Default rather than on
                    // the LaunchedEffect's main thread, which is what made this a frozen screen instead
                    // of a slow one.
                    val personal = NoopPrefs.stressPersonalBaseline(context)
                    val core = runCatching { loadDaytimeCore(vm, personal) }.getOrNull()
                    daytime = core?.daytime ?: DaytimeStress.Result.EMPTY
                    daytimeUsesPersonalBaseline = core?.usesPersonalBaseline == true
                    val beats = core?.rr.orEmpty()
                    val lenses = if (beats.isEmpty()) null else StressLoadCancellation.read {
                        withContext(Dispatchers.Default) {
                            StressIndex.components(beats) to HrvFreqDomain.freqDomain(beats)
                        }
                    }
                    stressIndex = lenses?.first
                    freqHrv = lenses?.second
                }
                delay(StressWidgetProducer.RESCORE_INTERVAL_MS)
            }
        }
    }

    // Rebuilt only when the inputs (days, stored) change, off the main thread: the core scores the whole history
    // (`stress.daily`). `first` says whether this input's model is in, so the empty state never flashes first.
    val built = androidx.compose.runtime.produceState<Pair<Boolean, StressModel?>>(false to null, days, stored) {
        value = true to withContext(Dispatchers.Default) { StressModel.load(context, days, stored) }
    }.value
    val model = built.second

    LazyScreenScaffold(
        title = uiString(R.string.l10n_stress_screen_stress_bad33342),
        // The new design drops the subtitle (iOS `classicOnlySubtitle`) and carries the explainer and "Ask coach" in the
        // header instead.
        subtitle = if (forge) null else uiString(R.string.stress_screen_subtitle),
        trailing = if (forge) { { ForgeStressHeaderActions(model, daytime, onAskCoach) } } else null,
        // LIQUID SKY BACKDROP (the pilot pattern — LiquidScreenSky.kt): the time-of-day liquid sky settles
        // into the theme canvas behind the header + hero vessel, full-bleed (full-width, up behind the
        // status bar via the scaffold's topBackground plumbing), and the cards float OVER it on the flat
        // surface below. The Android equivalent of the iOS `ScreenScaffold(topBackground: liquidScaffoldSky())`.
        // Gated on the "Day-cycle background" setting like Today; off passes null (the flat-canvas path).
        topBackground = screenBackdropSlot(showDayCycleBackground, skyBehindCards),
        // Sky-behind-cards fills the viewport so the transparent cards reveal the sky the whole way
        // down (Today / Trends / Sleep / metric-detail parity - same two prefs, same two behaviours).
        fullBleedBackground = screenBackdropFullBleed(showDayCycleBackground, skyBehindCards),
    ) {
        when {
            model != null && forge -> ForgeStressContent(
                model, daytime, daytimeUsesPersonalBaseline, stressIndex, freqHrv, onBreathe,
            )
            model != null -> StressContent(
                model, daytime, daytimeUsesPersonalBaseline, stressIndex, freqHrv, onBreathe, watch,
            )
            !storedLoaded || !built.first -> item { StressLoading() }
            else -> item { StressEmpty(watch) }
        }
    }
}

/**
 * The scoring pass and the beats it read, which is everything the chart needs (#2181).
 *
 * The two optional HRV lenses are deliberately NOT in here. They live in their own card, the chart does
 * not use them, and one of them is a Lomb-Scargle periodogram over the whole day of beats. Carrying the
 * beats out lets the caller compute them afterwards without reading a second time.
 */
private data class DaytimeCore(
    val daytime: DaytimeStress.Result,
    val rr: List<RrInterval>,
    val usesPersonalBaseline: Boolean,
)

/**
 * Read TODAY's banked HR + R-R and build the intraday stress timeline. Local-day window
 * [midnight, now]; [DaytimeStress] buckets it into waking hours and reuses the daily score's math, so
 * this is the same proxy at a finer grain (never a new score).
 *
 * WITHOUT the two additive HRV lenses, and OFF the main thread (#2181). Until then this ran straight
 * from a LaunchedEffect body, so it sat on Dispatchers.Main: Room's suspend DAOs move the queries off
 * it, but the merge, the scoring pass and both lenses ran on the UI thread. That does not merely delay
 * the chart, it holds the frame, which is why the screen sat blank rather than showing an empty chart
 * filling in. FullDayChartScreen already wraps its equivalent work in Dispatchers.Default.
 *
 * The lenses moved out because the chart never used them and was waiting for them anyway.
 * `HrvFreqDomain` is a Lomb-Scargle periodogram, chosen so uneven beat spacing is not resampled away,
 * and it costs what that choice costs: about 79 probed frequencies across VLF/LF/HF, each walking the
 * whole beat series with a sine and a cosine per beat. The caller computes them from the `rr` carried
 * out here, so they cost no second read and hold up nothing.
 */
private suspend fun loadDaytimeCore(
    vm: AppViewModel,
    personalBaseline: Boolean,
): DaytimeCore = withContext(Dispatchers.Default) {
    val nowSeconds = System.currentTimeMillis() / 1000L
    val zone = ZoneId.systemDefault()
    val todayWindow = stressLocalDayWindowContaining(nowSeconds, zone)
    val from = todayWindow.fromEpochSecond
    // Parity plan 1.3: the shared core reads its own union store and scores today as Apple does
    // (`StressDayCurve`). The beats for the two HRV lenses below still come from Room until those lenses move.
    if (SwiftCore.available) {
        CoreRead.open(vm.getApplication())
        CoreStress.day(personalBaseline)?.let { core ->
            val beats = if (core.result.hours.isEmpty()) emptyList()
                        else vm.repo.rrIntervalsUnion(vm.activeStrapId, from, nowSeconds, limit = 200_000)
            return@withContext DaytimeCore(core.result, beats, core.usesPersonalBaseline)
        }
    }
    val tzOffsetSeconds = zone.rules.getOffset(Instant.ofEpochSecond(nowSeconds)).totalSeconds.toLong()
    val hr = vm.repo.hrSamplesUnion(vm.activeStrapId, from, nowSeconds, limit = 200_000)
    if (hr.size < DaytimeStress.minHourHrSamples) {
        return@withContext DaytimeCore(DaytimeStress.Result.EMPTY, emptyList(), false)
    }
    val rr = vm.repo.rrIntervalsUnion(vm.activeStrapId, from, nowSeconds, limit = 200_000)
    // Wrist accelerometer for the motion gate: an ambulatory hour is EXERTION, not stress, so it is
    // masked rather than scored (DaytimeStress). Same repo read as R-R; empty on hardware or imports
    // with no gravity, which is exactly the "no masking, prior behaviour" degradation.
    val gravity = vm.repo.gravitySamplesUnion(vm.activeStrapId, from, nowSeconds, limit = 200_000)
    // Score against the PERSONAL cross-day baseline only when the user opted in (#463) AND enough worn
    // history exists (DaytimeBaselines.scoringMode is the degradation gate); else the day's own calm
    // hours (DayRelative, the default). The trailing-history reads happen only past the HR-count guard
    // above and only while the toggle is ON, so the default read is byte-identical to before. Twin of
    // the shared iOS DaytimeStressMode resolver.
    val mode = selectedDaytimeStressMode(
        vm.repo, vm.activeStrapId, todayWindow.day, zone, personalBaseline,
    )
    // includeTimeline: the SLIDING read, so the screen's line moves in half-hours instead of stepping
    // through whole clock hours (#2144). The scored unit is still a full hour; this only decides how
    // often that hour is re-read, so a thin ten minutes now costs the windows that overlap it rather
    // than a whole hour of chart. The Today card and the widget have always asked for this; the screen
    // people actually study was the one still stepping.
    //
    // It is not free, which is why it was opt-in: a second bucketing pass and one RMSSD per extra
    // window, on a screen already doing three windowed reads. Since #2144 that cost only lands when
    // today's heart rate has actually moved, which is what makes it affordable here.
    val daytime = DaytimeStress.analyze(hr, rr, gravity, tzOffsetSeconds, mode, includeTimeline = true)
    // ADDITIVE advanced readouts from the SAME `rr`. Each engine self-gates and returns null when
    // its requirement is not met, in which case its row is simply hidden in the UI.
    DaytimeCore(
        daytime,
        rr,
        usesPersonalBaseline = mode is DaytimeStress.ScoringMode.BaselineRelative,
    )
}

// MARK: - Loaded content

// PERF (#scroll-jank): a [LazyListScope] extension so the 5 sections build lazily under
// [LazyScreenScaffold] (only the rows on screen are composed). Same order, the SAME
// `staggeredAppear(0..4)` indices, and the inter-section spacing is the scaffold's 20dp
// `Arrangement.spacedBy` — identical to the eager ColumnScope it replaced.
private fun androidx.compose.foundation.lazy.LazyListScope.StressContent(
    model: StressModel,
    daytime: DaytimeStress.Result?,
    daytimeUsesPersonalBaseline: Boolean,
    stressIndex: StressIndex.Components?,
    freqHrv: HrvFreqDomain.Bands?,
    onBreathe: () -> Unit,
    watch: Boolean = false,
) {
    // 1 · HERO — the count-up PipBar + band + one plain-English line, all in one card
    //     (the needle/semicircle gauge is gone, matching the iOS redesign: a big WHITE
    //     CountUpText value with "of 3" + the band word beside it, over a band-tinted
    //     PipBar on the 0…3 scale. Flat, crisp, no needle, no gauge, no glow, no scenic).
    item { StressHeroCard(model, modifier = Modifier.staggeredAppear(0)) }

    // 1b · ADVANCED HRV readouts (additive, on-demand). A separate, clearly-labelled card shown
    //      only when at least one engine returned a value. It sits BELOW the hero and never alters
    //      the hero, the markers or the timeline.
    if (hasAdvancedReadouts(stressIndex, freqHrv) && !watch) {
        item { StressAdvancedCard(stressIndex, freqHrv, modifier = Modifier.staggeredAppear(1)) }
    }

    // 2 · Today's markers — uniform fixed-height tiles, two-up.
    item {
        Column(
            modifier = Modifier.staggeredAppear(1),
            verticalArrangement = Arrangement.spacedBy(Metrics.gap),
        ) {
            // The markers' day: today, or the older reading's date (iOS shows it instead of "this morning").
            SectionHeader(model.staleDateText ?: stringResource(R.string.forge_st_today), overline = stringResource(R.string.forge_st_markers), trailing = stringResource(R.string.forge_st_vs_baseline))
            StressTiles(model)
        }
    }

    // 3 · Today's intraday timeline — when in the day stress ran high, + a passive Breathe
    //     suggestion when the recent hours stay elevated.
    // #2535: THREE states, not two. `daytime` is null only while the read is still running, and this used
    // to render nothing in that case, so a fold that takes seconds looked exactly like a day with no data.
    // The reporter described it as "detail page shows nothing, 15 secs later the data appears". The screen's
    // existing `StressLoading` is wired to `storedLoaded`, which flips almost immediately; the expensive read
    // is this one, and it had no affordance at all.
    when {
        daytime == null -> item { StressDaytimeLoading(modifier = Modifier.staggeredAppear(2)) }
        daytime.scored.isNotEmpty() -> item {
            StressDaytimeSection(
                daytime,
                daytimeUsesPersonalBaseline,
                onBreathe,
                modifier = Modifier.staggeredAppear(2),
            )
        }
        // Read finished and the day has no usable intraday HR. Staying silent is deliberate and unchanged:
        // an empty result is a fact about the day, not something still in flight.
        else -> Unit
    }
    // A watch's hours are estimated from a reading every few minutes; the note says so under them.
    if (watch) {
        item { WatchHourlyNote(modifier = Modifier.staggeredAppear(2)) }
    }

    // 4 · Trend over the chosen window.
    item { StressTrendSection(model, modifier = Modifier.staggeredAppear(3)) }

    // 5 · Transparency — how the number is built.
    item { StressMethodologyCard(model, modifier = Modifier.staggeredAppear(4)) }
}

// MARK: - The new design (iOS `StressView.forgeSections`)

/** iOS `forgeLevel`: one decimal in the reader's own mark. */
private fun forgeLevel(value: Double): String = String.format(Locale.getDefault(), "%.1f", value)

/**
 * The new design's order (prototype board "StressFull"): the number with the day under it, the markers as one list
 * against the 30 days, the trend, then the extra readings and how it is worked out.
 */
private fun androidx.compose.foundation.lazy.LazyListScope.ForgeStressContent(
    model: StressModel,
    daytime: DaytimeStress.Result?,
    daytimeUsesPersonalBaseline: Boolean,
    stressIndex: StressIndex.Components?,
    freqHrv: HrvFreqDomain.Bands?,
    onBreathe: () -> Unit,
) {
    item { ForgeStressHero(model) }
    when {
        daytime == null -> item { StressDaytimeLoading() }
        daytime.scored.isNotEmpty() -> item { StressDaytimeSection(daytime, daytimeUsesPersonalBaseline, onBreathe) }
        else -> Unit
    }
    item {
        Column(verticalArrangement = Arrangement.spacedBy(Metrics.gap)) {
            Row(verticalAlignment = Alignment.Bottom) {
                Text(StudioText.t("Markers"), style = NoopType.title2.copy(fontSize = 20.sp, fontWeight = FontWeight.Bold), color = Palette.textPrimary,
                     modifier = Modifier.weight(1f).semantics { heading() })
                Text(StudioText.t("vs your 30 days"), style = NoopType.footnote, color = Palette.textSecondary)
            }
            ForgeStressMarkers(model)
        }
    }
    item { StressTrendSection(model) }
    if (hasAdvancedReadouts(stressIndex, freqHrv)) {
        item { StressAdvancedCard(stressIndex, freqHrv) }
    }
    item { StressMethodologyCard(model) }
}

/** The explainer and "Ask coach", as the iPhone's header carries them. */
@Composable
private fun ForgeStressHeaderActions(model: StressModel?, daytime: DaytimeStress.Result?,
                                     onAskCoach: ((String, String) -> Unit)?) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        com.noop.ui.forge.ExplainerInfoButton(
            title = StudioText.t("What stress means here"),
            text = StudioText.t("NOOP reads stress from your heart. A higher resting pulse and more even gaps between beats than you usually have push it up, the reverse brings it down. It shows the load on your body, not your mood."),
        ) { com.noop.ui.forge.ExplainerStressHearts() }
        if (model != null && onAskCoach != null && BottomBarStyleStore.coachEnabled) {
            Row(
                Modifier.clip(CircleShape).background(Palette.surfaceInset)
                    .clickable(role = androidx.compose.ui.semantics.Role.Button) {
                        onAskCoach(StudioText.t("Stress"), stressCoachSummary(model, daytime))
                    }
                    .padding(horizontal = 11.dp, vertical = 6.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                Icon(Icons.Rounded.AutoAwesome, contentDescription = null, tint = Palette.accent, modifier = Modifier.size(14.dp))
                Text(stringResource(R.string.forge_ask_coach), style = NoopType.caption, color = Palette.textPrimary)
            }
        }
    }
}

/** What the coach reads about this page (iOS `coachCardContext`), in English like every block the coach reads. */
private fun stressCoachSummary(model: StressModel, daytime: DaytimeStress.Result?): String {
    val lines = mutableListOf(String.format(Locale.US, "Today's stress: %.1f of 3 (%s).", model.score, model.band.name))
    model.rhrToday?.let { rhr ->
        lines += "Resting HR $rhr bpm" + (model.rhrDelta?.let { String.format(Locale.US, " (%+.0f vs 30-day baseline)", it) } ?: "") + "."
    }
    model.hrvToday?.let { hrv ->
        lines += String.format(Locale.US, "HRV %.0f ms", hrv) + (model.hrvDelta?.let { String.format(Locale.US, " (%+.0f vs baseline)", it) } ?: "") + "."
    }
    daytime?.peak?.level?.let { lines += String.format(Locale.US, "Intraday peak %.1f of 3.", it) }
    return lines.joinToString(" ")
}

/**
 * The page's one graphic (iOS `forgeHero`): today's number in a ring in its band colour, where it sits on the three
 * bands, and the last two weeks on the same bands, so the number is read against its own recent past.
 */
@Composable
private fun ForgeStressHero(model: StressModel) {
    val tint = StressRamp.color(model.score)
    NoopCard {
        Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp),
                modifier = Modifier.semantics(mergeDescendants = true) {}) {
                Box(Modifier.size(112.dp), contentAlignment = Alignment.Center) {
                    GlowRing(fraction = (model.score.coerceIn(0.0, 3.0) / 3).toFloat(), value = model.score, color = tint,
                             diameter = 112.dp, lineWidth = 10.dp, showsLabel = false)
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        Text(forgeLevel(model.score), style = NoopType.number(30f, weight = FontWeight.Bold), color = Palette.textPrimary)
                        Text(StudioText.t("of 3"), style = NoopType.caption, color = Palette.textSecondary)
                    }
                }
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(model.band.title, style = NoopType.title2.copy(fontWeight = FontWeight.Bold), color = tint)
                    model.staleDateText?.let {
                        Text(StudioText.t("Last reading %@", it), style = NoopType.footnote.copy(fontWeight = FontWeight.SemiBold),
                             color = Palette.statusWarningForeground)
                    }
                    Text(model.explanation, style = NoopType.subhead, color = Palette.textSecondary)
                }
            }
            ForgeStressBands(model.score)
            val recent = model.fullTrend.takeLast(14).map { it.value }
            if (recent.size > 1) ForgeStressRecent(recent)
        }
    }
}

/** The three bands as one segmented bar with today's marker on it. */
@Composable
private fun ForgeStressBands(score: Double) {
    val label = StudioText.t("Stress %@ of 3", forgeLevel(score))
    Column(Modifier.clearAndSetSemantics { contentDescription = label }, verticalArrangement = Arrangement.spacedBy(6.dp)) {
        BoxWithConstraints(Modifier.fillMaxWidth().height(22.dp), contentAlignment = Alignment.CenterStart) {
            val w = maxWidth
            Row(Modifier.fillMaxWidth().height(10.dp), horizontalArrangement = Arrangement.spacedBy(3.dp)) {
                listOf(StressRamp.CALM, StressRamp.STEADY, StressRamp.TENSE).forEach { c ->
                    Box(Modifier.weight(1f).fillMaxHeight().background(c.copy(alpha = 0.85f), CircleShape))
                }
            }
            val x = (w * (score.coerceIn(0.0, 3.0) / 3).toFloat() - 11.dp).coerceIn(0.dp, w - 22.dp)
            Box(Modifier.offset(x = x).size(22.dp).shadow(6.dp, CircleShape, ambientColor = StressRamp.color(score),
                    spotColor = StressRamp.color(score))
                .background(Palette.surfaceRaised, CircleShape).padding(3.dp).background(Palette.textPrimary, CircleShape))
        }
        Row(Modifier.fillMaxWidth()) {
            Text(StudioText.t("calm"), style = NoopType.caption, color = Palette.textSecondary, modifier = Modifier.weight(1f))
            Text(StudioText.t("some"), style = NoopType.caption, color = Palette.textSecondary, modifier = Modifier.weight(1f),
                 textAlign = TextAlign.Center)
            Text(StudioText.t("high"), style = NoopType.caption, color = Palette.textSecondary, modifier = Modifier.weight(1f),
                 textAlign = TextAlign.End)
        }
    }
}

/** The last two weeks as bars on the same three bands, today brightest. */
@Composable
private fun ForgeStressRecent(values: List<Double>) {
    val caption = StudioText.t("The last %lld days", values.size)
    val spoken = values.joinToString(", ") { forgeLevel(it) }
    Column(Modifier.clearAndSetSemantics { contentDescription = caption; stateDescription = spoken },
           verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(Modifier.fillMaxWidth().height(54.dp), verticalAlignment = Alignment.Bottom,
            horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            values.forEachIndexed { i, v ->
                Box(Modifier.weight(1f).height(maxOf(4f, 54f * (v.coerceIn(0.0, 3.0) / 3).toFloat()).dp)
                    .background(StressRamp.color(v).copy(alpha = if (i == values.lastIndex) 1f else 0.55f), RoundedCornerShape(3.dp)))
            }
        }
        Text(caption, style = NoopType.footnote, color = Palette.textSecondary)
    }
}

/** Resting heart rate, HRV and calm time as one list against the 30 days (iOS `forgeMarkers`). */
@Composable
private fun ForgeStressMarkers(model: StressModel) {
    NoopCard(padding = 0.dp) {
        Column {
            ForgeMarkerRow(StudioText.t("Resting heart rate"), model.staleDateText ?: StudioText.t("this morning"),
                           model.rhrToday?.toString() ?: "—", "bpm", forgeDeltaChip(model.rhrDelta, higherIsStress = true))
            HorizontalDivider(color = Palette.hairline, modifier = Modifier.padding(start = 16.dp))
            ForgeMarkerRow(StudioText.t("HRV"), model.staleDateText ?: StudioText.t("last night"),
                           model.hrvToday?.roundToInt()?.toString() ?: "—", "ms", forgeDeltaChip(model.hrvDelta, higherIsStress = false))
            HorizontalDivider(color = Palette.hairline, modifier = Modifier.padding(start = 16.dp))
            ForgeMarkerRow(StudioText.t("Calm time"), model.calmTimeCaption, model.calmTimeValue, null, null)
        }
    }
}

/** No chip without a delta, "usual" inside half a unit, otherwise the change tinted by whether it points to stress. */
private fun forgeDeltaChip(delta: Double?, higherIsStress: Boolean): Pair<String, Color>? {
    delta ?: return null
    if (abs(delta) < 0.5) return StudioText.t("usual") to Palette.textTertiary
    val up = delta > 0
    return StudioText.t("%@%lld vs usual", if (up) "+" else "−", abs(delta).roundToInt()) to
        (if (up == higherIsStress) Palette.statusWarningForeground else Palette.statusPositive)
}

@Composable
private fun ForgeMarkerRow(title: String, detail: String?, value: String, unit: String?, chip: Pair<String, Color>?) {
    Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}.padding(horizontal = 16.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
            Text(title, style = NoopType.body.copy(fontWeight = FontWeight.SemiBold), color = Palette.textPrimary)
            detail?.let { Text(it, style = NoopType.footnote, color = Palette.textSecondary) }
        }
        Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Row(verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(value, style = NoopType.number(20f, weight = FontWeight.Bold), color = Palette.textPrimary)
                unit?.let { Text(it, style = NoopType.caption, color = Palette.textSecondary) }
            }
            chip?.let { (text, color) ->
                Text(text, style = NoopType.caption.copy(fontWeight = FontWeight.SemiBold), color = color, maxLines = 1,
                     modifier = Modifier.background(color.copy(alpha = 0.14f), CircleShape).padding(horizontal = 8.dp, vertical = 2.dp))
            }
        }
    }
}

// MARK: - Liquid hero tokens (the liquid restyle)
//
// The hero card the stress vessel floats on, ported from the iOS liquid heroCard. `LIQUID_HERO_FILL` is a
// translucent near-black (mock rgba(13,14,20,.80)) so it floats over the day-of-sky; the vessel + white
// count-up number read crisp on it. Radius 26 + a white@0.11 hairline give the frosted-glass edge. Same
// numbers as the Today pilot's hero card.
private val LIQUID_HERO_RADIUS = 26.dp

// MARK: - 1 · Hero — the liquid stress VESSEL (the flat PipBar is gone)
//
// The liquid restyle: the headline 0–3 read is now a band-tinted [LiquidVessel] filling to score/3, with
// the count-up value rolled up over it in white (the same HeroScoreVessel idiom as the liquid Today). The
// band word + StatePill + the one plain-English line ride beside / under it. The score, band, tints
// (StressRamp: calm blue → steady green → tense amber) and the explanation are UNCHANGED — only the
// presentation moved from the flat PipBar to the sloshing vessel. The card wrapper is the liquid frosted
// translucent-black hero surface so the vessel + white number stay crisp over the day-of-sky.

@Composable
private fun StressHeroCard(model: StressModel, modifier: Modifier = Modifier) {
    val bandColor = StressRamp.color(model.score)
    // The vessel fills on the SAME 0–3 scale the score uses (score / 3 → 0..1), tinted by the live band.
    val fraction = (model.score / 3.0).coerceIn(0.0, 1.0)
    Box(
        modifier = modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(LIQUID_HERO_RADIUS))
            .background(Palette.heroFill.copy(alpha = Palette.heroFill.alpha * CardAppearance.opacity))
            .border(1.dp, Palette.heroBorder.copy(alpha = Palette.heroBorder.alpha * CardAppearance.opacity), RoundedCornerShape(LIQUID_HERO_RADIUS))
            .padding(Metrics.cardPadding),
    ) {
        Column(
            modifier = Modifier.fillMaxWidth(),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Overline(StudioText.t("Stress monitor"), modifier = Modifier.weight(1f))
                StatePill(model.band.title, tone = model.band.tone, showsDot = true)
            }

            // The liquid vessel + the count-up value rolled over it, with "of 3" + the band word beside.
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(18.dp),
            ) {
                // The band-tinted vessel with a WHITE count-up number over it — the HeroScoreVessel idiom.
                // `animated` only once a real score is loaded (model != null here, so always a real value).
                Box(
                    modifier = Modifier
                        .size(112.dp)
                        .semantics {
                            contentDescription = uiString(
                                R.string.stress_score_accessibility,
                                String.format(Locale.getDefault(), "%.1f", model.score),
                                model.band.title,
                            )
                        },
                    contentAlignment = Alignment.Center,
                ) {
                    LiquidVessel(
                        value = fraction,
                        tint = bandColor,
                        animated = true,
                        modifier = Modifier.size(112.dp),
                    )
                    // Count-up value over the vessel — white, tabular, a soft shadow for legibility, and
                    // hit-transparent so the tap reaches the vessel (splash). Mirrors HeroScoreVessel.
                    CountUpText(
                        value = model.score,
                        format = { String.format(Locale.getDefault(), "%.1f", it) },
                        style = NoopType.number(30f, weight = FontWeight.Bold)
                            .copy(shadow = Shadow(color = Color.Black.copy(alpha = 0.5f), offset = Offset(0f, 1f), blurRadius = 6f)),
                        color = Color.White,
                        modifier = Modifier.clearAndSetSemantics {},
                    )
                }

                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Row(verticalAlignment = Alignment.Bottom) {
                        Text(
                            model.band.title,
                            style = NoopType.display(30f),
                            color = bandColor,
                        )
                        Text(
                            uiString(R.string.l10n_stress_screen_of_3_46203495),
                            style = NoopType.number(14f, FontWeight.Medium),
                            color = Palette.textTertiary,
                            modifier = Modifier.padding(start = 6.dp, bottom = 5.dp),
                        )
                    }
                    Text(
                        uiString(R.string.l10n_stress_screen_on_the_0_3_autonomic_load_8a0d5107),
                        style = NoopType.footnote,
                        color = Palette.textTertiary,
                    )
                }
            }

            // An older reading names its date, so it never reads as today's (photo round 2026-12-08, iOS `staleDateText`).
            model.staleDateText?.let {
                Text(stringResource(R.string.stress_last_reading, it),
                     style = NoopType.footnote.copy(fontWeight = FontWeight.SemiBold), color = Palette.statusWarningForeground)
            }
            // One plain-English line, full width under the vessel row.
            Text(
                model.explanation,
                style = NoopType.subhead,
                color = Palette.textSecondary,
            )
        }
    }
}

// MARK: - 1b · Advanced HRV readouts (additive, on-demand)
//
// Two extra, clearly-labelled lenses on the SAME day's R-R the timeline already reads, surfaced in
// their own card so they are visibly separate from the 0..3 monitor. Each tile is shown only when
// its engine produced a value (the engines self-gate on clean-beat count / record span), and the
// whole card is gated by [hasAdvancedReadouts]. Nothing here feeds the score. Faithful twin of iOS.

/**
 * True when at least one advanced readout is presentable (an SI value, or an LF/HF ratio, or at
 * least the HF power). Drives whether the advanced card is shown at all.
 */
private fun hasAdvancedReadouts(
    stressIndex: StressIndex.Components?,
    freqHrv: HrvFreqDomain.Bands?,
): Boolean {
    if (stressIndex != null) return true
    if (freqHrv != null && (freqHrv.lfhf != null || freqHrv.hf > 0)) return true
    return false
}

@Composable
private fun StressAdvancedCard(
    stressIndex: StressIndex.Components?,
    freqHrv: HrvFreqDomain.Bands?,
    modifier: Modifier = Modifier,
) {
    NoopCard(tint = Palette.stressColor, modifier = modifier) {
        Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Overline(uiString(R.string.l10n_stress_screen_advanced_hrv), modifier = Modifier.weight(1f))
                Text(
                    uiString(R.string.l10n_stress_screen_on_demand_today_s_r_r_17d716e1),
                    style = NoopType.footnote,
                    color = Palette.textTertiary,
                )
            }

            // The advanced tiles, two-up, mirroring the Today markers grid layout.
            val tiles = ArrayList<@Composable (Modifier) -> Unit>()
            // Baevsky Stress Index, a whole number; higher means a more rigid, stressed rhythm.
            if (stressIndex != null) {
                tiles.add { m ->
                    StatTile(
                        modifier = m,
                        label = uiString(R.string.l10n_stress_screen_baevsky_stress_index_296cf7c0),
                        value = "${stressIndex.si.roundToInt()}",
                        caption = uiString(R.string.stress_caption_rhythm_tension),
                        accent = StressRamp.TENSE,
                    )
                }
            }
            // Frequency-domain HRV: prefer the LF/HF ratio; if the span was too short for LF
            // (lfhf null) fall back to the HF (rest) band power so the lens still reads.
            if (freqHrv != null) {
                val ratio = freqHrv.lfhf
                if (ratio != null) {
                    tiles.add { m ->
                        StatTile(
                            modifier = m,
                            label = uiString(R.string.l10n_stress_screen_autonomic_balance_lf_hf_776cb6f7),
                            value = StressTrace.formatRatio(ratio),
                            caption = uiString(R.string.stress_caption_alert_or_rest),
                            accent = StressRamp.STEADY,
                        )
                    }
                } else if (freqHrv.hf > 0) {
                    tiles.add { m ->
                        StatTile(
                            modifier = m,
                            label = uiString(R.string.l10n_stress_screen_hf_power_3a9fd8c9),
                            value = "${freqHrv.hf.roundToInt()}",
                            caption = uiString(R.string.stress_caption_rest_signal),
                            accent = StressRamp.STEADY,
                        )
                    }
                }
            }

            Column(verticalArrangement = Arrangement.spacedBy(Metrics.gap)) {
                tiles.chunked(2).forEach { rowTiles ->
                    Row(horizontalArrangement = Arrangement.spacedBy(Metrics.gap)) {
                        rowTiles.forEach { tile -> tile(Modifier.weight(1f)) }
                        if (rowTiles.size == 1) Spacer(Modifier.weight(1f))
                    }
                }
            }

            Text(
                uiString(R.string.l10n_stress_screen_these_are_extra_on_demand_hrv_9303f1de),
                style = NoopType.footnote,
                color = Palette.textTertiary,
            )
        }
    }
}

// MARK: - 3 · Daytime timeline (intraday, same 0–3 proxy)

/**
 * How far behind the clock the newest scored hour has to be before the timeline says so (#2144).
 *
 * An hour is scored once its bucket holds [DaytimeStress.minHourHrSamples] heart-rate samples, and
 * that is the ONLY test: there is no completeness rule, so the hour in progress scores as soon as it
 * has banked enough, which on a strap streaming at roughly 1 Hz is a few minutes in. What actually
 * decides how far back the curve ends is therefore sample DENSITY, not the clock, and a strap that
 * banks history in chunks rather than streaming leaves recent hours under the bar for a while.
 *
 * So a healthy curve can end anywhere from minutes to an hour or two back depending on how the day's
 * data arrived, and a threshold here has to clear all of that to avoid crying wolf. Two and a half
 * hours is past what any of it explains, which is about where a reader starts wondering whether
 * syncing has died rather than reading the chart.
 */
private const val staleTimelineSeconds: Long = 150L * 60L

@Composable
private fun StressDaytimeSection(
    day: DaytimeStress.Result,
    usesPersonalBaseline: Boolean,
    onBreathe: () -> Unit,
    modifier: Modifier = Modifier,
) {
    Column(modifier = modifier, verticalArrangement = Arrangement.spacedBy(Metrics.gap)) {
        SectionHeader(stringResource(R.string.forge_st_timeline), overline = stringResource(R.string.forge_st_intraday), trailing = timelineTrailing(day))

        NoopCard(tint = Palette.stressColor) {
            Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Overline(uiString(R.string.hosted_card_stress_title), modifier = Modifier.weight(1f))
                    // The peak of what is DRAWN, not of the whole hours (#2144). A sliding window can
                    // exceed both hourly neighbours when the busy stretch straddles a boundary, so
                    // reading `day.peak` here would caption the line with a number below its visible
                    // maximum. Everything that COUNTS hours still reads `hours`; a maximum is not a
                    // count, and this one has to describe the picture it sits above.
                    val peak = day.timeline.mapNotNull { slot -> slot.level?.let { slot to it } }.maxByOrNull { it.second }?.first
                    val peakLevel = peak?.level
                    if (peak != null && peakLevel != null) {
                        Text(
                            uiString(
                                R.string.stress_peak_summary,
                                String.format(Locale.getDefault(), "%.1f", peakLevel),
                                hourLabel(peak.hour),
                            ),
                            style = NoopType.captionNumber,
                            color = StressRamp.color(peakLevel),
                        )
                    }
                }

                // Autonomic-load LINE for the day, drawn in the same blue→green→amber WHOOP
                // ramp as the hero PipBar (README screen 9 "day autonomic-load line").
                // The SLIDING series, not the bare hours (#2144). Everything that COUNTS hours keeps
                // reading `hours`: the totals bar's shares still have to sum to the day, and the
                // trailing "Nh" is a count of scored hours, not of drawn points. Only the line and its
                // ruler follow the finer read.
                DaytimeStressLine(day.timeline)

                // Hour ruler under the line (first / midday / last covered hour).
                // start padding matches stressYAxisWidth so labels align with the chart area.
                val lo = day.timeline.firstOrNull()?.hour
                val hi = day.timeline.lastOrNull()?.hour
                if (lo != null && hi != null) {
                    Row(modifier = Modifier.fillMaxWidth().padding(start = stressYAxisWidth)) {
                        Text(hourLabel(lo), style = NoopType.footnote, color = Palette.textTertiary)
                        Spacer(Modifier.weight(1f))
                        Text(hourLabel((lo + hi) / 2), style = NoopType.footnote, color = Palette.textTertiary)
                        Spacer(Modifier.weight(1f))
                        Text(hourLabel(hi), style = NoopType.footnote, color = Palette.textTertiary)
                    }
                }

                Text(
                    uiString(
                        if (usesPersonalBaseline) {
                            R.string.stress_timeline_caption_personal
                        } else {
                            R.string.stress_timeline_caption_day
                        }
                    ),
                    style = NoopType.footnote,
                    color = Palette.textTertiary,
                )
                if (day.activityMaskedHours > 0) {
                    Text(
                        pluralStringResource(
                            R.plurals.stress_hours_excluded_moving,
                            day.activityMaskedHours,
                            day.activityMaskedHours,
                        ),
                        style = NoopType.footnote,
                        color = Palette.textTertiary,
                    )
                }
                // Where the curve actually stops, said plainly, and only when it is far enough behind
                // the clock to look broken (#2144). The caption above gives the rule; a reader looking
                // at a line that ends at 2pm on an axis running to 4pm wants to know that THIS hour is
                // the reason, not a sync that has died. Quiet on an ordinary day, when the newest
                // scored hour is simply the one that has just finished.
                // The last point actually DRAWN, which is a timeline point now rather than an hour.
                val lastScored = day.timeline.lastOrNull { it.level != null }?.startTs
                if (lastScored != null &&
                    System.currentTimeMillis() / 1000L - lastScored >= staleTimelineSeconds
                ) {
                    Text(
                        uiString(
                            R.string.l10n_stress_screen_scored_through_1_s_later_hours_fbb7d6c7,
                            pointTimeLabel(lastScored),
                        ),
                        style = NoopType.footnote,
                        color = Palette.textTertiary,
                    )
                }
            }
        }

        // Totals bar — how the scored hours split across Calm (blue) / Moderate (green) /
        // High (amber), mirroring the README screen-9 split.
        StressTotalsBar(day)

        // Sustained-high suggestion — only when the recent run stays in the HIGH band.
        if (day.sustainedHigh) SustainedBreatheCard(day, onBreathe)
    }
}

// MARK: - Today host: the intraday curve as a compact card (#2040 follow-up)

/**
 * The stress curve as a card for the Today screen, mirroring the home-screen widget.
 *
 * READ-ONLY on purpose. The Stress tab's own timeline is the interactive one, with scrubbing, a
 * crosshair and per-hour tooltips; hosting that here would put two live charts on two screens fighting
 * over the same gestures. This is the same rule the Sleep tab's hosted "Stages" card follows, where the
 * Today host mirrors only the display.
 *
 * Geometry comes from [StressTrace], the same pure helper the widget draws through, so the card and the
 * widget cannot disagree about where an hour sits, where the line breaks or which hours are high. Only
 * the drawing differs, because Glance has to render to a Bitmap and Compose does not.
 */
@Composable
internal fun StressTodayCard(
    points: List<StressPoint>,
    activityMaskedHours: Int,
    modifier: Modifier = Modifier,
) {
    val stats = remember(points) { StressTrace.stats(points) }
    val ticks = remember(points) { StressTrace.timeTicks(points) }
    val textTertiary = Palette.textTertiary
    // #2106: the movement marks read as data, not chrome, so they take the same tone the WIDGET
    // already uses for them rather than the tertiary one the axis labels use.
    val markTone = Palette.textSecondary
    val calm = StressRamp.CALM
    val steady = StressRamp.STEADY
    val tense = StressRamp.TENSE

    NoopCard(tint = Palette.stressColor, modifier = modifier) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                // The SAME title the Customise list offers, so what you added and what appears are
                // recognisably one thing. "Stress" alone collided with the pinned Your Cards tile,
                // which shows a number rather than this curve.
                Overline(uiString(R.string.hosted_card_stress_title), modifier = Modifier.weight(1f))
                if (stats != null) {
                    Text(
                        uiString(R.string.trends_complete_04771532, StressTrace.formatLevel(stats.peak.level ?: 0.0), pointTimeLabel(stats.peak.ts)),
                        style = NoopType.footnote,
                        color = Palette.textSecondary,
                    )
                }
            }

            if (stats == null) {
                // Two states, two answers, which is the distinction the WIDGET already draws and this card
                // did not. Outside the 06:00-22:00 scored window nothing is coming until morning, and at
                // 1am the local day has just rolled over with no waking hour in it at all: saying
                // "Calibrating" there claims the app is working on something it will not touch for hours.
                // Inside the window it is the honest word, the day simply not having produced a scorable
                // hour yet. Both strings already exist and are translated, so this borrows rather than
                // adds. Honest blank either way, never a flat line at zero.
                val outsideScoredWindow =
                    !DaytimeStress.isWakingHourOfDay(java.time.LocalTime.now().hour)
                Text(
                    uiString(
                        if (outsideScoredWindow) {
                            R.string.l10n_stress_glance_widget_resumes_in_the_morning_a640b49f
                        } else {
                            R.string.l10n_today_screen_calibrating_37c2c9bd
                        }
                    ),
                    style = NoopType.footnote,
                    color = textTertiary,
                )
            } else {
                Row(modifier = Modifier.fillMaxWidth()) {
                    // The FIXED 0-3 scale down the left, as the screen and the widget both draw it. An
                    // axis that moved with the day would make two days impossible to compare.
                    Column(
                        // Marked decorative: read aloud, "3 2 1 0" is four bare numbers with nothing to
                        // say what they measure. The peak and average beside the chart carry the reading,
                        // and the axis is only meaningful to someone who can see what it annotates.
                        // Glance could not do this for the widget; Compose can.
                        modifier = Modifier
                            .height(Metrics.chartHeight)
                            .clearAndSetSemantics { },
                        horizontalAlignment = Alignment.End,
                        verticalArrangement = Arrangement.SpaceBetween,
                    ) {
                        StressTrace.levelTicks().forEach {
                            Text(it.toString(), style = NoopType.footnote, color = textTertiary)
                        }
                    }
                    Spacer(Modifier.width(6.dp))
                    // The chart and its hour labels share ONE column, so the labels line up with the
                    // ink they name. As siblings of the whole row they started at the card's edge
                    // instead, shifted left of the chart by the width of the level scale (#2106).
                    // The 10.dp is the gap the labels had as a direct child of the card's column,
                    // carried over so moving them only changes WHERE they start, not how they sit.
                    Column(
                        modifier = Modifier.weight(1f),
                        verticalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        Canvas(
                            modifier = Modifier
                                .fillMaxWidth()
                                .height(Metrics.chartHeight),
                        ) {
                            val w = size.width
                            val h = size.height
                            if (w <= 0f || h <= 0f) return@Canvas
                            val strokeW = 2.dp.toPx()
                            // Reserve the bottom strip for the movement marks, and build the geometry AT the
                            // reduced height rather than scaling it afterwards. A calm hour sits at the very
                            // bottom of a fixed domain, so without the strip its line and the marks share a
                            // row and read as one thing. (The widget carves the same band out of its bitmap;
                            // computing against `chartH` here is the same idea without the second mapping
                            // that had to be got right there.)
                            val hasMarks = points.any { it.moving }
                            val markBand = if (hasMarks) (strokeW * 2.5f).coerceAtMost(h / 6f) else 0f
                            val chartH = (h - markBand).coerceAtLeast(1f)
                            // Amber at the top through green to blue at the bottom: because the domain is
                            // fixed, vertical position IS the level, so one shader colours every run by the
                            // score it actually carries.
                            val gradient = Brush.verticalGradient(listOf(tense, steady, calm),
                                                                  startY = 0f, endY = chartH)

                            StressTrace.segments(points, w, chartH).forEach { run ->
                                if (run.isEmpty()) return@forEach
                                if (run.size == 1) {
                                    // Brushed, not a flat colour: the dot has to carry the level the same way
                                    // the line does, or a lone HIGH hour would draw the calm-day green.
                                    drawCircle(brush = gradient, radius = strokeW,
                                               center = Offset(run[0].x.coerceAtLeast(strokeW), run[0].y))
                                    return@forEach
                                }
                                val line = Path().apply {
                                    moveTo(run[0].x, run[0].y)
                                    run.drop(1).forEach { lineTo(it.x, it.y) }
                                }
                                // Closed PER RUN, so the fill cannot spread under an hour that was never
                                // scored and undo the gap the broken line exists to draw.
                                val fill = Path().apply {
                                    addPath(line)
                                    lineTo(run.last().x, chartH)
                                    lineTo(run[0].x, chartH)
                                    close()
                                }
                                drawPath(fill, brush = gradient, alpha = StrandAlpha.chartFillSoft)
                                drawPath(line, brush = gradient,
                                         style = Stroke(width = strokeW, cap = StrokeCap.Round,
                                                        join = StrokeJoin.Round))
                            }
                            // Hours in the HIGH band, dotted above the line exactly as the screen marks them.
                            StressTrace.highPoints(points, w, chartH).forEach {
                                drawCircle(color = tense, radius = strokeW,
                                           center = Offset(it.x, (it.y - strokeW * 2f).coerceAtLeast(strokeW)))
                            }
                            // The stretches the motion gate masked: exertion raises heart rate on its own, so
                            // the hour is marked rather than scored.
                            // #2106: one bar per CONTIGUOUS masked stretch, not a dot per hour, and in a
                            // colour that is not the one the axis labels use. Reported as "many gaps" by a
                            // wearer who read the old evenly spaced tertiary dots as tick marks and asked
                            // whether he needed to enable continuous HRV to fill them. A scale does not
                            // start and stop with the data, so a bar sitting under the stretch it explains
                            // cannot be read as one. The span already covers the masked hours edge to edge,
                            // so the floor below is only for a degenerate series with no width to spread
                            // across, not the ordinary lone-hour case. It is the WIDGET's floor, and wider
                            // than the dot this replaced, so even that case is no less visible than before.
                            val markY = h - markBand / 2f
                            val markH = (markBand * 0.5f).coerceAtLeast(1f)
                            val minMarkW = strokeW * 3f
                            StressTrace.movingSpans(points, w).forEach { span ->
                                val x1 = maxOf(span.endInclusive, minOf(span.start + minMarkW, w))
                                val x0 = minOf(span.start, maxOf(x1 - minMarkW, 0f))
                                drawRoundRect(
                                    color = markTone,
                                    topLeft = Offset(x0, markY - markH / 2f),
                                    size = Size(x1 - x0, markH),
                                    cornerRadius = CornerRadius(markH / 2f, markH / 2f),
                                )
                            }
                        }
                        // Evenly spread, which is only honest because the ticks now span the same series
                        // the chart does. While they named the last SCORED hour, the right-hand label sat
                        // at the right-hand edge and claimed the day ended there (#2106).
                        if (ticks.size >= 2) {
                            Row(modifier = Modifier.fillMaxWidth()) {
                                ticks.forEachIndexed { i, ts ->
                                    Text(pointTimeLabel(ts), style = NoopType.footnote, color = textTertiary)
                                    if (i < ticks.size - 1) Spacer(Modifier.weight(1f))
                                }
                            }
                        }
                    }
                }

                Text(
                    uiString(R.string.l10n_stress_screen_avg_complete_9c906427, StressTrace.formatLevel(stats.mean)),
                    style = NoopType.footnote,
                    color = textTertiary,
                )
                if (activityMaskedHours > 0) {
                    Text(
                        pluralStringResource(
                            R.plurals.stress_hours_excluded_moving,
                            activityMaskedHours,
                            activityMaskedHours,
                        ),
                        style = NoopType.footnote,
                        color = textTertiary,
                    )
                }
            }
        }
    }
}

/**
 * A point's clock time, in the device's own short format.
 *
 * NOT [hourLabel]: that renders an hour-of-day and nothing finer, which was correct while every point
 * sat on the hour. The timeline now reads its window every half hour, so a peak at 09:30 would have
 * been labelled "9 am" and an axis tick at 06:30 "6 am" — wrong by up to half an hour, and silently,
 * since the number beside it would still be the right one. The widget formats the timestamp for the
 * same reason.
 */
private fun pointTimeLabel(ts: Long): String =
    java.text.DateFormat.getTimeInstance(java.text.DateFormat.SHORT)
        .format(java.util.Date(ts * 1_000L))

// MARK: - Daytime autonomic-load line (gradient, same scale as the gauge)
//
// Interactive Canvas line over the scored waking hours. Tap or drag to scrub across hours
// and see the stress level at a specific time in a tooltip pill. The Y-axis shows the 0–3
// scale with hairline grid lines. Unscored hours break the line (honest gap, no interpolation).

// Width reserved for the Y-axis labels. Matches the start padding on the X-axis ruler row.
private val stressYAxisWidth = 32.dp

@Composable
internal fun DaytimeStressLine(hours: List<DaytimeStress.HourPoint>) {
    val levels = remember(hours) { hours.map { it.level } }
    if (levels.size < 2) return

    var scrubFrac by remember { mutableStateOf<Float?>(null) }

    // Capture Compose colors at composition time — DrawScope lambdas run on the render thread.
    val hairline = Palette.hairline
    val textTertiary = Palette.textTertiary
    val textPrimary = Palette.textPrimary
    val stressColor = Palette.stressColor
    val yAxisPx = with(LocalDensity.current) { stressYAxisWidth.toPx() }

    // PERF (#scroll-jank — drawing-bound): this chart is scrubbable, so a finger drag re-records the
    // whole Canvas at ~60fps. Previously every frame rebuilt the gradient line + fill Paths and the
    // axis Paint from scratch, even though only the crosshair moves. Split the chart into two layers:
    //   • a STATIC base — the axis grid/labels and the gradient line+fill — drawn via `drawWithCache`,
    //     which rebuilds the Paths + label Paint ONLY when `levels`/size change (NOT per scrub frame);
    //   • a thin DYNAMIC overlay Canvas — just the crosshair, dot and tooltip — that reads `scrubFrac`.
    // The geometry (yAxisPx, 8dp top/bot pad, yFor, stepX) is byte-identical to the old single Canvas,
    // and the two layers share the same Box bounds, so the rendered pixels are unchanged. Hoisted Paints.
    val labelPaint = remember(textTertiary) {
        android.graphics.Paint().apply {
            isAntiAlias = true
            textSize = 22f
            textAlign = android.graphics.Paint.Align.RIGHT
            color = textTertiary.toArgb()
        }
    }
    val tooltipPaint = remember(textPrimary) {
        android.graphics.Paint().apply {
            isAntiAlias = true
            textSize = 26f
            color = textPrimary.toArgb()
            typeface = android.graphics.Typeface.DEFAULT_BOLD
            textAlign = android.graphics.Paint.Align.CENTER
        }
    }

    fun DrawScope.yFor(level: Double, topPad: Float, usable: Float): Float =
        topPad + (1f - (level / 3.0).coerceIn(0.0, 1.0).toFloat()) * usable

    Box(
        modifier = Modifier
            .fillMaxWidth()
            .height(100.dp)
            .clip(RoundedCornerShape(Metrics.cornerSm))
            .semantics { contentDescription = daytimeLineDescription(hours) }
            .pointerInput(hours) {
                // Single gesture handler: first touch shows the crosshair; dragging scrubs
                // across hours; lifting the finger clears it.
                awaitEachGesture {
                    val down = awaitFirstDown(requireUnconsumed = false)
                    val chartW = (size.width - yAxisPx).coerceAtLeast(1f)
                    scrubFrac = ((down.position.x - yAxisPx) / chartW).coerceIn(0f, 1f)
                    var ptr = down
                    while (ptr.pressed) {
                        val event = awaitPointerEvent()
                        ptr = event.changes.firstOrNull() ?: break
                        if (ptr.pressed) {
                            ptr.consume()
                            scrubFrac = ((ptr.position.x - yAxisPx) / chartW).coerceIn(0f, 1f)
                        }
                    }
                    scrubFrac = null
                }
            },
    ) {
        // STATIC base layer — axis + gradient line/fill. `drawWithCache` rebuilds the cached Paths only
        // when the chart's size or `levels` change (the cache block reads neither `scrubFrac`), so a
        // scrub drag never re-walks the run-builder or re-allocates Paths. Same draw order as before.
        Box(
            modifier = Modifier
                .matchParentSize()
                .drawWithCache {
                    val w = size.width
                    val h = size.height
                    val topPad = 8.dp.toPx()
                    val botPad = 8.dp.toPx()
                    val usable = (h - topPad - botPad).coerceAtLeast(1f)

                    // The ramp runs DOWN the chart, not across the day (#2431).
                    //
                    // This was `Brush.horizontalGradient`, the same blue/green/amber ramp the hero
                    // PipBar and the totals bar use. Those are horizontal BARS, where length carries the
                    // value, so a ramp along x is right for them. Here the value is on y, so along x it
                    // coloured by time of day instead: a calm 9pm hour drew amber and a tense 7am one
                    // drew blue. The colour said nothing about the score while looking exactly as though
                    // it did, and it contradicted the 0-1 LOW / 1-2 MEDIUM / 2-3 HIGH legend this screen
                    // prints under the chart. The iOS side moved to a vertical ramp in #2053; this one
                    // never followed.
                    //
                    // `yForC` already maps the 0-3 level onto y, so a vertical ramp over the same band
                    // makes vertical position the level. Amber at the top, blue at the bottom, matching
                    // the gauge higher up this file.
                    //
                    // The bounds are `yForC`'s own, not the whole canvas and not `h - botPad`: the
                    // canvas would sit a pad out from the level it claims at both ends, and `h - botPad`
                    // parts company with `yForC` once `usable` hits its 1px floor on a very short chart.
                    //
                    // The stops are mirrored about the midpoint (`1f - at`), which both flips the ramp
                    // and keeps the fractions. A bare colour list would be spaced EVENLY, tracking
                    // `StressRamp.color` only while the stops sit at 0/0.5/1. That matters because the
                    // lone-hour dot below is coloured by `StressRamp.color(level)` while the line is
                    // coloured by position: mirroring makes the two sample the same ramp at the same
                    // place for any spacing, so reweighting the stops later cannot quietly put the dot
                    // and the line back into disagreement.
                    val levelStops = StressRamp.stops
                        .map { (at, color) -> (1f - at) to color }
                        .reversed()
                        .toTypedArray()
                    val gradient = Brush.verticalGradient(
                        *levelStops,
                        startY = topPad,
                        endY = topPad + usable,
                    )
                    val chartLeft = yAxisPx
                    val chartW = (w - chartLeft).coerceAtLeast(1f)
                    val stepX = if (levels.size > 1) chartW / (levels.size - 1) else chartW
                    fun yForC(level: Double): Float =
                        topPad + (1f - (level / 3.0).coerceIn(0.0, 1.0).toFloat()) * usable

                    // Pre-build the gradient line + fill Paths for each contiguous run (null breaks).
                    data class Run(val fill: Path?, val line: Path?, val dot: Offset?, val dotColor: Color?)
                    val runs = ArrayList<Run>()
                    var i = 0
                    while (i < levels.size) {
                        if (levels[i] == null) { i++; continue }
                        var j = i
                        val pts = ArrayList<Offset>()
                        while (j < levels.size && levels[j] != null) {
                            pts.add(Offset(chartLeft + j * stepX, yForC(levels[j]!!)))
                            j++
                        }
                        if (pts.size >= 2) {
                            val fill = Path().apply {
                                moveTo(pts.first().x, h - botPad)
                                pts.forEach { lineTo(it.x, it.y) }
                                lineTo(pts.last().x, h - botPad)
                                close()
                            }
                            val line = Path().apply {
                                moveTo(pts.first().x, pts.first().y)
                                for (k in 1 until pts.size) lineTo(pts[k].x, pts[k].y)
                            }
                            runs.add(Run(fill, line, null, null))
                        } else if (pts.size == 1) {
                            runs.add(Run(null, null, pts.first(), StressRamp.color(levels[i]!!)))
                        }
                        i = j
                    }
                    val strokeW = 3.dp.toPx()
                    val dotR = 2.5.dp.toPx()

                    onDrawBehind {
                        if (w <= 0f || h <= 0f) return@onDrawBehind
                        // Y-axis: hairline grid lines + scale labels 0 / 1 / 2 / 3.
                        listOf(0.0, 1.0, 2.0, 3.0).forEach { lvl ->
                            val y = yForC(lvl)
                            drawLine(color = hairline, start = Offset(chartLeft, y), end = Offset(w, y), strokeWidth = 1f)
                            drawContext.canvas.nativeCanvas.drawText(lvl.toInt().toString(), chartLeft - 6f, y + 8f, labelPaint)
                        }
                        // Gradient line + fill — contiguous runs (null levels break the line).
                        runs.forEach { r ->
                            if (r.fill != null) drawPath(r.fill, brush = gradient, alpha = StrandAlpha.chartFillSoft + 0.10f)
                            if (r.line != null) drawPath(r.line, brush = gradient, style = Stroke(width = strokeW, cap = StrokeCap.Round, join = StrokeJoin.Round))
                            if (r.dot != null && r.dotColor != null) drawCircle(color = r.dotColor, radius = dotR, center = r.dot)
                        }
                    }
                },
        )

        // DYNAMIC overlay — crosshair + dot + tooltip pill, drawn only while the finger is down. A thin
        // Canvas that re-records on each scrub frame; the heavy static Paths above are untouched.
        Canvas(modifier = Modifier.matchParentSize()) {
            val w = size.width
            val h = size.height
            if (w <= 0f || h <= 0f) return@Canvas
            val frac = scrubFrac ?: return@Canvas

            val topPad = 8.dp.toPx()
            val botPad = 8.dp.toPx()
            val usable = (h - topPad - botPad).coerceAtLeast(1f)
            val chartLeft = yAxisPx
            val chartW = (w - chartLeft).coerceAtLeast(1f)
            val stepX = if (levels.size > 1) chartW / (levels.size - 1) else chartW

            val scrubIdx = (frac * (levels.size - 1)).roundToInt().coerceIn(0, levels.size - 1)
            val scrubX = chartLeft + scrubIdx * stepX
            val pt = hours[scrubIdx]

            // Dashed vertical crosshair at the selected hour.
            drawLine(
                color = textTertiary,
                start = Offset(scrubX, topPad),
                end = Offset(scrubX, h - botPad),
                strokeWidth = 1.5.dp.toPx(),
                pathEffect = PathEffect.dashPathEffect(floatArrayOf(6f, 4f)),
            )

            val lvl = pt.level
            if (lvl != null) {
                val dotY = yFor(lvl, topPad, usable)
                // Ring dot at the scrubbed point.
                drawCircle(color = stressColor, radius = 5.dp.toPx(), center = Offset(scrubX, dotY))
                drawCircle(color = Palette.tipCore, radius = 2.5.dp.toPx(), center = Offset(scrubX, dotY))

                // Tooltip pill: "9 am · 1.4" — avoid String.format; use integer tenths.
                val tenths = (lvl * 10).roundToInt().coerceIn(0, 30)
                val label = uiString(R.string.l10n_stress_screen_hourlabel_pt_hour_tenths_10_tenths_cd4c9c16, hourLabel(pt.hour), tenths / 10, tenths % 10)
                val textW = tooltipPaint.measureText(label)
                val pillPad = 10f
                val pillW = textW + pillPad * 2
                val pillH = 34f
                val pillX = (scrubX - pillW / 2f).coerceIn(chartLeft, w - pillW)
                val pillY = (dotY - pillH - 10.dp.toPx()).coerceAtLeast(topPad)
                drawRoundRect(
                    color = stressColor.copy(alpha = 0.18f),
                    topLeft = Offset(pillX, pillY),
                    size = Size(pillW, pillH),
                    cornerRadius = CornerRadius(pillH / 2),
                )
                drawContext.canvas.nativeCanvas.drawText(label, pillX + pillW / 2f, pillY + pillH * 0.68f, tooltipPaint)
            }
        }
    }
}

private fun daytimeLineDescription(hours: List<DaytimeStress.HourPoint>): String {
    val scored = hours.mapNotNull { p -> p.level?.let { p.hour to it } }
    if (scored.isEmpty()) return StudioText.t("No intraday stress data yet today.")
    val parts = scored.map { "${it.first}:00 ${String.format(Locale.getDefault(), "%.1f", it.second)}" }
    return "Hourly stress today: " + parts.joinToString(", ")
}

// MARK: - Time-in-band — Calm / Moderate / High split of the scored waking hours (liquid tubes)
//
// The liquid restyle of the README screen-9 totals split: instead of one stacked proportional bar, each
// band gets its OWN [LiquidTube] row filled to that band's SHARE of the day's scored hours (a genuine
// single-value 0..1 fraction per row — Calm hours / total, Moderate / total, High / total), tinted by the
// SAME StressRamp band colour (blue → green → amber). `animated = false` so the three tubes pose once and
// cost nothing per frame. The swatch + label sit on the left, the hour count on the right; the shares still
// sum to the day.

@Composable
private fun StressTotalsBar(day: DaytimeStress.Result) {
    val scored = day.scored
    if (scored.isEmpty()) return

    val calm = scored.count { (it.level ?: 0.0) < 1.0 }
    val high = scored.count { (it.level ?: 0.0) >= 2.0 }
    val moderate = scored.size - calm - high
    val total = scored.size.toDouble()

    NoopCard(tint = Palette.stressColor) {
        Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Overline(uiString(R.string.l10n_stress_screen_time_in_band))

            TimeInBandRow(StressTotalsBand.Calm, calm, total)
            TimeInBandRow(StressTotalsBand.Moderate, moderate, total)
            TimeInBandRow(StressTotalsBand.High, high, total)
        }
    }
}

private enum class StressTotalsBand(val title: String, val color: Color) {
    Calm("Calm", StressRamp.CALM),         // blue — low stress
    Moderate("Moderate", StressRamp.STEADY), // green — balanced
    High("High", StressRamp.TENSE),        // amber — high
}

/** One band's share of the scored waking hours as a liquid tube row: a swatch + label on the left, the
 *  band-tinted [LiquidTube] filled to hours/total, and the hour count on the right. Posed (animated=false). */
@Composable
private fun TimeInBandRow(band: StressTotalsBand, hours: Int, total: Double) {
    val frac = if (total > 0) hours / total else 0.0
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .semantics { contentDescription = uiString(R.string.l10n_stress_screen_band_title_hours_hours_f9779fd3, StudioText.t(band.title), hours) },
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Box(
            modifier = Modifier
                .size(Metrics.legendSwatch)
                .clip(CircleShape)
                .background(if (hours > 0) band.color else Palette.surfaceInset),
        )
        Text(
            StudioText.t(band.title),
            style = NoopType.captionNumber,
            color = if (hours > 0) band.color else Palette.textTertiary,
            modifier = Modifier.width(72.dp),
        )
        LiquidTube(
            frac = frac,
            tint = band.color,
            height = Metrics.progressHeight,
            animated = false,
            modifier = Modifier.weight(1f),
        )
        Text(
            uiString(R.string.l10n_stress_screen_hours_h_7610ac7c, hours),
            style = NoopType.captionNumber,
            color = if (hours > 0) Palette.textSecondary else Palette.textTertiary,
            textAlign = TextAlign.End,
            modifier = Modifier.width(32.dp),
        )
    }
}

/** "avg 1.4 · 9h" summary for the timeline header, from the scored hours. */
private fun timelineTrailing(day: DaytimeStress.Result): String {
    val n = day.scored.size
    val mean = day.dayMean ?: return "${n}h"
    return StudioText.t("avg %@", String.format(Locale.getDefault(), "%.1f", mean)) + " · ${n}h"
}

/**
 * A passive, in-app nudge to run a Breathe session after a sustained high-stress run. No
 * notification — just a card with a CTA that opens the existing trainer.
 */
@Composable
private fun SustainedBreatheCard(day: DaytimeStress.Result, onBreathe: () -> Unit) {
    NoopCard(tint = Palette.stressColor) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Overline(uiString(R.string.l10n_stress_screen_sustained_high_stress), modifier = Modifier.weight(1f))
                StatePill("${day.sustainedRun}h elevated", tone = StrandTone.Warning, showsDot = true)
            }
            Text(
                uiString(R.string.l10n_stress_screen_your_last_day_sustainedrun_hours_have_194825dd, day.sustainedRun),
                style = NoopType.subhead,
                color = Palette.textSecondary,
            )
            NoopButton(
                text = uiString(R.string.l10n_stress_screen_start_a_breathe_session_9619e5c0),
                leadingIcon = Icons.Filled.Air,
                kind = NoopButtonKind.Primary,
                fullWidth = true,
                onClick = onBreathe,
            )
        }
    }
}

/** "6 am" / "2 pm" style hour-of-day label. */
private fun hourLabel(hour: Int): String {
    val h = ((hour % 24) + 24) % 24
    val ampm = if (h < 12) "am" else "pm"
    val h12 = if (h % 12 == 0) 12 else h % 12
    return "$h12 $ampm"
}


// MARK: - 2 · Today's tiles (uniform grid)

@Composable
private fun StressTiles(model: StressModel) {
    val tiles = listOf<@Composable (Modifier) -> Unit>(
        { m ->
            // Today's stress value, with its band as the caption.
            StatTile(
                modifier = m,
                label = uiString(R.string.l10n_stress_screen_stress_bad33342),
                value = String.format(Locale.getDefault(), "%.1f", model.score),
                caption = com.noop.core.StudioText.t("of 3 · %@", model.band.title),
                accent = StressRamp.color(model.score),
            )
        },
        { m ->
            // Resting HR — an INCREASE is the stressful direction.
            MarkerTile(
                modifier = m,
                label = uiString(R.string.l10n_stress_screen_resting_hr_26677094),
                value = model.rhrToday?.let { "$it bpm" } ?: "—",
                delta = model.rhrDelta,
                accent = Palette.metricRose,
                higherIsStress = true,
            )
        },
        { m ->
            // HRV — a DECREASE is the stressful direction.
            MarkerTile(
                modifier = m,
                label = "HRV",
                value = model.hrvToday?.let { "${it.roundToInt()} ms" } ?: "—",
                delta = model.hrvDelta,
                accent = Palette.metricPurple,
                higherIsStress = false,
            )
        },
        { m ->
            // Estimated calm time — share of recent days spent in the LOW band.
            StatTile(
                modifier = m,
                label = uiString(R.string.l10n_stress_screen_calm_time_fa546d52),
                value = model.calmTimeValue,
                caption = model.calmTimeCaption,
                accent = StressRamp.CALM,
            )
        },
    )
    Column(verticalArrangement = Arrangement.spacedBy(Metrics.gap)) {
        tiles.chunked(2).forEach { rowTiles ->
            Row(horizontalArrangement = Arrangement.spacedBy(Metrics.gap)) {
                rowTiles.forEach { tile -> tile(Modifier.weight(1f)) }
                if (rowTiles.size == 1) Spacer(Modifier.weight(1f))
            }
        }
    }
}

/**
 * A vs-baseline marker as a fixed-height [StatTile]. The delta is tinted by whether
 * the move is toward stress (warning) or recovery (positive). Mirrors macOS markerTile.
 */
@Composable
private fun MarkerTile(
    label: String,
    value: String,
    delta: Double?,
    accent: Color,
    higherIsStress: Boolean,
    modifier: Modifier = Modifier,
) {
    val deltaText: String?
    val deltaColor: Color
    if (delta == null) {
        // NO CHIP, rather than a claim we cannot make. The delta is null when today has no reading or
        // there is no 30-day baseline to stand it against, and both of those used to render the
        // at-baseline chip: a tile with no reading read "— at baseline", and a first-week tile said a
        // reading sat exactly on a baseline that did not exist yet. StatTile draws no chip for null.
        deltaText = null
        deltaColor = Palette.textTertiary
    } else if (kotlin.math.abs(delta) >= 0.5) {
        val up = delta > 0
        val isStressful = (up == higherIsStress)
        // The magnitude alone, signed. TrendChip reads the sign to pick its ▲/▼, and the section
        // header two lines up already says "vs 30-day baseline", so spelling "vs base" again inside
        // the chip spent width on a word the reader has just been given (#2145).
        deltaText = "${if (up) "+" else "−"}${kotlin.math.abs(delta).roundToInt()}"
        deltaColor = if (isStressful) Palette.statusWarningForeground else Palette.statusPositive
    } else {
        // "at baseline" shortens the same way: the header supplies "baseline", the chip supplies the
        // distance from it, which is none. No glyph, TrendChip showing one only for a signed value.
        // Reached only with a real delta now, so it says "measured, and it is zero" rather than
        // standing in for "nothing to measure".
        deltaText = "±0"
        deltaColor = Palette.textTertiary
    }
    StatTile(
        modifier = modifier,
        label = label,
        value = value,
        accent = accent,
        delta = deltaText,
        deltaColor = deltaColor,
        // NO compactDelta, deliberately (#2145). #492 item 5 added it because the intrinsic-width
        // "vs base" chip ate the row and left the reading as "4…", and an even split then starved
        // BOTH sides on a two-up tile: "53 bpm" and "+7 vs base" each want more than half, so the
        // field saw "53 …" beside "▲ +7 vs …". An even split cannot be the answer, because a weighted
        // child with fill = true is held to exactly its share, so the value stays at half however
        // little the chip needs. The chip is now the sign and at most three digits at 12sp, so it
        // measures under 45dp including its pill padding, and the weighted value takes everything
        // else. The old chip wanted about 90dp of a row that has about 140dp to give, which is what
        // made it starve the reading in the first place.
    )
}

// MARK: - 3 · Trend (range-controlled)

@Composable
private fun StressTrendSection(model: StressModel, modifier: Modifier = Modifier) {
    var range by remember { mutableStateOf(StressRange.Month) }
    val points = remember(model, range) { model.windowedTrend(range) }
    // #1600: derived ONCE per window, not per recomposition. `windowedTrend` now returns points rather
    // than bare values, so the two projections the card needs are mapped here beside the memo they come
    // from — otherwise each recomposition of a scrubbing chart rebuilds both lists.
    val values = remember(points) { points.map { it.value } }
    val dayLabels = remember(points) { points.map { shortDayLabel(it.day) } }

    Column(modifier = modifier, verticalArrangement = Arrangement.spacedBy(Metrics.gap)) {
        SectionHeader(StudioText.t("Stress Trend"), overline = StudioText.t("History"), trailing = range.label)
        if (points.size >= 2) {
            val avg = values.average()
            NoopCard(tint = Palette.stressColor) {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.Top,
                    ) {
                        Column(modifier = Modifier.weight(1f)) {
                            Overline(StudioText.t("Stress · %@", range.label))
                            Text(
                                StudioText.t("Daily 0-3 proxy"),
                                style = NoopType.footnote,
                                color = Palette.textTertiary,
                            )
                        }
                        Text(
                            StudioText.t("avg %@", String.format(Locale.getDefault(), "%.1f", avg)),
                            style = NoopType.captionNumber,
                            color = Palette.textSecondary,
                        )
                    }
                    LineChart(
                        values = values,
                        modifier = Modifier.height(Metrics.chartHeight),
                        color = StressRamp.STEADY,
                        fill = true,
                        selectionEnabled = true,
                        // #1600: the same omission the Vital Signs detail chart had — a dated daily
                        // trend that opted into selection and then had nothing to say but the number.
                        // Both lists map from the one windowed `points`, so they cannot desynchronise.
                        selectionLabels = dayLabels,
                        // #1662: one decimal, matching the Today/Avg/Peak footer below. The default
                        // formatter collapses a value within 0.05 of an integer, so a 2.0 stress day
                        // scrubbed as "2" beside a footer reading "2.0".
                        formatValue = { String.format(Locale.getDefault(), "%.1f", it) },
                    )
                    HorizontalDivider(color = Palette.hairline)
                    Row(modifier = Modifier.fillMaxWidth()) {
                        TrendFooterItem(StudioText.t("Today"), String.format(Locale.getDefault(), "%.1f", model.score))
                        TrendFooterItem(StudioText.t("Average"), String.format(Locale.getDefault(), "%.1f", avg))
                        TrendFooterItem(StudioText.t("Days"), points.size.toString())
                    }
                }
            }
            // The one segmented control — full width, right-aligned.
            Row(modifier = Modifier.fillMaxWidth()) {
                Spacer(Modifier.weight(1f))
                SegmentedPillControl(
                    items = StressRange.entries,
                    selection = range,
                    label = { it.label },
                    onSelect = { range = it },
                )
            }
        } else {
            NoopCard(tint = Palette.stressColor) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(120.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        uiString(R.string.l10n_stress_screen_not_enough_recent_days_to_chart_c072bade),
                        style = NoopType.subhead,
                        color = Palette.textTertiary,
                        textAlign = TextAlign.Center,
                    )
                }
            }
        }
    }
}

@Composable
private fun androidx.compose.foundation.layout.RowScope.TrendFooterItem(label: String, value: String) {
    Column(modifier = Modifier.weight(1f)) {
        Overline(label)
        Text(value, style = NoopType.number(18f), color = Palette.textPrimary)
    }
}

// MARK: - 4 · Methodology (transparency)

@Composable
private fun StressMethodologyCard(model: StressModel, modifier: Modifier = Modifier) {
    NoopCard(tint = Palette.stressColor, modifier = modifier) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Overline(StudioText.t("How this is computed"))
            Text(
                if (model.usingStored) {
                    StudioText.t("Today's value is your recorded daily stress score (0-3).")
                } else {
                    StudioText.t("Stress is derived from two autonomic signals.")
                },
                style = NoopType.body,
                color = Palette.textPrimary,
            )
            Text(
                uiString(R.string.l10n_stress_screen_we_compare_today_s_resting_heart_a9cd0955),
                style = NoopType.subhead,
                color = Palette.textSecondary,
            )
            HorizontalDivider(color = Palette.hairline)
            Row(modifier = Modifier.fillMaxWidth()) {
                BandLegend("0-1", com.noop.core.StudioText.t("LOW"), StressRamp.CALM)
                BandLegend("1-2", com.noop.core.StudioText.t("MEDIUM"), StressRamp.STEADY)
                BandLegend("2-3", com.noop.core.StudioText.t("HIGH"), StressRamp.TENSE)
            }
        }
    }
}

@Composable
private fun androidx.compose.foundation.layout.RowScope.BandLegend(range: String, label: String, color: Color) {
    Row(
        modifier = Modifier.weight(1f),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(7.dp),
    ) {
        Box(
            modifier = Modifier
                .size(8.dp)
                .clip(CircleShape)
                .background(color),
        )
        Column(verticalArrangement = Arrangement.spacedBy(1.dp)) {
            Text(label, style = NoopType.captionNumber, color = Palette.textPrimary)
            Text(range, style = NoopType.footnote, color = Palette.textTertiary)
        }
    }
}

// MARK: - Empty / loading states

/**
 * The intraday timeline while its read is still running (#2535).
 *
 * Deliberately NOT the same as [StressEmpty]: that one says there is no stress history at all, which is a
 * conclusion. This one says the answer is still being computed, which is what a caller waiting on the
 * thirty-day fold actually needs to see.
 *
 * Keeps the header and the tint [StressDaytimeSection] uses, so the section does not appear out of nowhere
 * when the read lands. The height is approximate, not equal: the real card carries a chart and is taller.
 * Twin of the Swift `daytimeLoading`.
 */
@Composable
private fun StressDaytimeLoading(modifier: Modifier = Modifier) {
    Column(modifier = modifier, verticalArrangement = Arrangement.spacedBy(Metrics.gap)) {
        SectionHeader(stringResource(R.string.forge_st_timeline), overline = stringResource(R.string.forge_st_intraday))
        NoopCard(tint = Palette.stressColor) {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(160.dp),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    uiString(R.string.l10n_stress_screen_reading_today_s_heart_rate_7491835a),
                    style = NoopType.subhead,
                    color = Palette.textTertiary,
                    textAlign = TextAlign.Center,
                )
            }
        }
    }
}

@Composable
private fun StressLoading() {
    NoopCard {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(160.dp),
            contentAlignment = Alignment.Center,
        ) {
            Text(
                uiString(R.string.l10n_stress_screen_reading_your_heart_rate_variability_and_c0249246),
                style = NoopType.subhead,
                color = Palette.textTertiary,
                textAlign = TextAlign.Center,
            )
        }
    }
}

@Composable
private fun StressEmpty(watch: Boolean = false) {
    DataPendingNote(
        title = uiString(R.string.l10n_stress_screen_no_stress_history_yet_ec962e3c),
        body = if (watch) uiString(R.string.watch_stress_empty)
               else StudioText.t("No stress history yet. Import your WHOOP export in Data Sources to see it."),
    )
}

/** Under the hour-by-hour view while a watch is the active device: its hours are estimated (iOS `watchHourlyNote`). */
@Composable
private fun WatchHourlyNote(modifier: Modifier = Modifier) {
    Column(modifier = modifier, verticalArrangement = Arrangement.spacedBy(Metrics.gap)) {
        SectionHeader(stringResource(R.string.forge_st_timeline), overline = stringResource(R.string.forge_st_intraday))
        NoopCard(tint = Palette.stressColor) {
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(uiString(R.string.watch_stress_hourly_title), style = NoopType.headline, color = Palette.textPrimary)
                Text(uiString(R.string.watch_stress_hourly_body), style = NoopType.footnote, color = Palette.textSecondary)
            }
        }
    }
}

// MARK: - Stress band

internal enum class StressBand(private val key: String, val tone: StrandTone) {
    Low("Low", StrandTone.Positive),
    Medium("Medium", StrandTone.Warning),
    High("High", StrandTone.Critical);

    /** The band in the iPhone's words ("Hoch" in German). */
    val title: String get() = com.noop.core.StudioText.t(key)

    companion object {
        fun forScore(score: Double): StressBand = when {
            score < 1.0 -> Low
            score < 2.0 -> Medium
            else -> High
        }
    }
}

// MARK: - Stress ramp (the WHOOP Stress sweep: blue → green → amber)
//
// The Stress screen's one ramp, matching the iOS StressRamp exactly. WHOOP has NO gold:
// calm reads as the link blue, a balanced day as positive green, and a high-stress day as
// warning amber. The PipBar tint, the day autonomic-load line, the Calm/Moderate/High totals
// bar and the trend all sample this SAME ramp, so the colour language is identical across the
// screen. Never the gold or red→green recovery ramp.

private object StressRamp {
    // The new design's meaning colours, as iOS's forge `StressRamp`: the Forge accent reads as alarm, so calm takes
    // Charge green, the middle amber and high red.
    val CALM get() = Palette.chargeColor
    val STEADY get() = Palette.metricAmber
    val TENSE get() = Palette.statusCritical

    /** The 3-stop ramp, evenly spaced (blue → green → amber). */
    val stops: List<Pair<Float, Color>> get() = listOf(
        0.00f to CALM,
        0.50f to STEADY,
        1.00f to TENSE,
    )

    /** Sample the ramp at a 0–3 stress score. */
    fun color(score: Double): Color = Palette.sample(stops, (score / 3.0).toFloat())
}

// MARK: - Trend range (the W/M/3M/6M/1Y/ALL window, mirroring ExploreRange)

internal enum class StressRange(private val key: String, val days: Int?) {
    Week("W", 7),
    Month("M", 30),
    Quarter("3M", 90),
    Half("6M", 180),
    Year("1Y", 365),
    All("ALL", null);

    /** The picker label in the iPhone's words ("3 Mon.", "1J", "ALLE" in German). */
    val label: String get() = com.noop.core.StudioText.t(key)
}

// MARK: - Stress model (transparent: stored value OR z-score derivation)

// #753: `internal` (was file-private) so Today's pinned Stress card can build the SAME model the detail
// screen shows and read `model.score`, instead of taking the stress series' last banked row. The pinned card
// and the detail page then derive today's score identically (stored row preferred, else live RHR/HRV
// baseline) and refresh on the same data, so the pinned card never lags the detail page (e.g. a stale "2").
// The constructor stays private; only the companion `build` factory is exposed.
internal class StressModel private constructor(
    val score: Double,            // 0–3 (today)
    val band: StressBand,
    val explanation: String,
    val rhrToday: Int?,
    val hrvToday: Double?,
    val rhrDelta: Double?,        // today − baseline mean (bpm)
    val hrvDelta: Double?,        // today − baseline mean (ms)
    val fullTrend: List<TrendPoint>, // entire daily proxy history, oldest → newest
    val calmTimeValue: String,
    val calmTimeCaption: String,
    val usingStored: Boolean,     // true when today's value came from the stored series
    /** The reading's date when it is not today's (iOS `StressModel.staleDateText`), null for today's. */
    val staleDateText: String? = null,
) {
    data class TrendPoint(val day: String, val value: Double)

    /** The full daily proxy trend, sliced to the selected trailing window (count-based,
     *  matching the day budget). Falls back to ALL when the trailing slice has < 2 points.
     *
     *  #1600: returns the POINTS, not bare values. The chart needs the day beside each value to name
     *  it on the scrub read-out, and deriving the labels from a second call that re-applied this
     *  windowing — including the `size >= 2` fallback — would risk the two lists disagreeing. Charts
     *  drop mismatched selection labels SILENTLY, so that divergence would present as the read-out
     *  simply not working. One list, mapped twice at the call site, cannot desynchronise. */
    fun windowedTrend(range: StressRange): List<TrendPoint> {
        val days = range.days ?: return fullTrend
        val slice = fullTrend.takeLast(days)
        return if (slice.size >= 2) slice else fullTrend
    }

    companion object {
        /**
         * Today's model for [days] (oldest first) and the stored "stress" series, scored by the core (`stress.daily`,
         * `StressMath.daily`) with the recalibration cut, so a day without a stored row reads the one daily formula
         * Apple's screen reads (the z-sum divided by sqrt(2 + 2ρ)). Null when there is no usable signal or no core.
         * Blocking; call off the main thread.
         */
        fun load(context: android.content.Context, days: List<DailyMetric>, stored: Map<String, Double>): StressModel? {
            val prefs = NoopPrefs.of(context)
            return build(CoreStress.daily(days, stored, prefs.getLong(Baselines.hrvBaselineEpochKey, 0L),
                                          prefs.getLong(Baselines.recoveryBaselineEpochKey, 0L)))
        }

        /**
         * The model for the core's reading; the band, the words and the calm share are presentation. [text] resolves
         * the explanation's string resources; tests pass their own, the app the localized copy.
         */
        fun build(daily: CoreStress.Daily?, text: (Int) -> String = { uiString(it) }): StressModel? {
            daily ?: return null
            val band = StressBand.forScore(daily.score)
            val pts = daily.trend.map { (day, value) -> TrendPoint(day, value) }

            // "Calm time": share of the last 30 charted days that sat in the LOW band.
            val recent = pts.takeLast(30)
            val calmValue: String
            val calmCaption: String
            if (recent.isEmpty()) {
                calmValue = "—"
                calmCaption = com.noop.core.StudioText.t("needs history")
            } else {
                val calm = recent.count { it.value < 1.0 }
                val pct = (calm.toDouble() / recent.size * 100).roundToInt()
                calmValue = "$pct%"
                calmCaption = com.noop.core.StudioText.t("low-stress days · %lldd", recent.size)
            }

            return StressModel(
                score = daily.score,
                band = band,
                // The verdicts speak about today ("a great day to push"); an older reading gets a sentence that says what
                // it is instead, as iOS's `StressModel` (photo round 2026-12-08).
                explanation = if (daily.day == java.time.LocalDate.now().toString())
                    text(explanationId(band, daily.rhrDelta, daily.hrvDelta))
                else text(R.string.stress_expl_stale),
                rhrToday = daily.rhrToday,
                hrvToday = daily.hrvToday,
                rhrDelta = daily.rhrDelta,
                hrvDelta = daily.hrvDelta,
                fullTrend = pts,
                calmTimeValue = calmValue,
                calmTimeCaption = calmCaption,
                usingStored = daily.usingStored,
                staleDateText = daily.day.takeIf { it != java.time.LocalDate.now().toString() }?.let { day ->
                    runCatching {
                        // Day, short month and year in the language's order, as the iPhone ("11. Dez. 2026").
                        val locale = Locale.getDefault()
                        java.time.LocalDate.parse(day).format(java.time.format.DateTimeFormatter.ofPattern(
                            android.text.format.DateFormat.getBestDateTimePattern(locale, "dMMMyyyy"), locale))
                    }.getOrNull()
                },
            )
        }

        private fun explanationId(band: StressBand, rhrDelta: Double?, hrvDelta: Double?): Int {
            val rhrUp = (rhrDelta ?: 0.0) > 1.0
            val hrvDn = (hrvDelta ?: 0.0) < -1.0
            val hrvUp = (hrvDelta ?: 0.0) > 1.0
            val rhrDn = (rhrDelta ?: 0.0) < -1.0
            return when (band) {
                StressBand.High -> when {
                    rhrUp && hrvDn -> R.string.stress_expl_high_both
                    hrvDn -> R.string.stress_expl_high_hrv
                    rhrUp -> R.string.stress_expl_high_rhr
                    else -> R.string.stress_expl_high_other
                }
                StressBand.Medium -> when {
                    rhrUp -> R.string.stress_expl_mid_rhr
                    hrvDn -> R.string.stress_expl_mid_hrv
                    else -> R.string.stress_expl_mid_other
                }
                StressBand.Low -> when {
                    rhrDn && hrvUp -> R.string.stress_expl_low_both
                    hrvUp -> R.string.stress_expl_low_hrv
                    else -> R.string.stress_expl_low_other
                }
            }
        }
    }
}
