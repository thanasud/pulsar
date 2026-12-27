package com.noop.ui

import java.util.Locale

/**
 * The pattern for a date a person reads, in their own language and order ("Di., 22. Dez.", "Tue, Dec 22"), as iOS's
 * `setLocalizedDateFormatFromTemplate`. [skeleton] names the parts ("EEEdMMM"). Several screens pinned these to
 * `Locale.US`, so a German phone read "Tue 22 Dec". Stored day keys stay on `Locale.US`; they are not for reading.
 */
internal fun displayDatePattern(skeleton: String, locale: Locale = Locale.getDefault()): String =
    runCatching { android.text.format.DateFormat.getBestDateTimePattern(locale, skeleton) }.getOrNull()
        // The plain JVM of the unit tests has no Android date patterns.
        ?: skeleton.replace("EEE", "EEE ").replace("dMMM", "d MMM").replace("MMMy", "MMM y")
