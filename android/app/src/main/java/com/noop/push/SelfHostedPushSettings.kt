package com.noop.push

import android.content.Context
import android.content.SharedPreferences
import com.noop.data.SecurePrefs
import java.util.UUID

/** Stores configuration without ever placing the bearer token in ordinary preferences. */
class SelfHostedPushSettings private constructor(
    private val prefs: SharedPreferences,
    private val secrets: Lazy<SharedPreferences>,
    /** The core's endpoint rule ([PushEndpointPolicy.validate]); tests supply their own, the JVM has no core. */
    private val validate: (String) -> PushEndpointPolicy.Result = PushEndpointPolicy::validate,
) {
    enum class RunState { IDLE, QUEUED, RUNNING, CONTINUING, RETRYING, COMPLETE, FAILED }

    data class Snapshot(
        val enabled: Boolean,
        val wifiOnly: Boolean,
        val endpoint: PushEndpointPolicy.ValidEndpoint?,
        val hasToken: Boolean,
        val lastSuccessAt: Long?,
        val lastError: String?,
        val runState: RunState,
        val acceptedBatches: Int,
        val acceptedRecords: Long,
        val currentStream: String?,
        val supportedStreams: List<String>?,
        val capabilitiesCheckedAt: Long?,
        /** How many streams the receiver's protocol version offers, for "N of M"; 0 when not known. */
        val capabilitiesOffered: Int = 0,
        /** The agent inbox switch; it holds only while push itself is set up and on. */
        val inboxEnabled: Boolean = false,
    ) {
        val ready: Boolean get() = enabled && endpoint != null && hasToken
    }

    fun snapshot(): Snapshot {
        val enabled = prefs.getBoolean(KEY_ENABLED, false)
        val endpoint = (validate(prefs.getString(KEY_ENDPOINT, "").orEmpty()) as? PushEndpointPolicy.Result.Valid)?.endpoint
        val capabilities = capabilitiesFor(endpoint)
        return Snapshot(
            enabled = enabled,
            wifiOnly = wifiOnly(),
            endpoint = endpoint,
            hasToken = !secrets.value.getString(KEY_TOKEN, null).isNullOrBlank(),
            lastSuccessAt = prefs.getLong(KEY_LAST_SUCCESS, 0L).takeIf { it > 0 },
            lastError = prefs.getString(KEY_LAST_ERROR, null),
            runState = if (!enabled) RunState.IDLE else runCatching {
                RunState.valueOf(prefs.getString(KEY_RUN_STATE, RunState.IDLE.name).orEmpty())
            }.getOrDefault(RunState.IDLE),
            acceptedBatches = prefs.getInt(KEY_ACCEPTED_BATCHES, 0).coerceAtLeast(0),
            acceptedRecords = prefs.getLong(KEY_ACCEPTED_RECORDS, 0L).coerceAtLeast(0L),
            currentStream = prefs.getString(KEY_CURRENT_STREAM, null),
            supportedStreams = capabilities,
            capabilitiesCheckedAt = prefs.getLong(KEY_CAPABILITIES_AT, 0L)
                .takeIf { it > 0 && capabilities != null },
            capabilitiesOffered = prefs.getInt(KEY_CAPABILITIES_OFFERED, 0).takeIf { capabilities != null } ?: 0,
            inboxEnabled = enabled && prefs.getBoolean(KEY_INBOX, false),
        )
    }

    fun endpointText(): String = prefs.getString(KEY_ENDPOINT, "").orEmpty()
    fun wifiOnly(): Boolean = prefs.getBoolean(KEY_WIFI_ONLY, true)

    fun setWifiOnly(wifiOnly: Boolean) {
        check(prefs.edit().putBoolean(KEY_WIFI_ONLY, wifiOnly).commit()) {
            "Could not persist push network policy"
        }
    }

    /** Plain-pref gate used by stale workers before opening Room or Android Keystore. */
    fun enabledEndpoint(): PushEndpointPolicy.ValidEndpoint? {
        if (!prefs.getBoolean(KEY_ENABLED, false)) return null
        return (validate(endpointText()) as? PushEndpointPolicy.Result.Valid)?.endpoint
    }

    /** Whether a push run also asks the endpoint's inbox for food blocks. Off by default; needs push on. */
    fun inboxEnabled(): Boolean = prefs.getBoolean(KEY_ENABLED, false) && prefs.getBoolean(KEY_INBOX, false)

    /** Turning the inbox on needs a configured, enabled push; false when that is missing. */
    fun setInboxEnabled(enabled: Boolean): Boolean = synchronized(statusLock) {
        if (enabled && !snapshot().ready) return@synchronized false
        check(prefs.edit().putBoolean(KEY_INBOX, enabled).commit()) { "Could not persist the inbox switch" }
        true
    }

    fun legacyProgressAdopted(): Boolean = prefs.getBoolean(KEY_LEGACY_ADOPTED, false)

    fun markLegacyProgressAdopted() {
        prefs.edit().putBoolean(KEY_LEGACY_ADOPTED, true).apply()
    }

    fun token(): String? = secrets.value.getString(KEY_TOKEN, null)?.takeIf { it.isNotBlank() }

    /** Stable, non-secret receiver namespace. Generated only after the worker's stale-work gates pass. */
    @Synchronized
    fun sourceId(): String {
        prefs.getString(KEY_SOURCE_ID, null)?.let { existing ->
            runCatching { UUID.fromString(existing) }.getOrNull()?.let { return it.toString() }
        }
        val generated = UUID.randomUUID().toString()
        check(prefs.edit().putString(KEY_SOURCE_ID, generated).commit()) { "Could not persist push source id" }
        return generated
    }

    /** Saving a different normalized URL changes the progress namespace; token rotation does not. */
    fun saveEndpoint(raw: String): PushEndpointPolicy.Result {
        val validation = validate(raw)
        val normalized = (validation as? PushEndpointPolicy.Result.Valid)?.endpoint?.url
            ?: return validation
        val edit = prefs.edit().putString(KEY_ENDPOINT, normalized)
        if (prefs.getString(KEY_CAPABILITIES_ENDPOINT, null) != normalized) {
            edit.remove(KEY_CAPABILITIES_ENDPOINT)
                .remove(KEY_CAPABILITIES_STREAMS)
                .remove(KEY_CAPABILITIES_AT)
        }
        edit.apply()
        return validation
    }

    fun saveToken(token: String) {
        val trimmed = token.trim()
        val changed = secrets.value.getString(KEY_TOKEN, null).orEmpty() != trimmed
        secrets.value.edit().let { edit ->
            if (trimmed.isEmpty()) edit.remove(KEY_TOKEN) else edit.putString(KEY_TOKEN, trimmed)
        }.apply()
        if (changed) clearCapabilities()
    }

    fun setEnabled(enabled: Boolean): Boolean = synchronized(statusLock) {
        if (enabled && !snapshot().copy(enabled = true).ready) return@synchronized false
        val edit = prefs.edit().putBoolean(KEY_ENABLED, enabled)
        if (!enabled) edit.putString(KEY_RUN_STATE, RunState.IDLE.name)
            .remove(KEY_LAST_ERROR).remove(KEY_CURRENT_STREAM)
        check(edit.commit()) { "Could not persist push enabled state" }
        true
    }

    // The progress namespace (source, endpoint, protocol version, receiver state) is the core's
    // (`PushNamespace.of`, `Packages/StrandPush`), together with the cursors and the cycle state.

    fun recordSuccess(atMillis: Long = System.currentTimeMillis()) = updateWhileEnabled {
        it.putLong(KEY_LAST_SUCCESS, atMillis).remove(KEY_LAST_ERROR)
            .remove(KEY_CURRENT_STREAM)
            .putString(KEY_RUN_STATE, RunState.COMPLETE.name)
    }

    fun recordError(message: String) = updateWhileEnabled {
        it.putString(KEY_LAST_ERROR, message.take(MAX_STATUS_CHARS))
            .putString(KEY_RUN_STATE, RunState.FAILED.name)
    }

    /** Starts a new logical catch-up. Continuation workers deliberately do not reset these counters. */
    fun recordPushStarted() = updateWhileEnabled {
        it.remove(KEY_LAST_ERROR)
            .remove(KEY_CURRENT_STREAM)
            .putInt(KEY_ACCEPTED_BATCHES, 0).putLong(KEY_ACCEPTED_RECORDS, 0L)
            .putString(KEY_RUN_STATE, RunState.QUEUED.name)
    }

    fun recordRunning() = updateWhileEnabled { it.putString(KEY_RUN_STATE, RunState.RUNNING.name) }

    fun recordCurrentStream(stream: String) = updateWhileEnabled {
        require(stream.matches(STREAM_NAME)) { "unknown push stream" }
        if (prefs.getString(KEY_CURRENT_STREAM, null) == stream) return@updateWhileEnabled it
        it.putString(KEY_CURRENT_STREAM, stream)
    }

    fun recordCapabilities(
        endpoint: PushEndpointPolicy.ValidEndpoint,
        streams: List<String>,
        offered: Int = 0,
        atMillis: Long = System.currentTimeMillis(),
    ) = synchronized(statusLock) {
        require(streams.all { it.matches(STREAM_NAME) }) { "unknown push stream" }
        check(prefs.edit()
            .putString(KEY_CAPABILITIES_ENDPOINT, endpoint.url)
            .putString(KEY_CAPABILITIES_STREAMS, streams.joinToString(","))
            .putInt(KEY_CAPABILITIES_OFFERED, offered.coerceAtLeast(0))
            .putLong(KEY_CAPABILITIES_AT, atMillis)
            .commit()) { "Could not persist receiver capabilities" }
    }

    @Synchronized
    fun recordAcceptedBatches(batches: Int, records: Long = 0L) = synchronized(statusLock) {
        if (batches <= 0 && records <= 0) return
        if (!prefs.getBoolean(KEY_ENABLED, false)) return
        check(prefs.edit()
            .putInt(
                KEY_ACCEPTED_BATCHES,
                prefs.getInt(KEY_ACCEPTED_BATCHES, 0).coerceAtLeast(0) + batches.coerceAtLeast(0),
            )
            .putLong(
                KEY_ACCEPTED_RECORDS,
                prefs.getLong(KEY_ACCEPTED_RECORDS, 0L).coerceAtLeast(0L) + records.coerceAtLeast(0L),
            )
            .commit()) { "Could not persist push progress" }
    }

    /** Pagination and device rotation are healthy progress, never an error. */
    fun recordContinuation() = updateWhileEnabled {
        it.remove(KEY_LAST_ERROR).remove(KEY_CURRENT_STREAM)
            .putString(KEY_RUN_STATE, RunState.CONTINUING.name)
    }

    fun recordRetrying(message: String) = updateWhileEnabled {
        it.putString(KEY_LAST_ERROR, message.take(MAX_STATUS_CHARS))
            .putString(KEY_RUN_STATE, RunState.RETRYING.name)
    }

    private inline fun updateWhileEnabled(change: (SharedPreferences.Editor) -> SharedPreferences.Editor) =
        synchronized(statusLock) {
            if (!prefs.getBoolean(KEY_ENABLED, false)) return@synchronized
            check(change(prefs.edit()).commit()) { "Could not persist push status" }
        }

    private fun capabilitiesFor(endpoint: PushEndpointPolicy.ValidEndpoint?): List<String>? {
        if (endpoint == null || prefs.getString(KEY_CAPABILITIES_ENDPOINT, null) != endpoint.url) return null
        if (!prefs.contains(KEY_CAPABILITIES_STREAMS)) return null
        val encoded = prefs.getString(KEY_CAPABILITIES_STREAMS, "").orEmpty()
        if (encoded.isEmpty()) return emptyList()
        val names = encoded.split(',')
        return names.takeIf { it.size == it.distinct().size && it.all { name -> name.matches(STREAM_NAME) } }
    }

    private fun clearCapabilities() {
        prefs.edit().remove(KEY_CAPABILITIES_ENDPOINT)
            .remove(KEY_CAPABILITIES_STREAMS).remove(KEY_CAPABILITIES_AT).apply()
    }

    companion object {
        private const val PREFS = "self_hosted_push"
        private const val SECRETS = "self_hosted_push_secrets"
        private const val KEY_ENABLED = "enabled"
        private const val KEY_WIFI_ONLY = "wifi_only"
        private const val KEY_ENDPOINT = "endpoint"
        private const val KEY_TOKEN = "bearer_token"
        private const val KEY_SOURCE_ID = "source_id"
        private const val KEY_LAST_SUCCESS = "last_success_at"
        private const val KEY_LAST_ERROR = "last_error"
        private const val KEY_RUN_STATE = "run_state"
        private const val KEY_ACCEPTED_BATCHES = "accepted_batches"
        private const val KEY_ACCEPTED_RECORDS = "accepted_records"
        private const val KEY_CURRENT_STREAM = "current_stream"
        private const val KEY_CAPABILITIES_ENDPOINT = "capabilities_endpoint"
        private const val KEY_CAPABILITIES_STREAMS = "capabilities_streams"
        private const val KEY_CAPABILITIES_AT = "capabilities_at"
        private const val KEY_CAPABILITIES_OFFERED = "capabilities_offered"
        private const val KEY_INBOX = "inbox_enabled"
        private const val KEY_LEGACY_ADOPTED = "legacy_progress_adopted"
        /** A stream's wire name as the core's registry spells them (`hrSample`, `food`, ...). */
        private val STREAM_NAME = Regex("[a-z][A-Za-z0-9]{0,63}")
        private const val MAX_STATUS_CHARS = 300
        private val statusLock = Any()

        fun from(context: Context) = SelfHostedPushSettings(
            context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE),
            lazy(LazyThreadSafetyMode.SYNCHRONIZED) { SecurePrefs.of(context.applicationContext, SECRETS) },
        )

        internal fun forTest(
            prefs: SharedPreferences,
            secrets: SharedPreferences,
            validate: (String) -> PushEndpointPolicy.Result = ::testValidate,
        ) = SelfHostedPushSettings(prefs, lazyOf(secrets), validate)

        /** For JVM tests only, where the core is absent: any https URL, as given, trimmed. */
        private fun testValidate(raw: String): PushEndpointPolicy.Result {
            val url = raw.trim()
            if (!url.startsWith("https://")) return PushEndpointPolicy.Result.Invalid(PushEndpointPolicy.Problem.UNSUPPORTED_SCHEME)
            val host = url.removePrefix("https://").substringBefore('/').substringBefore(':')
            if (host.isEmpty()) return PushEndpointPolicy.Result.Invalid(PushEndpointPolicy.Problem.MISSING_HOST)
            return PushEndpointPolicy.Result.Valid(PushEndpointPolicy.ValidEndpoint(url, host))
        }
    }
}
