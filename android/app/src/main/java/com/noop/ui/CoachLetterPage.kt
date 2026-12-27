package com.noop.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.slideInVertically
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.ThumbDown
import androidx.compose.material3.Icon
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.unit.dp
import com.noop.R
import kotlinx.coroutines.launch
import com.noop.core.CoreMessages

/**
 * A letter from the coach (2026-12-12, "Briefe"), as the iOS `CoachLetterView`: an envelope sealed with the coach's
 * picture that opens into a page with the words and, for a week, its figures beside the week before. The layout comes
 * from the shared core (`CoachLetter`), so both phones show the same letter.
 */
@Composable
fun CoachLetterPage(letter: CoreMessages.Letter, identity: com.noop.core.CoreCoach.Identity?, onTalk: (() -> Unit)?,
                    onClose: () -> Unit, onAnswer: (Boolean) -> Unit = {}) {
    val still = rememberPoseStill()
    var opened by remember { mutableStateOf(still) }
    LaunchedEffect(Unit) {
        if (!opened) { kotlinx.coroutines.delay(350); opened = true }
    }
    // The ground is the page's own (`NoopPageSurface`).
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        AnimatedVisibility(!opened, enter = fadeIn(), exit = fadeOut()) {
            Box(
                Modifier.size(260.dp, 170.dp).clip(RoundedCornerShape(Metrics.cardRadius)).background(Palette.surfaceRaised)
                    .clickable { opened = true }
                    .semantics { contentDescription = letter.openLabel },
                contentAlignment = Alignment.Center,
            ) {
                val flap = Palette.textTertiary.copy(alpha = 0.5f)
                Canvas(Modifier.fillMaxSize()) {
                    drawLine(flap, Offset(16f, 16f), Offset(size.width / 2, size.height / 2 + 16f), strokeWidth = 3f)
                    drawLine(flap, Offset(size.width - 16f, 16f), Offset(size.width / 2, size.height / 2 + 16f), strokeWidth = 3f)
                }
                CoachIdentityAvatar(identity, 54.dp)
            }
        }
        AnimatedVisibility(opened, enter = fadeIn() + slideInVertically { it / 3 } + scaleIn(initialScale = 0.96f)) {
            Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(Metrics.screenPadding)) {
                // The year letter is a page of figures rather than a sheet of paper (iOS `yearLetter`).
                letter.year?.let { year ->
                    Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
                        // It opens on its own picture. Decorative only.
                        // The page runs over several screens, so it also closes at its top (iOS `photoClose`).
                        Box(contentAlignment = Alignment.TopEnd) {
                            com.noop.ui.forge.ForgePagePhoto(R.drawable.year_letter_hero)
                            androidx.compose.material3.IconButton(onClick = onClose, modifier = Modifier.padding(6.dp)) {
                                Icon(Icons.Rounded.Close, contentDescription = stringResource(R.string.letter_close),
                                     tint = Palette.textPrimary,
                                     modifier = Modifier.clip(androidx.compose.foundation.shape.CircleShape)
                                         .background(Palette.surfaceRaised.copy(alpha = 0.85f)).padding(7.dp).size(18.dp))
                            }
                        }
                        YearLetterBody(year, letter.from, letter.date, identity)
                        LetterMisfitRow(letter)
                        LetterButtons(onTalk, onClose)
                    }
                    return@Column
                }
                Column(
                    Modifier.fillMaxWidth().clip(RoundedCornerShape(Metrics.cardRadius)).background(Palette.surfaceRaised)
                        .padding(22.dp),
                    verticalArrangement = Arrangement.spacedBy(18.dp),
                ) {
                    // The coach large at the top, as someone writing in person (owner 2026-12-13).
                    Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally,
                           verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        CoachIdentityAvatar(identity, 120.dp)
                        Text(letter.from, style = NoopType.headline, color = Palette.textPrimary)
                        Text(letter.date, style = NoopType.footnote, color = Palette.textTertiary)
                    }
                    Text(letter.title, style = NoopType.title2, color = Palette.textPrimary)
                    letter.paragraphs.forEach { Text(it, style = NoopType.body, color = Palette.textPrimary) }
                    if (letter.figures.isNotEmpty()) LetterFigures(letter.figures)
                    letter.question?.let { LetterQuestion(it, letter.answer, letter.yes, letter.no, onAnswer) }
                    Text(letter.signature, style = NoopType.headline.copy(fontStyle = FontStyle.Italic), color = Palette.textSecondary)
                    LetterMisfitRow(letter)
                    LetterButtons(onTalk, onClose)
                }
            }
        }
    }
}

@Composable
private fun LetterButtons(onTalk: (() -> Unit)?, onClose: () -> Unit) {
    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        if (onTalk != null) Button(onClick = onTalk) { Text(stringResource(R.string.letter_talk)) }
        OutlinedButton(onClick = onClose) { Text(stringResource(R.string.letter_close)) }
    }
}

/** The evening letter's journal question (2026-12-12): yes or no here becomes the day's journal answer. */
@Composable
private fun LetterQuestion(text: String, answer: Boolean?, yes: String, no: String, onAnswer: (Boolean) -> Unit) {
    Column(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(Metrics.cardRadius)).background(Palette.surfaceBase).padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Text(text, style = NoopType.headline, color = Palette.textPrimary)
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            for ((label, value) in listOf(yes to true, no to false)) {
                val picked = answer == value
                OutlinedButton(onClick = { onAnswer(value) }, modifier = Modifier.weight(1f)
                    .semantics { selected = picked }) {
                    if (picked) Icon(
                        Icons.Rounded.Check, contentDescription = null,
                        tint = Palette.accent, modifier = Modifier.size(18.dp).padding(end = 4.dp))
                    Text(label, color = if (picked) Palette.accent else Palette.textSecondary)
                }
            }
        }
    }
}

@Composable
private fun LetterFigures(figures: List<CoreMessages.Figure>) {
    Column(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(Palette.surfaceInset).padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        figures.forEach { f ->
            Column(Modifier.semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Row {
                    Text(f.label, style = NoopType.subhead, color = Palette.textPrimary, modifier = Modifier.weight(1f))
                    Text(f.valueText, style = NoopType.subhead, color = Palette.textSecondary)
                }
                Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    Box(Modifier.fillMaxWidth(f.share.coerceIn(0.03f, 1f)).height(8.dp).clip(RoundedCornerShape(50))
                        .background(Palette.accent))
                    f.beforeShare?.let { before ->
                        Box(Modifier.fillMaxWidth(before.coerceIn(0.03f, 1f)).height(4.dp).clip(RoundedCornerShape(50))
                            .background(Palette.textTertiary.copy(alpha = 0.5f)))
                    }
                }
                f.changeText?.let { Text(it, style = NoopType.caption, color = Palette.textTertiary) }
            }
        }
    }
}

/**
 * "Doesn't fit" (iOS `misfitRow`): the letter read the night or the week wrong. Recorded in the conversation ledger,
 * read by the next letters and listed on the learned page, where it can be taken back. Only while the coach is on.
 */
@Composable
private fun LetterMisfitRow(letter: CoreMessages.Letter) {
    if (letter.kind.isEmpty()) return
    var state by remember(letter.id) { mutableStateOf<com.noop.core.CoreCoach.LetterMisfit?>(null) }
    LaunchedEffect(letter.id) {
        state = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
            com.noop.core.CoreCoach.letterMisfit(letter.id, letter.kind)
        }
    }
    val s = state ?: return
    if (!s.shown) return
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Row(
            Modifier.heightIn(min = 44.dp).clip(RoundedCornerShape(50)).clickable {
                val next = !s.misfit
                state = s.copy(misfit = next)
                scope.launch {
                    kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
                        com.noop.core.CoreCoach.letterMisfit(letter.id, letter.kind, set = next)
                    }?.let { state = it }
                }
            },
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Icon(if (s.misfit) Icons.Rounded.Check else Icons.Rounded.ThumbDown, contentDescription = null,
                 tint = if (s.misfit) Palette.textSecondary else Palette.accent, modifier = Modifier.size(18.dp))
            Text(s.words[if (s.misfit) "marked" else "ask"].orEmpty(), style = NoopType.subhead,
                 color = if (s.misfit) Palette.textSecondary else Palette.accent)
        }
        if (s.misfit) Text(s.words["note"].orEmpty(), style = NoopType.caption, color = Palette.textTertiary)
    }
}
