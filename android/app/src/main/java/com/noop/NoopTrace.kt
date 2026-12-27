package com.noop

import android.os.Build
import android.os.Trace

/**
 * Speed, measured where it is felt (W2-7, 2026-12-18): the iPhone's `NoopSignposts` intervals as async trace sections,
 * read in Perfetto (ui.perfetto.dev) or Android Studio's System Trace. The same four names on both phones, so one table
 * compares them; how to record and read them is in docs/fork/performance.md.
 *
 * Async sections, because each interval starts in one frame and ends in a later one. They exist from Android 10 (API 29);
 * below it every call is a no-op. Begun and ended on the main thread, so the open ones are plain fields. An end without
 * a begin, or a second begin before the end, is ignored: a section in the trace is one the app actually measured.
 * While no trace is recording the calls cost next to nothing.
 */
object NoopTrace {
    private const val LAUNCH = "Launch to Today"
    private const val FIRST_SNAPSHOT = "Core first snapshot"
    private const val TAB_SWITCH = "Tab switch"
    private const val PLUS_SHEET = "Plus sheet"

    private val enabled = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q

    private var launchOpen = false
    private var launchDone = false
    private var snapshotOpen = false
    private var snapshotDone = false
    private var tabOpen: String? = null
    private var tabCookie = 0
    private var plusOpen = false

    private fun begin(name: String, cookie: Int) { if (enabled) Trace.beginAsyncSection(name, cookie) }
    private fun end(name: String, cookie: Int) { if (enabled) Trace.endAsyncSection(name, cookie) }

    /** The process started (`NoopApplication.onCreate`). Begins "Launch to Today". */
    fun launchBegan() {
        if (launchOpen || launchDone) return
        launchOpen = true
        begin(LAUNCH, 0)
    }

    /** Today's first read is on screen: the rings and the tiles' day. Ends "Launch to Today", once. */
    fun todayValuesShown() {
        if (!launchOpen) return
        launchOpen = false
        launchDone = true
        end(LAUNCH, 0)
    }

    /** Today's first read from the core started: the store's open and the day with its baselines. */
    fun firstSnapshotBegan() {
        if (snapshotOpen || snapshotDone) return
        snapshotOpen = true
        begin(FIRST_SNAPSHOT, 0)
    }

    /** That first read came back. */
    fun firstSnapshotLoaded() {
        if (!snapshotOpen) return
        snapshotOpen = false
        snapshotDone = true
        end(FIRST_SNAPSHOT, 0)
    }

    /** A tap chose another tab. A switch still open is closed first: only the last one is measured. */
    fun tabSwitchBegan(to: String) {
        if (tabOpen != null) end(TAB_SWITCH, tabCookie)
        tabCookie += 1
        tabOpen = to
        begin(TAB_SWITCH, tabCookie)
    }

    /** A tab's first frame was drawn. Ends the open switch when it is the tab that was chosen. */
    fun tabShown(tab: String) {
        if (tabOpen != tab) return
        tabOpen = null
        end(TAB_SWITCH, tabCookie)
    }

    /** The Plus (Log) sheet was asked for. */
    fun plusSheetBegan() {
        if (plusOpen) return
        plusOpen = true
        begin(PLUS_SHEET, 0)
    }

    /** The Plus sheet's first frame was drawn. */
    fun plusSheetShown() {
        if (!plusOpen) return
        plusOpen = false
        end(PLUS_SHEET, 0)
    }

    /** Waits for the next drawn frame, once: the end mark of an interval sits after it. A single await, not a
     *  frame loop, so it lives here and not in a screen (the battery-saver census counts frame loops in ui/). */
    suspend fun nextFrame() { androidx.compose.runtime.withFrameNanos { } }
}
