package com.noop.ui.forge

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.Science
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import com.noop.R
import com.noop.ui.AppViewModel

/**
 * A quiet line under a value that a Lab switch changes on an ordinary page, as iOS's `ForgeLabNote` (decision 13,
 * package F): which switch, and the way to it. It never explains the method; the Lab page does that beside the switch.
 * [feature] is the switch's name as the Lab page lists it.
 */
@Composable
internal fun ForgeLabNote(feature: String, modifier: Modifier = Modifier) {
    var open by rememberSaveable { mutableStateOf(false) }
    val hint = stringResource(R.string.w2_lab_note_hint)
    Row(modifier.fillMaxWidth().heightIn(min = 32.dp)
            .clickable(onClickLabel = hint, role = Role.Button) { open = true }
            .padding(horizontal = 4.dp),
        horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Rounded.Science, contentDescription = null, tint = Forge.colors.textSecondary, modifier = Modifier.size(14.dp))
        Text(stringResource(R.string.w2_lab_note, feature), style = Forge.type.caption, color = Forge.colors.textSecondary,
             modifier = Modifier.weight(1f))
        Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, contentDescription = null, tint = Forge.colors.textSecondary,
             modifier = Modifier.size(14.dp))
    }
    if (open) {
        ForgeOverlayPage(onDismiss = { open = false }) {
            ForgeSettings(viewModel<AppViewModel>(), onClose = { open = false }, initialPage = ForgeSettingsPage.Lab)
        }
    }
}

/** Effort's note while "Strength in Effort" is on (iOS `ForgeEffortLabNote`). */
@Composable
internal fun ForgeEffortLabNote() {
    val context = LocalContext.current
    val on = remember { com.noop.core.CoreFeatures.effortStrengthBonus(context) }
    if (on) ForgeLabNote(stringResource(R.string.forge_lab_strength_effort))
}

/**
 * The vitals' note while a WHOOP 4.0's blood oxygen comes from the Lab switch, and only on a 4.0, the one strap the
 * switch acts on (iOS `ForgeSpo2LabNote`).
 */
@Composable
internal fun ForgeSpo2LabNote(viewModel: AppViewModel) {
    val context = LocalContext.current
    val model by viewModel.selectedModel.collectAsState()
    val on = remember { com.noop.ui.NoopPrefs.whoop4Spo2Candidate(context) }
    if (on && model == com.noop.ble.WhoopModel.WHOOP4) ForgeLabNote(stringResource(R.string.forge_lab_whoop4_spo2))
}

/** Training Load's note while the training-based VO₂max is on (iOS `ForgeVO2LabNote`). */
@Composable
internal fun ForgeVO2LabNote() {
    val context = LocalContext.current
    val on = remember { com.noop.core.CoreFeatures.exerciseVO2max(context) }
    if (on) ForgeLabNote(stringResource(R.string.forge_lab_xvo2))
}
