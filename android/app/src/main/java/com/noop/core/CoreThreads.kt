package com.noop.core

import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers

/**
 * The threads the data layer runs on, apart from [Dispatchers.IO]'s own 64.
 *
 * Several screens reach the store through a blocking adapter (`runBlocking` in [CoreUserInputs.ensure],
 * `goalLastSync`, `NoopApplication.activeDeviceId`) from a thread of [Dispatchers.IO]. While the inner read asked
 * for a thread of the same pool, 64 such callers at once left none for it: every one of them waited for good, and no
 * screen loaded again until the process ended. Seen on 2026-12-22 after opening the app about thirty times in one
 * process, which a strap connection keeps alive between openings.
 *
 * Views of [Dispatchers.IO] made by `limitedParallelism` have threads of their own and do not count against its 64.
 * The order is fixed, so no pool ever waits for itself: a caller on any thread may wait for [inputs] or [store],
 * [inputs] may wait for [store], and work on [store] waits for no other coroutine.
 */
internal object CoreThreads {
    /** One statement against the core's store ([CoreDb]), and nothing that waits for a coroutine. */
    val store: CoroutineDispatcher = Dispatchers.IO.limitedParallelism(8)

    /** The journal and water rows ([CoreUserInputs]); adopting them reads through [store]. */
    val inputs: CoroutineDispatcher = Dispatchers.IO.limitedParallelism(4)
}
