package com.noop.data

import android.content.Context
import com.noop.ui.HostedCardPrefs
import com.noop.ui.NoopPrefs
import com.noop.ui.ProfileStore
import com.noop.ui.UnitPrefs
import org.json.JSONObject

/**
 * The `settings.json` payload inside a `.noopbak` backup (#1000) — the Android twin of the Apple
 * `BackupSettings` in Packages/WhoopStore.
 *
 * A `.noopbak` is a ZIP whose first entry is the SQLite database. That round-trips every row, but the
 * user's profile (age / sex / weight / height / HR-max override) and display preferences live in
 * SharedPreferences (UserDefaults on Apple), so a restore onto a fresh device silently reset them —
 * the "restore doesn't bring back settings/weight/height" half of #1000. This adds a SECOND, optional
 * ZIP entry — `settings.json`, a flat JSON object — carrying exactly one WHITELISTED set of keys.
 *
 * The whitelist is the contract, defined once per platform and mirrored byte-for-byte by the Apple
 * `BackupSettings.whitelist` (same canonical key strings, same JSON kinds). Only stable, user-set,
 * non-device-specific values are allowed. NEVER add device ids, peripheral ids, tokens, sync cursors,
 * or anything anonymity-sensitive: backups get copied into cloud folders and attached to GitHub
 * issues, so this file must stay safe to share. Unknown keys in an incoming `settings.json` are
 * dropped; a backup with no `settings.json` (every pre-#1000 backup) is a DB-only restore, as before.
 *
 * [BackupSettingsCodec] is pure JSON + whitelist (plain-JVM unit-testable, no Context); the
 * SharedPreferences boundary lives in [BackupSettingsBridge] below.
 */
object BackupSettingsCodec {

    /** Canonical entry name inside the `.noopbak` ZIP. Matches the Apple exporter byte-for-byte. */
    const val ENTRY_NAME = "settings.json"

    /** The JSON kind a whitelisted key must decode to. Anything else is dropped, never guessed at. */
    enum class Kind {
        INT, DOUBLE, STRING,
        /** A switch, written as JSON `true`/`false`; only a real JSON boolean decodes, never a number. */
        BOOL,
    }

    /**
     * THE whitelist — the only keys `settings.json` may carry, keyed by their CANONICAL
     * (platform-neutral) names. Mirrors the Apple `BackupSettings.whitelist` exactly.
     *
     * Profile: the body metrics that power HR zones / calories / recovery baselines, plus the manual
     * HR-max override (`profile.hrMax`, 0 = auto/Tanaka). Display: the body and exercise-distance
     * systems, separate temperature override ("" = follow body), and the Effort axis (#268). Deliberately
     * EXCLUDED: step calibration (per-strap, not per-person), the steps-engine fitted outputs
     * (derived), and every noop.* toggle that is device- or install-specific. That includes the
     * Android-only "Use weight from Health Connect" toggle and its sync day (`ProfileStore`): a restore
     * needs its own Health Connect grant, and the synced weight itself travels as `profile.weightKg`.
     */
    val WHITELIST: Map<String, Kind> = linkedMapOf(
        "profile.age" to Kind.INT,
        "profile.sex" to Kind.STRING,
        "profile.weightKg" to Kind.DOUBLE,
        "profile.heightCm" to Kind.DOUBLE,
        "profile.waistCm" to Kind.DOUBLE,
        "profile.hrMax" to Kind.INT,
        "profile.hrZoneThresholds" to Kind.STRING,
        // The zone mode (auto, percent, bpm) and the two bound sets, and the VO₂max the wearer entered with its day
        // and weight plus the activity category: the same keys the Apple whitelist carries, so a backup restores the
        // zones and the aerobic ceiling on either platform.
        "profile.zoneMode" to Kind.STRING,
        "profile.zonePercentEdges" to Kind.STRING,
        "profile.zoneBpmEdges" to Kind.STRING,
        "profile.vo2maxManual" to Kind.DOUBLE,
        "profile.vo2maxManualDay" to Kind.STRING,
        "profile.vo2maxManualWeightKg" to Kind.DOUBLE,
        "profile.activityLevelOverride" to Kind.INT,
        "units.system" to Kind.STRING,
        "units.distance" to Kind.STRING,
        "units.temperature" to Kind.STRING,
        "units.skinTempDisplay" to Kind.STRING,   // #1846, carried like the other display units
        "effort.scale" to Kind.STRING,
        "dayCycle.mode" to Kind.STRING,
        "sleep.stagerMethod" to Kind.STRING,
        "sleep.stagingRecipe" to Kind.STRING,
        "sleep.motionAwareWake" to Kind.BOOL,
        "sleep.hrvWindow" to Kind.STRING,
        // The ONE layout pref carried (#today-hosted-cards): the Trends/Sleep cards the user chose to host
        // in Today, a JSON [String] of ids. Unlike section order, this is a deliberate composition the user
        // built and expects across a restore. Its POSITION (the addedCards slot in today.sectionOrder) is
        // not carried, so on restore the set + internal order return but the section sits at its default.
        HostedCardPrefs.KEY_SELECTION to Kind.STRING,
        // #1361: the user's own custom journal BEHAVIOURS (a newline-joined list of names). The journal
        // EFFECTS ride the DB backup, but the behaviour DEFINITIONS live only in prefs, so a restore left
        // the entries referencing behaviours the logging catalog no longer offered. Platform-neutral key;
        // the same newline value is bridged out of the catalog on both platforms.
        // SCOPE: NAMES only — the wire carries no kind/group, so a numeric custom behaviour restores as a
        // plain .bool toggle (identical on both platforms; historical entries keep their DB numericValue).
        "journal.customBehaviors" to Kind.STRING,
        // The training weight unit, the energy plan's formula log, measured resting rate and scale correction:
        // the iPhone has carried them since they arrived, and a restore without them stepped every day's burn
        // with nobody having changed anything (found 2026-11-28). Same storage keys as the canonical ones.
        "training.weightUnit" to Kind.STRING,
        "energy.bmrFormulaLog" to Kind.STRING,
        "energy.measuredBMR" to Kind.STRING,
        "energy.scaleCorrection" to Kind.STRING,
        // The diet plan and the Food page's own calorie goal and split, on both platforms from 2026-11-28.
        "food.plan" to Kind.STRING,
        // The fixed calorie goal lives in the core's database since v123 (`CalorieGoal`); this key is its echo, kept
        // so a backup still restores into an older app, and handed to the core once when the database holds no goal.
        "food.goal.kcal" to Kind.DOUBLE,
        "food.goal.proteinPercent" to Kind.DOUBLE,
        "food.goal.carbsPercent" to Kind.DOUBLE,
        "food.goal.fatPercent" to Kind.DOUBLE,
        // Training plan phase 3 (2026-11-30): the training notification mode, whether quiet hours follow the
        // sleep window, and the cycle context that switches phase readings off. Strings in `noop_prefs` under
        // their canonical names, as on the iPhone.
        "notif.training.mode" to Kind.STRING,
        "notif.quietTimes" to Kind.STRING,
        "cycle.context" to Kind.STRING,
        // The safety record (`TrainingSafety` in the core) as one JSON string, under the iPhone's key.
        "training.safety" to Kind.STRING,
        "training.walkPlan" to Kind.STRING,
        "training.runPlan" to Kind.STRING,
        "training.detailMode" to Kind.STRING,
        "training.bodyCare" to Kind.STRING,
        "fitness.fieldTests" to Kind.STRING,
        "training.jointPainReports" to Kind.STRING,
        "fitness.selfTests" to Kind.STRING,
        "training.equipmentProfiles" to Kind.STRING,
        "training.warmupSteps" to Kind.STRING,
        "training.restRules" to Kind.STRING,
        "training.ownedWeights" to Kind.STRING,
        "training.strengthAdjustments" to Kind.STRING,
        // The exercises the wearer starred, one id per line.
        "training.favoriteExerciseIds" to Kind.STRING,
        "studio.agelessAnswers" to Kind.STRING,
        "trainingLoad.ownWeeklyGoal" to Kind.STRING,
        // The weekdays the wearer has off (`FreeDaySleep.settingsKey` in the core).
        "sleep.freeDays" to Kind.STRING,
        // Activity detection: whether it runs, whether walks are asked about and how often to ask. Per install
        // and off by default, so a restore onto a new phone left it off and that phone never detected what the
        // other device did. The notification switch stays per device (it needs that device's permission).
        "activity.detect" to Kind.BOOL,
        "activity.walks" to Kind.BOOL,
        "activity.level" to Kind.STRING,
        // Food blocks from a cooking chat: whether a block whose every line is sure skips its preview (N7).
        "food.blockSkipPreview" to Kind.BOOL,
    )

    /**
     * Encode the whitelisted subset of [values] as the flat `settings.json` object, or null when
     * nothing whitelisted is present (the exporter then writes a DB-only backup — indistinguishable
     * from a legacy one, which is exactly the right degrade).
     */
    fun encode(values: Map<String, Any?>): String? {
        val obj = JSONObject()
        for ((key, kind) in WHITELIST) {
            val coerced = coerce(values[key], kind) ?: continue
            obj.put(key, coerced)
        }
        return if (obj.length() == 0) null else obj.toString()
    }

    /**
     * Decode a `settings.json` payload down to its whitelisted, correctly-typed subset. Malformed
     * JSON, unknown keys and wrong-typed values all degrade to "fewer keys" — never an error, because
     * a bad settings entry must not fail a restore whose DB half is fine.
     */
    fun decode(json: String): Map<String, Any> {
        val obj = runCatching { JSONObject(json) }.getOrNull() ?: return emptyMap()
        val out = LinkedHashMap<String, Any>()
        for ((key, kind) in WHITELIST) {
            if (!obj.has(key)) continue
            coerce(obj.opt(key), kind)?.let { out[key] = it }
        }
        return out
    }

    /**
     * Coerce a JSON-decoded (or caller-supplied) value to the whitelist's declared kind, or null.
     * JSON booleans are not [Number]s on the JVM, so `true` can never become age 1 (the Apple side
     * refuses NSNumber-booleans explicitly for the same reason).
     */
    private fun coerce(value: Any?, kind: Kind): Any? = when (kind) {
        Kind.STRING -> value as? String
        Kind.INT -> (value as? Number)?.toInt()
        Kind.DOUBLE -> (value as? Number)?.toDouble()
        Kind.BOOL -> value as? Boolean
    }
}

/**
 * The SharedPreferences boundary for [BackupSettingsCodec]: snapshot this device's whitelisted
 * settings for export, and re-apply a restored payload. Kept separate from the codec so the codec
 * stays plain-JVM testable (this object needs a real Context).
 *
 * Storage mapping (canonical key → where it actually lives here):
 *  - `profile.*`  → the `noop_profile` prefs via [ProfileStore.backupSnapshot]/[ProfileStore.applyBackup]
 *                   (canonical `profile.hrMax` ↔ ProfileStore's `hr_max_override`).
 *  - `units.*` / `effort.scale` → [NoopPrefs] under the SAME literal key strings as the canonical names
 *                   (they were already kept identical to the Apple @AppStorage keys).
 */
object BackupSettingsBridge {

    /** Journal-catalog storage keys in `noop_prefs` (#1361). The v2 items blob is the LIVE store; the
     *  legacy custom/hidden keys are read ONCE by `JournalCatalog.loadJournalCatalogItems` to migrate into
     *  v2, then never again. So export pulls custom names out of the v2 blob (parsed raw here to avoid a
     *  data→ui dependency — the JSON shape mirrors `JournalCatalog.encodeJournalCatalog`), and restore
     *  writes the names to the legacy custom key and CLEARS the v2 blob so the next load re-migrates them
     *  (a restore requires an app restart, #57). Must match `JournalCatalog`. Mirrors the iOS bridge. */
    private const val JOURNAL_CATALOG_V2_PREF = "noop.journalCatalogV2"
    private const val JOURNAL_LEGACY_CUSTOM_PREF = "noop.journalCustomQuestions"
    private const val JOURNAL_LEGACY_HIDDEN_PREF = "noop.journalHiddenQuestions"

    /** Whitelisted strings `noop_prefs` keeps under their canonical names, exported and restored as they are. */
    internal val PLAIN_STRING_KEYS = listOf("training.weightUnit", "energy.bmrFormulaLog", "energy.measuredBMR",
                                            "energy.scaleCorrection", "food.plan", "notif.training.mode",
                                            "notif.quietTimes", "cycle.context", "training.safety",
                                            "training.walkPlan", "training.runPlan", "training.detailMode",
                                            "training.bodyCare", "fitness.fieldTests", "training.jointPainReports",
                                            "fitness.selfTests", "training.equipmentProfiles",
                                            "trainingLoad.ownWeeklyGoal", "studio.agelessAnswers",
                                            "sleep.freeDays", "training.favoriteExerciseIds")
    /** The activity-detection levels the core knows (`ActivityCandidates.Level`); anything else is not restored. */
    internal val ACTIVITY_LEVELS = setOf("more", "balanced", "onlyClear")
    /** Whether a food block whose every line is sure skips its preview; read by the food block screen. */
    const val FOOD_BLOCK_SKIP_PREVIEW = "food.blockSkipPreview"
    /** Whitelisted numbers `noop_prefs` keeps as floats under their canonical names (the Food page's goal). */
    internal val FLOAT_KEYS = listOf("food.goal.kcal", "food.goal.proteinPercent", "food.goal.carbsPercent",
                                     "food.goal.fatPercent")

    /** The whitelisted, user-SET settings of this device as the `settings.json` string, or null. */
    fun snapshotJson(context: Context): String? {
        val values = LinkedHashMap<String, Any>()
        values.putAll(ProfileStore.from(context).backupSnapshot())
        val noop = NoopPrefs.of(context)
        if (noop.contains(NoopPrefs.KEY_UNIT_SYSTEM)) {
            noop.getString(NoopPrefs.KEY_UNIT_SYSTEM, null)?.let { values["units.system"] = it }
        }
        if (noop.contains(NoopPrefs.KEY_DISTANCE_UNIT_SYSTEM)) {
            noop.getString(NoopPrefs.KEY_DISTANCE_UNIT_SYSTEM, null)?.let { values["units.distance"] = it }
        }
        if (noop.contains(NoopPrefs.KEY_TEMPERATURE_UNIT)) {
            noop.getString(NoopPrefs.KEY_TEMPERATURE_UNIT, null)?.let { values["units.temperature"] = it }
        }
        // #1846: carried like the other display units. The whitelist entry alone does NOTHING — export and
        // import are both explicit per key here, so a whitelisted-but-unwired pref silently never restores.
        if (noop.contains(NoopPrefs.KEY_SKIN_TEMP_DISPLAY)) {
            noop.getString(NoopPrefs.KEY_SKIN_TEMP_DISPLAY, null)?.let { values["units.skinTempDisplay"] = it }
        }
        if (noop.contains(UnitPrefs.KEY_EFFORT_SCALE)) {
            noop.getString(UnitPrefs.KEY_EFFORT_SCALE, null)?.let { values["effort.scale"] = it }
        }
        if (noop.contains(NoopPrefs.KEY_DAY_CYCLE_MODE)) {
            noop.getString(NoopPrefs.KEY_DAY_CYCLE_MODE, null)?.let { values["dayCycle.mode"] = it }
        }
        if (noop.contains(HostedCardPrefs.KEY_SELECTION)) {
            noop.getString(HostedCardPrefs.KEY_SELECTION, null)?.let { values[HostedCardPrefs.KEY_SELECTION] = it }
        }
        // #1361: custom journal behaviours from the LIVE v2 catalog blob (the legacy key is read-once-
        // then-stale). Parse raw to avoid a data→ui dependency; shape mirrors JournalCatalog.
        noop.getString(JOURNAL_CATALOG_V2_PREF, null)?.let { blob ->
            val names = runCatching {
                val arr = org.json.JSONArray(blob)
                (0 until arr.length()).mapNotNull { i ->
                    arr.optJSONObject(i)?.takeIf { it.optBoolean("custom", false) }
                        ?.optString("canonical", "")?.takeIf { it.isNotEmpty() }
                }
            }.getOrDefault(emptyList())
            if (names.isNotEmpty()) values["journal.customBehaviors"] = names.joinToString("\n")
        }
        // Stored under their canonical names: the strings as they are, the food goal's numbers as the floats
        // Android keeps them in.
        for (key in PLAIN_STRING_KEYS) noop.getString(key, null)?.takeIf { it.isNotEmpty() }?.let { values[key] = it }
        for (key in FLOAT_KEYS) if (noop.contains(key)) values[key] = noop.getFloat(key, 0f).toDouble()
        // Activity detection, under the keys the Settings page and `CoreActivity` read. Only what was set here.
        if (noop.contains(NoopPrefs.KEY_AUTO_DETECT_WORKOUTS)) {
            values["activity.detect"] = noop.getBoolean(NoopPrefs.KEY_AUTO_DETECT_WORKOUTS, false)
        }
        if (noop.contains(com.noop.core.CoreActivity.KEY_WALKS)) {
            values["activity.walks"] = noop.getBoolean(com.noop.core.CoreActivity.KEY_WALKS, true)
        }
        noop.getString(com.noop.core.CoreActivity.KEY_LEVEL, null)?.takeIf { it in ACTIVITY_LEVELS }
            ?.let { values["activity.level"] = it }
        if (noop.contains(FOOD_BLOCK_SKIP_PREVIEW)) {
            values[FOOD_BLOCK_SKIP_PREVIEW] = noop.getBoolean(FOOD_BLOCK_SKIP_PREVIEW, false)
        }
        if (noop.contains(UnitPrefs.KEY_HRV_WINDOW)) {
            noop.getString(UnitPrefs.KEY_HRV_WINDOW, null)?.let { values["sleep.hrvWindow"] = it }
        }
        val experimentPrefs = context.getSharedPreferences(com.noop.ble.PuffinExperiment.PREFS, Context.MODE_PRIVATE)
        if (experimentPrefs.contains(com.noop.ble.PuffinExperiment.KEY_MOTION_AWARE_WAKE)) {
            values["sleep.motionAwareWake"] = experimentPrefs.getBoolean(
                com.noop.ble.PuffinExperiment.KEY_MOTION_AWARE_WAKE,
                false,
            )
        }
        values["sleep.stagerMethod"] = com.noop.ble.PuffinExperiment.from(context).sleepStagerMethod
        values["sleep.stagingRecipe"] = com.noop.ble.PuffinExperiment.from(context).sleepStagingRecipe
        return BackupSettingsCodec.encode(values)
    }

    /**
     * Re-apply a restored `settings.json` to this device. The caller ([DataBackup.importFrom]) invokes
     * this only AFTER the DB swap succeeded — never on a failed or rolled-back restore. Keys absent
     * from the payload leave the device's current values alone; the profile setters clamp to their
     * normal ranges, so a hand-edited payload can't write absurd values. Every write is on disk when this
     * returns, because the restart that follows a restore may exit the process at once.
     */
    fun apply(context: Context, json: String) {
        val values = BackupSettingsCodec.decode(json)
        if (values.isEmpty()) return

        ProfileStore.from(context).applyBackup(values)

        com.noop.ble.PuffinExperiment.from(context).applyRestoredSleep(
            method = values["sleep.stagerMethod"] as? String,
            recipe = values["sleep.stagingRecipe"] as? String,
        )
        (values["sleep.motionAwareWake"] as? Boolean)?.let { enabled ->
            context.getSharedPreferences(com.noop.ble.PuffinExperiment.PREFS, Context.MODE_PRIVATE)
                .edit()
                .putBoolean(com.noop.ble.PuffinExperiment.KEY_MOTION_AWARE_WAKE, enabled)
                .commit()
        }
        val editor = NoopPrefs.of(context).edit()
        (values["sleep.hrvWindow"] as? String)?.let {
            editor.putString(UnitPrefs.KEY_HRV_WINDOW, com.noop.ui.HrvWindow.fromRaw(it).raw)
        }
        (values["units.system"] as? String)?.let { editor.putString(NoopPrefs.KEY_UNIT_SYSTEM, it) }
        (values["units.distance"] as? String)?.let { editor.putString(NoopPrefs.KEY_DISTANCE_UNIT_SYSTEM, it) }
        (values["units.temperature"] as? String)?.let { raw ->
            // "" is the Apple side's "follow body measurements"; here that state is key-absent.
            if (raw.isEmpty()) editor.remove(NoopPrefs.KEY_TEMPERATURE_UNIT)
            else editor.putString(NoopPrefs.KEY_TEMPERATURE_UNIT, raw)
        }
        (values["units.skinTempDisplay"] as? String)?.let { raw ->
            // Absent/"" is "lead with a temperature", stored as key-absent — same convention as the
            // temperature override above, and what an older backup without this key restores to.
            if (raw.isEmpty()) editor.remove(NoopPrefs.KEY_SKIN_TEMP_DISPLAY)
            else editor.putString(NoopPrefs.KEY_SKIN_TEMP_DISPLAY, raw)
        }
        (values["effort.scale"] as? String)?.let { editor.putString(UnitPrefs.KEY_EFFORT_SCALE, it) }
        (values["dayCycle.mode"] as? String)?.let { editor.putString(NoopPrefs.KEY_DAY_CYCLE_MODE, it) }
        (values[HostedCardPrefs.KEY_SELECTION] as? String)?.let { editor.putString(HostedCardPrefs.KEY_SELECTION, it) }
        for (key in PLAIN_STRING_KEYS) (values[key] as? String)?.let { editor.putString(key, it) }
        for (key in FLOAT_KEYS) (values[key] as? Double)?.let { editor.putFloat(key, it.toFloat()) }
        (values["activity.detect"] as? Boolean)?.let { editor.putBoolean(NoopPrefs.KEY_AUTO_DETECT_WORKOUTS, it) }
        (values["activity.walks"] as? Boolean)?.let { editor.putBoolean(com.noop.core.CoreActivity.KEY_WALKS, it) }
        (values["activity.level"] as? String)?.takeIf { it in ACTIVITY_LEVELS }
            ?.let { editor.putString(com.noop.core.CoreActivity.KEY_LEVEL, it) }
        (values[FOOD_BLOCK_SKIP_PREVIEW] as? Boolean)?.let { editor.putBoolean(FOOD_BLOCK_SKIP_PREVIEW, it) }
        // #1361: restore custom behaviours — write the names to the legacy custom key, clear stale hidden,
        // and drop the v2 blob so the next catalog load re-migrates them (restart-gated, #57). Mirrors iOS.
        (values["journal.customBehaviors"] as? String)?.let { joined ->
            editor.putString(JOURNAL_LEGACY_CUSTOM_PREF, joined)
            editor.remove(JOURNAL_LEGACY_HIDDEN_PREF)
            editor.remove(JOURNAL_CATALOG_V2_PREF)
        }
        // Synchronous, like every write of a restore: the app restarts right after (`Runtime.exit`), which can
        // drop an asynchronous `apply()` before it reaches the disk.
        editor.commit()
    }
}
