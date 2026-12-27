package com.noop.core

import android.os.Handler
import android.os.Looper
import android.view.Choreographer

/**
 * How long the main thread was held during one analysis pass, for the strap log (audit 2026-12-19, Q5).
 *
 * The core's main actor runs on the Android main thread, so a pass can hold the UI. While a pass runs with the app
 * on screen, this counts the frame callbacks that came late: a gap over [LONG_GAP_MS] between two callbacks is time
 * the thread spent on something else. It only observes; nothing waits on it. It counts only while the app is in the
 * foreground: a pass in the background would wake the main thread at the display rate for nothing, so it is not
 * counted and the line says the app was not on screen.
 */
internal object MainThreadBusyMeter {
    private const val LONG_GAP_MS = 50L
    private const val FRAME_MS = 16.7
    private val main = Handler(Looper.getMainLooper())

    private class Run(val startedNs: Long) : Choreographer.FrameCallback {
        @Volatile var active = true
        // Written on the main thread, read by stop() on another: volatile, and read only after active is false.
        @Volatile var lastNs = 0L
        @Volatile var callbacks = 0
        @Volatile var lateGaps = 0
        @Volatile var heldMs = 0.0
        @Volatile var longestMs = 0.0
        @Volatile var leftForeground = false

        override fun doFrame(frameTimeNanos: Long) {
            if (!active) return
            if (!foreground()) { leftForeground = true; return }
            if (lastNs != 0L) {
                val gapMs = (frameTimeNanos - lastNs) / 1_000_000.0
                if (gapMs > LONG_GAP_MS) {
                    lateGaps += 1
                    heldMs += gapMs - FRAME_MS
                    if (gapMs > longestMs) longestMs = gapMs
                }
            }
            lastNs = frameTimeNanos
            callbacks += 1
            Choreographer.getInstance().postFrameCallback(this)
        }
    }

    /** Read on the main thread only, where [CoreForeground] writes it. */
    private fun foreground(): Boolean = CoreForeground.inForeground

    @Volatile private var run: Run? = null

    /** Starts counting, unless a pass is already counted. Callable from any thread. */
    fun start() {
        if (run != null) return
        val r = Run(System.nanoTime())
        run = r
        main.post {
            if (!r.active) return@post
            if (foreground()) Choreographer.getInstance().postFrameCallback(r) else r.leftForeground = true
        }
    }

    /** Stops counting and returns the strap-log line, or null when no pass was being counted. */
    fun stop(): String? {
        val r = run ?: return null
        run = null
        r.active = false
        val seconds = (System.nanoTime() - r.startedNs) / 1_000_000_000.0
        return when {
            r.callbacks < 2 && r.leftForeground ->
                "analysis main thread: app not on screen during the %.1f s pass, not counted".format(java.util.Locale.ROOT, seconds)
            r.callbacks < 2 ->
                "analysis main thread: too few frame callbacks in %.1f s to count".format(java.util.Locale.ROOT, seconds)
            else ->
                "analysis main thread: %d late frame callbacks, %.0f ms held, longest gap %.0f ms, %d callbacks in %.1f s%s".format(
                    java.util.Locale.ROOT, r.lateGaps, r.heldMs, r.longestMs, r.callbacks, seconds,
                    if (r.leftForeground) " (app left the screen during the pass)" else "")
        }
    }
}
