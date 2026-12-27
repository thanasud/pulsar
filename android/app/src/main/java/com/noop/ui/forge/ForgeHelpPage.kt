package com.noop.ui.forge

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowForward
import androidx.compose.material.icons.rounded.ArrowCircleDown
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.BatteryStd
import androidx.compose.material.icons.rounded.BedtimeOff
import androidx.compose.material.icons.rounded.TouchApp
import androidx.compose.material.icons.rounded.BugReport
import androidx.compose.material.icons.rounded.CalendarMonth
import androidx.compose.material.icons.rounded.DirectionsRun
import androidx.compose.material.icons.rounded.Download
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.Flag
import androidx.compose.material.icons.rounded.GridView
import androidx.compose.material.icons.rounded.History
import androidx.compose.material.icons.rounded.Lightbulb
import androidx.compose.material.icons.rounded.LocalHospital
import androidx.compose.material.icons.rounded.Notifications
import androidx.compose.material.icons.rounded.RadioButtonChecked
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.SettingsInputAntenna
import androidx.compose.material.icons.rounded.Shield
import androidx.compose.material.icons.rounded.Storage
import androidx.compose.material.icons.rounded.Bolt
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material3.Icon
import androidx.compose.material3.minimumInteractiveComponentSize
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.produceState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.noop.R
import com.noop.core.CoreHelp
import com.noop.core.StudioText
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.launch

/**
 * Where a help topic's "Show me" asked to go (`HelpTarget` on iOS, the same keys). The shell closes what covers Today
 * and selects it; Today opens the place and clears this. One funnel for the guide page, the coach and the tips.
 */
object ForgeHelpRequest {
    var target by mutableStateOf<String?>(null)
}

/**
 * How it works (owner 2026-11-28, onboarding round 7), as iOS `ForgeHelpView`: the shared help source with a search
 * field and "Show me" on each topic that has a place. Texts and labels come from the core, so both apps say the same.
 */
@Composable
internal fun ForgeHelpPage(title: String, onBack: () -> Unit) {
    var query by rememberSaveable { mutableStateOf("") }
    var read by remember { mutableStateOf(false) }
    val page by produceState(CoreHelp.Page(emptyList(), emptyMap()), query) {
        value = withContext(Dispatchers.IO) { CoreHelp.topics(query) }
        read = true
    }
    val colors = Forge.colors
    SettingsColumn {
        PageTitle(title, onBack)
        OutlinedTextField(
            value = query, onValueChange = { query = it }, singleLine = true,
            placeholder = { Text(StudioText.t("Search the guide")) },
            leadingIcon = { Icon(Icons.Rounded.Search, contentDescription = null) },
            shape = RoundedCornerShape(ForgeMetrics.groupedRadius),
            colors = OutlinedTextFieldDefaults.colors(
                focusedContainerColor = colors.surface, unfocusedContainerColor = colors.surface,
                focusedBorderColor = Color.Transparent, unfocusedBorderColor = Color.Transparent,
                focusedTextColor = colors.text, unfocusedTextColor = colors.text,
            ),
            modifier = Modifier.fillMaxWidth(),
        )
        // The controls' words are `CoreHelp.labels` through the catalogue, which answers at once: read with the topics,
        // the button stood there empty until they came.
        var tipsOn by rememberSaveable { mutableStateOf(true) }
        val pageScope = androidx.compose.runtime.rememberCoroutineScope()
        androidx.compose.runtime.LaunchedEffect(Unit) { tipsOn = withContext(Dispatchers.IO) { com.noop.core.CoreHelpTour.tipsEnabled() } }
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            androidx.compose.material3.OutlinedButton(onClick = {
                pageScope.launch { withContext(Dispatchers.IO) { com.noop.core.CoreHelpTour.start() }; ForgeHelpRequest.target = "today" }
            }) { Text(StudioText.t("Start the tour")) }
            Spacer(Modifier.weight(1f))
            Text(StudioText.t("Tips"), style = Forge.type.body, color = colors.text)
            Spacer(Modifier.width(ForgeMetrics.space2))
            androidx.compose.material3.Switch(checked = tipsOn, onCheckedChange = { on ->
                tipsOn = on
                pageScope.launch(Dispatchers.IO) { com.noop.core.CoreHelpTour.tipsEnabled(on) }
            })
        }
        if (!read) ForgePageLoading(cards = 3)
        else if (page.sections.isEmpty() && query.isNotBlank()) {
            Text(page.labels["empty"].orEmpty(), style = Forge.type.body, color = colors.textSecondary)
        }
        page.sections.forEach { section ->
            SectionHeader(section.title)
            ForgeCard(Modifier.fillMaxWidth(), radius = ForgeMetrics.groupedRadius, contentPadding = 0.dp) {
                section.topics.forEachIndexed { i, topic ->
                    HelpRow(topic, helpHue(topic.symbol).symbol(), page.labels["showMe"].orEmpty()) {
                        ForgeHelpRequest.target = topic.target
                    }
                    if (i < section.topics.lastIndex) HubDivider(MenuRowLabelInset)
                }
            }
        }
    }
}

@Composable
private fun HelpRow(topic: CoreHelp.Topic, tint: Color, showMe: String, onShow: () -> Unit) {
    val colors = Forge.colors
    Row(Modifier.fillMaxWidth().padding(horizontal = ForgeMetrics.space4, vertical = ForgeMetrics.space3),
        verticalAlignment = Alignment.Top) {
        ForgeMenuIcon(helpIcon(topic.symbol), tint, SettingsGlyphSize)
        Spacer(Modifier.width(ForgeMetrics.space3))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space1)) {
            Text(topic.title, style = Forge.type.body.copy(fontWeight = FontWeight.SemiBold), color = colors.text)
            Text(topic.body, style = Forge.type.subhead, color = colors.textSecondary)
            if (topic.target.isNotEmpty()) {
                Row(Modifier.padding(top = ForgeMetrics.space1).clickable(role = Role.Button, onClick = onShow),
                    horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space1),
                    verticalAlignment = Alignment.CenterVertically) {
                    Text(showMe, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = colors.accent)
                    Icon(Icons.AutoMirrored.Rounded.ArrowForward, contentDescription = null, tint = colors.accent,
                         modifier = Modifier.size(16.dp))
                }
            }
        }
    }
}

/**
 * A help topic's menu colour, by its symbol (`HelpTopic.symbol`): the topic it is about (ForgeMenuHues), with an
 * explicit hue where its section already carries that colour. Twenty-one topics and thirteen hues, so no hue repeats
 * inside a section, while the page as a whole repeats some.
 */
internal fun helpHue(symbol: String): MenuHue = when (symbol) {
    "square.grid.2x2" -> MenuTopic.device.hue
    "hand.tap" -> MenuHue.cyan                    // device blue is the tiles' in Today
    "circle.circle" -> MenuHue.orange             // the three scores have no topic of their own
    "lightbulb" -> MenuTopic.coach.hue
    "sparkle" -> MenuTopic.goals.hue              // Momentum
    "bell" -> MenuTopic.neutral.hue
    "cross.case" -> MenuTopic.heart.hue           // sick, injured or a break
    "square.and.pencil" -> MenuTopic.journal.hue
    "battery.75percent" -> MenuTopic.food.hue     // battery is food's in the table
    "antenna.radiowaves.left.and.right" -> MenuTopic.device.hue
    "exclamationmark.shield" -> MenuTopic.neutral.hue
    "calendar" -> MenuTopic.coach.hue             // the first days, while Forge learns your usual
    "bed.double" -> MenuTopic.sleep.hue
    "heart" -> MenuTopic.heart.hue
    "figure.run" -> MenuTopic.training.hue
    "arrow.down.circle" -> MenuTopic.water.hue
    "flag" -> MenuTopic.goals.hue
    "sparkles" -> MenuTopic.coach.hue
    "externaldrive" -> MenuTopic.water.hue
    "clock.arrow.circlepath" -> MenuHue.blue      // water teal is the backup's in the same section
    else -> MenuTopic.neutral.hue
}

/** The topic's SF Symbol name (`HelpTopic.symbol`) as a Material icon. */
private fun helpIcon(symbol: String): ImageVector = when (symbol) {
    "square.grid.2x2" -> Icons.Rounded.GridView
    "hand.tap" -> Icons.Rounded.TouchApp
    "circle.circle" -> Icons.Rounded.RadioButtonChecked
    "lightbulb" -> Icons.Rounded.Lightbulb
    "sparkle" -> Icons.Rounded.Bolt
    "bell" -> Icons.Rounded.Notifications
    "cross.case" -> Icons.Rounded.LocalHospital
    "square.and.pencil" -> Icons.Rounded.Edit
    "battery.75percent" -> Icons.Rounded.BatteryStd
    "antenna.radiowaves.left.and.right" -> Icons.Rounded.SettingsInputAntenna
    "exclamationmark.shield" -> Icons.Rounded.Shield
    "calendar" -> Icons.Rounded.CalendarMonth
    "bed.double" -> Icons.Rounded.BedtimeOff
    "heart" -> Icons.Rounded.Favorite
    "figure.run" -> Icons.Rounded.DirectionsRun
    "arrow.down.circle" -> Icons.Rounded.Download
    "flag" -> Icons.Rounded.Flag
    "sparkles" -> Icons.Rounded.AutoAwesome
    "externaldrive" -> Icons.Rounded.Storage
    "clock.arrow.circlepath" -> Icons.Rounded.History
    else -> Icons.Rounded.BugReport
}

/** The first-week line under Today's header (iOS `ForgeFirstWeekLine`): a quiet row, no card of its own. */
@Composable
internal fun ForgeFirstWeekLine(text: String, onClose: (() -> Unit)? = null) {
    Row(Modifier.fillMaxWidth().padding(horizontal = ForgeMetrics.space1), horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space2),
        verticalAlignment = Alignment.Top) {
        Icon(Icons.Rounded.CalendarMonth, contentDescription = null, tint = Forge.colors.accent, modifier = Modifier.size(16.dp))
        Text(text, style = Forge.type.caption, color = Forge.sceneInk.secondary, modifier = Modifier.weight(1f))
        if (onClose != null) {
            // A 48 dp touch area around the same small cross (Forge round 2026-12-17, item 7).
            Icon(Icons.Rounded.Close, contentDescription = stringResource(R.string.l10n_components_close_bbfa773e), tint = Forge.colors.textTertiary,
                 modifier = Modifier.clickable(role = Role.Button, onClick = onClose)
                     .minimumInteractiveComponentSize().size(16.dp))
        }
    }
}

/**
 * The strap's first history download on Today, as iOS's `ForgeFirstSyncLine` (package E, 2026-12-17): "Loading strap
 * history: 40 %" while the first week runs and the strap hands over its history, so a new wearer sees that something is
 * happening. The line and its percent are the core's (`CoreHelp.firstSyncLine`, `FirstWeekLine.historyPercent`).
 */
@Composable
internal fun ForgeFirstSyncLine(text: String) {
    Row(Modifier.fillMaxWidth().padding(horizontal = ForgeMetrics.space1).semantics(mergeDescendants = true) {},
        horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space2), verticalAlignment = Alignment.Top) {
        Icon(Icons.Rounded.ArrowCircleDown, contentDescription = null, tint = Forge.colors.accent, modifier = Modifier.size(16.dp))
        Text(text, style = Forge.type.caption, color = Forge.sceneInk.secondary, modifier = Modifier.weight(1f))
    }
}

/**
 * The tour step while the tour runs, as iOS's `ForgeTourCard`, under the first-week line. [revision] moves on when a
 * step was done here. Tips go to the inbox since 2026-12-12 (`HelpTipNotifier`).
 */
@Composable
internal fun ForgeTourCard(coachOn: Boolean, revision: Int, onChanged: () -> Unit) {
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    val step by produceState<com.noop.core.CoreHelpTour.Step?>(null, revision, coachOn) {
        value = withContext(Dispatchers.IO) { com.noop.core.CoreHelpTour.current(coachOn) }
    }
    val colors = Forge.colors
    val current = step ?: return
    ForgeCard(Modifier.fillMaxWidth(), radius = ForgeMetrics.groupedRadius) {
        Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space1)) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(current.progress, style = Forge.type.caption.copy(fontWeight = FontWeight.SemiBold), color = colors.accent,
                     modifier = Modifier.weight(1f))
                Text(current.skip, style = Forge.type.caption.copy(fontWeight = FontWeight.SemiBold), color = colors.textSecondary,
                     modifier = Modifier.clickable(role = Role.Button) {
                         scope.launch { withContext(Dispatchers.IO) { com.noop.core.CoreHelpTour.skip() }; onChanged() }
                     }.minimumInteractiveComponentSize())
            }
            Text(current.topic.title, style = Forge.type.headline, color = colors.text)
            Text(current.topic.body, style = Forge.type.caption, color = colors.textSecondary)
        }
    }
}
