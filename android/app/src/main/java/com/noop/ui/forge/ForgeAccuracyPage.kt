package com.noop.ui.forge

import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.NorthEast
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.noop.R
import com.noop.core.CoreAccuracy
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

// Analysis migration required: no. Presentation only.

/**
 * "How accurate is Forge?" (iOS `AccuracyView`): the sleep-lab results in plain words, what each heart figure is, what
 * is not known, and that the data stays on the phone while the code is open. Every word comes from the shared core
 * (`CoreAccuracy`), so this page and the iPhone's state the same figures and lab sets. Built like "What Forge learned"
 * (`ForgeLearnedPage`): a quiet intro line, sections of plain rows.
 *
 * Opened from Settings › About, from the footer of "What Forge learned" and from the onboarding page that introduces
 * the scores.
 */
@Composable
internal fun ForgeAccuracyPage(onBack: () -> Unit) {
    val context = LocalContext.current
    val colors = Forge.colors
    var read by remember { mutableStateOf(false) }
    val page by produceState<CoreAccuracy.Page?>(null) {
        value = withContext(Dispatchers.IO) { CoreAccuracy.page() }
        read = true
    }
    fun open(url: String) = context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
    SettingsColumn {
        PageTitle(page?.title ?: stringResource(R.string.w2_accuracy_title), onBack)
        // The page's picture under its title. Decorative only.
        ForgePagePhoto(R.drawable.accuracy_hero)
        val p = page ?: run { if (!read) ForgePageLoading(); return@SettingsColumn }
        Text(p.intro, style = Forge.type.subhead, color = colors.textSecondary,
             modifier = Modifier.padding(horizontal = ForgeMetrics.space1))
        p.sections.forEach { section ->
            SectionHeader(section.title)
            ForgeCard(Modifier.fillMaxWidth(), radius = ForgeMetrics.groupedRadius, contentPadding = 0.dp) {
                section.rows.forEachIndexed { i, row ->
                    AccuracyRow(row, onOpen = row.link?.let { link -> { open(link) } })
                    if (i < section.rows.lastIndex) HubDivider(inset = ForgeMetrics.space4)
                }
            }
            section.note?.let {
                Text(it, style = Forge.type.footnote, color = colors.textSecondary,
                     modifier = Modifier.padding(horizontal = ForgeMetrics.space1))
            }
            // The lab sets once per section, each naming the rows it stands behind, instead of under every row (iOS).
            if (section.sources.isNotEmpty()) {
                Column(Modifier.padding(horizontal = ForgeMetrics.space1),
                       verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space1)) {
                    section.sources.forEach { Text(it, style = Forge.type.footnote, color = colors.textTertiary) }
                }
            }
        }
        Text(p.footer, style = Forge.type.footnote, color = colors.textSecondary,
             modifier = Modifier.padding(horizontal = ForgeMetrics.space1))
    }
}

/** One entry: its title, the plain result and what it does not cover. Its lab sets stand once under the section. */
@Composable
private fun AccuracyRow(row: CoreAccuracy.Row, onOpen: (() -> Unit)?) {
    val colors = Forge.colors
    Row(Modifier.fillMaxWidth()
            .then(if (onOpen != null) Modifier.clickable(role = Role.Button, onClick = onOpen) else Modifier)
            .semantics(mergeDescendants = true) {}
            .padding(horizontal = ForgeMetrics.space4, vertical = ForgeMetrics.space3),
        verticalAlignment = Alignment.Top) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space1)) {
            Text(row.title, style = Forge.type.body, color = colors.text)
            Text(row.text, style = Forge.type.subhead, color = colors.textSecondary)
            row.limit?.let { Text(it, style = Forge.type.footnote, color = colors.textSecondary) }
        }
        if (onOpen != null) {
            Spacer(Modifier.width(ForgeMetrics.space2))
            Icon(Icons.Rounded.NorthEast, contentDescription = null, tint = colors.textTertiary,
                 modifier = Modifier.size(14.dp))
        }
    }
}
