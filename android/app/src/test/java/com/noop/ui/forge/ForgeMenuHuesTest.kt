package com.noop.ui.forge

import androidx.compose.ui.graphics.Color
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Test

class ForgeMenuHuesTest {
    @Test
    fun topicsMatchTheSharedTable() {
        val table = MenuTopic.entries.associate { it.name to it.hue.name }
        assertEquals(
            linkedMapOf(
                "heart" to "red", "sleep" to "indigo", "training" to "orange", "food" to "green", "water" to "teal",
                "coach" to "purple", "body" to "pink", "device" to "blue", "mind" to "mint", "journal" to "brown",
                "goals" to "yellow", "neutral" to "gray",
            ).toList(),
            table.toList(),
        )
    }

    @Test
    fun noTwoTopicsShareAHue() {
        assertEquals(MenuTopic.entries.size, MenuTopic.entries.map { it.hue }.toSet().size)
    }

    @Test
    fun everyHueIsItsSystemToken() {
        assertSame(ForgeTokens.Color.systemBlue, MenuHue.blue.token)
        assertSame(ForgeTokens.Color.menuTileTeal, MenuHue.teal.token)
        assertSame(ForgeTokens.Color.menuTileCyan, MenuHue.cyan.token)
        assertSame(ForgeTokens.Color.systemIndigo, MenuHue.indigo.token)
        assertSame(ForgeTokens.Color.systemPurple, MenuHue.purple.token)
        assertSame(ForgeTokens.Color.systemPink, MenuHue.pink.token)
        assertSame(ForgeTokens.Color.systemRed, MenuHue.red.token)
        assertSame(ForgeTokens.Color.systemOrange, MenuHue.orange.token)
        assertSame(ForgeTokens.Color.systemYellow, MenuHue.yellow.token)
        assertSame(ForgeTokens.Color.systemGreen, MenuHue.green.token)
        assertSame(ForgeTokens.Color.menuTileMint, MenuHue.mint.token)
        assertSame(ForgeTokens.Color.systemBrown, MenuHue.brown.token)
        assertSame(ForgeTokens.Color.systemGray, MenuHue.gray.token)
    }

    @Test
    fun theTileGlyphIsWhiteUnlessTheHueIsTooBrightForIt() {
        val ink = Color(ForgeTokens.StrandPalette.inkOnBright.light)
        fun light(h: MenuHue) = glyphOn(Color(h.token.light))
        fun dark(h: MenuHue) = glyphOn(Color(h.token.dark))
        // iOS `ForgeSymbolTile.glyph(on:dark:)`: ink above a relative luminance of 0.45, white below it.
        assertEquals(ink, light(MenuHue.yellow))
        assertEquals(ink, dark(MenuHue.yellow))
        // Teal, mint and cyan are one step deeper on menu tiles (2026-12-18), deep enough for white.
        for (h in listOf(MenuHue.teal, MenuHue.mint, MenuHue.cyan, MenuHue.blue, MenuHue.indigo, MenuHue.purple, MenuHue.red, MenuHue.pink, MenuHue.brown,
                         MenuHue.gray)) {
            assertEquals(h.name, Color.White, light(h))
            assertEquals(h.name, Color.White, dark(h))
        }
    }
}
