package com.noop.analytics

// StepsEstimateEngineTrace.kt: the Steps live-readout values. The Steps test-mode traces this file once held
// (calibration and raw-counter) left with the Kotlin scoring (decisions 2026-12-17).

/**
 * Pure values for the Steps live-readout panel. Kotlin twin of the Swift StepsReadout. Each parses the
 * STEPS-tagged log tail the Steps test-mode emitters write. No state, no IO, no em-dashes. (Android defers
 * the Compose readout panel for ALL modes, matching the existing split; this twin exists for parity + tests.)
 */
object StepsReadout {
    /** Today's steps for the `stepsToday` id: the most recent scaled-steps figure in the tagged tail (the
     *  5/MG `scaledSteps=` or the WHOOP-4 `stepsEst ... steps=`). null when no step line is present yet. */
    fun stepsToday(taggedTail: List<String>): Int? {
        for (line in taggedTail.asReversed()) {
            val n = intField(line, "scaledSteps=")
            if (n != null) return n
            if (line.contains("stepsEst ")) {
                val e = intField(line, "steps=")
                if (e != null) return e
            }
        }
        return null
    }

    /** Calibration state for the `calibrationState` id: the most recent calibration outcome fragment (the
     *  WHOOP-4 `stepsCal fit ...` or `stepsCal withheld reason=...`). null when no calibration line yet. */
    fun calibrationState(taggedTail: List<String>): String? {
        for (line in taggedTail.asReversed()) {
            val fit = line.indexOf("stepsCal fit ")
            if (fit >= 0) {
                val frag = line.substring(fit + "stepsCal fit ".length).takeWhile { it != '(' }.trim()
                if (frag.isNotEmpty()) return frag
            }
            val withheld = line.indexOf("stepsCal withheld reason=")
            if (withheld >= 0) {
                val frag = line.substring(withheld + "stepsCal withheld reason=".length)
                    .takeWhile { it != '(' }.trim()
                if (frag.isNotEmpty()) return "not calibrated ($frag)"
            }
        }
        return null
    }

    /** Parse a `key=<int>` field out of a line (value runs to the next space). null when absent/non-numeric. */
    internal fun intField(line: String, key: String): Int? {
        val i = line.indexOf(key)
        if (i < 0) return null
        val token = line.substring(i + key.length).takeWhile { it != ' ' }
        return token.toIntOrNull()
    }
}
