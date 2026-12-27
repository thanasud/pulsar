package com.noop.notif

internal val sampleBuzzPatterns = listOf(
    BuzzPattern.Single, BuzzPattern.Double, BuzzPattern.Triple, BuzzPattern(loops = 5),
    BuzzPattern.UntilTapped, BuzzPattern.UntilDismissed,
)
