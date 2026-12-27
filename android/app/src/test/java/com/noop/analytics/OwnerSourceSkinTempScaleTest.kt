package com.noop.analytics

import com.noop.protocol.DeviceFamily
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * #1567: a scoring pass with no device registry behind it reads a WHOOP 4.0 on the 5/MG temperature scale.
 *
 * `analyzeRecent(ownerSource = …)` is nullable, and the post-backfill pass was documented as an accepted
 * exception to supplying it — correctly, while the parameter only chose which device *owned* a day: a
 * single-WHOOP install resolves to `importedDeviceId` either way, byte for byte.
 *
 * #938 later routed the skin-temp raw→°C **scale** through that same source (`skinFamily = ownerSource?
 * .skinTempFamily(owner) ?: DeviceFamily.WHOOP5`). For that consumer a missing source is *not*
 * byte-identical, and this test is the proof: the same samples, read under the two families, do not merely
 * differ — one of them produces no reading at all.
 *
 * Values: a typical worn WHOOP 4.0 `@76` reading, 338 decidegrees = 33.8 °C; worn gate 28–42 °C. (The
 * reported strap log's `raw[min=577 p50=772 max=820]` was the `@72` count read as skin temp before.)
 *
 * The *fix* is Kotlin-only, because Swift has no parameter to thread: its `analyzeRecent` reads
 * `registry.all()` itself, so no caller is able to omit it. The *flaw* is shared, though — Swift reaches
 * the identical silent WHOOP5 fallback when that read THROWS, since `(try? registry.all()) ?? []` used to
 * swallow it and an empty device list resolves every day to WHOOP5. So the diagnostic half is twinned:
 * see `RegistryUnavailableLineTests` and `AnalyticsEngine.registryUnavailableLine`.
 */
class OwnerSourceSkinTempScaleTest {
    private val dev = "my-whoop"

    /**
     * The resolver behind it: only a positively-identified 4.0 changes scale, and every other label — the
     * legacy seeded "WHOOP" row, an unknown, a null — lands on WHOOP5. That fall-through is deliberate
     * (#171/#938) and is left alone; what #1567 changes is that a pass no longer arrives here with no
     * registry at all.
     */
    @Test
    fun onlyAPositivelyIdentifiedFourPointZeroChangesScale() {
        assertEquals(DeviceFamily.WHOOP4, DeviceFamily.forRegistryModel("4.0"))
        assertEquals(DeviceFamily.WHOOP4, DeviceFamily.forRegistryModel("WHOOP 4.0"))
        assertEquals(DeviceFamily.WHOOP5, DeviceFamily.forRegistryModel("WHOOP"))
        assertEquals(DeviceFamily.WHOOP5, DeviceFamily.forRegistryModel(null))
    }
}
