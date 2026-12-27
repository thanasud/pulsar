package com.noop.ui

import android.content.Context
import android.content.ContextWrapper
import android.content.res.Resources
import android.util.SparseIntArray

/**
 * How the three daily scores are named (owner, 2026-12-07), the Android side of `ScoreNaming` (StrandDesign).
 *
 * By default they carry WHOOP's English names in every language: Recovery, Strain and Sleep. That was the intent
 * from the start, so nobody learns a second set of words for the same three numbers (DX23876/noop#93). The
 * language settings offer one switch that names them in the app's language instead.
 *
 * Every string that names a score has a variant of the same name with `__native` appended, written for the
 * translated word with its own grammar (`strings_score_names.xml`). While the switch is on, the app's and the
 * Application's Resources read that variant first, so Compose's `stringResource`, `uiString`, services and the
 * widgets all follow one switch without a branch at any call site. Applied when NOOP is opened again.
 */
object ScoreNames {
    /** Same key string as the iOS UserDefaults key. Off (absent) means WHOOP's English names. */
    const val KEY = "noop.scoreNamesInAppLanguage"

    fun inAppLanguage(context: Context): Boolean =
        context.getSharedPreferences("noop_prefs", Context.MODE_PRIVATE).getBoolean(KEY, false)

    /** Languages whose score names are written out (`strings_score_names.xml` in their folder). */
    private val translated = setOf("de")

    /** Whether the app's language has translated score names, so the switch would change anything. */
    fun translatedHere(): Boolean = java.util.Locale.getDefault().language in translated

    /** The caller recreates the activity after it. */
    suspend fun set(context: Context, on: Boolean) {
        context.getSharedPreferences("noop_prefs", Context.MODE_PRIVATE).edit().putBoolean(KEY, on).commit()
        // The text the shared core writes follows at once, as it does for a language change.
        AppLanguagePrefs.applyToCore(context)
    }

    /** [base] reading the translated-name variants, when the wearer chose them. */
    fun wrap(base: Context): Context = if (!inAppLanguage(base)) base else object : ContextWrapper(base) {
        private val named by lazy { ScoreNamesResources(base.resources) }
        override fun getResources(): Resources = named
    }
}

/** Reads `<name>__native` in place of `<name>` wherever such a variant exists. */
@Suppress("DEPRECATION")
internal class ScoreNamesResources(private val base: Resources) :
    Resources(base.assets, base.displayMetrics, base.configuration) {

    /** The phone was turned or went dark: these resources are a copy, so the system does not tell them. */
    fun follow() = updateConfiguration(base.configuration, base.displayMetrics)

    /** id → variant id, 0 when the string has none. Filled on first use of each id. */
    private val variants = SparseIntArray()

    private fun variantOf(id: Int): Int {
        val known = variants.get(id, -1)
        if (known >= 0) return known
        val variant = runCatching {
            if (getResourceTypeName(id) != "string") 0
            else getIdentifier(getResourceEntryName(id) + "__native", "string", getResourcePackageName(id))
        }.getOrDefault(0)
        synchronized(variants) { variants.put(id, variant) }
        return variant
    }

    override fun getText(id: Int): CharSequence {
        val variant = variantOf(id)
        if (variant != 0) runCatching { return super.getText(variant) }
        return super.getText(id)
    }

    override fun getText(id: Int, def: CharSequence?): CharSequence? {
        val variant = variantOf(id)
        if (variant != 0) runCatching { return super.getText(variant) }
        return super.getText(id, def)
    }

    override fun getString(id: Int): String = getText(id).toString()

    override fun getString(id: Int, vararg formatArgs: Any?): String =
        String.format(configuration.locales[0], getString(id), *formatArgs)
}
