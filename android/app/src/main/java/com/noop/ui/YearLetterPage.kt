package com.noop.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowForward
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.noop.core.CoreMessages

/**
 * The year letter as a page, as the iOS `YearLetterPageView`: the year large, four key figures, then an area each for
 * sleep, Charge and training with a bar per month on a labelled scale, the biggest change and the goals. Words and
 * figures are the core's (`YearLetterPage`); nothing is computed here.
 */
@Composable
internal fun YearLetterBody(page: CoreMessages.YearPage, from: String, date: String, identity: com.noop.core.CoreCoach.Identity?) {
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(16.dp)) {
        Column(Modifier.padding(horizontal = 4.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Column(Modifier.semantics(mergeDescendants = true) { heading() }) {
                Text(page.heading, style = NoopType.headline, color = Palette.textSecondary)
                Text(page.year, style = NoopType.number(56f, FontWeight.Light), color = Palette.textPrimary)
            }
            Row(Modifier.semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                CoachIdentityAvatar(identity, 36.dp)
                Column {
                    Text(from, style = NoopType.subhead.copy(fontWeight = FontWeight.SemiBold), color = Palette.textPrimary)
                    Text(date, style = NoopType.caption, color = Palette.textTertiary)
                }
            }
        }
        page.tiles.chunked(2).forEach { pair ->
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                pair.forEach { tile ->
                    Column(Modifier.weight(1f).clip(RoundedCornerShape(Metrics.cardRadius)).background(Palette.surfaceRaised)
                               .padding(14.dp).semantics(mergeDescendants = true) {},
                           verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Text(tile.label, style = NoopType.caption.copy(fontWeight = FontWeight.SemiBold), color = Palette.textSecondary)
                        Text(tile.value, style = NoopType.number(30f, FontWeight.Normal), color = Palette.textPrimary)
                    }
                }
                if (pair.size == 1) Box(Modifier.weight(1f))
            }
        }
        page.sections.forEach { section ->
            YearCard {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text(section.title, style = NoopType.headline, color = Palette.textPrimary,
                         modifier = Modifier.weight(1f).semantics { heading() })
                    section.chart?.let { Text(it.caption, style = NoopType.caption, color = Palette.textSecondary) }
                }
                section.chart?.let {
                    YearBars(it, when (section.id) {
                        "sleep" -> Palette.restColor
                        "charge" -> Palette.chargeColor
                        else -> Palette.effortColor
                    })
                }
                section.facts.forEach { YearFactRow(it) }
            }
        }
        page.change?.let { c ->
            YearCard(Modifier.semantics(mergeDescendants = true) {}) {
                Column {
                    Text(c.title, style = NoopType.caption.copy(fontWeight = FontWeight.SemiBold), color = Palette.textSecondary)
                    Text(c.measure, style = NoopType.headline, color = Palette.textPrimary)
                }
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                    YearChangeEnd(c.from, c.fromMonth, c.unit)
                    Icon(Icons.AutoMirrored.Rounded.ArrowForward, contentDescription = null, tint = Palette.textTertiary,
                         modifier = Modifier.size(20.dp))
                    YearChangeEnd(c.to, c.toMonth, c.unit)
                }
            }
        }
        if (page.goals.isNotEmpty()) YearCard { page.goals.forEach { YearFactRow(it) } }
        Text(page.basis, style = NoopType.caption, color = Palette.textTertiary, modifier = Modifier.padding(horizontal = 4.dp))
    }
}

@Composable
private fun YearCard(modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) {
    Column(modifier.fillMaxWidth().clip(RoundedCornerShape(Metrics.cardRadius)).background(Palette.surfaceRaised).padding(16.dp),
           verticalArrangement = Arrangement.spacedBy(12.dp), content = content)
}

@Composable
private fun YearFactRow(fact: CoreMessages.YearFact) {
    Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Column(Modifier.weight(1f)) {
            Text(fact.label, style = NoopType.body, color = Palette.textPrimary)
            fact.detail?.let { Text(it, style = NoopType.caption, color = Palette.textTertiary) }
        }
        Text(fact.value, style = NoopType.number(17f, FontWeight.Medium), color = Palette.textPrimary)
    }
}

@Composable
private fun YearChangeEnd(value: String, month: String, unit: String) {
    Column {
        Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(value, style = NoopType.number(30f, FontWeight.Normal), color = Palette.textPrimary,
                 modifier = Modifier.alignByBaseline())
            Text(unit, style = NoopType.caption, color = Palette.textSecondary, modifier = Modifier.alignByBaseline())
        }
        Text(month, style = NoopType.caption, color = Palette.textSecondary)
    }
}

/** A bar per month on a scale with three marks; the highest month in full colour. A month without enough days is a gap. */
@Composable
private fun YearBars(chart: CoreMessages.YearChart, tint: Color) {
    Row(Modifier.fillMaxWidth().clearAndSetSemantics { contentDescription = chart.spoken },
        horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Box(Modifier.fillMaxWidth().height(120.dp)) {
                Column(Modifier.fillMaxWidth().fillMaxHeight(), verticalArrangement = Arrangement.SpaceBetween) {
                    repeat(3) { Box(Modifier.fillMaxWidth().height(1.dp).background(Palette.hairline)) }
                }
                Row(Modifier.fillMaxWidth().fillMaxHeight(), verticalAlignment = Alignment.Bottom,
                    horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                    chart.bars.forEach { bar ->
                        Box(Modifier.weight(1f).fillMaxHeight(), contentAlignment = Alignment.BottomCenter) {
                            bar.share?.let {
                                Box(Modifier.widthIn(max = 24.dp).fillMaxWidth().fillMaxHeight(it.coerceIn(0.025f, 1f))
                                    .clip(RoundedCornerShape(4.dp))
                                    // Opaque underneath, so the scale's middle line stays behind the bars.
                                    .background(Palette.surfaceRaised).background(tint.copy(alpha = if (bar.highest) 1f else 0.5f)))
                            }
                        }
                    }
                }
            }
            Row(horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                chart.bars.forEach {
                    Text(it.label, style = NoopType.footnote, color = Palette.textTertiary, textAlign = TextAlign.Center,
                         maxLines = 1, modifier = Modifier.weight(1f))
                }
            }
        }
        Column(Modifier.height(120.dp), horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.SpaceBetween) {
            chart.axis.forEach { Text(it, style = NoopType.footnote, color = Palette.textTertiary) }
        }
    }
}
