package com.noop.ui.forge

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.noop.core.CoreShadow
import com.noop.core.CoreStrengthRound
import com.noop.core.StudioText
import com.noop.ui.forge.studio.StudioPhotoHeader
import com.noop.ui.forge.studio.StudioPhotoPage
import com.noop.ui.forge.studio.studioOnAccent
import kotlinx.coroutines.launch

/**
 * Strength beside running or cycling (iOS `StrengthEnduranceView`): how much at this distance from a race, the
 * sessions with their exercises, and one button that puts them into the library. The phase follows the followed plan's
 * race until another is picked.
 *
 * Analysis migration required: no.
 */
@Composable
internal fun ForgeStrengthEndurancePage(onClose: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var ask by remember { mutableStateOf(CoreStrengthRound.EnduranceAsk()) }
    var page by remember { mutableStateOf<CoreStrengthRound.EndurancePage?>(null) }
    var saved by remember { mutableStateOf<String?>(null) }
    var failed by remember { mutableStateOf(false) }
    val words by produceState<CoreStrengthRound.EnduranceWords?>(null) { value = core(context) { CoreStrengthRound.enduranceWords() } }
    var saving by remember { mutableStateOf(false) }
    val scroll = rememberScrollState()
    val gone = with(LocalDensity.current) { 220.dp.toPx() }
    val photoGone by remember(gone) { derivedStateOf { scroll.value > gone } }
    LaunchedEffect(ask) { page = core(context) { CoreStrengthRound.endurance(ask) }; saved = null; failed = false }
    BackHandler(onBack = onClose)
    val title = StudioText.t("Strength for endurance")
    StudioPhotoPage(title, photoGone, onClose) {
        Column(Modifier.fillMaxSize().verticalScroll(scroll)) {
            StudioPhotoHeader(if (ask.sport == "cycling") "goalPhoto_ride" else "goalPhoto_run", title, eyebrow = page?.race, height = 280.dp)
            Column(Modifier.fillMaxWidth().padding(16.dp).navigationBarsPadding(), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                val shown = page
                val named = words
                if (shown == null || named == null) { ForgePageLoading(cards = 3); return@Column }
                Choices(ask, shown, named) { ask = it }
                Prescription(shown, named.source)
                shown.sessions.forEach { SessionPreview(it) }
                Actions(shown, saved, failed, onSave = {
                    if (!saving) {
                        saving = true
                        scope.launch {
                            saved = core(context) { CoreStrengthRound.createEndurance(ask) }
                            failed = saved == null
                            saving = false
                            if (saved != null) CoreShadow.noteDataChanged()
                        }
                    }
                }, onUndo = { id ->
                    scope.launch {
                        val undone = core(context) { CoreStrengthRound.undo(id) }
                        failed = !undone
                        if (undone) { saved = null; CoreShadow.noteDataChanged() }
                    }
                })
            }
        }
    }
}

@Composable
private fun Choices(ask: CoreStrengthRound.EnduranceAsk, page: CoreStrengthRound.EndurancePage, words: CoreStrengthRound.EnduranceWords,
                    onAsk: (CoreStrengthRound.EnduranceAsk) -> Unit) {
    // Running and cycling are what the core has sessions for on this page; triathlon has its own.
    val sports = words.sports.filter { it.kind == "running" || it.kind == "cycling" }
    ForgeCard(Modifier.fillMaxWidth()) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            ForgeSegmented(sports.map { it.title }, sports.indexOfFirst { it.kind == ask.sport }, Modifier.fillMaxWidth()) {
                onAsk(ask.copy(sport = sports[it].kind))
            }
            val phase = ask.phase ?: page.ownPhase
            SettingRow(StudioText.t("When")) {
                MenuPicker(words.phases.firstOrNull { it.kind == phase }?.title ?: "", words.phases, { it.title }) { onAsk(ask.copy(phase = it.kind)) }
            }
            SettingRow(StudioText.t("Where")) {
                MenuPicker(words.gears.firstOrNull { it.kind == ask.gear }?.title ?: "", words.gears, { it.title }) { onAsk(ask.copy(gear = it.kind)) }
            }
            ToggleRow(StudioText.t("With a short session to loosen up"), null, ask.mobility) { onAsk(ask.copy(mobility = it)) }
        }
    }
}

@Composable
private fun Prescription(page: CoreStrengthRound.EndurancePage, source: String) {
    ForgeCard(Modifier.fillMaxWidth()) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(page.title, style = Forge.type.headline, color = Forge.colors.text, modifier = Modifier.weight(1f))
                ExplainerInfoButton(StudioText.t("Where this comes from"), source) {}
            }
            page.lines.forEach { Text(it, style = Forge.type.body, color = Forge.colors.textSecondary) }
        }
    }
}

@Composable
private fun SessionPreview(session: CoreStrengthRound.EnduranceSession) {
    ForgeCard(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(session.title, style = Forge.type.headline, color = Forge.colors.text)
            session.exercises.forEach { Text(it, style = Forge.type.body, color = Forge.colors.textSecondary) }
        }
    }
}

@Composable
private fun Actions(page: CoreStrengthRound.EndurancePage, saved: String?, failed: Boolean, onSave: () -> Unit, onUndo: (String) -> Unit) {
    if (saved != null) ForgeCard(Modifier.fillMaxWidth()) {
        StrengthDoneRow(StudioText.t("In your routines now"), StudioText.t("Undo")) { onUndo(saved) }
    } else if (page.sessions.isNotEmpty()) {
        Box(Modifier.fillMaxWidth().heightIn(min = 52.dp).background(strengthAccent(), RoundedCornerShape(50))
                .clickable(role = Role.Button, onClick = onSave), contentAlignment = Alignment.Center) {
            Text(StudioText.t("Add to my routines"), style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold), color = studioOnAccent())
        }
    }
    if (failed) StrengthNotSaved()
}
