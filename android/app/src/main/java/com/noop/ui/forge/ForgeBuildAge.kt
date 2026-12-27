package com.noop.ui.forge

import android.icu.text.RelativeDateTimeFormatter
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Schedule
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.noop.BuildIdentity
import com.noop.R
import com.noop.core.CoreBuildFreshness
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.text.DateFormat
import java.text.SimpleDateFormat
import java.util.Locale
import java.util.TimeZone

/**
 * How old this testing build is, for About and the Settings hub, as the iPhone's `BuildAge` says it. The rules
 * (what the stamp says, when a build counts as old) are the core's `BuildFreshness`; this only words the answer.
 * Null for a release and for a build without a dated stamp.
 */
@Composable
internal fun rememberTestingBuildAge(): CoreBuildFreshness.Reading? {
    val reading by produceState<CoreBuildFreshness.Reading?>(null) {
        value = withContext(Dispatchers.IO) { CoreBuildFreshness.read(BuildIdentity.stamp) }
            ?.takeIf { it.isTesting && it.day != null && it.ageDays != null }
    }
    return reading
}

/** "12 Dec 2026", in the stamp's own UTC day. */
internal fun buildDayText(reading: CoreBuildFreshness.Reading): String {
    val utc = TimeZone.getTimeZone("UTC")
    val parse = SimpleDateFormat("yyyy-MM-dd", Locale.US).apply { timeZone = utc }
    val date = runCatching { parse.parse(reading.day ?: "") }.getOrNull() ?: return reading.day.orEmpty()
    return DateFormat.getDateInstance(DateFormat.MEDIUM).apply { timeZone = utc }.format(date)
}

/** "14 days ago", "yesterday", "today", in the reader's language, counted in days as on the iPhone. */
internal fun buildAgoText(reading: CoreBuildFreshness.Reading): String {
    val f = RelativeDateTimeFormatter.getInstance()
    return when (val days = reading.ageDays ?: 0) {
        0 -> f.format(RelativeDateTimeFormatter.Direction.THIS, RelativeDateTimeFormatter.AbsoluteUnit.DAY)
        1 -> f.format(RelativeDateTimeFormatter.Direction.LAST, RelativeDateTimeFormatter.AbsoluteUnit.DAY)
        else -> f.format(days.toDouble(), RelativeDateTimeFormatter.Direction.LAST,
                         RelativeDateTimeFormatter.RelativeUnit.DAYS)
    }
}

/** The line under the version in About. */
@Composable
internal fun BuildAgeLine(reading: CoreBuildFreshness.Reading) {
    val colors = Forge.colors
    Text(
        stringResource(R.string.forge_build_age_line, buildDayText(reading), buildAgoText(reading)),
        style = Forge.type.footnote,
        color = if (reading.stale) ForgeTokens.StrandPalette.statusWarningForeground.resolve() else colors.textSecondary,
    )
}

/** Above the Settings groups, only for a testing build from two weeks on; opens About. */
@Composable
internal fun StaleBuildNote(onOpenAbout: () -> Unit) {
    val reading = rememberTestingBuildAge()?.takeIf { it.stale } ?: return
    ForgeCard(Modifier.fillMaxWidth(), radius = ForgeMetrics.groupedRadius, contentPadding = 0.dp) {
        HubRow(
            Icons.Rounded.Schedule, ForgeTokens.StrandPalette.statusWarningForeground.resolve(),
            stringResource(R.string.forge_build_age_stale_title, buildAgoText(reading)),
            stringResource(R.string.forge_build_age_stale_detail),
            onClick = onOpenAbout,
        )
    }
}
