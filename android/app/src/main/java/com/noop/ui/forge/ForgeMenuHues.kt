@file:Suppress("EnumEntryName")

package com.noop.ui.forge

import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color

/*
 * Fork (DX23876), 2026-12-18, the owner's menu-colour rule, as iOS's `MenuTopic` (StrandDesign `MenuHues.swift`):
 * every menu row's symbol carries the colour of its topic, the same colour for the same topic everywhere and on both
 * phones. Since revision 2 (the same evening) the symbol sits white on a rounded square of that colour, Apple's
 * Settings tile, drawn by [ForgeMenuIcon] alone. No hue appears twice on one page: where two rows of a page share a
 * topic, the less central one names an explicit [MenuHue] instead, with a comment saying why. Destructive rows stay red, score
 * rows keep their score colours. With "Coloured icons" off ([ForgeIconColors]) every menu symbol is drawn plain in the
 * secondary text colour, no tile. Case names match iOS exactly; `Tools/test_menu_hues_parity.py` compares the two tables.
 */

/** A system hue, as iOS's `AppleInspiredColorRole`, each one an existing system colour token. */
enum class MenuHue(val token: ForgeColor) {
    blue(ForgeTokens.Color.systemBlue),
    teal(ForgeTokens.Color.menuTileTeal),
    cyan(ForgeTokens.Color.menuTileCyan),
    indigo(ForgeTokens.Color.systemIndigo),
    purple(ForgeTokens.Color.systemPurple),
    pink(ForgeTokens.Color.systemPink),
    red(ForgeTokens.Color.systemRed),
    orange(ForgeTokens.Color.systemOrange),
    yellow(ForgeTokens.Color.systemYellow),
    green(ForgeTokens.Color.systemGreen),
    mint(ForgeTokens.Color.menuTileMint),
    brown(ForgeTokens.Color.systemBrown),
    gray(ForgeTokens.Color.systemGray);

    /** The hue in the current appearance. */
    @Composable
    fun color(): Color = token.resolve()

    /** A menu symbol's tile in this hue: the hue with "Coloured icons" on, the secondary text colour with it off. */
    @Composable
    fun symbol(): Color = if (ForgeIconColors.enabled) color() else Forge.colors.textSecondary
}

/** What a menu row is about, and so its hue. The same table as iOS's `MenuTopic`. */
enum class MenuTopic(val hue: MenuHue) {
    /** Heart rate, vitals, live, ECG, heart rhythm, blood oxygen. */
    heart(MenuHue.red),
    /** Sleep, alarms, wind-down, time zone and jet lag, quiet hours. */
    sleep(MenuHue.indigo),
    /** Workouts, strength, cardio, training load, the intervals plan. */
    training(MenuHue.orange),
    /** Nutrition, meals, energy intake, power saving and battery. */
    food(MenuHue.green),
    /** Hydration, Health Connect, data sources, sync, integrations. */
    water(MenuHue.teal),
    /** Coach, insights, what Forge learned, intelligence, the Lab. */
    coach(MenuHue.purple),
    /** Cycle, body, weight, measurements, body photos. */
    body(MenuHue.pink),
    /** Strap, watch, ring, devices, connection, general, appearance. */
    device(MenuHue.blue),
    /** Stress, breathing, mood, mind. */
    mind(MenuHue.mint),
    /** Journal, notes, help, about, documentation. */
    journal(MenuHue.brown),
    /** Goals, achievements, records, momentum. */
    goals(MenuHue.yellow),
    /** Only when nothing else fits and the page already uses the free hues. */
    neutral(MenuHue.gray);

    /** The topic's hue in the current appearance. */
    @Composable
    fun color(): Color = hue.color()

    /** A menu symbol of this topic: its hue with "Coloured icons" on, the secondary text colour with it off. */
    @Composable
    fun symbol(): Color = hue.symbol()
}
