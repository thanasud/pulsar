package com.noop.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import com.noop.R
import com.noop.notif.BuzzPattern
import com.noop.notif.BuzzType

@Composable
private fun BuzzType.label() = stringResource(when (this) {
    BuzzType.Once -> R.string.notif_once
    BuzzType.UntilTapped -> R.string.notif_until_tapped
    BuzzType.UntilDismissed -> R.string.notif_until_dismissed
})

@Composable
internal fun BuzzPattern.localizedLabel(): String {
    val count = pluralStringResource(R.plurals.notif_buzz_count, loops, loops)
    return if (type == BuzzType.Once) count else "${type.label()} · $loops"
}

@Composable
private fun BuzzNumber(label: String, input: String, valid: Boolean, update: (String) -> Unit) {
    OutlinedTextField(
        value = input,
        onValueChange = { if (it.all(Char::isDigit)) update(it) },
        label = { Text(label) },
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
        isError = !valid,
        singleLine = true,
    )
}

@Composable
private fun BuzzDialog(pattern: BuzzPattern, title: String, phone: Boolean, close: () -> Unit, save: (BuzzPattern) -> Unit) {
    var type by rememberSaveable { mutableStateOf(pattern.type) }
    var count by rememberSaveable { mutableStateOf(pattern.loops.toString()) }
    var delay by rememberSaveable { mutableStateOf(pattern.delaySeconds.toString()) }
    var timeout by rememberSaveable { mutableStateOf(pattern.timeoutSeconds.toString()) }
    var dismiss by rememberSaveable { mutableStateOf(pattern.dismiss) }
    val loops = BuzzPattern.parseCount(count)
    val interval = delay.toIntOrNull()?.takeIf { it > 0 }
    val limit = timeout.toIntOrNull()?.takeIf { it > 0 }
    val repeats = type != BuzzType.Once
    AlertDialog(
        onDismissRequest = close,
        title = { Text(title) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                Text(stringResource(R.string.notif_pattern_type), style = NoopType.body)
                BuzzType.entries.forEach { option ->
                    Row(Modifier.fillMaxWidth().clickable { type = option }, verticalAlignment = Alignment.CenterVertically) {
                        RadioButton(selected = type == option, onClick = { type = option })
                        Text(option.label())
                    }
                }
                BuzzNumber(stringResource(R.string.notif_custom_buzz_count, BuzzPattern.MAX_PULSES), count, loops != null) { count = it }
                if (repeats) {
                    BuzzNumber(stringResource(R.string.notif_delay), delay, interval != null) { delay = it }
                    BuzzNumber(stringResource(R.string.notif_timeout), timeout, limit != null) { timeout = it }
                    if (!phone) {
                        FormToggleRow(stringResource(R.string.notif_tap_to_dismiss), checked = dismiss) { dismiss = it }
                    }
                    val help = when {
                        phone -> R.string.notif_phone_pattern_help
                        type == BuzzType.UntilTapped -> R.string.notif_until_tapped_help
                        else -> R.string.notif_until_dismissed_help
                    }
                    Text(stringResource(help), style = NoopType.footnote)
                }
            }
        },
        confirmButton = {
            TextButton(enabled = loops != null && (!repeats || (interval != null && limit != null)), onClick = {
                if (loops != null) save(BuzzPattern(type, loops, interval ?: pattern.delaySeconds,
                    limit ?: pattern.timeoutSeconds, !phone && dismiss))
            }) { Text(stringResource(R.string.forge_training_save)) }
        },
        dismissButton = { TextButton(onClick = close) { Text(stringResource(R.string.forge_cancel)) } },
    )
}

@Composable
internal fun BuzzPatternButton(pattern: BuzzPattern, enabled: Boolean, appName: String, phone: Boolean = false, onSelect: (BuzzPattern) -> Unit) {
    var editing by rememberSaveable(enabled, appName) { mutableStateOf(false) }
    if (enabled && editing) {
        BuzzDialog(pattern, appName, phone, { editing = false }) {
            editing = false
            onSelect(it)
        }
    }
    val shape = RoundedCornerShape(50)
    Box {
        Row(
            modifier = Modifier
                .clip(shape)
                .background(Palette.surfaceInset)
                .border(Metrics.divider, Palette.hairline, shape)
                .clickable(enabled = enabled) { editing = true }
                .padding(horizontal = Metrics.space10, vertical = Metrics.space6)
                .semantics { contentDescription = uiString(R.string.l10n_notifications_settings_screen_buzz_pattern_for_appname_905a31bd, appName) },
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(Metrics.space6),
        ) {
            Icon(
                Icons.Filled.GraphicEq,
                contentDescription = null,
                tint = Palette.textSecondary,
                modifier = Modifier.size(Metrics.space12),
            )
            Text(pattern.localizedLabel(), style = NoopType.caption, color = Palette.textSecondary)
        }
    }
}
