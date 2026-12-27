package com.noop.ui

import com.noop.core.StudioText
import androidx.compose.material.icons.rounded.ExpandLess
import androidx.compose.material.icons.rounded.ExpandMore
import androidx.compose.ui.text.style.TextAlign
import com.noop.R
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import android.content.Context
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.interaction.MutableInteractionSource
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
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.noop.data.DailyMetric
import com.noop.data.MoodStore
import com.noop.ingest.NutritionCsvImporter
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.abs
import kotlin.math.sqrt

// MARK: - Compare
//
// The "overlay metrics & draw conclusions" screen, ported from
// Strand/Screens/CompareView.swift. Pick 2–4 metrics from the catalog, choose a time
// window, and read them on a single normalized overlay chart (each metric min–max
// scaled to 0–1 within the window so different units share an axis). Below, every pair
// of selected metrics gets a live Pearson-r correlation read-out with a plain-English
// conclusion.
//
// Data sourcing on Android: macOS reads every metric from the generic `metricSeries`
// long-format store via repo.series(key, source). We mirror that exactly — and, for
// the core daily metrics that also live as columns on the cached `DailyMetric` rows
// (recovery, strain, HRV, RHR, sleep splits, SpO₂, respiration, skin-temp), we fall
// back to deriving the series from repo.days(deviceId) when metricSeries is empty. That
// keeps the screen showing REAL on-device data rather than an empty state when only the
// daily cache (not the generic importer) has populated. Apple-Health body metrics
// (weight/body-fat/etc.) come from metricSeries only — when no importer has run they
// auto-widen to ALL and then show the macOS "no data, widen the range" contract.

// MARK: - Metric catalog (ported from Strand/Data/MetricCatalog.swift)

/** One interrogable metric: how to fetch it (key+source), how to label/format it. */
data class CompareMetric(
    val key: String,
    /** The iPhone's catalogue key; [shownTitle] is what the screen prints. */
    val title: String,
    val category: String,
    val unit: String,
    val source: String,      // "my-whoop" or "apple-health"
    val decimals: Int,
    // Optional honesty note shown in the metric picker (e.g. BMI is derived from the profile height
    // when it comes from Health Connect, since Health Connect carries no measured BMI record). The
    // parity-locked [title] stays identical to the iOS MetricCatalog; the caveat lives here instead.
    val note: String? = null,
) {
    val id: String get() = "$source:$key"

    fun format(v: Double): String {
        val n = if (decimals == 0) {
            Math.round(v).toString()
        } else {
            java.lang.String.format(Locale.US, "%.${decimals}f", v)
        }
        return if (unit.isEmpty()) n else "$n $unit"
    }

    /** Unit-aware format (D#103): weight/lean_mass (kg) and skin_temp (°C / Δ°C) convert + relabel via
     *  [UnitFormatter] / [SkinTempDisplay]; everything else falls through. */
    fun format(v: Double, system: UnitSystem, temperature: TemperatureUnit): String = when (unit) {
        "kg" -> UnitFormatter.massFromKilograms(v, system)
        "°C" -> if (key == "skin_temp") {
            // #622: absolute vs baseline-deviation share the same key — label Δ°C when deviation.
            com.noop.analytics.SkinTempDisplay.format(
                v,
                fahrenheit = temperature == TemperatureUnit.FAHRENHEIT,
                decimals = decimals,
            )
        } else {
            UnitFormatter.temperatureFromCelsius(v, temperature, decimals)
        }
        else -> format(v)
    }

    /** Like [format] but for a DIFFERENCE: a temperature delta omits the +32 offset. */
    fun formatDelta(v: Double, system: UnitSystem, temperature: TemperatureUnit): String = when (unit) {
        "kg" -> UnitFormatter.massFromKilograms(v, system)
        "°C" -> UnitFormatter.temperatureDeltaFromCelsius(v, temperature, decimals)
        else -> format(v)
    }

    /** Displayed unit LABEL mapped to the active system (kg→lb, °C→°F); others unchanged. */
    fun displayUnit(system: UnitSystem, temperature: TemperatureUnit): String = when (unit) {
        "kg" -> UnitFormatter.massUnit(system)
        "°C" -> UnitFormatter.temperatureUnit(temperature)
        else -> unit
    }
}

/**
 * Canonical catalog — mirrors MetricCatalog.swift. Keys match exactly what the importers
 * write into metricSeries; [dailyPick], when non-null, is the matching column on
 * [DailyMetric] so a my-whoop metric can be derived from the daily cache as a fallback.
 */
private object CompareCatalog {
    val categories = listOf("Heart", "Charge", "Rest", "Effort", "Health", "Nutrition", "Mind")

    val all: List<CompareMetric> = listOf(
        // Heart
        CompareMetric("avg_hr", "Average Heart Rate", "Heart", "bpm", "my-whoop", 0),
        CompareMetric("max_hr", "Max Heart Rate", "Heart", "bpm", "my-whoop", 0),
        CompareMetric("energy_kcal", "Calories", "Heart", "kcal", "my-whoop", 0),
        CompareMetric("vo2max", "VO₂ Max", "Heart", "", "apple-health", 1),
        CompareMetric("fitness_age", "Fitness Age", "Heart", "yrs", "my-whoop", 0),
        CompareMetric("vo2max_est", "VO₂ Max (estimated)", "Heart", "", "my-whoop", 1),
        CompareMetric("vitality", "Vitality", "Heart", "", "my-whoop", 0),
        CompareMetric("body_age", "Body Age", "Heart", "yrs", "my-whoop", 0),
        // Charge (was Recovery)
        CompareMetric("recovery", "Charge", "Charge", "%", "my-whoop", 0),
        CompareMetric("hrv", "Heart Rate Variability", "Charge", "ms", "my-whoop", 0),
        CompareMetric("rhr", "Resting Heart Rate", "Charge", "bpm", "my-whoop", 0),
        CompareMetric("resp_rate", "Respiratory Rate", "Charge", "rpm", "my-whoop", 1),
        CompareMetric("spo2", "Blood Oxygen", "Charge", "%", "my-whoop", 0),
        CompareMetric("skin_temp", "Skin Temperature", "Charge", "°C", "my-whoop", 1),
        // Rest (was Sleep)
        CompareMetric("sleep_performance", "Rest", "Rest", "%", "my-whoop", 0),
        CompareMetric("sleep_total_min", "Asleep Time", "Rest", "min", "my-whoop", 0),
        CompareMetric("sleep_efficiency", "Sleep Efficiency", "Rest", "%", "my-whoop", 0),
        CompareMetric("sleep_deep_min", "Deep (SWS) Sleep", "Rest", "min", "my-whoop", 0),
        CompareMetric("sleep_rem_min", "REM Sleep", "Rest", "min", "my-whoop", 0),
        CompareMetric("sleep_light_min", "Light Sleep", "Rest", "min", "my-whoop", 0),
        // Effort (was Strain)
        CompareMetric("strain", "Effort", "Effort", "/100", "my-whoop", 1),
        CompareMetric("steps", "Steps", "Effort", "", "apple-health", 0),
        // On-device steps ESTIMATE for a WHOOP 4.0 (no real step count over BLE): the strap's daily
        // motion volume scaled by a personal calibration, stored under the computed "-noop" source.
        // Distinct from the real "steps" above — labelled "(estimated)" so it never reads as measured.
        CompareMetric("steps_est", "Steps (estimated)", "Effort", "steps", "my-whoop", 0),
        CompareMetric("active_kcal", "Active Energy", "Effort", "kcal", "apple-health", 0),
        // Health / Body
        CompareMetric("weight", "Weight", "Health", "kg", "apple-health", 1),
        CompareMetric("body_fat", "Body Fat", "Health", "%", "apple-health", 1),
        CompareMetric("lean_mass", "Lean Body Mass", "Health", "kg", "apple-health", 1),
        CompareMetric(
            "bmi", "BMI", "Health", "", "apple-health", 1,
            note = "From Health Connect this is derived from your weight and profile height.",
        ),
        // Nutrition (imported from a food-tracker CSV — calories-in next to calories-out).
        // Mirrors the macOS MetricCatalog entries exactly (same keys + sources, v2.2.0 parity).
        CompareMetric("calories_in", "Calories In", "Nutrition", "kcal", NutritionCsvImporter.SOURCE_ID, 0),
        CompareMetric("protein_g", "Protein", "Nutrition", "g", NutritionCsvImporter.SOURCE_ID, 0),
        CompareMetric("carbs_g", "Carbs", "Nutrition", "g", NutritionCsvImporter.SOURCE_ID, 0),
        CompareMetric("fat_g", "Fat", "Nutrition", "g", NutritionCsvImporter.SOURCE_ID, 0),
        // Mind (daily mood check-in, 1–5; non-clinical self-tracking).
        CompareMetric("mood", "Mood", "Mind", "/5", MoodStore.MOOD_DEVICE_ID, 0),
    )

    fun inCategory(c: String): List<CompareMetric> = all.filter { it.category == c }

    fun byKey(key: String): CompareMetric? = all.firstOrNull { it.key == key }

    fun byId(id: String): CompareMetric? = all.firstOrNull { it.id == id }

    /** Map a my-whoop metric key to the matching DailyMetric column accessor, if any. */
    fun dailyPick(key: String): ((DailyMetric) -> Double?)? = when (key) {
        "recovery" -> { d -> d.recovery }
        "strain" -> { d -> d.strain }
        "hrv" -> { d -> d.avgHrv }
        "rhr" -> { d -> d.restingHr?.toDouble() }
        "resp_rate" -> { d -> d.respRateBpm }
        "spo2" -> { d -> d.spo2Pct }
        "skin_temp" -> { d -> d.skinTempDevC }
        "sleep_total_min" -> { d -> d.totalSleepMin }
        "sleep_efficiency" -> { d -> efficiencyPercent(d.efficiency) }
        "sleep_deep_min" -> { d -> d.deepMin }
        "sleep_rem_min" -> { d -> d.remMin }
        "sleep_light_min" -> { d -> d.lightMin }
        else -> null
    }
}

// MARK: - Range control (shared spec — W / M / 3M / 6M / 1Y / ALL)

/** The metric's name as the iPhone words it (its title is the catalogue key). */
internal val CompareMetric.shownTitle: String get() = StudioText.t(title)

/** The canonical Strand range window. [days] == null means ALL of history. */
private enum class CompareRange(private val labelKey: String, val days: Int?, private val phraseKey: String) {
    Week("W", 7, "the last 7 days"),
    Month("M", 30, "30 days"),
    Quarter("3M", 90, "3 months"),
    Half("6M", 180, "6 months"),
    Year("1Y", 365, "1 year"),
    All("ALL", null, "all history");

    /** The picker label and the sentence phrase, in the iPhone's words. */
    val label: String get() = StudioText.t(labelKey)
    val phrase: String get() = StudioText.t(phraseKey)

    /** This range plus every LARGER range, ascending — the auto-expand search order. */
    val widening: List<CompareRange>
        get() = entries.subList(ordinal, entries.size)
}

private val defaultCompareMetricKeys = listOf("recovery", "sleep_performance", "weight")

internal fun parseCompareSelection(raw: String?, minSelection: Int, maxSelection: Int): List<CompareMetric>? {
    if (raw == null) return null

    val tokens = raw.split(",")
        .map { it.trim() }
        .filter { it.isNotEmpty() }
    val parsed = tokens
        .mapNotNull { CompareCatalog.byId(it) }
        .distinctBy { it.id }
        .take(maxSelection)

    return if (parsed.size == tokens.distinct().size || parsed.size >= minSelection) {
        parsed
    } else {
        null
    }
}

private object ComparePrefs {
    private const val KEY_RANGE = "compare.range"
    private const val KEY_SELECTED = "compare.selectedMetrics"

    fun readRange(context: Context): CompareRange {
        val raw = NoopPrefs.of(context).getString(KEY_RANGE, null) ?: return CompareRange.Year
        return CompareRange.entries.firstOrNull { it.name == raw } ?: CompareRange.Year
    }

    fun writeRange(context: Context, range: CompareRange) {
        NoopPrefs.of(context).edit().putString(KEY_RANGE, range.name).apply()
    }

    fun readSelection(context: Context, minSelection: Int, maxSelection: Int): List<CompareMetric> {
        val raw = NoopPrefs.of(context).getString(KEY_SELECTED, null)
        parseCompareSelection(raw, minSelection, maxSelection)?.let { return it }

        val picks = defaultCompareMetricKeys.mapNotNull { CompareCatalog.byKey(it) }
        return (if (picks.isEmpty()) CompareCatalog.all.take(2) else picks).take(maxSelection)
    }

    fun writeSelection(context: Context, selected: List<CompareMetric>) {
        NoopPrefs.of(context).edit()
            .putString(KEY_SELECTED, selected.joinToString(",") { it.id })
            .apply()
    }
}

// MARK: - Per-series model

/** Distinct, high-legibility categorical series colors (avoid the recovery/strain ramps). */
private val seriesPalette: List<Color> =
    listOf(Palette.accent, Palette.metricCyan, Palette.metricPurple, Palette.metricAmber)

/**
 * One selected metric, resolved over the active window: its descriptor, the windowed
 * (day,value) rows, a stable display color, and its real min/max.
 */
private data class CompareSeries(
    val metric: CompareMetric,
    val color: Color,
    val rows: List<Pair<String, Double>>,
) {
    val id: String get() = metric.id
    val values: List<Double> get() = rows.map { it.second }
    val realMin: Double get() = values.minOrNull() ?: 0.0
    val realMax: Double get() = values.maxOrNull() ?: 0.0

    /** Min–max normalize a value into 0…1 within this series' window. Flat → mid-line. */
    fun normalized(v: Double): Double {
        val lo = realMin
        val hi = realMax
        if (hi <= lo) return 0.5
        return ((v - lo) / (hi - lo)).coerceIn(0.0, 1.0)
    }
}

// MARK: - Day arithmetic (fixed UTC, deterministic — mirrors compareDayParser/slice)

/** "yyyy-MM-dd" → ordinal day count (days since a fixed epoch), or null if unparseable. */
private fun dayOrdinal(day: String): Long? {
    val parts = day.split("-")
    if (parts.size != 3) return null
    val y = parts[0].toIntOrNull() ?: return null
    val m = parts[1].toIntOrNull() ?: return null
    val d = parts[2].toIntOrNull() ?: return null
    if (m !in 1..12 || d < 1) return null
    // Howard Hinnant's days-from-civil — monotonic proleptic Gregorian day number.
    var yy = y
    var mm = m
    if (mm <= 2) { yy -= 1; mm += 12 }
    val era = (if (yy >= 0) yy else yy - 399) / 400
    val yoe = yy - era * 400
    val doy = (153 * (mm - 3) + 2) / 5 + d - 1
    val doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
    return era.toLong() * 146097L + doe - 719468L
}

// MARK: - Root

/**
 * CompareScreen — overlay 2–4 normalized signals and read their pairwise Pearson
 * correlations. Faithful port of CompareView.swift onto the locked Compose components.
 */
@Composable
fun CompareScreen(vm: AppViewModel) {
    val days by vm.recentDays.collectAsStateWithLifecycle()

    // Liquid finish (pilot pattern): the time-of-day sky settles behind the top of the screen, gated on the
    // same day-cycle-background preference the liquid Today honours. Off = the flat dark canvas path.
    val context = LocalContext.current
    val showDayCycleBackground = remember { NoopPrefs.showDayCycleBackground(context) }
    val skyBehindCards = remember { NoopPrefs.skyBehindCards(context) }

    val maxSelection = 4
    val minSelection = 2

    var range by remember { mutableStateOf(ComparePrefs.readRange(context)) }
    // Ordered selection (max 4). Drives both the legend order and color mapping.
    val selected = remember {
        mutableStateListOf<CompareMetric>().apply {
            addAll(ComparePrefs.readSelection(context, minSelection, maxSelection))
        }
    }
    // Full-history series per selected metric id (ascending by day).
    val fullSeries = remember { mutableStateMapOf<String, List<Pair<String, Double>>>() }
    var loadedOnce by remember { mutableStateOf(false) }

    // Load the full history for any selected metric not yet fetched, whenever the
    // selection set or the daily cache changes. Mirrors macOS `.task(id: selectionKey)`.
    val selectionKey = selected.joinToString("|") { it.id }
    LaunchedEffect(selectionKey, days) {
        for (metric in selected) {
            // Always (re)load derived-from-daily my-whoop series when the cache grew;
            // metricSeries-only metrics are loaded once.
            val pick = if (metric.source == "my-whoop") CompareCatalog.dailyPick(metric.key) else null
            val needsLoad = !fullSeries.containsKey(metric.id) ||
                (pick != null && fullSeries[metric.id].isNullOrEmpty())
            if (needsLoad) {
                fullSeries[metric.id] = loadFullSeries(vm, metric, days)
            }
        }
        loadedOnce = true
    }

    // ── Windowing (RELATIVE to each series' latest point, per macOS slice()).
    fun slice(full: List<Pair<String, Double>>, r: CompareRange): List<Pair<String, Double>> {
        val n = r.days ?: return full
        val lastDay = full.lastOrNull()?.first ?: return emptyList()
        val lastOrd = dayOrdinal(lastDay) ?: return emptyList()
        val cutoff = lastOrd - (n - 1)
        return full.filter { (day, _) ->
            val o = dayOrdinal(day) ?: return@filter false
            o >= cutoff
        }
    }

    // The range actually used for a series: the SELECTED range when it holds ≥1 point,
    // else the smallest LARGER range that does (so sparse metrics still overlay).
    fun effectiveRange(full: List<Pair<String, Double>>): CompareRange {
        if (full.isEmpty()) return range
        for (r in range.widening) if (slice(full, r).isNotEmpty()) return r
        return CompareRange.All
    }

    // Selected metrics resolved to windowed rows + stable colors, in pick order.
    val activeSeries: List<CompareSeries> = selected.mapIndexed { idx, metric ->
        val full = fullSeries[metric.id] ?: emptyList()
        val rows = slice(full, effectiveRange(full))
        CompareSeries(
            metric = metric,
            color = seriesPalette[idx % seriesPalette.size],
            rows = rows,
        )
    }

    // How many days later the second measure of each pair is read (iOS `compare.shiftDays`), kept like the range.
    var shiftDays by remember { mutableStateOf(NoopPrefs.of(context).getInt(COMPARE_SHIFT_KEY, 0).coerceIn(0, 2)) }
    // The core's reading of what is on screen: line breaks, shared days, the shifted pairs and their words.
    val readingKey = activeSeries.joinToString("|") { s ->
        "${s.id}:${s.rows.size}:${s.rows.firstOrNull()?.first ?: ""}>${s.rows.lastOrNull()?.first ?: ""}"
    } + "|shift:$shiftDays|${range.phrase}"
    val reading by androidx.compose.runtime.produceState<CoreCompare.Reading?>(null, readingKey) {
        value = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Default) {
            runCatching { CoreCompare.read(activeSeries.map { it.metric.shownTitle to it.rows }, shiftDays, range.phrase) }.getOrNull()
        }
    }

    val anyWidened = selected.any { metric ->
        val full = fullSeries[metric.id] ?: emptyList()
        full.isNotEmpty() && effectiveRange(full) != range
    }

    val rangeCaption: String = run {
        val total = activeSeries.sumOf { it.rows.size }
        val t = com.noop.core.StudioText
        when {
            total == 1 && anyWidened -> t.t("1 reading across %lld · %@ · sparse widened", activeSeries.size, range.phrase)
            total == 1 -> t.t("1 reading across %lld · %@", activeSeries.size, range.phrase)
            anyWidened -> t.t("%lld readings across %lld · %@ · sparse widened", total, activeSeries.size, range.phrase)
            else -> t.t("%lld readings across %lld · %@", total, activeSeries.size, range.phrase)
        }
    }

    LazyScreenScaffold(
        title = uiString(R.string.l10n_compare_screen_compare_8d105cf4),
        // iOS shows this line only in the classic look (`classicOnlySubtitle`); the Forge page has none.
        // Liquid sky backdrop (LiquidScreenSky.kt) in the scaffold's topBackground slot, gated on the
        // day-cycle preference — the same pilot plumbing the liquid Today uses.
        topBackground = screenBackdropSlot(showDayCycleBackground, skyBehindCards),
        // Sky-behind-cards fills the viewport so the transparent cards reveal the sky the whole way
        // down (Today / Trends / Sleep / metric-detail parity - same two prefs, same two behaviours).
        fullBleedBackground = screenBackdropFullBleed(showDayCycleBackground, skyBehindCards),
    ) {

        // ── Metric picker section (chips + range control)
        item {
        Column(verticalArrangement = Arrangement.spacedBy(Metrics.gap)) {
            // iOS `forgeMetricSection`: the chosen metrics as chips in one card headed "Metrics · up to 4", the add
            // menu under them, then the range on its own below the card.
            NoopCard {
                Column(verticalArrangement = Arrangement.spacedBy(Metrics.space2)) {
                    Row(verticalAlignment = Alignment.Bottom) {
                        Text(StudioText.t("Metrics"), style = NoopType.title2, color = Palette.textPrimary,
                             modifier = Modifier.weight(1f))
                        Text(StudioText.t("up to 4"), style = NoopType.caption, color = Palette.textTertiary)
                    }
                    if (selected.isEmpty()) {
                        Text(
                            uiString(R.string.l10n_compare_screen_nothing_selected_yet_60968db6),
                            style = NoopType.subhead,
                            color = Palette.textTertiary,
                        )
                    } else {
                        FlowChips(
                            metrics = selected.toList(),
                            colorFor = { m ->
                                val i = selected.indexOfFirst { it.id == m.id }
                                if (i < 0) Palette.textSecondary else seriesPalette[i % seriesPalette.size]
                            },
                            onRemove = { m ->
                                selected.removeAll { it.id == m.id }
                                ComparePrefs.writeSelection(context, selected)
                            },
                        )
                    }
                    AddMetricMenu(
                        selectedCount = selected.size,
                        maxSelection = maxSelection,
                        isSelected = { m -> selected.any { it.id == m.id } },
                        onToggle = { m ->
                            val existing = selected.firstOrNull { it.id == m.id }
                            if (existing != null) {
                                selected.remove(existing)
                            } else if (selected.size < maxSelection) {
                                selected.add(m)
                            }
                            ComparePrefs.writeSelection(context, selected)
                        },
                    )
                }
            }
            SegmentedPillControl(
                items = CompareRange.entries.toList(),
                selection = range,
                label = { it.label },
                onSelect = {
                    range = it
                    ComparePrefs.writeRange(context, it)
                },
            )
            // Only a widened range says so, as on iOS; the reading count is not repeated here.
            if (selected.size >= minSelection && anyWidened) {
                Text(rangeCaption, style = NoopType.footnote, color = Palette.statusWarningForeground)
            }
        }
        }

        if (selected.size < minSelection) {
            item {
                EmptyNote(StudioText.t("Compare needs at least two metrics with history. Import your WHOOP export in Data Sources first."))
            }
        } else {
            val nonEmpty = activeSeries.filter { it.rows.isNotEmpty() }
            if (nonEmpty.isEmpty()) {
                if (loadedOnce) {
                    item {
                        DataPendingNote(
                            title = uiString(R.string.l10n_compare_screen_compare_needs_at_least_two_metrics_2bfe1fad),
                            body = StudioText.t("Compare needs at least two metrics with history. Import your WHOOP export in Data Sources first."),
                        )
                    }
                } else {
                    item { EmptyNote(StudioText.t("Reading your history…")) }
                }
            } else {
                // The core's runs are per active series; the overlay draws only the non-empty ones.
                val runsById = reading?.let { rd -> activeSeries.mapIndexed { i, s -> s.id to rd.runs.getOrNull(i).orEmpty() }.toMap() }
                item { OverlaySection(nonEmpty, range, anyWidened, reading, runsById) }
                if (reading?.offersShift == true) item {
                    val rd = reading!!
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.padding(horizontal = 4.dp)) {
                        Text(rd.shiftTitle, style = NoopType.subhead, color = Palette.textSecondary)
                        SegmentedPillControl(
                            items = listOf(0, 1, 2),
                            selection = shiftDays,
                            label = { rd.shiftLabels.getOrElse(it) { "" } },
                            onSelect = {
                                shiftDays = it
                                NoopPrefs.of(context).edit().putInt(COMPARE_SHIFT_KEY, it).apply()
                            },
                        )
                    }
                }
                item { CorrelationSection(activeSeries, range, reading) }
            }
        }
    }
}

// MARK: - Series loading

/**
 * Load the full history for [metric] (ascending by day). Mirrors macOS
 * repo.resolvedSeries(key, source) (PR#196): resolves across compatible sources freshest-wins —
 * imported WHOOP > NOOP-computed > declared-compatible Apple Health — and gap-fills from the
 * DailyMetric columns for the days the long-format metricSeries doesn't carry, so the screen shows
 * real on-device data even when only the daily cache (not the generic importer) has populated.
 */
private suspend fun loadFullSeries(
    vm: AppViewModel,
    metric: CompareMetric,
    @Suppress("UNUSED_PARAMETER") cachedDays: List<DailyMetric>,
): List<Pair<String, Double>> {
    // Wide window covering all of history (the macOS days = 4000 default).
    val to = todayDay(1)
    val from = todayDay(-4000)
    return vm.repo.resolvedSeries(metric.key, metric.source, from, to, strapDeviceId = vm.activeStrapId).values
}

/** "yyyy-MM-dd" for today offset by [deltaDays], fixed UTC. */
private fun todayDay(deltaDays: Int): String {
    val cal = java.util.Calendar.getInstance(java.util.TimeZone.getTimeZone("UTC"))
    cal.add(java.util.Calendar.DAY_OF_YEAR, deltaDays)
    return String.format(
        Locale.US,
        "%04d-%02d-%02d",
        cal.get(java.util.Calendar.YEAR),
        cal.get(java.util.Calendar.MONTH) + 1,
        cal.get(java.util.Calendar.DAY_OF_MONTH),
    )
}

// MARK: - Add-metric menu (grouped by category, ported from CompareView.addMenu)

@Composable
private fun AddMetricMenu(
    selectedCount: Int,
    maxSelection: Int,
    isSelected: (CompareMetric) -> Boolean,
    onToggle: (CompareMetric) -> Unit,
) {
    var expanded by remember { mutableStateOf(false) }
    val atMax = selectedCount >= maxSelection
    val tint = if (atMax) Palette.textTertiary else Palette.accent

    Box {
        Row(
            modifier = Modifier
                .clip(RoundedCornerShape(50))
                .clickableNoRippleLocal(enabled = !atMax) { expanded = true }
                .padding(horizontal = 8.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Icon(
                Icons.Filled.Add,
                contentDescription = uiString(R.string.l10n_compare_screen_add_a_metric_to_compare_e6a7c9f1),
                tint = tint,
                modifier = Modifier.size(16.dp),
            )
            Text(
                if (atMax) stringResource(R.string.cx_compare_max_four) else stringResource(R.string.cx_compare_add_metric),
                style = NoopType.subhead,
                color = tint,
                maxLines = 1,
            )
        }

        DropdownMenu(
            expanded = expanded,
            onDismissRequest = { expanded = false },
            modifier = Modifier.background(Palette.surfaceOverlay),
        ) {
            CompareCatalog.categories.forEach { category ->
                val metrics = CompareCatalog.inCategory(category)
                if (metrics.isNotEmpty()) {
                    Text(
                        StudioText.t(category).uppercase(),
                        style = NoopType.overline,
                        color = Palette.textTertiary,
                        modifier = Modifier.padding(horizontal = 12.dp, vertical = 6.dp),
                    )
                    metrics.forEach { metric ->
                        val on = isSelected(metric)
                        val enabled = on || selectedCount < maxSelection
                        DropdownMenuItem(
                            enabled = enabled,
                            onClick = { onToggle(metric) },
                            leadingIcon = {
                                if (on) {
                                    Icon(
                                        Icons.Filled.Check,
                                        contentDescription = null,
                                        tint = Palette.accent,
                                        modifier = Modifier.size(16.dp),
                                    )
                                } else {
                                    Spacer(Modifier.size(16.dp))
                                }
                            },
                            text = {
                                Column {
                                    Text(
                                        metric.shownTitle,
                                        style = NoopType.body,
                                        color = if (enabled) Palette.textPrimary else Palette.textTertiary,
                                    )
                                    metric.note?.let {
                                        Text(
                                            it,
                                            style = NoopType.footnote,
                                            color = Palette.textTertiary,
                                        )
                                    }
                                }
                            },
                        )
                    }
                }
            }
        }
    }
}

// MARK: - Selected-metric chips (wrapping flow layout)

/** Removable chips for the active selection, tinted to each series' color. */
@Composable
private fun FlowChips(
    metrics: List<CompareMetric>,
    colorFor: (CompareMetric) -> Color,
    onRemove: (CompareMetric) -> Unit,
) {
    // Two-up rows keep the chips readable on phone widths (mirrors the adaptive grid).
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        metrics.chunked(2).forEach { rowChips ->
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                rowChips.forEach { metric ->
                    MetricChip(
                        modifier = Modifier.weight(1f),
                        title = metric.shownTitle,
                        color = colorFor(metric),
                        onRemove = { onRemove(metric) },
                    )
                }
                if (rowChips.size == 1) Spacer(Modifier.weight(1f))
            }
        }
    }
}

@Composable
private fun MetricChip(
    title: String,
    color: Color,
    onRemove: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val shape = RoundedCornerShape(50)
    // liquidPress on the whole pick chip, driven by the SAME interactionSource that drives its only tap
    // target (the remove ✕) — so pressing to remove settles the chip inward, the pilot's tappable-card feel.
    // The remove gesture is unchanged (still the ✕ tap → onRemove).
    val interaction = remember { MutableInteractionSource() }
    Row(
        modifier = modifier
            .clip(shape)
            .liquidPress(interaction)
            .background(Palette.surfaceOverlay)
            .border(1.dp, color.copy(alpha = 0.4f), shape)
            .padding(horizontal = 11.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(7.dp),
    ) {
        Box(
            modifier = Modifier
                .size(8.dp)
                .clip(CircleShape)
                .background(color),
        )
        Text(
            title,
            style = NoopType.subhead,
            color = Palette.textPrimary,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        Icon(
            Icons.Filled.Close,
            contentDescription = uiString(R.string.l10n_compare_screen_remove_title_ddb5361c, title),
            tint = Palette.textTertiary,
            modifier = Modifier
                .size(18.dp)
                .clip(CircleShape)
                .clickable(
                    interactionSource = interaction,
                    indication = null,
                    onClick = onRemove,
                )
                .padding(3.dp),
        )
    }
}

// MARK: - Overlay chart section

@Composable
private fun OverlaySection(
    series: List<CompareSeries>,
    range: CompareRange,
    anyWidened: Boolean,
    reading: CoreCompare.Reading? = null,
    runsById: Map<String, List<Int>>? = null,
) {
    // iOS `forgeOverlay`: one card headed "Overlay", each line on its own scale, the shared days said once, the
    // dates under the chart, the gap note and a legend of the measures.
    NoopCard {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(verticalAlignment = Alignment.Bottom) {
                Text(StudioText.t("Overlay"), style = NoopType.title2, color = Palette.textPrimary, modifier = Modifier.weight(1f))
                Text(StudioText.t("each on its own scale"), style = NoopType.caption, color = Palette.textTertiary)
            }
            reading?.shared?.let { Text(it, style = NoopType.footnote, color = Palette.textSecondary) }
            OverlayChart(
                series = series,
                runsById = runsById,
                modifier = Modifier
                    .fillMaxWidth()
                    .height(180.dp)
                    .semantics { reading?.overlaySummary?.let { contentDescription = it } },
            )
            OverlayDateAxis(series)
            reading?.gapNote?.let { Text(it, style = NoopType.caption, color = Palette.textTertiary) }
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp), modifier = Modifier.fillMaxWidth()) {
                series.forEach { s ->
                    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.weight(1f, fill = false)) {
                        Box(Modifier.size(width = 14.dp, height = 3.dp).clip(RoundedCornerShape(50)).background(s.color))
                        Spacer(Modifier.width(4.dp))
                        Text(s.metric.shownTitle, style = NoopType.caption, color = Palette.textSecondary, maxLines = 1,
                             overflow = TextOverflow.Ellipsis)
                    }
                }
            }
        }
    }
}

/**
 * The dates under the overlay (iOS `OverlayChart`'s x axis): four days spread over the union of the measures' days,
 * the span the chart draws, in the reader's own short date form.
 */
@Composable
private fun OverlayDateAxis(series: List<CompareSeries>) {
    val days = series.flatMap { s -> s.rows.map { it.first } }
    val first = days.minOrNull()?.let { runCatching { java.time.LocalDate.parse(it) }.getOrNull() } ?: return
    val last = days.maxOrNull()?.let { runCatching { java.time.LocalDate.parse(it) }.getOrNull() } ?: return
    val span = java.time.temporal.ChronoUnit.DAYS.between(first, last)
    if (span < 1) return
    val locale = java.util.Locale.getDefault()
    val f = java.time.format.DateTimeFormatter.ofPattern(
        android.text.format.DateFormat.getBestDateTimePattern(locale, if (span > 330) "MMMyyyy" else "dMMM"), locale)
    val marks = (0..3).map { first.plusDays(span * it / 3) }.distinct()
    Row(Modifier.fillMaxWidth()) {
        marks.forEachIndexed { i, d ->
            Text(d.format(f), style = NoopType.caption, color = Palette.textTertiary, maxLines = 1,
                 textAlign = when (i) { 0 -> TextAlign.Start; marks.lastIndex -> TextAlign.End; else -> TextAlign.Center },
                 modifier = Modifier.weight(1f))
        }
    }
}

/**
 * Multi-line normalized overlay drawn on a Compose Canvas. Each series is min–max
 * scaled into 0…1 within its own window, then placed on a shared day x-axis spanning
 * the union of all days present, so different units share one chart.
 */
@Composable
private fun OverlayChart(series: List<CompareSeries>, modifier: Modifier, runsById: Map<String, List<Int>>? = null) {
    // PERF (#scroll-jank — drawing-bound): the old draw lambda re-parsed every day string (dayOrdinal)
    // and re-normalised every value on EVERY frame, then rebuilt each series' Path. Precompute the
    // expensive, size-INDEPENDENT part once per `series` change: the parsed (ordinal, normalized) pairs
    // and the shared x-domain. The math is byte-identical to the old per-point computation; only its
    // timing moves out of the hot draw loop.
    val prepared = remember(series, runsById) {
        // Per series: its rows reduced to (ordinal, norm0to1) pairs, dropping unparseable days exactly
        // as the old `mapNotNull { dayOrdinal(...) }` did — same order, same drop rule, same normalize.
        val perSeries = series.map { s ->
            // The core's stretch of each row (`CompareReading.runs`): a line joins only points of one run.
            val runs = runsById?.get(s.id)
            val points = s.rows.mapIndexedNotNull { index, (day, value) ->
                val ord = dayOrdinal(day) ?: return@mapIndexedNotNull null
                OverlayPreparedPoint(
                    day = day,
                    ordinal = ord,
                    normalized = s.normalized(value).toFloat().coerceIn(0f, 1f),
                    value = value,
                    run = runs?.getOrNull(index) ?: 0,
                )
            }
            OverlayPreparedSeries(color = s.color, points = points, source = s)
        }
        val dayOrdinals = linkedMapOf<String, Long>()
        perSeries.forEach { preparedSeries ->
            preparedSeries.points.forEach { point -> dayOrdinals[point.day] = point.ordinal }
        }
        val dayIndex = dayOrdinals.entries
            .map { it.key to it.value }
            .sortedBy { it.second }
        val allOrds = dayIndex.map { it.second }
        OverlayPrepared(
            minOrd = allOrds.minOrNull(),
            maxOrd = allOrds.maxOrNull(),
            dayIndex = dayIndex,
            perSeries = perSeries,
        )
    }
    var selectedDay by remember(prepared) { mutableStateOf<String?>(null) }

    fun selectDay(x: Float, width: Float) {
        selectedDay = nearestCompareDayForX(
            dayIndex = prepared.dayIndex,
            minOrd = prepared.minOrd,
            maxOrd = prepared.maxOrd,
            width = width,
            x = x,
        )
    }

    val selectionModifier = Modifier
        .pointerInput(prepared.dayIndex) {
            detectTapGestures(onTap = { offset -> selectDay(offset.x, size.width.toFloat()) })
        }
        .pointerInput(prepared.dayIndex) {
            detectHorizontalDragGestures(
                onDragStart = { start -> selectDay(start.x, size.width.toFloat()) },
                onHorizontalDrag = { change, _ ->
                    selectDay(change.position.x, size.width.toFloat())
                    change.consume()
                },
                onDragEnd = { selectedDay = null },
                onDragCancel = { selectedDay = null },
            )
        }

    // Build the per-series Paths in drawWithCache — rebuilt only when the prepared pairs or the canvas
    // size change (NOT on unrelated recompositions), instead of allocating a fresh Path every frame.
    Box(
        modifier = modifier.then(selectionModifier),
    ) {
        Box(
            modifier = Modifier
                .matchParentSize()
                .drawWithCache {
                    val w = size.width
                    val h = size.height
                    val topPad = 6f
                    val usableH = (h - topPad * 2f).coerceAtLeast(1f)
                    val minOrd = prepared.minOrd
                    val maxOrd = prepared.maxOrd

                    // Pre-place each series' pixel points + Path once (size-dependent, so it lives here, keyed
                    // on size by drawWithCache). x/y formulas are identical to the old per-frame computation.
                    data class Built(val color: Color, val path: Path?, val singleDot: Offset?, val last: Offset?,
                                     val isolated: List<Offset> = emptyList())
                    val built = if (minOrd != null && maxOrd != null) {
                        val span = (maxOrd - minOrd).coerceAtLeast(1L).toFloat()
                        prepared.perSeries.map { preparedSeries ->
                            val pts = preparedSeries.points.map { point ->
                                val x = if (maxOrd > minOrd) {
                                    (point.ordinal - minOrd).toFloat() / span * w
                                } else {
                                    w / 2f
                                }
                                val y = topPad + (1f - point.normalized) * usableH
                                Offset(x, y)
                            }
                            when {
                                pts.size < 2 -> Built(preparedSeries.color, null, pts.firstOrNull(), null)
                                else -> {
                                    // A new run starts a new stroke, so a gap of more than two days stays a gap;
                                    // a run of one reading gets a dot instead so it does not vanish.
                                    val runOf = preparedSeries.points.map { it.run }
                                    val isolated = ArrayList<Offset>()
                                    val path = Path().apply {
                                        for (i in pts.indices) {
                                            val starts = i == 0 || runOf[i] != runOf[i - 1]
                                            if (starts) moveTo(pts[i].x, pts[i].y) else lineTo(pts[i].x, pts[i].y)
                                            val alone = starts && (i == pts.lastIndex || runOf[i + 1] != runOf[i])
                                            if (alone) isolated.add(pts[i])
                                        }
                                    }
                                    Built(preparedSeries.color, path, null, pts.last(), isolated)
                                }
                            }
                        }
                    } else {
                        emptyList()
                    }

                    val gridColor = Palette.hairline.copy(alpha = 0.4f)
                    val tipCore = Palette.tipCore

                    onDrawBehind {
                        if (w <= 0f || h <= 0f) return@onDrawBehind

                        // Faint low / mid / high gridlines.
                        for (f in listOf(0f, 0.5f, 1f)) {
                            val y = topPad + (1f - f) * usableH
                            drawLine(
                                color = gridColor,
                                start = Offset(0f, y),
                                end = Offset(w, y),
                                strokeWidth = 1f,
                            )
                        }

                        if (minOrd == null || maxOrd == null) return@onDrawBehind

                        built.forEach { b ->
                            if (b.singleDot != null) {
                                // A single point still renders as a dot so the series is visible.
                                drawCircle(b.color, radius = 3.5f, center = b.singleDot)
                                return@forEach
                            }
                            b.isolated.forEach { drawCircle(b.color, radius = 3.5f, center = it) }
                            if (b.path != null) {
                                drawPath(
                                    path = b.path,
                                    color = b.color,
                                    style = Stroke(width = 2.2f, cap = StrokeCap.Round, join = StrokeJoin.Round),
                                )
                            }
                            // Bevel "now" end-cap on this series' latest point — soft halo + bright core + white centre.
                            b.last?.let { last ->
                                drawCircle(color = b.color.copy(alpha = 0.30f), radius = 8f, center = last)
                                drawCircle(color = b.color.copy(alpha = 0.65f), radius = 5f, center = last)
                                drawCircle(color = tipCore, radius = 2.2f, center = last)
                            }
                        }
                    }
                },
        )

        val selectedOrdinal = selectedDay?.let { day ->
            prepared.dayIndex.firstOrNull { it.first == day }?.second
        }
        if (selectedDay != null && selectedOrdinal != null && prepared.minOrd != null && prepared.maxOrd != null) {
            val selected = selectedDay!!
            Canvas(modifier = Modifier.matchParentSize()) {
                val w = size.width
                val h = size.height
                if (w <= 0f || h <= 0f) return@Canvas
                val minOrd = prepared.minOrd
                val maxOrd = prepared.maxOrd
                val span = (maxOrd - minOrd).coerceAtLeast(1L).toFloat()
                val x = if (maxOrd > minOrd) {
                    (selectedOrdinal - minOrd).toFloat() / span * w
                } else {
                    w / 2f
                }
                val topPad = 6f
                val usableH = (h - topPad * 2f).coerceAtLeast(1f)

                drawLine(
                    color = Palette.hairlineStrong,
                    start = Offset(x, 0f),
                    end = Offset(x, h),
                    strokeWidth = 1.dp.toPx(),
                )
                prepared.perSeries.forEach { preparedSeries ->
                    preparedSeries.pointsByDay[selected]?.let { point ->
                        val y = topPad + (1f - point.normalized) * usableH
                        drawCircle(
                            color = Palette.surfaceBase,
                            radius = 5.dp.toPx(),
                            center = Offset(x, y),
                        )
                        drawCircle(
                            color = preparedSeries.color,
                            radius = 3.5.dp.toPx(),
                            center = Offset(x, y),
                        )
                    }
                }
            }

            val selectedFraction = if (prepared.maxOrd > prepared.minOrd) {
                (selectedOrdinal - prepared.minOrd).toFloat() / (prepared.maxOrd - prepared.minOrd).toFloat()
            } else {
                0.5f
            }
            CompareChartTooltip(
                day = selected,
                series = prepared.perSeries,
                modifier = Modifier
                    .align(if (selectedFraction < 0.5f) Alignment.TopEnd else Alignment.TopStart)
                    .padding(4.dp),
            )
        }
    }
}

/** Pre-parsed overlay inputs (size-independent): the shared x-domain + each series' (ordinal, norm) pairs. */
private data class OverlayPrepared(
    val minOrd: Long?,
    val maxOrd: Long?,
    val dayIndex: List<Pair<String, Long>>,
    val perSeries: List<OverlayPreparedSeries>,
)

private data class OverlayPreparedPoint(
    val day: String,
    val ordinal: Long,
    val normalized: Float,
    val value: Double,
    /** The unbroken stretch this point belongs to (`CompareReading.runs`). */
    val run: Int = 0,
)

private data class OverlayPreparedSeries(
    val color: Color,
    val points: List<OverlayPreparedPoint>,
    val source: CompareSeries,
) {
    val pointsByDay: Map<String, OverlayPreparedPoint> = points.associateBy { it.day }
}

/**
 * Maps a chart x-coordinate to the nearest day that has at least one value. The union may be sparse
 * or irregular, so selecting by list index would snap to the wrong date; use the plotted day domain.
 * Ties choose the earlier day, matching the Apple Compare chart.
 */
internal fun nearestCompareDayForX(
    dayIndex: List<Pair<String, Long>>,
    minOrd: Long?,
    maxOrd: Long?,
    width: Float,
    x: Float,
): String? {
    if (dayIndex.isEmpty() || minOrd == null || maxOrd == null || width <= 0f) return null
    if (dayIndex.size == 1 || maxOrd <= minOrd) return dayIndex.first().first

    // Promote before division: Float rounding at an exact midpoint (e.g. 60f / 100f) can land just
    // above the tie and incorrectly select the later day.
    val fraction = (x.toDouble() / width.toDouble()).coerceIn(0.0, 1.0)
    val target = minOrd.toDouble() + fraction * (maxOrd - minOrd).toDouble()
    var low = 0
    var high = dayIndex.size
    while (low < high) {
        val mid = (low + high) / 2
        if (dayIndex[mid].second < target) low = mid + 1 else high = mid
    }
    if (low == 0) return dayIndex.first().first
    if (low == dayIndex.size) return dayIndex.last().first
    val before = dayIndex[low - 1]
    val after = dayIndex[low]
    return if (target - before.second <= after.second - target) before.first else after.first
}

@Composable
private fun CompareChartTooltip(
    day: String,
    series: List<OverlayPreparedSeries>,
    modifier: Modifier = Modifier,
) {
    val context = LocalContext.current
    val unitSystem = UnitPrefs.system(context)
    val tempUnit = UnitPrefs.temperature(context)
    val shape = RoundedCornerShape(10.dp)
    Column(
        modifier = modifier
            .width(220.dp)
            .clip(shape)
            .background(Palette.surfaceOverlay)
            .border(1.dp, Palette.hairline, shape)
            .padding(10.dp),
        verticalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        Text(
            prettyCompareDay(day),
            style = NoopType.footnote,
            color = Palette.textTertiary,
        )
        series.forEach { preparedSeries ->
            val source = preparedSeries.source
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(7.dp),
            ) {
                Box(
                    modifier = Modifier
                        .size(7.dp)
                        .clip(CircleShape)
                        .background(preparedSeries.color),
                )
                Text(
                    source.metric.shownTitle,
                    style = NoopType.caption,
                    color = Palette.textSecondary,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                Text(
                    preparedSeries.pointsByDay[day]?.value?.let {
                        source.metric.format(it, unitSystem, tempUnit)
                    } ?: "\u2014",
                    style = NoopType.captionNumber,
                    color = Palette.textPrimary,
                    maxLines = 1,
                )
            }
        }
    }
}

// Device locale so the weekday/month names translate (a non-English user shouldn't see an English
// tooltip date). Same pattern + device locale as the iOS twin, so both localize consistently.
private val compareTooltipDateFormatter: DateTimeFormatter =
    DateTimeFormatter.ofPattern("EEE d MMM yyyy", Locale.getDefault())

private fun prettyCompareDay(day: String): String =
    runCatching { LocalDate.parse(day).format(compareTooltipDateFormatter) }.getOrDefault(day)

// MARK: - The core's reading

/** Where the day shift is kept, the key the iPhone uses (`compare.shiftDays`). */
private const val COMPARE_SHIFT_KEY = "compare.shiftDays"

/** The Compare screen's reading from the core (`compare.read`, iOS `CompareView` over `CompareReading`). */
internal object CoreCompare {
    data class Pair(val a: Int, val b: Int, val n: Int, val r: Double?, val verdict: String, val caption: String,
                    val sentence: String, val points: List<kotlin.Pair<Double, Double>> = emptyList(),
                    val fit: List<Double>? = null)
    data class Reading(val runs: List<List<Int>>, val shared: String?, val gapNote: String?, val overlaySummary: String,
                       val shiftTitle: String, val shiftLabels: List<String>, val offersShift: Boolean, val empty: String,
                       val pairs: List<Pair>)

    fun read(series: List<kotlin.Pair<String, List<kotlin.Pair<String, Double>>>>, shift: Int, phrase: String): Reading? {
        val args = org.json.JSONObject().put("shift", shift).put("phrase", phrase).put("series", org.json.JSONArray(series.map { (title, rows) ->
            org.json.JSONObject().put("title", title)
                .put("rows", org.json.JSONArray(rows.map { (d, v) -> org.json.JSONArray().put(d).put(v) }))
        }))
        val o = com.noop.core.SwiftCore.call("compare.read", args.toString())
            ?.let { runCatching { org.json.JSONObject(it) }.getOrNull() } ?: return null
        fun org.json.JSONObject.s(k: String) = if (!has(k) || isNull(k)) null else optString(k)
        val runs = o.optJSONArray("runs")
        val labels = o.optJSONArray("shiftLabels")
        val pairs = o.optJSONArray("pairs")
        return Reading(
            (0 until (runs?.length() ?: 0)).map { i -> runs!!.getJSONArray(i).let { a -> (0 until a.length()).map { a.getInt(it) } } },
            o.s("shared"), o.s("gapNote"), o.optString("overlaySummary"), o.optString("shiftTitle"),
            (0 until (labels?.length() ?: 0)).map { labels!!.getString(it) }, o.optBoolean("offersShift"), o.optString("empty"),
            (0 until (pairs?.length() ?: 0)).map { pairs!!.getJSONObject(it) }.map {
                Pair(it.optInt("a"), it.optInt("b"), it.optInt("n"), if (it.isNull("r") || !it.has("r")) null else it.optDouble("r"),
                     it.optString("verdict"), it.optString("caption"), it.optString("sentence"),
                     it.optJSONArray("points")?.let { pts -> (0 until pts.length()).map { k ->
                         pts.getJSONArray(k).let { p -> p.getDouble(0) to p.getDouble(1) } } }.orEmpty(),
                     it.optJSONArray("fit")?.takeIf { f -> f.length() == 4 }?.let { f -> (0 until 4).map { k -> f.getDouble(k) } })
            },
        )
    }
}

// MARK: - Pairwise correlation section

private data class PairResult(
    val a: CompareSeries,
    val b: CompareSeries,
    val r: Double,
    val n: Int,
    /** Clear under the app's one significance rule (Q53, `CoreStats`): every pair of the scan is one family. */
    val clear: Boolean = false,
    /** The core's words for the pair (`CompareReading`, with the day shift), when read through it. */
    val caption: String? = null,
    val sentence: String? = null,
    /** False for a pair with too few days to compute a relation: its card shows no r. */
    val hasR: Boolean = true,
    /** The paired days as (a, b), one dot each on the scatter, and the core's fit line where one is drawn. */
    val points: List<kotlin.Pair<Double, Double>> = emptyList(),
    val fit: List<Double>? = null,
) {
    val id: String get() = "${a.id}~${b.id}"
}

/** The pairwise Pearson scan over the non-empty series — strongest relationships first. */
private fun computePairResults(series: List<CompareSeries>): List<PairResult> {
    val s = series.filter { it.rows.isNotEmpty() }
    if (s.size < 2) return emptyList()
    // The core's one correlation and significance rule (`CoreStats`), the whole scan as one family.
    val pairs = (0 until s.size - 1).flatMap { i -> (i + 1 until s.size).map { j -> i to j } }
    val results = com.noop.core.CoreStats.correlate(pairs.map { (i, j) -> com.noop.core.CoreStats.Item.Series(s[i].rows, s[j].rows) })
    val out = ArrayList<PairResult>()
    pairs.zip(results).forEach { (ij, c) ->
        if (c != null) out.add(PairResult(a = s[ij.first], b = s[ij.second], r = c.r, n = c.n, clear = c.clear))
    }
    out.sortByDescending { abs(it.r) }
    return out
}

@Composable
private fun CorrelationSection(series: List<CompareSeries>, range: CompareRange, reading: CoreCompare.Reading? = null) {
    // A stable fingerprint of the windowed series content; the scan recomputes only when
    // that content changes (selection / range / data updates), never on unrelated recompose.
    val key = series.joinToString("|") { s ->
        "${s.id}:${s.rows.size}:${s.rows.firstOrNull()?.first ?: ""}>${s.rows.lastOrNull()?.first ?: ""}"
    }
    // The core computes the family off the main thread (`CoreStats`).
    val scanned by androidx.compose.runtime.produceState(emptyList<PairResult>(), key) {
        value = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Default) { computePairResults(series) }
    }
    // The core's shifted reading when it is in (iOS `pairResults` with `CompareReading`), the plain scan until then.
    val pairs = reading?.pairs?.mapNotNull { p ->
        val a = series.getOrNull(p.a) ?: return@mapNotNull null
        val b = series.getOrNull(p.b) ?: return@mapNotNull null
        PairResult(a, b, p.r ?: 0.0, p.n, clear = p.verdict == "clear", caption = p.caption, sentence = p.sentence,
                   hasR = p.r != null, points = p.points, fit = p.fit)
    } ?: scanned

    // iOS `forgeRelationships`: the strongest pair drawn day by day and said in a sentence, the others one tap away.
    var showsAll by androidx.compose.runtime.saveable.rememberSaveable { mutableStateOf(false) }
    Column(verticalArrangement = Arrangement.spacedBy(Metrics.gap)) {
        if (pairs.isEmpty()) {
            NoopCard {
                Text(
                    reading?.empty
                        ?: uiString(R.string.l10n_compare_screen_not_enough_overlapping_days_between_these_44563110, range.phrase),
                    style = NoopType.subhead,
                    color = Palette.textTertiary,
                )
            }
        } else {
            PairCard(pairs.first())
            if (pairs.size > 1) {
                Row(Modifier.fillMaxWidth().clickable { showsAll = !showsAll }.padding(horizontal = 4.dp, vertical = 6.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    Text(StudioText.t("All relationships (%lld)", pairs.size), style = NoopType.subhead,
                         color = Palette.textSecondary, modifier = Modifier.weight(1f))
                    Icon(if (showsAll) Icons.Rounded.ExpandLess else Icons.Rounded.ExpandMore, null, tint = Palette.textTertiary)
                }
                if (showsAll) pairs.drop(1).forEach { PairCard(it) }
            }
        }
    }
}

@Composable
private fun PairCard(p: PairResult) {
    // iOS `forgePairCard`: "How they move together", one dot per day with the fit line through a clear relation,
    // the sentence and which measure is read when.
    NoopCard {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp), modifier = Modifier.semantics(mergeDescendants = true) {}) {
            Row(verticalAlignment = Alignment.Bottom) {
                Text(StudioText.t("How they move together"), style = NoopType.title2, color = Palette.textPrimary,
                     modifier = Modifier.weight(1f))
                Text(StudioText.t("one dot per day"), style = NoopType.caption, color = Palette.textTertiary)
            }
            if (p.points.size >= 2) {
                PairScatter(p.points, Palette.chargeColor, p.fit,
                            Modifier.fillMaxWidth().height(170.dp).clearAndSetSemantics {})
            }
            Text(p.sentence ?: insightSentence(p), style = NoopType.subhead, color = Palette.textPrimary)
            Text(
                p.caption ?: uiString(R.string.l10n_compare_screen_p_n_overlapping_days_strengthword_p_8a8f56c7, p.n, strengthWord(p.r), directionWord(p.r))
                    .replace("  ", " "),
                style = NoopType.caption,
                color = Palette.textTertiary,
            )
        }
    }
}

/**
 * One dot per paired day, the fit line dashed through a relation the core calls clear (iOS `ForgePairScatter`). The
 * line's two ends come from the core (`CoreCompare.fitLine`); this only draws.
 */
@Composable
private fun PairScatter(points: List<kotlin.Pair<Double, Double>>, tint: Color, fit: List<Double>?, modifier: Modifier) {
    val line = Palette.textTertiary
    androidx.compose.foundation.Canvas(modifier) {
        val loA = points.minOf { it.first }; val hiA = points.maxOf { it.first }
        val loB = points.minOf { it.second }; val hiB = points.maxOf { it.second }
        if (hiA <= loA || hiB <= loB) return@Canvas
        val inset = 8.dp.toPx()
        fun x(v: Double) = inset + ((v - loA) / (hiA - loA)).toFloat() * (size.width - inset * 2)
        fun y(v: Double) = size.height - inset - ((v - loB) / (hiB - loB)).toFloat() * (size.height - inset * 2)
        if (fit != null) {
            drawLine(line, androidx.compose.ui.geometry.Offset(x(fit[0]), y(fit[1])),
                     androidx.compose.ui.geometry.Offset(x(fit[2]), y(fit[3])), strokeWidth = 1.dp.toPx(),
                     pathEffect = androidx.compose.ui.graphics.PathEffect.dashPathEffect(floatArrayOf(4.dp.toPx(), 4.dp.toPx())))
        }
        points.forEach { p ->
            drawCircle(tint.copy(alpha = 0.75f), radius = 4.dp.toPx(), center = androidx.compose.ui.geometry.Offset(x(p.first), y(p.second)))
        }
    }
}

// MARK: - Insight language (ported from CompareView)

private fun insightSentence(p: PairResult): String {
    val head = StudioText.t("%@ ↔ %@: r = %@ (%@ %@) over %lld shared days.", p.a.metric.title, p.b.metric.title,
        signedR(p.r), strengthWord(p.r), directionWord(p.r), p.n)
        .replace("  ", " ").replace(" )", ")")
    if (!p.clear) {
        return StudioText.t("%@ No clear relationship. They move largely independently.", head)
    }
    val aT = p.a.metric.title.lowercase()
    val bT = p.b.metric.title.lowercase()
    return StudioText.t(if (p.r < 0) "%@ When %@ rises, %@ tends to fall, a %@ %@ link." else "%@ When %@ rises, %@ tends to rise, a %@ %@ link.",
        head, aT, bT, strengthWord(p.r), directionWord(p.r))
}

private fun signedR(r: Double): String {
    val sign = if (r >= 0) "+" else "−"
    return sign + java.lang.String.format(Locale.getDefault(), "%.2f", abs(r))
}

private fun strengthWord(r: Double): String {
    val a = abs(r)
    return when {
        a < 0.1 -> StudioText.t("negligible")
        a < 0.3 -> StudioText.t("weak")
        a < 0.5 -> StudioText.t("moderate")
        a < 0.7 -> StudioText.t("strong")
        else -> StudioText.t("very strong")
    }
}

private fun directionWord(r: Double): String {
    if (abs(r) < 0.1) return ""
    return StudioText.t(if (r >= 0) "positive" else "negative")
}

// MARK: - Empty-state note (replaces the macOS ComingSoon placeholder inline)

@Composable
private fun EmptyNote(text: String) {
    NoopCard {
        Text(
            text,
            style = NoopType.subhead,
            color = Palette.textTertiary,
            modifier = Modifier.fillMaxWidth(),
        )
    }
}

// MARK: - Local interaction helper (clickable without ripple, optionally disabled)

@Composable
private fun Modifier.clickableNoRippleLocal(enabled: Boolean, onClick: () -> Unit): Modifier {
    val interaction = remember { MutableInteractionSource() }
    return this.then(
        Modifier.clickable(
            enabled = enabled,
            indication = null,
            interactionSource = interaction,
            onClick = onClick,
        ),
    )
}
