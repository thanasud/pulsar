package com.noop.core

import kotlinx.coroutines.withContext
import org.json.JSONObject

/**
 * Decision 7 (2026-12-17) from the shared core (`UndoDelete`, op `undo.policy`): how long the undo bar stands and
 * whether a delete is confirmed first. iOS reads the same Swift rule, so a delete asks on both phones or on neither.
 */
object CoreUndoDelete {
    const val FOOD_ENTRY = "foodEntry"
    const val MEAL = "meal"
    const val WEIGH_IN = "weighIn"
    const val WORKOUT = "workout"
    const val JOURNAL_INTAKE = "journalIntake"
    const val GOAL_ANSWER = "goalAnswer"

    data class Policy(val confirm: Boolean, val seconds: Double, val failureSeconds: Double)

    /** The answers already given: the rule reads nothing stored, so one question has one answer while the app runs. */
    private val answered = java.util.concurrent.ConcurrentHashMap<String, Policy>()

    /**
     * The rule for deleting [count] things of [kind]. Without the core (the JVM tests) a delete is confirmed and the
     * bar stands the shortest time the core ever gives: asking once too often is the safe side. The first call for a
     * kind and count blocks; call off the main thread.
     */
    fun policy(kind: String, count: Int = 1, screenReader: Boolean = false): Policy {
        val key = "$kind|$count|$screenReader"
        answered[key]?.let { return it }
        val args = JSONObject().put("kind", kind).put("count", count).put("screenReader", screenReader)
        val json = if (!SwiftCore.available) null else runCatching { SwiftCore.call("undo.policy", args.toString()) }
            .getOrNull()?.let { runCatching { JSONObject(it) }.getOrNull() }?.takeUnless { it.has("error") }
        return Policy(json?.optBoolean("confirm", true) ?: true, json?.optDouble("seconds", 5.0) ?: 5.0,
                      json?.optDouble("failureSeconds", 4.0) ?: 4.0)
            // Without an answer the safe side stands for now, and the next delete asks again.
            .also { if (json != null) answered[key] = it }
    }

    /** Whether a delete is confirmed first. A tap launches this; asking the core must not hold the screen. */
    suspend fun needsConfirmation(kind: String, count: Int): Boolean =
        withContext(CoreThreads.store) { policy(kind, count).confirm }
}
