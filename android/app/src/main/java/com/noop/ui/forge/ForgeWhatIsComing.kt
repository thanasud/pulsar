package com.noop.ui.forge

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.minimumInteractiveComponentSize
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
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.noop.R
import com.noop.core.CoreWhatIsComing
import com.noop.ui.ProfileStore
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * The first-week line on Today, which opens the list of what is still coming while something is (iOS
 * `ForgeWhatIsComingLine`). Once everything is there the line is only a line, as before. [revision] moves after each
 * analysis pass.
 */
@Composable
internal fun ForgeWhatIsComingLine(text: String, revision: Long, onClose: (() -> Unit)? = null) {
    val context = LocalContext.current
    val page by produceState<CoreWhatIsComing.Page?>(null, revision) {
        value = withContext(Dispatchers.IO) { CoreWhatIsComing.read(ProfileStore.from(context.applicationContext).sex) }
    }
    var open by remember { mutableStateOf(false) }
    val shown = page
    if (shown == null) {
        ForgeFirstWeekLine(text, onClose)
        return
    }
    Column(Modifier.clickable(role = Role.Button) { open = true }) {
        ForgeFirstWeekLine(text, onClose)
        // Under the words of the line above, past its symbol.
        Row(Modifier.fillMaxWidth().minimumInteractiveComponentSize().padding(start = 28.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(shown.title, style = Forge.type.footnote.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.accent)
            Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, contentDescription = null, tint = Forge.colors.accent, modifier = Modifier.size(16.dp))
        }
    }
    if (open) WhatIsComingSheet(shown) { open = false }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun WhatIsComingSheet(page: CoreWhatIsComing.Page, onDismiss: () -> Unit) {
    val colors = Forge.colors
    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = colors.canvas) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).navigationBarsPadding()
                   .padding(horizontal = ForgeMetrics.screenPadding).padding(bottom = ForgeMetrics.space4),
               verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space4)) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(page.title, style = Forge.type.headline, color = colors.text,
                     modifier = Modifier.weight(1f).semantics { heading() })
                TextButton(onClick = onDismiss) {
                    Text(stringResource(R.string.forge_set_done), style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold),
                         color = colors.accent)
                }
            }
            ForgeCard(Modifier.fillMaxWidth(), radius = ForgeMetrics.groupedRadius) {
                Column {
                    page.rows.forEachIndexed { i, row ->
                        if (i > 0) HorizontalDivider(color = colors.border)
                        WhatIsComingRow(row)
                    }
                }
            }
            Text(page.footer, style = Forge.type.caption, color = colors.textSecondary)
        }
    }
}

@Composable
private fun WhatIsComingRow(row: CoreWhatIsComing.Row) {
    val colors = Forge.colors
    Row(Modifier.fillMaxWidth().padding(vertical = 12.dp).semantics(mergeDescendants = true) {},
        horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(row.name, style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold), color = colors.text)
            Text(row.detail, style = Forge.type.caption, color = colors.textSecondary)
        }
        if (row.ready) Icon(Icons.Rounded.Check, contentDescription = null, tint = colors.accent, modifier = Modifier.size(16.dp))
        Text(row.status, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), textAlign = TextAlign.End,
             color = if (row.ready) colors.accent else colors.text)
    }
}
