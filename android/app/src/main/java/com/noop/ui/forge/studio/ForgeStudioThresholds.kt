package com.noop.ui.forge.studio

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.noop.core.CoreSensors
import com.noop.core.CoreStudio.str
import com.noop.core.CoreStudio.strings
import com.noop.core.StudioText
import com.noop.ui.forge.ExplainerInfoButton
import com.noop.ui.forge.Forge
import com.noop.ui.forge.ForgeCard
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject

/*
 * Fork (DX23876): thresholds learned from training, each an offer the wearer accepts or declines (iOS
 * `LearnedThresholdsView.swift`). Nothing changes without a yes. An accepted value reaches the plan like a typed one.
 */

/**
 * [setup] is the plan's. [offersOnly]: only what waits for an answer and no filled button, for a page about something
 * else. [missing]: also why a value is still missing. [onChanged] runs after an answer.
 */
@Composable
fun LearnedThresholdsView(setup: JSONObject?, offersOnly: Boolean = false, missing: Boolean = false, onChanged: () -> Unit = {}) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var learned by remember { mutableStateOf(emptyList<JSONObject>()) }
    var revision by remember { mutableIntStateOf(0) }
    LaunchedEffect(setup?.toString(), revision) { learned = withContext(Dispatchers.IO) { CoreSensors.thresholds(context, setup) } }
    fun answer(act: () -> Unit) {
        scope.launch { withContext(Dispatchers.IO) { act() }; revision++; onChanged() }
    }
    val shown = learned.filter { it.optJSONObject("card")?.let { c -> !offersOnly || c.str("accept") != null } == true }
    val firstOffer = shown.firstOrNull { it.optJSONObject("card")?.str("accept") != null }
    for (l in shown) {
        ThresholdOfferCard(l.optJSONObject("card") ?: continue, filled = !offersOnly && l === firstOffer,
                           onAnswer = { yes -> l.optJSONObject("offer")?.let { answer { CoreSensors.answer(context, it, yes) } } },
                           onClear = { answer { CoreSensors.clear(context, l.optString("kind")) } })
    }
    val open = learned.filter { it.str("missing") != null && it.optJSONObject("card") == null }
    if (missing && open.isNotEmpty()) {
        ForgeCard(Modifier.fillMaxWidth()) {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                for (l in open) Column(Modifier.semantics(mergeDescendants = true) {}) {
                    Text(l.optString("name"), style = Forge.type.body, color = Forge.colors.text)
                    Text(l.optString("missing"), style = Forge.type.caption, color = Forge.colors.textSecondary)
                }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ThresholdOfferCard(c: JSONObject, filled: Boolean, onAnswer: (Boolean) -> Unit, onClear: () -> Unit) {
    ForgeCard(Modifier.fillMaxWidth()) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(c.optString("title"), Modifier.weight(1f).semantics { heading() }, style = Forge.type.headline, color = Forge.colors.text)
                ExplainerInfoButton(c.optString("title"), c.optJSONArray("info").strings().joinToString("\n\n")) {}
            }
            Row(Modifier.semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(c.optString("value"), Modifier.alignByBaseline(), style = Forge.type.title1.copy(fontWeight = FontWeight.Bold), color = Forge.colors.text)
                if (c.optBoolean("estimate")) {
                    Text(StudioText.t("Estimate"), Modifier.alignByBaseline(), style = Forge.type.caption, color = Forge.colors.textSecondary)
                }
            }
            Text(c.optString("detail"), style = Forge.type.body, color = Forge.colors.textSecondary)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                c.str("accept")?.let { SessionCapsuleButton(it, prominent = filled, minHeight = 48.dp) { onAnswer(true) } }
                c.str("decline")?.let { SessionCapsuleButton(it, prominent = false, minHeight = 48.dp) { onAnswer(false) } }
                c.str("clear")?.let { SessionCapsuleButton(it, prominent = false, minHeight = 48.dp, onClick = onClear) }
            }
        }
    }
}
