package com.noop.ui.forge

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
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.TravelExplore
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.noop.R
import com.noop.core.StudioText
import com.noop.ui.AppViewModel
import com.noop.ui.InsightsHubViewModel
import com.noop.ui.InsightsOutcome
import com.noop.ui.behaviourTint
import com.noop.ui.journalSymbol
import kotlin.math.abs
import kotlin.math.roundToInt

/** Rows per group: the card names the strongest, the page it opens lists them all. */
private const val PER_GROUP = 2

/**
 * Today's "What moves your Charge" card, as iOS's `ForgeWhatWorksWidget`: the journal habits that moved Charge the most in
 * two groups, what helps and what costs, each habit with its own symbol, the difference in words and a bar from the left
 * on one scale both groups share. Two habits stay two rows even where their names are close; only the journal itself
 * merges entries. The ranking is the one the Insights page draws, which the card opens.
 */
@Composable
internal fun TodayWhatWorksForge(viewModel: AppViewModel, onOpen: () -> Unit) {
    val colors = Forge.colors
    val context = LocalContext.current
    val days by viewModel.recentDays.collectAsState()
    val hub = remember { InsightsHubViewModel() }
    val state by hub.state.collectAsState()
    LaunchedEffect(days) { hub.load(context.applicationContext, viewModel, days) }
    val ranked = remember(state) { hub.rankFor(state, InsightsOutcome.Recovery) }
    // A difference that rounds to nothing neither helps nor costs.
    val moving = ranked.filter { abs(it.points) >= 0.5 }
    val helps = moving.filter { it.points > 0 }.take(PER_GROUP)
    val costs = moving.filter { it.points < 0 }.take(PER_GROUP)
    ForgeCard(Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = onOpen)) {
        ForgeTileHeader(StudioText.t("What moves your Charge"), Icons.Rounded.TravelExplore, colors.charge)
        Spacer(Modifier.height(ForgeMetrics.space3))
        when {
            helps.isEmpty() && costs.isEmpty() && !state.loaded -> ForgeLinesLoading(3)
            helps.isEmpty() && costs.isEmpty() -> ForgeTileEmpty(null,
                if (ranked.isEmpty()) stringResource(R.string.forge_ww_empty)
                else StudioText.t("None of your habits clearly moves your Charge yet."), colors.charge)
            else -> {
                val widest = (helps + costs).maxOf { abs(it.points) }
                Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
                    if (helps.isNotEmpty()) Group(StudioText.t("Helps"), helps, colors.charge, widest)
                    if (helps.isNotEmpty() && costs.isNotEmpty()) {
                        Box(Modifier.fillMaxWidth().height(ForgeMetrics.hairline).background(colors.divider))
                    }
                    if (costs.isNotEmpty()) Group(StudioText.t("Costs"), costs, colors.effort, widest)
                }
            }
        }
    }
}

/** The stored difference in Charge points, adjusted for the day's strain, sleep and weekend. */
private val InsightsHubViewModel.Mover.points: Double get() = row.shownDelta ?: 0.0

@Composable
private fun Group(title: String, rows: List<InsightsHubViewModel.Mover>, tint: Color, widest: Double) {
    val colors = Forge.colors
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(title, style = Forge.type.caption, color = colors.textSecondary)
        rows.forEach { r ->
            Column(Modifier.semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(6.dp)) {
                val amount = StudioText.t("%lld Charge points", abs(r.points).roundToInt())
                val bold = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold)
                val stacked = LocalDensity.current.fontScale >= 1.5f
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(journalSymbol(r.symbol), contentDescription = null, tint = behaviourTint(r.lookKey),
                         modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(ForgeMetrics.space2))
                    Text(r.name, style = Forge.type.subhead, color = colors.text, modifier = Modifier.weight(1f))
                    if (!stacked) {
                        Spacer(Modifier.width(ForgeMetrics.space2))
                        Text(amount, style = bold, color = colors.text)
                    }
                }
                if (stacked) Text(amount, style = bold, color = colors.text, modifier = Modifier.padding(start = 26.dp))
                Box(Modifier.fillMaxWidth((abs(r.points) / widest).toFloat().coerceIn(0.02f, 1f)).height(6.dp)
                        .background(tint, CircleShape))
            }
        }
    }
}
