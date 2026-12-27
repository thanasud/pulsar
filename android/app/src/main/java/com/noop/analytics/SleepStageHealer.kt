package com.noop.analytics

/**
 * Stages a sleep window from the strap's raw streams through the shared core (`EditedSleepHeal.restage`, as on
 * the Apple apps), with the wearer's own stager settings. A manual nap uses it ([com.noop.data.WhoopRepository]
 * `addManualNap`); the core's own pass heals edited nights. The Kotlin stager this object used to fall back to is
 * gone with the Kotlin scoring (decisions 2026-12-17), so a build without the core stages nothing.
 */
object SleepStageHealer {

    /**
     * The core's staging of a window, with the wearer's own stager settings; null when this build has no core.
     * `NoopApplication` points it at [com.noop.core.CoreMath.restage]. An answer whose value is null means the core
     * found too little raw data.
     */
    @Volatile var coreRestage: ((deviceId: String, start: Long, end: Long) -> com.noop.core.CoreMath.Answer<String?>?)? = null

    /**
     * The encoded `stagesJSON` for `[start, end]` read under the strap [deviceId], or null when the core is not
     * loaded, gave no answer, or found the window too sparse to stage. The caller keeps its own stand-in then.
     */
    fun restageFromRaw(deviceId: String, start: Long, end: Long): String? =
        coreRestage?.invoke(deviceId, start, end)?.value
}
