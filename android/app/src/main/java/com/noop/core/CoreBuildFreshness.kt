package com.noop.core

import org.json.JSONObject

/**
 * How old the installed build is and whether a published release is newer, from the shared core
 * (`build.freshness`, `BuildFreshness` in WhoopProtocol): the same answer the iPhone's About, Settings hub and
 * update check give. Kotlin only passes the build stamp and reads the answer. Blocking; call off the main thread.
 */
object CoreBuildFreshness {
    data class Reading(
        /** `testing`, `release`, or null for a stamp without a date. */
        val channel: String?,
        /** The UTC day the build was made, `yyyy-MM-dd`. */
        val day: String?,
        val ageDays: Int?,
        /** A testing build from two weeks on. */
        val stale: Boolean,
        /** Only when a release was passed in. */
        val releaseNewer: Boolean?,
        /** Made on a later UTC day than the release passed in was published; null when a day is unknown. */
        val builtAfterRelease: Boolean? = null,
    ) {
        val isTesting: Boolean get() = channel == "testing"
    }

    /** Null without a core. [latestVersion] and [publishedAt] (GitHub's `published_at`) ask about a release. */
    fun read(
        stamp: String?,
        currentVersion: String? = null,
        latestVersion: String? = null,
        publishedAt: String? = null,
    ): Reading? {
        if (!SwiftCore.available) return null
        val args = JSONObject()
        if (stamp != null) args.put("stamp", stamp)
        if (currentVersion != null) args.put("currentVersion", currentVersion)
        if (latestVersion != null) args.put("latestVersion", latestVersion)
        if (publishedAt != null) args.put("publishedAt", publishedAt)
        return SwiftCore.call("build.freshness", args.toString())?.let(::parse)
    }

    internal fun parse(json: String): Reading? = runCatching {
        val o = JSONObject(json)
        if (o.has("error")) return@runCatching null
        fun has(k: String) = o.has(k) && !o.isNull(k)
        Reading(
            channel = if (has("channel")) o.getString("channel") else null,
            day = if (has("day")) o.getString("day") else null,
            ageDays = if (has("ageDays")) o.getInt("ageDays") else null,
            stale = o.optBoolean("stale", false),
            releaseNewer = if (has("releaseNewer")) o.getBoolean("releaseNewer") else null,
            builtAfterRelease = if (has("builtAfterRelease")) o.getBoolean("builtAfterRelease") else null,
        )
    }.getOrNull()
}
