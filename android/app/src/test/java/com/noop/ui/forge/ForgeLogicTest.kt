package com.noop.ui.forge

import com.noop.core.CoreRead
import org.junit.Assert.assertEquals
import org.junit.Test
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.unit.dp

class ForgeLogicTest {
    @Test fun theSceneSlotsMatchTheSwiftTable() {
        // DayCycleScene.slot(hour:) in StrandDesign, hour by hour.
        val swift = listOf(1, 1, 1, 1, 1, 2, 3, 6, 7, 7, 8, 8, 10, 10, 10, 10, 10, 9, 9, 5, 5, 4, 4, 4)
        assertEquals(swift, (0..23).map(DayCycleScene::slot))
        assertEquals(1, DayCycleScene.slot(24))
        assertEquals(4, DayCycleScene.slot(-1))
    }

    @Test fun dawnDuskAndNightAreTheDarkScenes() {
        // DayCycleScene.isDark(hour:) in StrandDesign: up to 05 and from 19.
        assertEquals((0..23).filter { it <= 5 || it >= 19 }, (0..23).filter(DayCycleScene::isDark))
    }

    @Test fun chargeBandsSplitWhereTheSwiftBandsDo() {
        assertEquals(ChargeBand.Depleted, ChargeBand.of(24.9))
        assertEquals(ChargeBand.Low, ChargeBand.of(25.0))
        assertEquals(ChargeBand.Moderate, ChargeBand.of(50.0))
        assertEquals(ChargeBand.Primed, ChargeBand.of(70.0))
        assertEquals(ChargeBand.Peak, ChargeBand.of(88.0))
    }

    /** `StrandPalette.chargeBandColor(.low)` in the default style is systemOrange, light and dark. */
    @Test fun aLowChargeIsTheSameOrangeAsOnTheIphone() {
        assertEquals(Color(0xFFFF9F0A), forgeColors(dark = true).chargeRing(27.0))
        assertEquals(Color(0xFFFF9500), forgeColors(dark = false).chargeRing(27.0))
        assertEquals(Color(0xFFFF9F0A), com.noop.widget.WidgetInk(dark = true).charge(27.0))
    }

    @Test fun aNightSumsItsStagesAndCountsWakeAsNotAsleep() {
        val night = CoreRead.Night(0, 8 * 3600, 0.9, 50, 70.0, false, listOf(
            CoreRead.Night.Stage("wake", 0, 600), CoreRead.Night.Stage("light", 600, 3600),
            CoreRead.Night.Stage("deep", 3600, 7200), CoreRead.Night.Stage("rem", 7200, 8 * 3600)))
        val s = SleepSummary.of(night)
        assertEquals(480, s.inBedMin)
        assertEquals(470, s.asleepMin)
        assertEquals(60 + 360, s.restorativeMin)
    }

    @Test fun aNightWithoutStagesIsAsleepThroughout() {
        val s = SleepSummary.of(CoreRead.Night(0, 3600, null, null, null, false, emptyList()))
        assertEquals(60, s.asleepMin)
    }

    @Test fun theSleepWordBandsSplitWhereTheSwiftOnesDo() {
        // sleepScoreWord in SleepView.swift: below 50, 70 and 85.
        assertEquals(com.noop.R.string.forge_rest_poor, RestWord.of(49.9))
        assertEquals(com.noop.R.string.forge_rest_fair, RestWord.of(50.0))
        assertEquals(com.noop.R.string.forge_rest_good, RestWord.of(70.0))
        assertEquals(com.noop.R.string.forge_rest_optimal, RestWord.of(85.0))
    }

    @Test fun stageLanesRunAwakeRemLightDeep() {
        assertEquals(listOf("wake", "rem", "light", "deep"), SleepSummary.laneOrder)
        assertEquals(SleepSummary.stages.toSet(), SleepSummary.laneOrder.toSet())
    }

    @Test fun heroRingsFollowTheSwiftLayout() {
        // LiquidHeroRingLayout.diameter: a third of the row times 1.08, clamped to 100...150.
        assertEquals(100f, HeroRingLayout.diameter(240.dp).value, 0.01f)
        assertEquals(129.6f, HeroRingLayout.diameter(360.dp).value, 0.01f)
        assertEquals(150f, HeroRingLayout.diameter(700.dp).value, 0.01f)
        // Today draws its rings 12 % smaller than the shared size (calm round, 2026-12-18), as iOS.
        assertEquals(114.048f, HeroRingLayout.todayDiameter(360.dp).value, 0.01f)
        assertEquals(132f, HeroRingLayout.todayDiameter(700.dp).value, 0.01f)
    }

    @Test fun theSkyInterpolatesTheSwiftKeyframes() {
        // liquidSkyAt(0, light: true) is the first light keyframe; halfway to 5 h lies between the first two.
        assertEquals(Color(0xFFDCE3ED), LiquidSky.at(0.0, light = true).top)
        assertEquals(Color(0xFF191A1F), LiquidSky.at(23.9, light = false).top)
        assertEquals(lerp(Color(0xFFDCE3ED), Color(0xFFDDE5EE), 0.5f), LiquidSky.at(2.5, light = true).top)
    }

    @Test fun everySettingsPageIsInTheHubOnce() {
        // The iOS hub lists every page exactly once (`SettingsHubLayout.allPages`).
        val listed = HUB_GROUPS.flatMap { it.second }
        assertEquals(ForgeSettingsPage.entries.toList(), listed)
    }
}
