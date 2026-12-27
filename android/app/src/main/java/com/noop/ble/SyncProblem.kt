package com.noop.ble

import com.noop.core.SwiftCore
import org.json.JSONObject

/**
 * Why the last strap sync brought nothing. Only the case is decided here, where the sync ends; the words are the
 * iPhone's `SyncProblemText`, through the core op `strap.syncProblem`.
 */
sealed interface SyncProblem {
    /** The strap stopped answering before it handed over anything. */
    data object StrapQuiet : SyncProblem

    /** The strap's newest entry is dated ahead of today. */
    data object ClockAhead : SyncProblem

    /** The sync finished with nothing, again and again; [newestSec] only when the strap's newest entry is
     *  old, [clock] what is known about the strap's own clock ("good", "wrong" or "unknown"). */
    data class Empty(val newestSec: Long?, val nowSec: Long, val noFlashCursor: Boolean, val clock: String = "unknown") :
        SyncProblem

    /** The words for the page, null while the core is not loaded. */
    fun text(): String? {
        if (!SwiftCore.available) return null
        val args = args().toString()
        return runCatching { JSONObject(SwiftCore.call("strap.syncProblem", args)!!).getString("text") }.getOrNull()
    }

    private fun args(): JSONObject = when (this) {
        StrapQuiet -> JSONObject().put("problem", "strapQuiet")
        ClockAhead -> JSONObject().put("problem", "clockAhead")
        is Empty -> JSONObject().put("problem", "empty").put("nowSec", nowSec).put("noFlashCursor", noFlashCursor)
            .put("clock", clock)
            .also { json -> newestSec?.let { json.put("newestSec", it) } }
    }
}
