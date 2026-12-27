package com.noop.core

import android.os.Looper
import androidx.compose.runtime.mutableStateOf
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch

/**
 * A fixed table of the core (which unit, which colour, which keys), which cannot change while the app runs. Asked for
 * once, at launch ([warm]), and held. A screen that needs it earlier never waits: it reads [none], the table is asked
 * for behind it, and the screen draws again when it is there. A call the core did not answer is asked again.
 */
internal class CoreTable<T : Any>(private val none: T, private val ask: () -> T?) {
    private val held = mutableStateOf<T?>(null)
    @Volatile private var asking = false

    val value: T
        get() {
            held.value?.let { return it }
            if (!SwiftCore.available) return none
            if (Looper.myLooper() != Looper.getMainLooper()) return warm() ?: none
            if (!asking) {
                asking = true
                scope.launch { try { warm() } finally { asking = false } }
            }
            return none
        }

    /** Asks the core now; blocking, off the main thread. */
    fun warm(): T? = held.value ?: runCatching(ask).getOrNull()?.also { held.value = it }

    private companion object {
        val scope by lazy { CoroutineScope(SupervisorJob() + CoreThreads.store) }
    }
}
