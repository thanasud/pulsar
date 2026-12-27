package com.noop.analytics

/** The day-cycle onset markers the core writes (`DayCycleIntelligenceIntegration` in StrandCore); Android only
 *  reads them. The Kotlin step-cycle pass that also wrote them is gone with the Kotlin scoring (decisions
 *  2026-12-17). */
internal object DayCycleIntelligenceIntegration {
    const val ONSET_KEY = "day_cycle_onset_ts"
}
