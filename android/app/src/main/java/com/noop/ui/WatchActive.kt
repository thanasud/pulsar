package com.noop.ui

import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.noop.core.CoreHealthPlatform

/**
 * The one question "is a Health Connect watch the active device?" (NOOP without a strap). iOS asks it as
 * `Repository.activeDeviceIsAppleWatch`; every Android screen that hides a strap-only control or swaps strap
 * wording for the watch's asks it here, so the Settings hub, search, alarms, breathing and the rest cannot
 * disagree. Reactive: it follows the registry's active device.
 */
@Composable
fun AppViewModel.watchActive(): Boolean {
    val activeId by activeStrapIdFlow.collectAsStateWithLifecycle()
    return CoreHealthPlatform.isActive(activeId)
}

/**
 * [watchActive] for a screen that is handed no view model (it reads the same activity-scoped [AppViewModel] the
 * shell uses), so copy deep in a page can name the watch without threading the view model through every layer.
 */
@Composable
fun rememberWatchActive(): Boolean =
    androidx.lifecycle.viewmodel.compose.viewModel<AppViewModel>().watchActive()
