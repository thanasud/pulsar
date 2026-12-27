package com.noop.ui.forge

import androidx.compose.foundation.border
import androidx.compose.ui.graphics.Brush
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

/**
 * Fork (DX23876), 2026-11-30: "Coloured icons", iOS `AppleInspiredColorsPrefs` under the same key. On (the default),
 * every menu symbol sits on a tile of its [ForgeMenuHues] hue ([ForgeMenuIcon], Apple's Settings look, 2026-12-18);
 * off, every menu symbol is drawn plain in the secondary text colour. Charts, warnings and meaning colours keep their
 * own colours either way, as on iOS.
 */
object ForgeIconColors {
    const val KEY = "noop.moreRowAppleHealthColors"

    var enabled by mutableStateOf(true)
        private set

    fun load(context: android.content.Context) {
        enabled = com.noop.ui.NoopPrefs.of(context).getBoolean(KEY, true)
    }

    fun set(context: android.content.Context, on: Boolean) {
        com.noop.ui.NoopPrefs.of(context).edit().putBoolean(KEY, on).apply()
        enabled = on
    }
}

/** The side of a menu row's tile, Apple's Settings size (29 pt). */
internal val MenuTileSize = 29.dp

/**
 * The one drawing of a menu row's symbol (the menu-colour rule, revision 2 of 2026-12-18, as iOS's `ForgeSymbolTile`):
 * a rounded square of [size] (corner 0.225 of the side) filled with [tint], the row's menu hue, and the symbol on it
 * at 0.6 of the side, white, or ink on a hue too bright for white ([glyphOn]). No gradient, no shadow. With "Coloured
 * icons" off, the symbol plain in the secondary text colour, no tile. Every menu row draws its symbol through this, so
 * the look cannot drift between pages: [MenuTileSize] in list rows, a bigger tile of the same shape in grids and on
 * the You page's two large cards.
 */
@Composable
internal fun ForgeMenuIcon(icon: ImageVector, tint: Color, size: Dp = MenuTileSize) {
    if (ForgeIconColors.enabled) {
        // Apple's soft light from above, a tone shift inside the one hue, and a hairline edge in the same hue (iOS
        // `MenuSymbolTile.tile`).
        val shape = RoundedCornerShape(size * 0.225f)
        Box(Modifier.size(size).background(tint, shape)
                .background(Brush.verticalGradient(listOf(Color.White.copy(alpha = 0.24f), Color.White.copy(alpha = 0f))), shape)
                .border(0.5.dp, Color.Black.copy(alpha = 0.08f), shape),
            contentAlignment = Alignment.Center) {
            Icon(icon, contentDescription = null, tint = glyphOn(tint), modifier = Modifier.size(size * 0.6f))
        }
    } else {
        Box(Modifier.size(size), contentAlignment = Alignment.Center) {
            Icon(icon, contentDescription = null, tint = Forge.colors.textSecondary, modifier = Modifier.size(size * 0.6f))
        }
    }
}

/**
 * The symbol's colour on a tile of [tile], iOS `ForgeSymbolTile.glyph(on:dark:)`: white, or ink where the tile's
 * relative luminance is above 0.45 (yellow, mint, cyan and the like), where white would not reach 3:1.
 */
internal fun glyphOn(tile: Color): Color =
    if (tile.luminance() > 0.45f) Color(ForgeTokens.StrandPalette.inkOnBright.light) else Color.White
