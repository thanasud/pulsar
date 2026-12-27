package com.noop.ui.forge

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Warning
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.noop.core.StudioText
import com.noop.ui.UnitFormatter
import com.noop.ui.UnitSystem
import java.text.NumberFormat

// Fork (DX23876): the small pieces the strength screens share (offers, questions after a session, circuits, settings).
//
// Analysis migration required: no.

/** Training's own orange, the one press colour of these pages. */
@Composable
internal fun strengthAccent(): Color = ForgeTokens.StrandPalette.forgeTrainingAccent.resolve()

/** A quiet full-width button: tinted for the thing offered, grey for leaving everything as it is. */
@Composable
internal fun StrengthButton(title: String, modifier: Modifier = Modifier, tinted: Boolean = true, enabled: Boolean = true,
                            description: String? = null, onClick: () -> Unit) {
    val accent = strengthAccent()
    Box(modifier.heightIn(min = 48.dp)
            .background(if (tinted && enabled) accent.copy(alpha = 0.14f) else Forge.colors.inset, RoundedCornerShape(14.dp))
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 10.dp)
            .then(if (description == null) Modifier else Modifier.semantics { contentDescription = description }),
        contentAlignment = Alignment.Center) {
        Text(title, style = Forge.type.subhead.copy(fontWeight = if (tinted) FontWeight.SemiBold else FontWeight.Normal),
             color = if (!enabled) Forge.colors.textTertiary else if (tinted) accent else Forge.colors.text,
             textAlign = TextAlign.Center)
    }
}

/** A short word to press at the end of a row ("Undo", "Take back"). */
@Composable
internal fun StrengthRowAction(title: String, enabled: Boolean = true, description: String? = null, onClick: () -> Unit) {
    Box(Modifier.heightIn(min = 48.dp).clickable(enabled = enabled, role = Role.Button, onClick = onClick)
            .padding(horizontal = 8.dp)
            .then(if (description == null) Modifier else Modifier.semantics { contentDescription = description }),
        contentAlignment = Alignment.Center) {
        Text(title, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold),
             color = if (enabled) strengthAccent() else Forge.colors.textTertiary)
    }
}

/** The card's headline and its one sentence. */
@Composable
internal fun StrengthWords(title: String, line: String) {
    Column(Modifier.semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(title, style = Forge.type.headline, color = Forge.colors.text, modifier = Modifier.semantics { heading() })
        Text(line, style = Forge.type.subhead, color = Forge.colors.textSecondary)
    }
}

/** Something that is done, with its way back at the end of the row. */
@Composable
internal fun StrengthDoneRow(title: String, action: String, enabled: Boolean = true, onAction: () -> Unit) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Icon(Icons.Rounded.CheckCircle, contentDescription = null, tint = Forge.colors.charge, modifier = Modifier.size(18.dp))
        Text(title, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.charge,
             modifier = Modifier.weight(1f))
        StrengthRowAction(action, enabled = enabled, onClick = onAction)
    }
}

/** Nothing was written: said where the change was asked for. */
@Composable
internal fun StrengthNotSaved() {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Icon(Icons.Rounded.Warning, contentDescription = null, tint = ForgeTokens.StrandPalette.metricAmber.resolve(),
             modifier = Modifier.size(18.dp))
        Text(StudioText.t("That could not be saved. Nothing was changed."), style = Forge.type.subhead, color = Forge.colors.text)
    }
}

/** A sheet with its title between "Cancel" and the word that keeps what was set. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun StrengthSheet(title: String, onDismiss: () -> Unit, confirm: String = StudioText.t("Save"), canConfirm: Boolean = true,
                           onConfirm: () -> Unit, content: @Composable ColumnScope.() -> Unit) {
    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = Forge.colors.surface,
                     sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).navigationBarsPadding()
                   .padding(horizontal = ForgeMetrics.screenPadding).padding(bottom = ForgeMetrics.space4),
               verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                TextButton(onClick = onDismiss) { Text(StudioText.t("Cancel"), color = Forge.colors.textSecondary) }
                Text(title, style = Forge.type.headline, color = Forge.colors.text, textAlign = TextAlign.Center,
                     modifier = Modifier.weight(1f).semantics { heading() })
                TextButton(enabled = canConfirm, onClick = { onConfirm(); onDismiss() }) {
                    Text(confirm, style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold),
                         color = if (canConfirm) strengthAccent() else Forge.colors.textTertiary)
                }
            }
            content()
        }
    }
}

/** A weight in the wearer's unit, to a quarter at most ("42,5 kg"). */
internal fun strengthWeight(kg: Double, units: UnitSystem): String = NumberFormat.getNumberInstance().apply {
    minimumFractionDigits = 0; maximumFractionDigits = 2
}.format(UnitFormatter.massValue(kg, units)) + " " + UnitFormatter.massUnit(units)

/** What was typed as a weight in the wearer's unit, in kilograms; null when it is no positive number. */
internal fun strengthKilograms(text: String, units: UnitSystem): Double? =
    text.trim().replace(',', '.').toDoubleOrNull()?.takeIf { it.isFinite() && it > 0 }?.let { TrainingSetInput.massForStore(it, units) }
