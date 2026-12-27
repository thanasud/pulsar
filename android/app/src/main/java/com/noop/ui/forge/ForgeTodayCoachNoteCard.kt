package com.noop.ui.forge

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ChatBubble
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import com.noop.R
import com.noop.core.StudioText
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * iOS's `ForgeCoachNoteWidget`: the coach's latest line, the same note Today's rail shows first, on the surface and under
 * the head every card has. A tap opens the coach. An empty text is a read that found no note; null is still reading.
 */
@Composable
internal fun ForgeCoachNoteCard(onOpenCoach: () -> Unit) {
    val colors = Forge.colors
    val tint = ForgeTokens.StrandPalette.metricPurple.resolve()
    val context = LocalContext.current
    // The line and, for a note of an earlier day, which day that was.
    val note by produceCachedState<Pair<String, String?>?>("today.w.coachNote", null) {
        withContext(Dispatchers.IO) {
            runCatching {
                com.noop.core.CoreCoach.notes().maxByOrNull { it.date }?.let { n ->
                    val written = com.noop.widget.StoredCoachBrief(n.headline, n.date * 1000)
                    n.headline.replace("**", "").trim() to if (written.isToday()) null else written.stamp(context)
                }
            }.getOrNull() ?: ("" to null)
        }
    }
    ForgeCard(Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = onOpenCoach)) {
        ForgeTileHeader(stringResource(R.string.forge_w_coach_note), Icons.Rounded.ChatBubble, tint)
        Spacer(Modifier.height(ForgeMetrics.space3))
        val text = note?.first
        when (text) {
            null -> ForgeLinesLoading()
            "" -> ForgeTileEmpty(null, StudioText.t("No note yet. The coach writes one with its morning brief."), tint)
            else -> {
                Text(text, style = Forge.type.subhead, color = colors.text)
                note?.second?.let {
                    Spacer(Modifier.height(ForgeMetrics.space1))
                    Text(it, style = Forge.type.caption, color = colors.textSecondary)
                }
            }
        }
    }
}
