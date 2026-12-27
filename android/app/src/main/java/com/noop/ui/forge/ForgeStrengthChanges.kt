package com.noop.ui.forge

import androidx.compose.material.icons.rounded.Undo
import androidx.compose.material.icons.rounded.FitnessCenter
import androidx.compose.material.icons.Icons
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.noop.core.CoreShadow
import com.noop.core.CoreStrengthRound
import com.noop.core.StudioText
import kotlinx.coroutines.launch
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle

/**
 * What a workout, the coach or an offer changed in the routines and plans, newest first, each with its undo (iOS
 * `StrengthChangesView`). A routine edited since stays as it is, and the row says so.
 *
 * Analysis migration required: no.
 */
@Composable
internal fun ForgeStrengthChangesPage(onClose: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var rows by remember { mutableStateOf<List<CoreStrengthRound.ChangeRow>?>(null) }
    var refused by remember { mutableStateOf<String?>(null) }
    var revision by remember { mutableIntStateOf(0) }
    LaunchedEffect(revision) { rows = core(context) { CoreStrengthRound.changes().orEmpty() } }
    BackHandler(onBack = onClose)
    SettingsColumn {
        PageTitle(StudioText.t("Changes to your plan"), onClose,
                  picture = PagePicture(Icons.Rounded.Undo, Icons.Rounded.FitnessCenter, ForgeTokens.StrandPalette.trainingData.resolve()))
        val shown = rows
        when {
            shown == null -> ForgePageLoading(cards = 1)
            shown.isEmpty() -> Text(StudioText.t("Nothing was changed yet. What a workout, the coach or an offer changes appears here, and you can undo it."),
                                    style = Forge.type.body, color = Forge.colors.textSecondary)
            else -> ForgeCard(Modifier.fillMaxWidth(), radius = ForgeMetrics.groupedRadius, contentPadding = 0.dp) {
                shown.forEachIndexed { i, row ->
                    if (i > 0) HubDivider(ForgeMetrics.space4)
                    StrengthChangeRow(row, refused == row.id) {
                        scope.launch {
                            val undone = core(context) { CoreStrengthRound.undo(row.id) }
                            refused = if (undone) null else row.id
                            if (undone) CoreShadow.noteDataChanged()
                            revision++
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun StrengthChangeRow(row: CoreStrengthRound.ChangeRow, refused: Boolean, onUndo: () -> Unit) {
    val at = remember(row.at) {
        DateTimeFormatter.ofLocalizedDateTime(FormatStyle.MEDIUM, FormatStyle.SHORT).format(Instant.ofEpochSecond(row.at).atZone(ZoneId.systemDefault()))
    }
    Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Column(Modifier.weight(1f).semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(row.title, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.text)
            Text(row.line, style = Forge.type.caption, color = Forge.colors.textSecondary)
            Text(at, style = Forge.type.caption, color = Forge.colors.textTertiary)
            if (refused) Text(StudioText.t("Edited since, so it stays as it is."), color = Forge.colors.text,
                              style = Forge.type.caption.copy(fontWeight = FontWeight.SemiBold))
        }
        if (row.isUndone) Text(StudioText.t("Taken back"), style = Forge.type.subhead, color = Forge.colors.textSecondary)
        else StrengthRowAction(StudioText.t("Undo"), description = StudioText.t("Undo") + ", " + row.title, onClick = onUndo)
    }
}
