package com.noop.ui.forge.studio

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Checklist
import androidx.compose.material3.Icon
import androidx.compose.material3.Switch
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.noop.core.CoreStudio
import com.noop.core.CoreStudio.int
import com.noop.core.CoreStudio.objects
import com.noop.core.CoreStudio.str
import com.noop.core.CoreStudio.strings
import com.noop.core.StudioText
import com.noop.ui.forge.Forge
import com.noop.ui.forge.ForgeCard
import com.noop.ui.forge.ForgeOverlayPage
import com.noop.ui.forge.ForgeTokens
import com.noop.ui.forge.forgeSwitchColors
import com.noop.ui.forge.resolve
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject

/*
 * Fork (DX23876), Training Studio on Android: iOS `StudioDraftReview.swift` (ui-brief.md §8). A plan the coach wrote,
 * imported or saved as a draft: the coach's idea in its words, each place where its recommendation differs from the
 * wearer's wish with a switch to take it, the season and a week as a board, and what the engine adjusted. Nothing runs
 * until the wearer starts it; Discard archives the draft. The page comes from the core (`studio.entry.draft`).
 *
 * Analysis migration required: no.
 */

/**
 * A draft's review. [plan] is the draft as the shared `StudioPlan` JSON; [onChanged] runs after it was started or
 * discarded, before [onClose]. [onAsk] hands a message to the coach (the wearer's choices on the critiques), null
 * when the coach is off.
 */
@Composable
fun StudioDraftReview(plan: JSONObject, onClose: () -> Unit, onChanged: () -> Unit, onAsk: ((String) -> Unit)? = null) {
    val context = LocalContext.current
    val colors = Forge.colors
    val scope = rememberCoroutineScope()
    // The draft on the page: the critique switches change it here only, as iOS's `@State var plan`.
    var draft by remember(plan) { mutableStateOf(plan) }
    var selected by remember { mutableIntStateOf(0) }
    var begins by remember { mutableStateOf("week") }
    var working by remember { mutableStateOf(false) }
    var model by remember { mutableStateOf<JSONObject?>(null) }
    // What `model` answers: "Start plan" waits until it is the draft and the start day on screen.
    var answered by remember { mutableStateOf<Pair<JSONObject, String>?>(null) }
    var auditOpen by remember { mutableStateOf(false) }
    LaunchedEffect(draft, selected, begins) {
        val asked = draft to begins
        withContext(Dispatchers.IO) {
            CoreStudio.call(context, "studio.entry.draft", JSONObject().put("plan", draft).put("week", selected).put("begins", begins))
        }?.let {
            model = it
            answered = asked
        }
    }

    Column(Modifier.fillMaxSize().background(colors.canvas).statusBarsPadding()) {
        // The bar: the way back and the plan's name inline.
        Box(Modifier.fillMaxWidth().heightIn(min = 44.dp).padding(horizontal = 8.dp)) {
            Box(Modifier.align(Alignment.CenterStart).size(44.dp).clip(CircleShape)
                    .semantics { contentDescription = StudioText.t("Back") }
                    .clickable(role = Role.Button, onClick = onClose), contentAlignment = Alignment.Center) {
                Icon(studioSymbol("chevron.left"), null, tint = studioTint("trainingAccent"))
            }
            Text(model?.optString("title").orEmpty(), style = Forge.type.headline, color = colors.text, maxLines = 1,
                 overflow = TextOverflow.Ellipsis,
                 modifier = Modifier.align(Alignment.Center).padding(horizontal = 52.dp).semantics { heading() })
        }
        Box(Modifier.weight(1f).fillMaxWidth()) {
            val m = model
            if (m != null) {
                Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
                       verticalArrangement = Arrangement.spacedBy(24.dp)) {
                    Origin(m)
                    m.str("notes")?.let { Text(it, style = Forge.type.body, color = colors.text) }
                    val critiques = m.optJSONArray("critiques").objects()
                    if (critiques.isNotEmpty()) {
                        Critiques(critiques, askMessage = m.str("askMessage"), onAsk = onAsk) { index, accepted ->
                            scope.launch {
                                withContext(Dispatchers.IO) {
                                    CoreStudio.call(context, "studio.entry.draftCritique",
                                                    JSONObject().put("plan", draft).put("index", index).put("accepted", accepted))
                                }?.optJSONObject("plan")?.let { draft = it }
                            }
                        }
                    }
                    m.optJSONObject("begin")?.let { begin -> StudioBeginPicker(begin) { begins = it } }
                    StudioSeasonBand(weeks = m.optJSONArray("seasonWeeks").objects(), currentWeek = null,
                                     eventWeek = m.int("eventWeek"), selected = selected,
                                     onSelectedChange = { selected = it })
                    StudioWeekBoard(days = m.optJSONArray("days").objects(), canMove = { _, _ -> false },
                                    today = m.str("today"))
                    Adjusted(m.optJSONArray("findings").strings())
                    Row(Modifier.clickable(role = Role.Button) { auditOpen = true }.padding(vertical = 4.dp),
                        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Icon(Icons.Rounded.Checklist, null, tint = studioTint("trainingAccent"), modifier = Modifier.size(18.dp))
                        Text(StudioText.t("Check the whole plan"), color = studioTint("trainingAccent"),
                             style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold))
                    }
                }
            }
        }
        // Discard and Start plan, pinned at the foot.
        Row(Modifier.fillMaxWidth().background(colors.surface).navigationBarsPadding()
                .padding(horizontal = 16.dp, vertical = 10.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            DraftButton(StudioText.t("Discard"), prominent = false, enabled = !working, modifier = Modifier.weight(1f)) {
                working = true
                scope.launch {
                    withContext(Dispatchers.IO) { CoreStudio.discard(context, draft) }
                    onChanged()
                    onClose()
                }
            }
            DraftButton(StudioText.t("Start plan"), prominent = true,
                        enabled = !working && answered?.first === draft && answered?.second == begins, modifier = Modifier.weight(1f)) {
                val checked = model?.optJSONObject("checked") ?: return@DraftButton
                working = true
                scope.launch {
                    withContext(Dispatchers.IO) { CoreStudio.activate(context, checked) }
                    onChanged()
                    onClose()
                }
            }
        }
    }

    // "Check the whole plan": the audit of the checked plan, as iOS's NavigationLink pushes it.
    val m = model
    if (auditOpen && m != null) {
        val checked = m.optJSONObject("checked")
        val audit = m.optJSONObject("audit")
        if (checked != null && audit != null) {
            ForgeOverlayPage(onDismiss = { auditOpen = false }) {
                StudioAuditView(plan = checked, audit = audit, experience = m.str("experience"), onClose = { auditOpen = false })
            }
        }
    }
}

/** Who wrote the draft: sparkles for the coach and an import, a pencil otherwise. */
@Composable
private fun Origin(m: JSONObject) {
    Row(Modifier.semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Icon(studioSymbol(m.optString("originSymbol")), null, tint = Forge.colors.textSecondary, modifier = Modifier.size(14.dp))
        Text(m.optString("originLine"), color = Forge.colors.textSecondary,
             style = Forge.type.footnote.copy(fontWeight = FontWeight.SemiBold))
    }
}

/** Each place the coach suggests something else, with a switch to take it, and the way to ask it to apply them. */
@Composable
private fun Critiques(critiques: List<JSONObject>, askMessage: String?, onAsk: ((String) -> Unit)?,
                      onToggle: (Int, Boolean) -> Unit) {
    val colors = Forge.colors
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(StudioText.t("Where the coach suggests something else"), style = Forge.type.title2, color = colors.text,
             modifier = Modifier.semantics { heading() })
        critiques.forEachIndexed { index, c ->
            ForgeCard(Modifier.fillMaxWidth(), radius = studioCardRadius) {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Labeled(StudioText.t("Your wish"), c.optString("wish"))
                    Labeled(StudioText.t("Coach"), c.optString("recommendation"))
                    Text(c.optString("why"), style = Forge.type.caption, color = colors.textSecondary)
                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        Text(StudioText.t("Take the coach's suggestion"), style = Forge.type.body, color = colors.text,
                             modifier = Modifier.weight(1f))
                        Switch(c.optBoolean("accepted"), { onToggle(index, it) }, colors = forgeSwitchColors())
                    }
                }
            }
        }
        if (onAsk != null && askMessage != null) {
            DraftButton(StudioText.t("Ask the coach to apply them"), prominent = false, symbol = "sparkles") { onAsk(askMessage) }
        }
    }
}

/** iOS `LabeledContent`: the label leading, the value trailing in the secondary colour. */
@Composable
private fun Labeled(label: String, value: String) {
    Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(label, style = Forge.type.body, color = Forge.colors.text)
        Spacer(Modifier.weight(1f))
        Text(value, style = Forge.type.body, color = Forge.colors.textSecondary, textAlign = TextAlign.End,
             modifier = Modifier.weight(2f, fill = false))
    }
}

/** What the engine adjusted, at most six lines, in a card. */
@Composable
private fun Adjusted(findings: List<String>) {
    if (findings.isEmpty()) return
    ForgeCard(Modifier.fillMaxWidth(), radius = studioCardRadius) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(StudioText.t("Adjusted for you"), style = Forge.type.title2, color = Forge.colors.text,
                 modifier = Modifier.semantics { heading() })
            for (line in findings) Text(line, style = Forge.type.body, color = Forge.colors.textSecondary)
        }
    }
}

/**
 * iOS `.borderedProminent` (Training's orange) or `.bordered` (a quiet fill; Discard's text in red, as its
 * `role: .destructive`); grey text while disabled.
 */
@Composable
private fun DraftButton(text: String, prominent: Boolean, modifier: Modifier = Modifier, enabled: Boolean = true,
                        symbol: String? = null, onClick: () -> Unit) {
    val accent = studioTint("trainingAccent")
    val destructive = !prominent && symbol == null
    val ink = when {
        !enabled -> Forge.colors.textSecondary
        prominent -> studioOnAccent()
        destructive -> ForgeTokens.Color.systemRed.resolve()
        else -> accent
    }
    Row(modifier.clip(RoundedCornerShape(12.dp)).background(if (prominent && enabled) accent else studioFill())
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 12.dp),
        horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
        if (symbol != null) {
            Icon(studioSymbol(symbol), null, tint = ink, modifier = Modifier.size(16.dp))
            Spacer(Modifier.width(6.dp))
        }
        Text(text, color = ink, style = Forge.type.body.copy(fontWeight = if (prominent) FontWeight.SemiBold else FontWeight.Medium))
    }
}
