package com.noop.core

import org.json.JSONArray
import org.json.JSONObject

// The core's answers carry lists as JSON arrays that may be absent. These read one as a Kotlin list, empty when the
// array is missing, so a parser never needs `!!` after checking the length (code-health 2026-12-14, item 10).

internal fun JSONArray?.jsonObjects(): List<JSONObject> =
    if (this == null) emptyList() else (0 until length()).map { getJSONObject(it) }

internal fun JSONArray?.jsonStrings(): List<String> =
    if (this == null) emptyList() else (0 until length()).map { getString(it) }

internal fun JSONArray?.jsonOptStrings(): List<String> =
    if (this == null) emptyList() else (0 until length()).map { optString(it) }

internal fun JSONArray?.jsonInts(): List<Int> =
    if (this == null) emptyList() else (0 until length()).map { getInt(it) }

internal fun JSONArray?.jsonDoubles(): List<Double> =
    if (this == null) emptyList() else (0 until length()).map { getDouble(it) }
