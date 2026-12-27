package com.noop.ui.forge

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ArrowDownward
import androidx.compose.material.icons.rounded.ArrowUpward
import androidx.compose.material.icons.rounded.Bedtime
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.Hotel
import androidx.compose.material.icons.rounded.Spa
import androidx.compose.material.icons.rounded.SwapHoriz
import androidx.compose.material.icons.rounded.Thunderstorm
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.noop.R
import com.noop.core.CoreRead
import com.noop.core.CoreTrendsChange
import com.noop.core.CoreTrendsPage
import com.noop.ui.KeyMetric
import com.noop.ui.Palette
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * Today's "What changed" card, as iOS's `ForgeChangesWidget`: the last seven days against the seven before in a word
 * and the three measures that moved most with their before and now, each with its plain symbol. The measures, their
 * verdicts, the lead and the values as printed are the shared core's (`CoreTrendsChange`). The card opens Trends and
 * each measure its own page, as on iOS.
 */
@Composable
internal fun TodayChangesForge(viewModel: com.noop.ui.AppViewModel, onOpen: () -> Unit) {
    val strapId = viewModel.activeStrapId
    var measure by remember { mutableStateOf<CoreTrendsChange.Row?>(null) }
    val context = LocalContext.current
    val colors = Forge.colors
    val coreRevision by com.noop.core.CoreShadow.dataRevision.collectAsState()
    val today = com.noop.ui.logicalDayNow()
    // Opens on the rows it held when Today was last shown (of this strap and day), and reads again behind them.
    val summary by produceCachedState<CoreTrendsChange.Summary?>("today.w.changes.$strapId.$today", null, coreRevision) {
        withContext(Dispatchers.IO) { CoreRead.open(context); CoreTrendsChange.summary(7) }
    }
    ForgeCard(Modifier.fillMaxWidth().clickable(onClick = onOpen)) {
        ForgeTileHeader(stringResource(R.string.forge_w_changes), Icons.Rounded.SwapHoriz, colors.charge)
        Spacer(Modifier.height(ForgeMetrics.space3))
        val loaded = summary
        if (loaded == null || loaded.rows.isEmpty()) {
            if (loaded != null) ForgeTileEmpty(null, stringResource(R.string.forge_ch_wait), colors.charge)
            // Before the first read: quiet bars where the headline and the rows will be (W2-7).
            else ForgeLinesLoading(3)
            return@ForgeCard
        }
        val lead = loaded.lead?.title.orEmpty()
        val (title, detail) = when (loaded.headline) {
            CoreTrendsChange.Headline.Strong -> R.string.forge_ch_strong to stringResource(R.string.forge_ch_strong_d, lead)
            CoreTrendsChange.Headline.Tougher -> R.string.forge_ch_tough to stringResource(R.string.forge_ch_tough_d, lead)
            CoreTrendsChange.Headline.Mixed -> R.string.forge_ch_mixed to stringResource(R.string.forge_ch_mixed_d, lead)
            CoreTrendsChange.Headline.Steady -> R.string.forge_ch_steady to stringResource(R.string.forge_ch_steady_d)
        }
        Text(stringResource(title), style = Forge.type.title2.copy(fontWeight = FontWeight.Bold), color = colors.text)
        Text(detail, style = Forge.type.caption, color = colors.textSecondary)
        Spacer(Modifier.height(ForgeMetrics.space2))
        val moved = loaded.rows.filter { it.verdict == CoreTrendsChange.Verdict.Better || it.verdict == CoreTrendsChange.Verdict.Worse }.take(3)
        moved.forEachIndexed { i, row ->
            if (i > 0) Box(Modifier.fillMaxWidth().height(0.5.dp).background(colors.divider))
            val better = row.verdict == CoreTrendsChange.Verdict.Better
            Row(Modifier.clickable(role = Role.Button) { measure = row }.semantics(mergeDescendants = true) {}.padding(vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically) {
                Icon(changeIcon(row.key, up = row.change > 0), contentDescription = null, tint = changeTint(row.key),
                     modifier = Modifier.size(18.dp))
                Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                    Text(row.title, style = Forge.type.subhead.copy(fontWeight = FontWeight.Medium), color = colors.text, maxLines = 2)
                    Text(stringResource(R.string.forge_ch_from_to, row.before, row.now),
                         style = Forge.type.captionNumber, color = colors.textSecondary, maxLines = 2)
                }
                Icon(if (row.change > 0) Icons.Rounded.ArrowUpward else Icons.Rounded.ArrowDownward,
                     contentDescription = stringResource(if (better) R.string.forge_ch_better else R.string.forge_ch_worse),
                     tint = if (better) colors.charge else colors.effort, modifier = Modifier.size(14.dp))
                Icon(Icons.Rounded.ChevronRight, null, tint = colors.textTertiary, modifier = Modifier.padding(start = 6.dp).size(16.dp))
            }
        }
    }
    val opened = measure
    ForgeMeasurePage(opened?.let { CoreTrendsPage.Link(it.key, it.source) }, viewModel, title = opened?.title.orEmpty()) { measure = null }
}

/** A measure's symbol by its catalogue key, as iOS's `TrendIllustration.symbol`. */
private fun changeIcon(key: String, up: Boolean): ImageVector = when (key) {
    "recovery" -> KeyMetric.CHARGE.icon
    "hrv" -> KeyMetric.HRV.icon
    "rhr" -> KeyMetric.RESTING_HR.icon
    "sleep_total_min" -> Icons.Rounded.Bedtime
    "sleep_consistency" -> Icons.Rounded.Hotel
    "stress" -> if (up) Icons.Rounded.Thunderstorm else Icons.Rounded.Spa
    "steps" -> KeyMetric.STEPS.icon
    "strain" -> KeyMetric.EFFORT.icon
    "resp_rate" -> KeyMetric.RESPIRATORY.icon
    else -> KeyMetric.WEIGHT.icon
}

@Composable
private fun changeTint(key: String): Color = when (key) {
    "recovery" -> KeyMetric.CHARGE.tileTint()
    "hrv" -> KeyMetric.HRV.tileTint()
    "rhr" -> KeyMetric.RESTING_HR.tileTint()
    "sleep_total_min", "sleep_consistency" -> Forge.colors.rest
    "stress" -> Palette.metricCyan
    "steps" -> KeyMetric.STEPS.tileTint()
    "strain" -> KeyMetric.EFFORT.tileTint()
    "resp_rate" -> KeyMetric.RESPIRATORY.tileTint()
    else -> KeyMetric.WEIGHT.tileTint()
}
