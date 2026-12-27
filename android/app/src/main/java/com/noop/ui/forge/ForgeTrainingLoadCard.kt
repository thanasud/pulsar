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
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.BarChart
import androidx.compose.material.icons.rounded.DirectionsRun
import androidx.compose.material.icons.rounded.FavoriteBorder
import androidx.compose.material.icons.rounded.FitnessCenter
import androidx.compose.material.icons.rounded.Warning
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.noop.R
import com.noop.core.CoreRead
import com.noop.core.CoreTrainingLoad
import com.noop.core.StudioText
import com.noop.ui.ProfileStore
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** The parts of a lane's scale, less to much more, with the word that stands under each. */
private val BANDS = listOf("below" to "less", "usual" to "usual", "higher" to "more", "muchHigher" to "much more")

/**
 * Today's Training load card, as iOS's `ForgeTrainingLoadLanes`: one block per lane with a hairline between them. A block
 * says the lane and its verdict, both in text colour, and shows where the week stands on one scale over the full width
 * with the word of each part under it; only the dot and the part it stands in are coloured. Amounts, the change in
 * percent, the eight weeks and the coverage are on the Training Load page the card opens.
 */
@Composable
internal fun TodayTrainingLoadForge(onOpenAll: () -> Unit) {
    val context = LocalContext.current
    // Read again after each analysis pass, so a workout synced while Today stays open shows in the lanes.
    val coreRevision by com.noop.core.CoreShadow.dataRevision.collectAsState()
    val key = "today.w.trainingLoad.${com.noop.ui.logicalDayNow()}"
    val output by produceCachedState<CoreTrainingLoad.Output?>(key, null, coreRevision) {
        withContext(Dispatchers.IO) {
            CoreRead.open(context)
            val profile = ProfileStore.from(context)
            CoreTrainingLoad.read(profile.hrMax.toDouble(), profile.sex, dismissedTrainingWorkouts(context))
        }
    }
    if (!ForgeDesign.preview) { output?.let { ClassicTrainingLoad(it, onOpenAll) }; return }
    val accent = ForgeTokens.StrandPalette.forgeTrainingAccent.resolve()
    ForgeCard(Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = onOpenAll)) {
        ForgeTileHeader(stringResource(R.string.forge_tl_title), Icons.Rounded.BarChart, accent)
        Spacer(Modifier.height(ForgeMetrics.space3))
        val o = output
        // A lane with nothing logged in its window has nothing to compare and is left out, as on iOS.
        val lanes = if (o == null) emptyList() else listOf(
            Triple(TrainingLane.Strength, o.strength, o.strengthVerdict),
            Triple(TrainingLane.Cardio, o.cardio, o.cardioVerdict)).filter { it.second.possibleCount > 0 }
        when {
            o == null && !ForgeTabCache.isRead(key) -> LanesLoading()
            o == null || lanes.isEmpty() ->
                ForgeTileEmpty(null, stringResource(R.string.forge_tl_empty_today), accent)
            else -> Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                lanes.forEachIndexed { index, (lane, reading, verdict) ->
                    if (index > 0) Box(Modifier.fillMaxWidth().height(ForgeMetrics.hairline).background(Forge.colors.divider.copy(alpha = 0.5f)))
                    LaneBlock(lane, reading, if (reading.band == null) null else verdict, o.scaleWidths)
                }
                when (o.recoveryState) {
                    "holding" -> RecoveryLine(StudioText.t("Recovery is keeping up"), Icons.Rounded.FavoriteBorder, Forge.colors.textSecondary)
                    "strained" -> RecoveryLine(StudioText.t("Recovery is lagging behind"), Icons.Rounded.Warning, TrainingTint.warningForeground)
                }
            }
        }
    }
}

@Composable
private fun LaneBlock(lane: TrainingLane, reading: CoreTrainingLoad.Lane, verdict: CoreTrainingLoad.Verdict?, widths: List<Double>) {
    val colors = Forge.colors
    val name = lane.title
    val said = verdict?.let { if (it.kind == "status") statusLabel(it.value) else bandLabel(it.value) }
        ?: StudioText.t("Learning your usual")
    val word = BANDS.firstOrNull { it.first == reading.band }?.let { StudioText.t(it.second) }
    val spoken = listOfNotNull(name, said, word).joinToString(", ")
    // Amber is kept for the one part that asks for care, "much more"; every other part takes the lane's own colour.
    val mark = if (reading.band == "muchHigher") TrainingTint.amber else lane.color
    val shares = if (widths.size == BANDS.size) widths else List(BANDS.size) { 1.0 / BANDS.size }
    Column(Modifier.fillMaxWidth().clearAndSetSemantics { contentDescription = spoken },
           verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(if (lane == TrainingLane.Strength) Icons.Rounded.FitnessCenter else Icons.Rounded.DirectionsRun,
                 contentDescription = null, tint = lane.color, modifier = Modifier.size(18.dp))
            Spacer(Modifier.width(ForgeMetrics.space2))
            Text(name, style = Forge.type.subhead, color = colors.text)
            Text(said, style = if (verdict == null) Forge.type.caption else Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold),
                 color = if (verdict == null) colors.textSecondary else colors.text, textAlign = TextAlign.End,
                 modifier = Modifier.weight(1f).padding(start = ForgeMetrics.space2))
        }
        LaneScaleBar(shares, BANDS.indexOfFirst { it.first == reading.band }, reading.scalePosition, mark)
        // The four words under their parts. At the largest text sizes only the current one, which then has the full width.
        if (LocalDensity.current.fontScale >= 1.5f) {
            word?.let { Text(it, style = Forge.type.caption, color = colors.text) }
        } else Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(2.dp)) {
            BANDS.forEachIndexed { i, (band, key) ->
                Text(StudioText.t(key), style = Forge.type.caption,
                     color = if (band == reading.band) colors.text else colors.textTertiary,
                     modifier = Modifier.weight(shares[i].toFloat()))
            }
        }
    }
}

/** The scale: four parts on one line, the current one coloured, and the dot where the lane stands. */
@Composable
private fun LaneScaleBar(shares: List<Double>, current: Int, position: Double?, mark: Color) {
    val track = Forge.colors.textTertiary.copy(alpha = 0.3f)
    val ring = Forge.colors.surface
    Canvas(Modifier.fillMaxWidth().height(14.dp)) {
        val gap = 2.dp.toPx()
        val bar = 8.dp.toPx()
        val usable = size.width - gap * (shares.size - 1)
        var x = 0f
        shares.forEachIndexed { i, share ->
            val w = (usable * share).toFloat()
            drawRoundRect(if (i == current) mark else track, Offset(x, (size.height - bar) / 2), Size(w, bar), CornerRadius(bar / 2))
            x += w + gap
        }
        if (position != null) {
            val r = size.height / 2
            val cx = (size.width * position.toFloat()).coerceIn(r, maxOf(r, size.width - r))
            drawCircle(ring, r, Offset(cx, r))
            drawCircle(mark, r - 2.dp.toPx(), Offset(cx, r))
        }
    }
}

@Composable
private fun RecoveryLine(text: String, icon: ImageVector, tint: Color) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(16.dp))
        Spacer(Modifier.width(ForgeMetrics.space2))
        Text(text, style = Forge.type.caption, color = Forge.colors.textSecondary)
    }
}

@Composable
private fun LanesLoading() {
    val loading = stringResource(R.string.forge_a_loading)
    Column(Modifier.fillMaxWidth().clearAndSetSemantics { contentDescription = loading },
           verticalArrangement = Arrangement.spacedBy(14.dp)) {
        repeat(2) {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                ForgeLoadingBar(120.dp, 14.dp); ForgeLoadingBar(260.dp, 8.dp)
            }
        }
    }
}

/** The shipped design's section: TRAINING LOAD with "All", then the two lane cards. */
@Composable
private fun ClassicTrainingLoad(o: CoreTrainingLoad.Output, onOpenAll: () -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(R.string.forge_tl_title), style = Forge.type.overline,
                 color = Forge.sceneInk.secondary, modifier = Modifier.weight(1f))
            Text(stringResource(R.string.forge_momentum_all), style = Forge.type.caption, color = Forge.colors.accent,
                 modifier = Modifier.clickable(role = Role.Button, onClick = onOpenAll))
        }
        HeroLanes(o)
    }
}
