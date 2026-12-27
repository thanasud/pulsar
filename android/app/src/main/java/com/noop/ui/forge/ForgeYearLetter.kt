package com.noop.ui.forge

import com.noop.core.CoreRead

// The year letter on demand (wave 2, the long view), shared by Trends' "Your year" row and the inbox.

/** `YearReview.soFarMinimumDays`: the days a year needs before a letter about it is written. */
internal const val YEAR_SO_FAR_MINIMUM_DAYS = 14

/**
 * The year letter a wearer asked for (`longview.yearLetter`, the iPhone's `YearLetterDelivery.onDemand`): posted to
 * the inbox as read and its id returned, null while the year holds too few days. Blocking.
 */
internal fun openYearLetter(context: android.content.Context): String? {
    CoreRead.open(context)
    val dismissed = kotlinx.coroutines.runBlocking { dismissedTrainingWorkouts(context) }
    val letter = com.noop.core.CoreLongView.yearLetter(annual = false, dismissedWorkouts = dismissed) ?: return null
    val store = com.noop.ui.UpdateStore.from(context)
    val posted = store.postMessage(letter.kind, letter.numbers, letter.id) ?: return null
    store.markMessageRead(posted.id)
    return posted.id
}

/**
 * Demo builds only: the demo account's year so far as an unread letter in the inbox, posted once after the core wrote
 * the account (`CoreRead.open`), as the iPhone's `--demo-data` posts it (`YearLetterDelivery.seedDemoInbox`). Does not
 * open the core itself: the caller is the core's opening. Blocking.
 */
internal fun seedDemoYearLetter(context: android.content.Context) {
    val letter = com.noop.core.CoreLongView.yearLetter(annual = false, dismissedWorkouts = emptyList()) ?: return
    com.noop.ui.UpdateStore.from(context).postMessage(letter.kind, letter.numbers, letter.id)
}
