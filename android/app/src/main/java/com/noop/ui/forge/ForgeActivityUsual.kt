package com.noop.ui.forge

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.WbTwilight
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import com.noop.core.CoreActivityCost

// Analysis migration required: no. Presentation of the core's `activity.usual` (iOS `ActivityUsualLine`).

/** What [sport] usually does to the next morning, in the core's words; null while there is nothing reliable to say. */
@Composable
internal fun rememberActivityUsual(sport: String): String? {
    val context = LocalContext.current
    val line by produceState<String?>(null, sport) {
        val dismissed = dismissedTrainingWorkouts(context)
        value = core(context) { CoreActivityCost.usual(sport, dismissed) }
    }
    return line
}

/** The line on a workout's page, in the sheet's own type (iOS `ActivityUsualLine`). */
@Composable
internal fun ActivityUsualLine(line: String) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space2),
        verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Rounded.WbTwilight, contentDescription = null, tint = Forge.colors.charge, modifier = Modifier.size(20.dp))
        Text(line, style = Forge.type.subhead, color = Forge.colors.text, modifier = Modifier.weight(1f))
    }
}
