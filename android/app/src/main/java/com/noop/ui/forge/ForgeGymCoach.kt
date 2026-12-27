package com.noop.ui.forge

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ArrowCircleDown
import androidx.compose.material.icons.rounded.ArrowCircleUp
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.DragHandle
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.noop.R
import com.noop.core.CoreGymCoach
import com.noop.core.StudioText

/*
 * Fork (DX23876), wave 2 package W2-1: coaching in the gym, drawn as iOS draws it (`loadOfferCard`,
 * `GymLighterDayCard`, `GymRestCaption`, `GymRestReadyLine` in the strength logger). The rules and every sentence
 * come from the core (`CoreGymCoach`); each card says it is a rule of thumb and what it rests on.
 */

/**
 * The one next weight after a set (the logged reserve's offer, else the history's): the offer, why, what the history's
 * offer rests on, "Use it" and a cross that leaves the set as planned. iOS: `loadOfferCard`.
 */
@Composable
internal fun GymHintCard(hint: CoreGymCoach.Hint, onTake: () -> Unit, onDismiss: () -> Unit) {
    val icon = when (hint.move) {
        "up" -> Icons.Rounded.ArrowCircleUp
        "down" -> Icons.Rounded.ArrowCircleDown
        else -> Icons.Rounded.DragHandle
    }
    GymOfferCard(icon, hint.title, hint.reason, hint.basis, onTake, onDismiss)
}

/** The lighter day at the start of a session: the question, the reason and what taking it does, the rule-of-thumb line. */
@Composable
internal fun GymLighterCard(lighter: CoreGymCoach.Lighter, onTake: (choice: String) -> Unit, onDismiss: () -> Unit) {
    ForgeCard(Modifier.fillMaxWidth(), radius = ForgeMetrics.groupedRadius) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Icon(Icons.Rounded.ArrowCircleDown, contentDescription = null, tint = Forge.colors.accent, modifier = Modifier.size(22.dp))
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(lighter.title, style = Forge.type.subhead, color = Forge.colors.text)
                    Text(lighter.reason + " " + lighter.proposal, style = Forge.type.caption, color = Forge.colors.textSecondary)
                    Text(lighter.basis, style = Forge.type.caption, color = Forge.colors.textTertiary)
                }
                Box(Modifier.size(44.dp).clickable(onClick = onDismiss), contentAlignment = Alignment.Center) {
                    Icon(Icons.Rounded.Close, stringResource(R.string.forge_hint_dismiss), tint = Forge.colors.textSecondary)
                }
            }
            // Fewer sets first, as the suggestion (`StrengthAdjustments.DayChoice`); either of the others is one tap too.
            StrengthButton(StudioText.t("Fewer sets"), Modifier.fillMaxWidth()) { onTake("fewer_sets") }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                StrengthButton(StudioText.t("Lighter weights"), Modifier.weight(1f), tinted = false) { onTake("lighter_weight") }
                StrengthButton(StudioText.t("Both"), Modifier.weight(1f), tinted = false) { onTake("both") }
            }
        }
    }
}

@Composable
private fun GymOfferCard(icon: ImageVector, title: String, reason: String, basis: String?,
                         onTake: () -> Unit, onDismiss: () -> Unit) {
    ForgeCard(Modifier.fillMaxWidth(), radius = ForgeMetrics.groupedRadius) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Icon(icon, contentDescription = null, tint = Forge.colors.accent, modifier = Modifier.size(22.dp))
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(title, style = Forge.type.subhead, color = Forge.colors.text)
                Text(reason, style = Forge.type.caption, color = Forge.colors.textSecondary)
                basis?.let { Text(it, style = Forge.type.caption, color = Forge.colors.textTertiary) }
            }
            Text(stringResource(R.string.forge_gym_use_it), style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold),
                 color = Forge.colors.onAccent,
                 modifier = Modifier.background(Forge.colors.accent, RoundedCornerShape(50)).clickable(onClick = onTake)
                     .padding(horizontal = 14.dp, vertical = 7.dp))
            Box(Modifier.size(44.dp).clickable(onClick = onDismiss), contentAlignment = Alignment.Center) {
                Icon(Icons.Rounded.Close, stringResource(R.string.forge_hint_dismiss), tint = Forge.colors.textSecondary)
            }
        }
    }
}

/** The rest dock's word: "Ready" once the heart rate is back most of the way, else the timer's own. */
@Composable
internal fun GymRestCaption(cue: CoreGymCoach.Cue, fallback: String) {
    val word = cue.word
    if (cue.ready && word != null) Row(verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Rounded.Check, contentDescription = null, tint = Forge.colors.accent, modifier = Modifier.size(14.dp))
        Box(Modifier.width(4.dp))
        Text(word, style = Forge.type.caption.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.accent)
    } else Text(fallback, style = Forge.type.caption, color = Forge.colors.textSecondary)
}

/** Under the rest bar: settling or ready, and that it is a rule of thumb (iOS shows it on the rest page). */
@Composable
internal fun GymRestLine(cue: CoreGymCoach.Cue) {
    val line = cue.line ?: return
    Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Text(line, style = Forge.type.caption, color = Forge.colors.text)
        cue.basis?.let { Text(it, style = Forge.type.caption, color = Forge.colors.textTertiary) }
    }
}
