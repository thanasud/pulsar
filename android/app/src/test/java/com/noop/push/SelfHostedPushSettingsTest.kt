package com.noop.push

import android.content.SharedPreferences
import org.junit.Assert.assertFalse
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SelfHostedPushSettingsTest {
    @Test fun wifiOnlyDefaultsOnAndPersistsOptOut() {
        val plain = FakePushPrefs()
        val settings = SelfHostedPushSettings.forTest(plain, FakePushPrefs())

        assertTrue(settings.snapshot().wifiOnly)
        settings.setWifiOnly(false)

        assertFalse(SelfHostedPushSettings.forTest(plain, FakePushPrefs()).snapshot().wifiOnly)
    }

    @Test fun defaultsOffAndCannotEnableWithoutEndpointAndToken() {
        val settings = SelfHostedPushSettings.forTest(FakePushPrefs(), FakePushPrefs())
        assertFalse(settings.snapshot().enabled)
        assertFalse(settings.setEnabled(true))
    }

    @Test fun blankTokenRemovesEncryptedCredentialAndTurnsReadinessOff() {
        val plain = FakePushPrefs()
        val encrypted = FakePushPrefs()
        val settings = SelfHostedPushSettings.forTest(plain, encrypted)
        settings.saveEndpoint("https://example.com/push")
        settings.saveToken("secret")
        assertTrue(settings.setEnabled(true))
        assertTrue(settings.snapshot().ready)

        settings.saveToken("   ")

        assertNull(settings.token())
        assertFalse(settings.snapshot().ready)
    }

    @Test fun progressIsPersistedAndSuccessOnlyAppearsAfterCatchUpCompletes() {
        val settings = SelfHostedPushSettings.forTest(FakePushPrefs(), FakePushPrefs())
        settings.saveEndpoint("https://example.com/push")
        settings.saveToken("secret")
        assertTrue(settings.setEnabled(true))

        settings.recordPushStarted()
        settings.recordAcceptedBatches(4, records = 12_000)
        settings.recordContinuation()

        val continuing = settings.snapshot()
        assertEquals(SelfHostedPushSettings.RunState.CONTINUING, continuing.runState)
        assertEquals(4, continuing.acceptedBatches)
        assertEquals(12_000L, continuing.acceptedRecords)
        assertNull(continuing.lastSuccessAt)
        assertNull(continuing.lastError)

        settings.recordAcceptedBatches(3, records = 8_000)
        settings.recordSuccess(atMillis = 1234L)
        val complete = settings.snapshot()
        assertEquals(SelfHostedPushSettings.RunState.COMPLETE, complete.runState)
        assertEquals(7, complete.acceptedBatches)
        assertEquals(20_000L, complete.acceptedRecords)
        assertEquals(1234L, complete.lastSuccessAt)
    }

    @Test fun disableIsImmediatelyIdleAndRejectsLateWorkerStatusWrites() {
        val settings = SelfHostedPushSettings.forTest(FakePushPrefs(), FakePushPrefs())
        settings.saveEndpoint("https://example.com/push")
        settings.saveToken("secret")
        assertTrue(settings.setEnabled(true))
        settings.recordPushStarted()
        settings.recordRunning()

        assertTrue(settings.setEnabled(false))
        assertEquals(SelfHostedPushSettings.RunState.IDLE, settings.snapshot().runState)

        settings.recordContinuation()
        settings.recordRetrying("late retry")
        settings.recordSuccess(999L)
        val stopped = settings.snapshot()
        assertEquals(SelfHostedPushSettings.RunState.IDLE, stopped.runState)
        assertNull(stopped.lastError)
        assertNull(stopped.lastSuccessAt)
    }

    @Test fun capabilitiesArePersistedOnlyForTheirNormalizedEndpoint() {
        val settings = SelfHostedPushSettings.forTest(FakePushPrefs(), FakePushPrefs())
        val first = PushEndpointPolicy.ValidEndpoint("https://one.example/push", "one.example")
        val second = PushEndpointPolicy.ValidEndpoint("https://two.example/push", "two.example")
        settings.saveEndpoint(first.url)

        settings.recordCapabilities(first, listOf("hrSample", "journal"), atMillis = 1234L)

        assertEquals(listOf("hrSample", "journal"), settings.snapshot().supportedStreams)
        assertEquals(1234L, settings.snapshot().capabilitiesCheckedAt)
        settings.saveToken("rotated-token")
        assertNull(settings.snapshot().supportedStreams)
        settings.recordCapabilities(first, listOf("hrSample", "food"), atMillis = 2345L)
        settings.saveEndpoint(second.url)
        assertNull(settings.snapshot().supportedStreams)
        assertNull(settings.snapshot().capabilitiesCheckedAt)
    }

    @Test fun liveStreamIsVisibleDuringWorkAndClearedAfterCompleteCatchUp() {
        val settings = SelfHostedPushSettings.forTest(FakePushPrefs(), FakePushPrefs())
        settings.saveEndpoint("https://example.com/push")
        settings.saveToken("secret")
        assertTrue(settings.setEnabled(true))
        settings.recordRunning()

        settings.recordCurrentStream("rrInterval")
        assertEquals("rrInterval", settings.snapshot().currentStream)

        settings.recordSuccess(atMillis = 999L)
        assertNull(settings.snapshot().currentStream)
    }

    @Test fun inboxIsOffByDefaultAndNeedsAConfiguredPush() {
        val settings = SelfHostedPushSettings.forTest(FakePushPrefs(), FakePushPrefs())
        assertFalse(settings.snapshot().inboxEnabled)
        assertFalse(settings.setInboxEnabled(true))
        settings.saveEndpoint("https://example.com/push")
        settings.saveToken("secret")
        assertTrue(settings.setEnabled(true))
        assertTrue(settings.setInboxEnabled(true))
        assertTrue(settings.inboxEnabled())

        settings.setEnabled(false)

        assertFalse(settings.inboxEnabled())
        assertFalse(settings.snapshot().inboxEnabled)
    }

    internal class FakePushPrefs : SharedPreferences {
        private val map = HashMap<String, Any?>()
        override fun getBoolean(key: String, defValue: Boolean) = map[key] as? Boolean ?: defValue
        override fun getLong(key: String, defValue: Long) = map[key] as? Long ?: defValue
        override fun getString(key: String, defValue: String?) = map[key] as? String ?: defValue
        override fun getInt(key: String, defValue: Int) = map[key] as? Int ?: defValue
        override fun getFloat(key: String, defValue: Float) = map[key] as? Float ?: defValue
        @Suppress("UNCHECKED_CAST")
        override fun getStringSet(key: String, defValues: MutableSet<String>?) =
            map[key] as? MutableSet<String> ?: defValues
        override fun getAll(): MutableMap<String, *> = HashMap(map)
        override fun contains(key: String) = map.containsKey(key)
        override fun registerOnSharedPreferenceChangeListener(listener: SharedPreferences.OnSharedPreferenceChangeListener?) = Unit
        override fun unregisterOnSharedPreferenceChangeListener(listener: SharedPreferences.OnSharedPreferenceChangeListener?) = Unit
        override fun edit(): SharedPreferences.Editor = Editor()

        private inner class Editor : SharedPreferences.Editor {
            private val pending = HashMap<String, Any?>()
            private val removals = HashSet<String>()
            override fun putString(key: String, value: String?) = apply { pending[key] = value }
            override fun putStringSet(key: String, values: MutableSet<String>?) = apply { pending[key] = values }
            override fun putInt(key: String, value: Int) = apply { pending[key] = value }
            override fun putLong(key: String, value: Long) = apply { pending[key] = value }
            override fun putFloat(key: String, value: Float) = apply { pending[key] = value }
            override fun putBoolean(key: String, value: Boolean) = apply { pending[key] = value }
            override fun remove(key: String) = apply { removals += key }
            override fun clear() = apply { map.clear() }
            override fun commit(): Boolean { flush(); return true }
            override fun apply() = flush()
            private fun flush() {
                removals.forEach(map::remove)
                map.putAll(pending)
            }
        }
    }
}
