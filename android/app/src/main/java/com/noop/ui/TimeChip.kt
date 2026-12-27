package com.noop.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TimePicker
import androidx.compose.material3.rememberTimePickerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import com.noop.R
import com.noop.analytics.ClockFormat
import com.noop.ui.forge.Forge
import java.time.LocalTime
import java.time.format.DateTimeFormatter

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun TimeChip(minutes: Int, accessibilityLabel: String, enabled: Boolean = true, onPicked: (Int) -> Unit) {
    val context = LocalContext.current
    val uses24 = ClockPrefs.uses24Hour(context)
    var open by remember(enabled) { mutableStateOf(false) }
    val text = LocalTime.of(minutes / 60, minutes % 60).format(DateTimeFormatter.ofPattern(ClockFormat.hourMinutePattern(uses24)))
    Text(text, style = Forge.type.bodyNumber, color = Forge.colors.accent,
         modifier = Modifier.background(Forge.colors.inset, RoundedCornerShape(Metrics.space8))
             .clickable(enabled = enabled, role = Role.Button) { open = true }
             .padding(horizontal = Metrics.space12, vertical = Metrics.space8)
             .semantics { contentDescription = accessibilityLabel })
    if (open) {
        val state = rememberTimePickerState(minutes / 60, minutes % 60, uses24)
        AlertDialog(
            onDismissRequest = { open = false },
            title = { Text(accessibilityLabel) },
            text = { TimePicker(state) },
            confirmButton = {
                TextButton(onClick = { open = false; onPicked(state.hour * 60 + state.minute) }) { Text(stringResource(R.string.forge_library_ok)) }
            },
            dismissButton = { TextButton(onClick = { open = false }) { Text(stringResource(R.string.l10n_backup_sync_screen_cancel_77dfd213)) } },
        )
    }
}
