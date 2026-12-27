package com.noop.ui

import com.noop.core.StudioText
import com.noop.R
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Remove
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp

// MARK: - NoopLimitationsScreen — "what NOOP can (and can't) read off each strap"
//
// A More-tab page (Data group): the plain tri-state capability grid of what NOOP reads live off a WHOOP
// 4.0, a 5.0 and an MG, note-free, with a legend in place of per-row prose. Marks mirror the decoder/analytics
// truth (Interpreter / AnalyticsEngine / HistoricalStreams): full = read and shown; partial = an on-device
// estimate; none = not off that strap (SpO₂ % comes from an import on a 4.0; blood pressure has no path). iOS twin: NoopLimitationsView. Rendered through the shared
// ScreenScaffold like every other More destination — the bottom bar carries navigation (no close button).

/** Tri-state support for a metric on a given strap — honest, never overstated. */
private enum class LimitState { FULL, PARTIAL, NONE }

/** One row: a metric, and how it reads on a 4.0, a 5.0 and an MG. No note — the legend carries the meaning. */
private data class LimitRow(val feature: String, val whoop4: LimitState, val whoop5: LimitState, val mg: LimitState = whoop5)

/** The row as the screen reader says it: the metric, then each strap with its answer. */
private val LimitRow.spoken: String
    get() = listOf("WHOOP 4.0" to whoop4, "5.0" to whoop5, "MG" to mg).joinToString(", ", prefix = "$feature: ") { (strap, state) -> "$strap ${state.spoken}" }

/** Asked for on every visit, so a changed language shows at once. */
private fun limitRows(): List<LimitRow> = listOf(
    LimitRow(StudioText.t("Live heart rate"), LimitState.FULL, LimitState.FULL),
    LimitRow(StudioText.t("HRV (rMSSD)"), LimitState.FULL, LimitState.FULL),
    LimitRow(StudioText.t("Sleep staging"), LimitState.FULL, LimitState.FULL),
    LimitRow(StudioText.t("Recovery & strain"), LimitState.FULL, LimitState.FULL),
    // Worked out on the phone from the R-R stream on every model and shown as a normal vital (#1331 blanks it).
    LimitRow(StudioText.t("Respiratory rate"), LimitState.FULL, LimitState.FULL),
    LimitRow(StudioText.t("Stress (on-device)"), LimitState.FULL, LimitState.FULL),
    LimitRow(StudioText.t("Workout detection"), LimitState.FULL, LimitState.FULL),
    LimitRow(StudioText.t("Skin temperature"), LimitState.PARTIAL, LimitState.FULL),
    LimitRow(StudioText.t("Steps"), LimitState.PARTIAL, LimitState.FULL),
    LimitRow(StudioText.t("Blood oxygen (SpO₂ %)"), LimitState.NONE, LimitState.FULL),
    // The electrodes sit in the MG's clasp; a plain 5.0 has none.
    LimitRow(StudioText.t("ECG"), LimitState.NONE, LimitState.NONE, mg = LimitState.FULL),
    LimitRow(StudioText.t("Blood pressure"), LimitState.NONE, LimitState.NONE),
)

@Composable
fun NoopLimitationsScreen() {
    ScreenScaffold(
        title = stringResource(R.string.nav_noop_limitations),
        subtitle = StudioText.t("What NOOP reads from each strap, worked out on this device without an account."),
    ) {
        LimitTableCard()
        LegendCard()
    }
}

@Composable
private fun LimitTableCard() {
    val rows = limitRows()
    NoopCard(padding = 20.dp) {
        Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Overline(uiString(R.string.fsw2_lim_title))
            // Column header.
            Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(uiString(R.string.l10n_whoop_model_comparison_screen_feature_ad565d9d), style = NoopType.caption, color = Palette.textTertiary, modifier = Modifier.weight(1f))
                Text("4.0", style = NoopType.caption, color = Palette.textTertiary, textAlign = TextAlign.Center, modifier = Modifier.width(48.dp))
                Text("5.0", style = NoopType.caption, color = Palette.textTertiary, textAlign = TextAlign.Center, modifier = Modifier.width(48.dp))
                Text(StudioText.t("MG"), style = NoopType.caption, color = Palette.textTertiary, textAlign = TextAlign.Center, modifier = Modifier.width(48.dp))
            }
            rows.forEachIndexed { idx, row ->
                if (idx > 0) Hairline()
                Row(
                    modifier = Modifier.fillMaxWidth().clearAndSetSemantics {
                        contentDescription = row.spoken
                    },
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(row.feature, style = NoopType.body, color = Palette.textPrimary, modifier = Modifier.weight(1f))
                    SupportCell(row.whoop4)
                    SupportCell(row.whoop5)
                    SupportCell(row.mg)
                }
            }
        }
    }
}

@Composable
private fun LegendCard() {
    NoopCard(padding = 20.dp) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Overline(uiString(R.string.fsw2_lim_legend))
            LegendRow(LimitState.FULL, StudioText.t("NOOP shows it, read from the strap and worked out on this device"))
            LegendRow(LimitState.PARTIAL, StudioText.t("Shown as an estimate on this strap"))
            LegendRow(LimitState.NONE, StudioText.t("Not from this strap. Blood oxygen can also come from a WHOOP or Health export."))
        }
    }
}

@Composable
private fun LegendRow(state: LimitState, label: String) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        SupportCell(state)
        Text(label, style = NoopType.footnote, color = Palette.textSecondary, modifier = Modifier.weight(1f))
    }
}

@Composable
private fun SupportCell(state: LimitState) {
    Box(modifier = Modifier.width(48.dp), contentAlignment = Alignment.Center) {
        when (state) {
            LimitState.FULL -> SupportGlyph(Icons.Filled.Check, Palette.statusPositive, state.spoken)
            LimitState.PARTIAL -> SupportGlyph(Icons.Filled.Remove, Palette.statusWarning, state.spoken)
            LimitState.NONE -> SupportGlyph(Icons.Filled.Close, Palette.textTertiary, state.spoken)
        }
    }
}

@Composable
private fun SupportGlyph(icon: ImageVector, tint: Color, label: String) {
    Icon(icon, contentDescription = label, tint = tint, modifier = Modifier.size(18.dp))
}

@Composable
private fun Hairline() {
    Box(modifier = Modifier.fillMaxWidth().height(1.dp).background(Palette.hairline))
}

/** Spoken support label for the row's accessibility description. */
private val LimitState.spoken: String
    get() = when (this) {
        LimitState.FULL -> StudioText.t("yes")
        LimitState.PARTIAL -> StudioText.t("partly")
        LimitState.NONE -> StudioText.t("no")
    }
