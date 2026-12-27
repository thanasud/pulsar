package com.noop.ui.forge

import android.content.Context
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.AddCircle
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.noop.analytics.ClockFormat
import com.noop.core.CoreQuickLog
import com.noop.core.StudioText
import com.noop.ui.ClockPrefs
import com.noop.widget.QuickLogWidgets
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.UUID
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

private class QuickLogged(val item: CoreQuickLog.Item, val scale: Int?, val receipt: CoreQuickLog.Receipt)

/**
 * Mood and medication logged where the plus sheet opens (iOS `ForgeQuickLogCard`): one tap on a face or on a medication
 * the wearer takes enters it for now, and the line below takes it back. The rules are the core's (`QuickLog`), shared
 * with the Log widget. A medication nobody uses yet is not shown; the grid's Medication entry opens the journal.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun ForgeQuickLogCard() {
    val colors = Forge.colors
    val app = LocalContext.current.applicationContext
    val scope = rememberCoroutineScope()
    var items by remember { mutableStateOf(emptyList<CoreQuickLog.Item>()) }
    // Each entry's token for its next tap; a new one once it is stored.
    val tokens = remember { mutableStateMapOf<String, String>() }
    var last by remember { mutableStateOf<QuickLogged?>(null) }
    var failed by remember { mutableStateOf(false) }

    suspend fun load() {
        val board = withContext(Dispatchers.IO) { runCatching { CoreQuickLog.board(app) }.getOrNull() } ?: return
        items = board.items
        board.items.forEach { if (it.id !in tokens) tokens[it.id] = UUID.randomUUID().toString() }
    }
    fun log(item: CoreQuickLog.Item, scale: Int?) {
        val token = tokens[item.id] ?: return
        scope.launch {
            val receipt = withContext(Dispatchers.IO) {
                runCatching {
                    CoreQuickLog.log(app, item.id, token, item.amount, item.unit, scale, current = token,
                                     loggedAt = if (scale == null) item.loggedAt else null)
                }.getOrNull()
            }
            failed = receipt == null
            if (receipt == null) return@launch
            // The second of two quick taps carried the same token: the entry is stored, its undo line stands already.
            if (tokens[item.id] == token) tokens[item.id] = UUID.randomUUID().toString()
            if (receipt.logged) last = QuickLogged(item, scale, receipt)
            load()
            QuickLogWidgets.refreshSoon(app)
        }
    }
    fun undo(taken: QuickLogged) {
        scope.launch {
            // Refused when the entry was changed since; then there is nothing left to take back here either.
            val done = withContext(Dispatchers.IO) { runCatching { CoreQuickLog.undo(app, taken.receipt) }.getOrDefault(false) }
            failed = !done
            if (!done) return@launch
            last = null
            load()
            QuickLogWidgets.refreshSoon(app)
        }
    }
    LaunchedEffect(Unit) { load() }

    val mood = items.firstOrNull { it.id == CoreQuickLog.MOOD }
    val medications = items.filter { it.medication && it.active }
    // The card stands from the first frame, so the sheet does not jump when the entries arrive.
    ForgeCard(Modifier.fillMaxWidth().heightIn(min = 84.dp), contentPadding = 12.dp) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            if (mood != null) Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(StudioText.t("Mood today"), style = Forge.type.caption, color = colors.textSecondary)
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    mood.steps.forEach { step ->
                        val on = mood.scale == step.value
                        Box(Modifier.weight(1f).heightIn(min = 48.dp).clip(CircleShape)
                                .background(if (on) colors.accent.copy(alpha = 0.22f) else Color.Transparent)
                                .semantics { contentDescription = step.word; selected = on }
                                .clickable(role = Role.Button) { log(mood, step.value) }
                                .alpha(if (mood.scale == null || on) 1f else 0.5f),
                            contentAlignment = Alignment.Center) {
                            Text(step.emoji, style = Forge.type.title2)
                        }
                    }
                }
            }
            if (medications.isNotEmpty()) {
                Text(StudioText.t("Medication"), style = Forge.type.caption, color = colors.textSecondary)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space2),
                        verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
                    medications.forEach { item -> MedicationChip(item, second(app, item)) { log(item, null) } }
                }
            }
            val taken = last
            if (failed) {
                Text(StudioText.t("Not saved. Try again."), style = Forge.type.caption,
                     color = ForgeTokens.StrandPalette.statusWarningForeground.resolve())
            } else if (taken != null) Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space2),
                                          verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Rounded.CheckCircle, contentDescription = null, modifier = Modifier.size(18.dp),
                     tint = ForgeTokens.StrandPalette.statusPositive.resolve())
                val word = taken.scale?.let { v -> taken.item.steps.firstOrNull { it.value == v }?.word } ?: taken.item.detail
                Text(StudioText.t("Logged: %@", listOfNotNull(taken.item.name, word).joinToString(", ")),
                     Modifier.weight(1f), style = Forge.type.caption, color = colors.text, maxLines = 2)
                Box(Modifier.heightIn(min = 48.dp).clickable(role = Role.Button) { undo(taken) }.padding(horizontal = ForgeMetrics.space2),
                    contentAlignment = Alignment.Center) {
                    Text(StudioText.t("Undo"), style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = colors.accent)
                }
            }
        }
    }
}

@Composable
private fun MedicationChip(item: CoreQuickLog.Item, second: String?, onClick: () -> Unit) {
    val colors = Forge.colors
    Row(Modifier.heightIn(min = 48.dp).clip(CircleShape).background(colors.surfaceTop)
            .clickable(role = Role.Button, onClick = onClick).padding(horizontal = 14.dp, vertical = 4.dp),
        horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space2), verticalAlignment = Alignment.CenterVertically) {
        Icon(if (item.logged) Icons.Rounded.CheckCircle else Icons.Rounded.AddCircle,
             contentDescription = if (item.logged) StudioText.t("Logged") else null, tint = colors.accent, modifier = Modifier.size(18.dp))
        Column {
            Text(item.name, style = Forge.type.subhead.copy(fontWeight = FontWeight.Medium), color = colors.text)
            second?.let { Text(it, style = Forge.type.caption, color = colors.textSecondary) }
        }
    }
}

/** The amount a tap enters, then when it was logged today: "30 mg · 08:12". */
private fun second(context: Context, item: CoreQuickLog.Item): String? {
    val time = item.loggedAt?.takeIf { item.logged }?.let {
        SimpleDateFormat(ClockFormat.hourMinutePattern(ClockPrefs.uses24Hour(context)), Locale.getDefault()).format(Date(it * 1000L))
    }
    return listOfNotNull(item.detail, time, item.tally).joinToString(" · ").ifEmpty { null }
}
