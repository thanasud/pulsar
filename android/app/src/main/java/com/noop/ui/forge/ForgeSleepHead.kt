package com.noop.ui.forge

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Bedtime
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.noop.R
import com.noop.core.CoreRead
import com.noop.data.DailyMetric
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlin.math.roundToInt

/**
 * The head of the Sleep page, as iOS's `ForgeSleepHead`: the night in words. Time asleep large, the gap to the need
 * under it as a chip, the usual beside, and Rest as a ring on the right. While last night is still syncing or being
 * worked out the head says so on its first line and keeps the night it has below. The gap is the core's
 * (`SleepNeedGap`), so it names the same minutes as iOS for the same night and need.
 */
@Composable
internal fun ForgeSleepHead(viewModel: com.noop.ui.AppViewModel, night: CoreRead.Night, rest: Double?,
                            needMin: Double, days: List<DailyMetric>, latestWakeTs: Long?, isLastNight: Boolean,
                            onDuration: () -> Unit, onRest: () -> Unit) {
    val colors = Forge.colors
    val asleep = SleepSummary.of(night).asleepMin.toDouble()
    val gap by produceState<Int?>(null, asleep, needMin) {
        value = withContext(Dispatchers.IO) { com.noop.core.CoreForgeDisplay.needGap(asleep, needMin) }
    }
    val facts = rememberNightFacts(night, days)
    val typical = facts?.typicalAsleepMin
    val overline = stringResource(if (isLastNight) R.string.forge_sh_asleep_last_night else R.string.forge_sleep_duration_tile)
    ForgeCard(Modifier.fillMaxWidth(), contentPadding = 16.dp) {
        Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
            SleepFreshnessCard(viewModel, latestWakeTs, embedded = true)
            Row(verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f).clickable(role = Role.Button, onClick = onDuration),
                       verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(overline, style = Forge.type.subhead, color = colors.textSecondary)
                    if (asleep > 0) {
                        Row(verticalAlignment = Alignment.Bottom) {
                            Text(TodayTimeline.hoursMinutes(asleep), maxLines = 1, color = colors.text,
                                 style = Forge.type.heroNumber.copy(fontSize = 46.sp, lineHeight = 50.sp))
                            Spacer(Modifier.width(4.dp))
                            Text(stringResource(R.string.forge_goals_u_h), color = colors.textSecondary,
                                 style = Forge.type.title2.copy(fontWeight = FontWeight.Medium),
                                 modifier = Modifier.padding(bottom = 6.dp))
                        }
                        if (needMin.isFinite() && needMin > 0) {
                            Text(stringResource(R.string.l10n_coupled_screen_hoursminutes_needmin_needed_7fc1eb15,
                                durationWords(needMin.roundToInt())), style = Forge.type.subhead, color = colors.text)
                        }
                        gap?.let { g ->
                            // A chip under the duration: the night's verdict against its need, read before anything else.
                            val words = when {
                                g == 0 -> stringResource(R.string.forge_sh_on_need)
                                g > 0 -> stringResource(R.string.forge_sh_more, durationWords(g))
                                else -> stringResource(R.string.forge_sh_short, durationWords(-g))
                            }
                            Text(words, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = colors.rest,
                                 modifier = Modifier.background(colors.rest.copy(alpha = 0.14f), CircleShape)
                                     .padding(horizontal = 12.dp, vertical = 6.dp))
                        }
                        typical?.let {
                            Text(usualText(TodayTimeline.hoursMinutes(it) + " h", facts?.typicalAsleepNights ?: 0),
                                 style = Forge.type.caption, color = colors.textSecondary)
                        }
                    } else {
                        Text(stringResource(R.string.forge_sh_none), style = Forge.type.body, color = colors.textSecondary)
                    }
                }
                Spacer(Modifier.width(8.dp))
                HeadRestRing(rest, Modifier.clickable(role = Role.Button, onClick = onRest))
            }
            if (rest != null && (gap ?: 0) < 0 && !com.noop.data.DeviceBrandCatalog.isOura(viewModel.activeStrapId)) {
                Text(stringResource(R.string.forge_rest_context), style = Forge.type.caption, color = colors.textSecondary)
            }
        }
    }
}

/** Rest as a small ring for the head, as iOS's `ForgeHeadRestRing`: the score in the middle, its word under the name. */
@Composable
private fun HeadRestRing(rest: Double?, modifier: Modifier = Modifier) {
    val colors = Forge.colors
    val fraction = ((rest ?: 0.0) / 100).coerceIn(0.0, 1.0).toFloat()
    val word = rest?.let { stringResource(RestWord.of(it)) } ?: stringResource(R.string.forge_sh_not_scored)
    val name = stringResource(R.string.forge_rest)
    Column(modifier.semantics { contentDescription = listOfNotNull(name, rest?.roundToInt()?.toString(), word).joinToString(", ") },
           horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Box(Modifier.size(68.dp), contentAlignment = Alignment.Center) {
            Canvas(Modifier.size(68.dp)) {
                val stroke = 8.dp.toPx()
                val inset = stroke / 2
                val arcSize = androidx.compose.ui.geometry.Size(size.width - stroke, size.height - stroke)
                val topLeft = androidx.compose.ui.geometry.Offset(inset, inset)
                drawArc(colors.rest.copy(alpha = 0.16f), 0f, 360f, false, topLeft, arcSize, style = Stroke(stroke))
                if (fraction > 0f) {
                    drawArc(Brush.sweepGradient(listOf(colors.rest.copy(alpha = 0.65f), colors.rest)), -90f, 360f * fraction,
                            false, topLeft, arcSize, style = Stroke(stroke, cap = StrokeCap.Round))
                }
            }
            if (rest != null) {
                Text(rest.roundToInt().toString(), style = Forge.type.heroNumber.copy(fontSize = 22.sp, lineHeight = 24.sp),
                     color = colors.text, maxLines = 1)
            } else {
                Icon(Icons.Rounded.Bedtime, contentDescription = null, tint = colors.textTertiary, modifier = Modifier.size(20.dp))
            }
        }
        Text(name, style = Forge.type.caption.copy(fontWeight = FontWeight.SemiBold), color = colors.text, maxLines = 1)
        Text(word, style = Forge.type.caption.copy(fontSize = 11.sp), color = colors.textSecondary, maxLines = 1)
    }
}
