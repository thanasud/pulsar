package com.noop.ui.forge

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.noop.core.CoreShadow
import com.noop.core.CoreStrengthRound
import com.noop.core.StudioText
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch

// Fork (DX23876): the strength offers of today in one card, on the Training tab under the plans and on the Strength
// page, as iOS `StrengthOffersCard.swift`: an easier session, a lighter week for a lift that stands still, a set more or
// less for a muscle. Below them what is in force, each with its way back. Nothing changes without a tap.
//
// Analysis migration required: no.

/** What is offered and in force, read once by the page that shows it. */
@Stable
internal class StrengthRoundState(private val context: android.content.Context, private val scope: CoroutineScope) {
    var cards by mutableStateOf<CoreStrengthRound.Cards?>(null)
        private set
    var failed by mutableStateOf(false)
        private set

    suspend fun load() {
        val dismissed = dismissedTrainingWorkouts(context)
        val settings = TrainingStepPrefs.roundArgs(context)
        cards = core(context) { CoreStrengthRound.mirrorSettings(settings); CoreStrengthRound.cards(dismissed) }
    }

    /** One answer to the core, then the page again. */
    fun act(change: () -> Boolean) {
        scope.launch {
            failed = !core(context, change)
            load()
            if (!failed) CoreShadow.noteDataChanged()
        }
    }
}

@Composable
internal fun rememberStrengthRound(): StrengthRoundState {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val state = remember { StrengthRoundState(context.applicationContext, scope) }
    val revision by CoreShadow.dataRevision.collectAsState()
    LaunchedEffect(revision) { state.load() }
    return state
}

@Composable
internal fun StrengthOffersCard(state: StrengthRoundState) {
    val cards = state.cards ?: return
    if (!cards.hasOffer && !cards.hasInForce) return
    ForgeCard(Modifier.fillMaxWidth()) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            cards.day?.let { DayOffer(it, state) }
            cards.stalls.forEachIndexed { i, stall ->
                if (cards.day != null || i > 0) StrengthRule()
                Offer(stall, take = { state.act { CoreStrengthRound.ease(stall) } }, keep = { state.act { CoreStrengthRound.declineStall(stall) } })
            }
            cards.doses.forEachIndexed { i, dose ->
                if (cards.day != null || cards.stalls.isNotEmpty() || i > 0) StrengthRule()
                Offer(dose, take = { state.act { CoreStrengthRound.acceptDose(dose) } }, keep = { state.act { CoreStrengthRound.declineDose(dose) } })
            }
            if (cards.hasInForce) {
                if (cards.hasOffer) StrengthRule()
                Column {
                    cards.taken?.let { (title, line) -> InForce(title, line) { state.act { CoreStrengthRound.takeDayBack() } } }
                    cards.eased.forEach { eased -> InForce(eased.title, eased.line) { state.act { CoreStrengthRound.stopEasing(eased) } } }
                    cards.changedDoses.forEach { dose -> InForce(dose.title, dose.line) { state.act { CoreStrengthRound.resetDose(dose) } } }
                }
            }
            if (state.failed) StrengthNotSaved()
        }
    }
}

@Composable
internal fun StrengthRule() = HorizontalDivider(color = Forge.colors.divider.copy(alpha = 0.5f))

@Composable
private fun DayOffer(day: CoreStrengthRound.Day, state: StrengthRoundState) {
    val accent = strengthAccent()
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        StrengthWords(day.title, day.line)
        day.ways.forEach { way ->
            Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).background(accent.copy(alpha = 0.12f), RoundedCornerShape(14.dp))
                    .clickable(role = Role.Button) { state.act { CoreStrengthRound.takeDay(day, way) } }
                    .padding(horizontal = 14.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.SpaceBetween) {
                // Both words share the row, as iOS's stack does: neither is squeezed into a narrow column by the other.
                Text(way.title, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = accent,
                     modifier = Modifier.weight(1.2f, fill = false))
                Text(way.detail, style = Forge.type.caption, color = Forge.colors.textSecondary, textAlign = TextAlign.End,
                     modifier = Modifier.weight(1f, fill = false).padding(start = 12.dp))
            }
        }
        StrengthButton(StudioText.t("Keep my plan"), Modifier.fillMaxWidth(), tinted = false) {
            state.act { CoreStrengthRound.decline(day.offerId) }
        }
    }
}

@Composable
private fun Offer(item: CoreStrengthRound.Item, take: () -> Unit, keep: () -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        StrengthWords(item.title, item.line)
        val takeIt = StudioText.t("Take it")
        val said = "$takeIt, ${item.title}"
        // "Keep my plan" keeps its words on one line and "Take it" fills the rest; with large text one stands under
        // the other.
        if (LocalDensity.current.fontScale > 1.3f) {
            StrengthButton(takeIt, Modifier.fillMaxWidth(), description = said, onClick = take)
            StrengthButton(StudioText.t("Keep my plan"), Modifier.fillMaxWidth(), tinted = false, onClick = keep)
        } else Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            StrengthButton(takeIt, Modifier.weight(1f), description = said, onClick = take)
            StrengthButton(StudioText.t("Keep my plan"), tinted = false, onClick = keep)
        }
    }
}

@Composable
private fun InForce(title: String, line: String, back: () -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Column(Modifier.weight(1f).semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.text)
            Text(line, style = Forge.type.caption, color = Forge.colors.textSecondary)
        }
        StrengthRowAction(StudioText.t("Take back"), description = StudioText.t("Take back: %@", title), onClick = back)
    }
}

/** The week of a plan whose sets rise: each muscle with its sets now against the plan's, and why in a word. */
@Composable
internal fun StrengthWeekCard(week: CoreStrengthRound.Week) {
    ForgeCard(Modifier.fillMaxWidth()) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(week.title, style = Forge.type.headline, color = Forge.colors.text, modifier = Modifier.weight(1f))
                ExplainerInfoButton(StudioText.t("Where this comes from"), StudioText.t(RISING_SOURCE)) {}
            }
            Text(week.line, style = Forge.type.subhead, color = Forge.colors.textSecondary)
            week.rows.forEach { WeekRow(it) }
        }
    }
}

@Composable
private fun WeekRow(row: CoreStrengthRound.WeekRow) {
    Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Column(Modifier.weight(1f)) {
            Text(row.title, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.text)
            Text(row.reason, style = Forge.type.caption, color = Forge.colors.textSecondary)
        }
        Text(StudioText.t("%lld sets", row.sets), color = Forge.colors.text,
             style = Forge.type.title2.copy(fontWeight = FontWeight.Bold, fontFeatureSettings = "tnum"))
        if (row.sets != row.baseSets) {
            val planned = StudioText.t("%lld in your plan", row.baseSets)
            Text("%+d".format(row.sets - row.baseSets).replace('-', '−'), color = strengthAccent(),
                 style = Forge.type.caption.copy(fontWeight = FontWeight.SemiBold, fontFeatureSettings = "tnum"),
                 modifier = Modifier.semantics { contentDescription = planned })
        }
    }
}

/** iOS `StrengthRoundText.risingSource` and `risingLine`, by their catalogue keys. */
internal const val RISING_SOURCE = "In studies, adding sets every two weeks brought more strength than always doing the same number. More muscle was not clearly shown. One set a week and the limits are Forge's own rule of thumb."
internal const val RISING_LINE = "A muscle that copes gets one set more each week. At its highest week, or after two weeks that were too much, it takes a lighter one."
