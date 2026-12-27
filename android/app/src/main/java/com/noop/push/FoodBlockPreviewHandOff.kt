package com.noop.push

/**
 * Where the agent inbox's food blocks leave the push for the Food page's preview (`docs/AGENT_BRIDGE.md`).
 *
 * The core keeps the blocks it acknowledged in its own queue (`PushFoodInbox`), and they stay there until the wearer
 * closed their preview ([done]), so a block survives the app's process dying with its preview open (review
 * 2026-12-17). [drain] hands the whole waiting list to the installed [receiver], which adds only the copies it does
 * not hold yet. It shows a block for the wearer to confirm and never writes it to the diary itself. The worker drains after
 * every inbox round; the app drains when it comes to the foreground, off the main thread.
 */
object FoodBlockPreviewHandOff {
    @Volatile
    var receiver: ((List<String>) -> Unit)? = null
        set(value) {
            field = value
            if (value != null) Thread { drain() }.start()
        }

    /** Hands every queued block to the installed receiver, oldest first; does nothing without one. */
    @Synchronized
    fun drain() {
        val target = receiver ?: return
        val waiting = runCatching { CorePushBridge.peekFoodBlocks() }.getOrDefault(emptyList()).toMutableList()
        closing.forEach { waiting.remove(it) }
        target(waiting)
    }

    /** Blocks whose preview closed while their removal from the core's queue is still on its way. */
    private val closing = mutableListOf<String>()

    /** A block's preview closed: it leaves the core's queue, and no drain hands it out again meanwhile. */
    fun done(text: String) {
        synchronized(this) { closing.add(text) }
        Thread {
            runCatching { CorePushBridge.foodBlockDone(text) }
            synchronized(this) { closing.remove(text) }
        }.start()
    }
}
