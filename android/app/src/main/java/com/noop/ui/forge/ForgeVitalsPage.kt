package com.noop.ui.forge

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.MonitorHeart
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.noop.R
import com.noop.core.StudioText
import com.noop.ui.AppViewModel
import com.noop.ui.NoopPrefs
import com.noop.ui.UnitPrefs
import com.noop.ui.displayDatePattern
import com.noop.ui.latestVitals
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.util.Locale

/**
 * "Your vitals", as iOS's `ForgeVitalBandsPage`: each vital on its own band against the wearer's usual. The bands stood
 * on the heart area page until the navigation round of 2026-12-17 removed the area pages; the iPhone got this page then,
 * Android did not. The vitals are the Health tab's own ([latestVitals]), so a dot in the band here is a tile in range
 * there. Analysis migration required: no.
 */
@Composable
internal fun ForgeVitalsPage(viewModel: AppViewModel, onBack: () -> Unit) {
    val context = LocalContext.current
    val days by viewModel.recentDays.collectAsStateWithLifecycle()
    val daysRead by viewModel.recentDaysRead.collectAsStateWithLifecycle()
    val spo2CandidateByDay by viewModel.spo2CandidateByDay.collectAsStateWithLifecycle()
    val hrvOverCountByDay by viewModel.hrvOverCountByDay.collectAsStateWithLifecycle()
    val vitals = remember(days, spo2CandidateByDay, hrvOverCountByDay) {
        latestVitals(days, UnitPrefs.temperature(context), spo2CandidateByDay, NoopPrefs.spo2CandidateDisplay(context),
                     hrvOverCountByDay = hrvOverCountByDay)
    }
    SettingsColumn {
        PageTitle(stringResource(R.string.forge_hh_your_vitals), onBack, trailing = {
            ForgeCoachPicture(Icons.Rounded.Favorite, Icons.Rounded.MonitorHeart,
                              ForgeTokens.StrandPalette.liquidHeart.resolve(), Modifier.size(CoachPictureSize.medium))
        })
        // Loading is not empty (W2-7): "No readings yet" only once the days were read.
        val lastDay = remember(days, vitals) {
            if (vitals.any { it.value != null }) null
            else days.filter { it.avgHrv != null || it.restingHr != null || it.respRateBpm != null }.maxOfOrNull { it.day }
        }
        when {
            !daysRead -> VitalsLoading()
            // The vitals leave out a reading that is no longer current. With older ones stored, "No readings yet" was
            // wrong: the page names the last one and what brings the next, as the iPhone does.
            lastDay != null -> ForgeCard(Modifier.fillMaxWidth(), contentPadding = 16.dp) {
                Text(StudioText.t("Last reading %@. Wear the strap overnight to fill these in.", vitalsDay(lastDay)),
                     style = Forge.type.body, color = Forge.colors.text)
            }
            else -> ForgeVitalBandsSection(vitals)
        }
    }
}

/** With the month in full: the sentence goes on with a full stop, and "2. Dez.." had two. */
private fun vitalsDay(day: String): String = runCatching {
    LocalDate.parse(day).format(DateTimeFormatter.ofPattern(displayDatePattern("dMMMM"), Locale.getDefault()))
}.getOrDefault(day)

/** Three bands' shapes while the days are read, spoken once as loading. */
@Composable
private fun VitalsLoading() {
    val loading = stringResource(R.string.forge_a_loading)
    ForgeCard(Modifier.fillMaxWidth().clearAndSetSemantics { contentDescription = loading }, contentPadding = 16.dp) {
        Column(verticalArrangement = Arrangement.spacedBy(28.dp)) {
            repeat(3) {
                Column(Modifier.padding(vertical = ForgeMetrics.space1), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    ForgeLoadingBar(110.dp, 12.dp)
                    ForgeLoadingBar(72.dp, 24.dp)
                    ForgeLoadingBar(240.dp, 8.dp)
                }
            }
        }
    }
}
