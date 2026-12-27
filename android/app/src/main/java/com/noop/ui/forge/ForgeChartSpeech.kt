package com.noop.ui.forge

import android.content.Context
import android.view.accessibility.AccessibilityManager
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import com.noop.core.ChartFigure
import com.noop.core.ChartLine
import com.noop.core.ChartReference
import com.noop.core.CoreChartSpeech
import com.noop.ui.UnitPrefs
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** Whether a screen reader or another accessibility service runs, followed while the page is open. */
@Composable
internal fun rememberScreenReaderOn(): Boolean {
    val context = LocalContext.current
    val manager = remember(context) { context.getSystemService(Context.ACCESSIBILITY_SERVICE) as? AccessibilityManager }
    var on by remember(manager) { mutableStateOf(manager?.isEnabled == true) }
    DisposableEffect(manager) {
        val listener = AccessibilityManager.AccessibilityStateChangeListener { on = it }
        manager?.addAccessibilityStateChangeListener(listener)
        onDispose { manager?.removeAccessibilityStateChangeListener(listener) }
    }
    return on
}

/** A weight in the wearer's unit, for [spokenChart]. */
@Composable
internal fun massFigure(): ChartFigure = ChartFigure.Mass(UnitPrefs.system(LocalContext.current) == com.noop.ui.UnitSystem.IMPERIAL)

/**
 * A drawn chart as one element for TalkBack: its [title], then lowest, highest, latest, direction and the line it is
 * read against, in the sentence VoiceOver says on the iPhone (core `ChartSpeech`, iOS `spokenChart`). The core is
 * asked behind the drawing, and only while an accessibility service runs; until it answered the title is said alone.
 */
@Composable
internal fun Modifier.spokenChart(title: String, lines: List<ChartLine>, figure: ChartFigure = ChartFigure.Number(),
                                  reference: Pair<ChartReference, Double>? = null): Modifier {
    val drawn = lines.filter { it.values.isNotEmpty() }
    var text: String? = null
    if (rememberScreenReaderOn()) {
        val said by produceState<String?>(null, drawn, figure, reference) {
            value = withContext(Dispatchers.IO) { runCatching { CoreChartSpeech.text(drawn, figure, reference) }.getOrNull() }
        }
        text = said
    }
    val description = listOfNotNull(title.takeIf { it.isNotBlank() }, text).joinToString(". ")
    return clearAndSetSemantics { contentDescription = description }
}

/** [spokenChart] for a chart of one line or one row of bars. */
@Composable
@JvmName("spokenChartValues")
internal fun Modifier.spokenChart(title: String, values: List<Double>, figure: ChartFigure = ChartFigure.Number(),
                                  reference: Pair<ChartReference, Double>? = null): Modifier =
    spokenChart(title, listOf(ChartLine("", values)), figure, reference)
