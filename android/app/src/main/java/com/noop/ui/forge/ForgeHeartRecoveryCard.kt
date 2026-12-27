package com.noop.ui.forge

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.dp
import com.noop.R
import com.noop.core.CoreLongView

/**
 * Heart rate after training over time (wave 2, the long view; iOS `ForgeWorkoutHeartRecovery`), on the Workouts page:
 * how far the pulse fell in the first minute after the recent sessions, the sessions before them beside it, and a small
 * bar per session. The figures are the core's (`longview.hrrHistory`), each with the sessions it rests on; no fitness
 * verdict. Hidden until enough sessions were measured.
 */
@Composable
internal fun ForgeHeartRecoveryCard() {
    val context = LocalContext.current
    val revision by com.noop.core.CoreShadow.dataRevision.collectAsState()
    val recovery by produceState<CoreLongView.Recovery?>(null, revision) {
        value = runCatching {
            val dismissed = dismissedTrainingWorkouts(context)
            core(context) {
                CoreLongView.heartRecovery(com.noop.ui.ProfileStore.from(context).hrMax, dismissed)
            }
        }.getOrNull()
    }
    val r = recovery ?: return
    val recent = r.recentDrop ?: return
    val colors = Forge.colors
    // The newest twenty first-minute drops, oldest on the left.
    val bars = r.sessions.mapNotNull { it.dropOneMinute }.take(20).reversed()
    val top = (bars.maxOrNull() ?: 1).coerceAtLeast(1)
    ForgeCard(Modifier.fillMaxWidth(), contentPadding = ForgeMetrics.space4) {
        Text(stringResource(R.string.forge_lv_hrr_title), style = Forge.type.headline, color = colors.text)
        Spacer(Modifier.height(ForgeMetrics.space2))
        Text(pluralStringResource(R.plurals.forge_lv_hrr_recent, r.recentCount, recent, r.recentCount),
             style = Forge.type.body, color = colors.text)
        r.earlierDrop?.let { earlier ->
            Spacer(Modifier.height(ForgeMetrics.space1))
            Text(pluralStringResource(R.plurals.forge_lv_hrr_earlier, r.earlierCount, r.earlierCount, earlier),
                 style = Forge.type.caption, color = colors.textSecondary)
        }
        if (bars.size >= 2) {
            Spacer(Modifier.height(ForgeMetrics.space3))
            Row(Modifier.fillMaxWidth().height(44.dp).clearAndSetSemantics {},
                horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.Bottom) {
                bars.forEach { drop ->
                    Box(Modifier.weight(1f).fillMaxHeight(), contentAlignment = Alignment.BottomCenter) {
                        Box(Modifier.fillMaxWidth().fillMaxHeight((drop.coerceAtLeast(0).toFloat() / top).coerceIn(0.09f, 1f))
                                .background(colors.effort.copy(alpha = 0.85f), RoundedCornerShape(3.dp)))
                    }
                }
            }
        }
        Spacer(Modifier.height(ForgeMetrics.space2))
        Text(stringResource(R.string.forge_lv_hrr_note), style = Forge.type.caption, color = colors.textTertiary)
    }
}
