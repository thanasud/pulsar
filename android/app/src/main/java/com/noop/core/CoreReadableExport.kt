package com.noop.core

import android.content.Context
import com.noop.BuildConfig
import java.io.File
import java.io.OutputStream
import org.json.JSONObject

/**
 * "Export everything" (package E, 2026-12-17): the readable ZIP the Apple apps write, from the same core code
 * (`export.readable.*`, `ReadableExport`), staged in the cache and copied to the file the wearer picked. Blocking;
 * call off the main thread.
 */
object CoreReadableExport {
    /** What "Include raw strap data" adds: rows, and bytes as CSV and roughly once packed. */
    data class Estimate(val rows: Long, val csvBytes: Long, val zippedBytes: Long)

    sealed interface Result {
        data class Done(val files: Int, val name: String) : Result
        data class Failed(val why: String) : Result
    }

    fun estimate(context: Context): Estimate? {
        if (!SwiftCore.available) return null
        CoreRead.open(context)
        val o = SwiftCore.call("export.readable.estimate", "{}")?.let { runCatching { JSONObject(it) }.getOrNull() }
            ?: return null
        if (o.has("error")) return null
        return Estimate(o.optLong("rows"), o.optLong("csvBytes"), o.optLong("zippedBytes"))
    }

    /** The name the save dialog proposes, as the Apple apps name it. */
    fun suggestedName(): String = "NOOP-export-${java.time.LocalDate.now()}.zip"

    fun write(context: Context, includeRaw: Boolean, out: OutputStream): Result {
        if (!SwiftCore.available) return Result.Failed("noCore")
        CoreRead.open(context)
        val dir = File(context.cacheDir, "readable-export").apply { deleteRecursively(); mkdirs() }
        val staged = File(dir, "export.zip")
        try {
            val args = JSONObject()
                .put("dest", staged.path)
                .put("scratch", dir.path)
                .put("includeRaw", includeRaw)
                .put("appVersion", BuildConfig.VERSION_NAME)
            val o = SwiftCore.call("export.readable.write", args.toString())?.let { runCatching { JSONObject(it) }.getOrNull() }
                ?: return Result.Failed("noCore")
            if (!o.optBoolean("ok")) return Result.Failed(o.optString("error", "write"))
            staged.inputStream().use { it.copyTo(out) }
            return Result.Done(o.optInt("files"), o.optString("name"))
        } finally {
            dir.deleteRecursively()
        }
    }
}
