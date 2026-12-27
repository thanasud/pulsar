package com.noop.ui.forge

import android.text.format.DateFormat
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.noop.R
import com.noop.core.StudioText
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.util.Locale

/**
 * The label of the thin dashed line where the imported WHOOP history ends on a Trends chart (iOS
 * `ForgeImportedHistoryEndNote`): what the line is, its [day] and one sentence behind the info symbol.
 */
@Composable
internal fun ForgeImportedHistoryEndNote(day: LocalDate) {
    val colors = Forge.colors
    val locale = Locale.getDefault()
    val date = day.format(DateTimeFormatter.ofPattern(DateFormat.getBestDateTimePattern(locale, "dMMMyyyy"), locale))
    var explained by remember { mutableStateOf(false) }
    Column {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            Canvas(Modifier.width(1.dp).height(16.dp)) {
                drawLine(colors.textSecondary, Offset(size.width / 2, 0f), Offset(size.width / 2, size.height), strokeWidth = 1.dp.toPx(),
                         pathEffect = PathEffect.dashPathEffect(floatArrayOf(2.dp.toPx(), 3.dp.toPx())))
            }
            Column(Modifier.weight(1f)) {
                Text(StudioText.t("From here calculated by Forge"), style = Forge.type.caption, color = colors.textSecondary)
                Text(date, style = Forge.type.caption, color = colors.textTertiary)
            }
            IconButton(onClick = { explained = !explained }) {
                Icon(if (explained) Icons.Filled.Info else Icons.Outlined.Info,
                     contentDescription = stringResource(R.string.forge_ex_what_this_means), tint = colors.textSecondary,
                     modifier = Modifier.size(20.dp))
            }
        }
        if (explained) {
            Text(StudioText.t("Up to this line the scores come from your WHOOP export. After it Forge works them out on this phone, so a step here can come from the change and not from you."),
                 style = Forge.type.caption, color = colors.textSecondary)
        }
    }
}
