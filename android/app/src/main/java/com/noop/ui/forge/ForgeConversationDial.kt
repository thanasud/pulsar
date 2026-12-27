package com.noop.ui.forge

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.selection.selectable
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.dp
import com.noop.R
import com.noop.core.CoreConversation
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

// "How much should Forge say?" (plan "lebendig", step 3; iOS `ConversationDialView`): the wearer's one dial over
// everything the app says on its own, a week's pause and every voice with when it last spoke and its own switch. The
// page reads and writes the shared conversation ledger through the core (`conversation.voices`, `.setVoice`, `.pause`,
// `.setPreference`); the voices' names, lines and "last" words come worded from the core, so both phones say the same.

private val levels = listOf("quiet", "important", "companion")
private val switchStates = listOf("on", "rarer", "off")

/** The voices page under its own title. */
@Composable
internal fun ForgeConversationDialPage(onBack: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var page by remember { mutableStateOf<CoreConversation.Page?>(null) }
    var generation by remember { mutableStateOf(0) }
    var read by remember { mutableStateOf(false) }

    LaunchedEffect(generation) {
        page = withContext(Dispatchers.IO) { CoreConversation.voices(context) }
        read = true
    }

    /** Writes one choice, then reads the page again, so what it shows is what the ledger holds. */
    fun change(write: () -> Unit) {
        scope.launch {
            withContext(Dispatchers.IO) { write() }
            generation += 1
        }
    }

    SettingsColumn {
        PageTitle(stringResource(R.string.conv_dial_title), onBack)
        val current = page
        if (current == null && !read) ForgePageLoading(cards = 3)
        if (current != null) {
            // While paused the pause comes first: it is what holds now, and Resume is the one thing to do (iOS).
            if (current.paused != null) {
                PauseCard(current.paused, onPause = { change { CoreConversation.pause(true) } },
                          onResume = { change { CoreConversation.pause(false) } })
            }
            LevelCard(current.level) { level -> change { CoreConversation.setLevel(level) } }
            if (current.paused == null) PauseCard(current.paused, onPause = { change { CoreConversation.pause(true) } },
                      onResume = { change { CoreConversation.pause(false) } })
            val switchable = current.voices.filter { it.state != "alwaysOn" }
            val urgent = current.voices.filter { it.state == "alwaysOn" }
            if (switchable.isNotEmpty()) {
                SettingsCard(title = stringResource(R.string.conv_dial_voices_header),
                             blurb = stringResource(R.string.conv_dial_voices_footer)) {
                    switchable.forEachIndexed { index, voice ->
                        if (index > 0) RowDivider()
                        VoiceRow(voice) { state -> change { CoreConversation.setVoice(voice.kind, state) } }
                    }
                }
            }
            if (urgent.isNotEmpty()) {
                SettingsCard(title = stringResource(R.string.conv_dial_always_header),
                             blurb = stringResource(R.string.conv_dial_always_footer)) {
                    urgent.forEachIndexed { index, voice ->
                        if (index > 0) RowDivider()
                        VoiceRow(voice, onSelect = null)
                    }
                }
            }
        }
    }
}

@Composable
private fun LevelCard(selected: String, onSelect: (String) -> Unit) {
    SettingsCard(title = stringResource(R.string.conv_dial_level_header),
                 blurb = stringResource(R.string.conv_dial_level_footer)) {
        levels.forEachIndexed { index, level ->
            if (index > 0) RowDivider()
            val chosen = level == selected
            Row(Modifier.fillMaxWidth().heightIn(min = ForgeMetrics.minHitTarget)
                    .selectable(selected = chosen, role = Role.RadioButton, onClick = { onSelect(level) })
                    .padding(vertical = ForgeMetrics.space2),
                verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(stringResource(levelTitle(level)), style = Forge.type.body, color = Forge.colors.text)
                    Text(stringResource(levelLine(level)), style = Forge.type.footnote, color = Forge.colors.textSecondary)
                }
                Spacer(Modifier.width(ForgeMetrics.space2))
                if (chosen) Icon(Icons.Rounded.Check, contentDescription = null, tint = Forge.colors.accent)
            }
        }
    }
}

private fun levelTitle(level: String) = when (level) {
    "quiet" -> R.string.conv_dial_quiet
    "important" -> R.string.conv_dial_important
    else -> R.string.conv_dial_companion
}

private fun levelLine(level: String) = when (level) {
    "quiet" -> R.string.conv_dial_quiet_line
    "important" -> R.string.conv_dial_important_line
    else -> R.string.conv_dial_companion_line
}

@Composable
private fun PauseCard(paused: String?, onPause: () -> Unit, onResume: () -> Unit) {
    if (paused != null) {
        SettingsCard(title = stringResource(R.string.conv_dial_break_header),
                     blurb = stringResource(R.string.conv_dial_paused_footer)) {
            // "Paused until Wed 24 Dec" as the card's own line, then Resume (iOS `pauseGroup`).
            Text(paused, style = Forge.type.body.copy(fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold),
                 color = Forge.colors.text, modifier = Modifier.fillMaxWidth().padding(vertical = ForgeMetrics.space2))
            LinkRow(stringResource(R.string.conv_dial_resume), null, onClick = onResume)
        }
    } else {
        SettingsCard(title = stringResource(R.string.conv_dial_break_header),
                     blurb = stringResource(R.string.conv_dial_pause_footer)) {
            LinkRow(stringResource(R.string.conv_dial_pause), null, onClick = onPause)
        }
    }
}

/** One voice: name, what it says and when it last spoke; its switch as a menu, or its "Always on" without one. */
@Composable
private fun VoiceRow(voice: CoreConversation.Voice, onSelect: ((String) -> Unit)?) {
    Row(Modifier.fillMaxWidth().heightIn(min = ForgeMetrics.minHitTarget).padding(vertical = ForgeMetrics.space2),
        verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f).padding(end = ForgeMetrics.space2), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(voice.name, style = Forge.type.body, color = Forge.colors.text)
            if (voice.line.isNotEmpty()) Text(voice.line, style = Forge.type.footnote, color = Forge.colors.textSecondary)
            voice.last?.let { Text(it, style = Forge.type.caption, color = Forge.colors.textTertiary) }
        }
        if (onSelect == null) {
            Text(voice.stateTitle, style = Forge.type.body, color = Forge.colors.textSecondary)
        } else {
            StateMenu(voice, onSelect)
        }
    }
}

@Composable
private fun StateMenu(voice: CoreConversation.Voice, onSelect: (String) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        Text(voice.stateTitle, style = Forge.type.body, color = Forge.colors.accent,
             modifier = Modifier.clickable(role = Role.Button) { open = true }
                 .semantics { contentDescription = voice.name; stateDescription = voice.stateTitle }
                 .padding(vertical = ForgeMetrics.space2))
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            // "Rarer" only where the core can keep it (`NotificationVoice.offersRarer`).
            switchStates.filter { it != "rarer" || voice.offersRarer }.forEach { state ->
                DropdownMenuItem(
                    text = { Text(stringResource(stateOption(state))) },
                    trailingIcon = if (state == voice.state) {
                        { Icon(Icons.Rounded.Check, contentDescription = null, tint = Forge.colors.accent) }
                    } else null,
                    onClick = { open = false; if (state != voice.state) onSelect(state) },
                )
            }
        }
    }
}

private fun stateOption(state: String) = when (state) {
    "rarer" -> R.string.conv_dial_rarer
    "off" -> R.string.conv_dial_off
    else -> R.string.conv_dial_on
}
