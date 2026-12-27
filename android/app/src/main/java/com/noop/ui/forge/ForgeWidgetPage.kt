package com.noop.ui.forge

import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import com.noop.core.CoreRead
import com.noop.ui.AppViewModel
import com.noop.widget.WidgetPage
import com.noop.widget.WidgetPageNavigation
import java.time.LocalDate

/** Where a widget's page lives in the app: a tab, a destination of More, the coach, or a page of its own. */
internal sealed interface WidgetPlace {
    data class Tab(val tab: ForgeTab) : WidgetPlace
    data class Dest(val dest: MoreDest) : WidgetPlace
    data class Metric(val metric: CoreRead.Metric) : WidgetPlace
    data object Heart : WidgetPlace
    data object Energy : WidgetPlace
    data object Coach : WidgetPlace
}

/**
 * The place of [page] with the tabs that are shown: the iPhone opens the Nutrition and the Health tab where the design
 * has them and the same content as a page where it does not. Null for the two pages Today opens itself.
 */
internal fun widgetPlace(page: WidgetPage, tabs: List<ForgeTab>): WidgetPlace? {
    fun tabOr(tab: ForgeTab, dest: MoreDest) = if (tab in tabs) WidgetPlace.Tab(tab) else WidgetPlace.Dest(dest)
    return when (page) {
        WidgetPage.Weight, WidgetPage.Charge -> null
        WidgetPage.Sleep -> WidgetPlace.Tab(ForgeTab.Sleep)
        WidgetPage.Health -> tabOr(ForgeTab.Health, MoreDest.Vitals)
        WidgetPage.Food -> tabOr(ForgeTab.Nutrition, MoreDest.Food)
        WidgetPage.Hrv -> WidgetPlace.Metric(CoreRead.Metric.Hrv)
        WidgetPage.RestingHr -> WidgetPlace.Metric(CoreRead.Metric.RestingHr)
        WidgetPage.Steps -> WidgetPlace.Metric(CoreRead.Metric.Steps)
        WidgetPage.Workouts -> WidgetPlace.Dest(MoreDest.Workouts)
        WidgetPage.TrainingLoad -> WidgetPlace.Dest(MoreDest.TrainingLoad)
        WidgetPage.Goals -> WidgetPlace.Dest(MoreDest.Goals)
        WidgetPage.Stress -> WidgetPlace.Dest(MoreDest.Stress)
        WidgetPage.Energy -> WidgetPlace.Energy
        WidgetPage.Heart -> WidgetPlace.Heart
        WidgetPage.Coach -> WidgetPlace.Coach
    }
}

/**
 * Takes a tapped widget's page once and shows it over the tabs, or moves to its tab. [close] shuts what covers the
 * tabs first; a weight or score widget's tap shuts it too, because Today opens those pages itself.
 */
@Composable
internal fun ForgeWidgetPageHost(viewModel: AppViewModel, close: () -> Unit, onOpenSettings: () -> Unit,
                                 onOpenCoach: (() -> Unit)?) {
    val requested by WidgetPageNavigation.open.collectAsState()
    val weight by com.noop.widget.WeightNavigation.open.collectAsState()
    val score by com.noop.widget.ScoreNavigation.open.collectAsState()
    val select = LocalForgeTabSelect.current
    val nav = rememberMoreNavigator()
    var shown by rememberSaveable { mutableStateOf<WidgetPage?>(null) }
    fun clear() {
        close()
        shown = null
        while (nav.stack.isNotEmpty()) nav.pop()
    }
    LaunchedEffect(weight, score) { if (weight || score != null) clear() }
    // A tapped notification's page takes the place of a widget's.
    val notified by com.noop.notif.NotificationOpen.pending.collectAsState()
    LaunchedEffect(notified) {
        if (notified != null) { shown = null; while (nav.stack.isNotEmpty()) nav.pop() }
    }
    LaunchedEffect(requested) {
        val page = requested ?: return@LaunchedEffect
        WidgetPageNavigation.open.value = null
        clear()
        val tabs = ForgeDesign.tabs(ForgeDesign.preview, com.noop.ui.BottomBarStyleStore.coachEnabled)
        when (val place = widgetPlace(page, tabs)) {
            is WidgetPlace.Tab -> select(place.tab)
            is WidgetPlace.Dest -> nav.push(MoreRoute.Dest(place.dest))
            // Off, the coach is hidden everywhere; the tap then only opens the app.
            WidgetPlace.Coach -> onOpenCoach?.invoke()
            is WidgetPlace.Metric, WidgetPlace.Heart, WidgetPlace.Energy -> shown = page
            null -> Unit
        }
    }
    MoreOverlay(nav, viewModel, onOpenSettings = { clear(); onOpenSettings() })
    val back = { shown = null }
    when (val place = shown?.let { widgetPlace(it, emptyList()) }) {
        is WidgetPlace.Metric -> ForgeMetricDetail(place.metric, viewModel, onDismiss = back)
        WidgetPlace.Heart -> ForgeOverlayPage(onDismiss = back) {
            ForgeSceneBackdrop(ForgeBackdrop.Sky) { ForgeDayHeartRatePage(LocalDate.now(), onBack = back) }
        }
        WidgetPlace.Energy -> ForgeOverlayPage(onDismiss = back) {
            ForgeSceneBackdrop(ForgeBackdrop.Sky) { ForgeEnergyDetailPage(onBack = back) }
        }
        else -> Unit
    }
}
