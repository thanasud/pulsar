package com.noop.core

import java.util.concurrent.CompletableFuture
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicLong

/**
 * One core read for everybody who asks the same question at the same time.
 *
 * Today's cards each read for themselves, so while the core was busy after a cold start the same food day, tile
 * history and Momentum feed stood in its queue up to eleven times (thread dump, 2026-12-22), and every page behind
 * them waited for all of it. A second caller with the same operation and arguments now waits for the first one's
 * answer. Nothing is kept: once the answer is out, the next question goes to the core again.
 *
 * A read after a change must never get an answer from before it. So every operation that is not known to only read
 * counts as a change ([reads]), when it begins and again when it ends, and only reads of the same count and the same
 * data revision share. An unknown operation therefore costs sharing, never correctness.
 */
internal class CoreSharedReads(private val revision: () -> Long) {
    private val running = ConcurrentHashMap<String, CompletableFuture<String?>>()
    private val changes = AtomicLong()

    fun call(op: String, args: String, ask: () -> String?): String? {
        if (op !in SHARED) {
            if (reads(op)) return ask()
            changes.incrementAndGet()
            try { return ask() } finally { changes.incrementAndGet() }
        }
        val key = "$op\u0000$args\u0000${changes.get()}\u0000${revision()}"
        val mine = CompletableFuture<String?>()
        val first = running.putIfAbsent(key, mine)
        // The first caller failed (an out-of-memory answer, say): this one asks for itself rather than fail with it.
        if (first != null) return runCatching { first.get() }.getOrElse { ask() }
        try {
            return ask().also { mine.complete(it) }
        } catch (t: Throwable) {
            mine.completeExceptionally(t)
            throw t
        } finally {
            running.remove(key, mine)
        }
    }

    companion object {
        /** The reads several cards ask at once. `goals.snapshot` also evaluates the goals, which once is enough. */
        private val SHARED = setOf(
            "food.day", "read.tileHistory", "momentum.feed", "goals.snapshot", "today.snapshot", "today.stateLine",
            "read.effortRestingHR", "read.liveEffort",
        )

        /** Whether [op] only reads. Anything not named here counts as a change. */
        private fun reads(op: String): Boolean = op.startsWith("read.") || op.startsWith("l10n.") || op == "sql.query" ||
            op == "strap.clock"   // a pure step: its state travels in the arguments
    }
}
