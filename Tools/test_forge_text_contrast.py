"""The iPhone Forge text greys clear 4.5:1 on every colour profile's surfaces, in light and dark.

`ForgeColor.secondary` and `ForgeColor.tertiary` (StrandiOS/Forge/ForgeTheme.swift) are built with `dyn(light,
dark, light: alpha, dark: alpha)`, so no Swift test can read them back. This test parses those two lines and the
profile surfaces in `NoopVisualStyle.swift` and composites each grey over every canvas, card and inset, as
`ChromeContrastTests` does for the shared tokens. The review of 2026-12-17 measured the old tertiary (0.42) at
about 2.8:1.
"""

import os
import re
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
THEME = os.path.join(ROOT, "StrandiOS", "Forge", "ForgeTheme.swift")
STYLE = os.path.join(ROOT, "Packages", "StrandDesign", "Sources", "StrandDesign", "NoopVisualStyle.swift")


def _rgb(hex_text):
    h = hex_text.lstrip("#")[:6]
    return tuple(int(h[i:i + 2], 16) for i in (0, 2, 4))


def _luminance(rgb):
    def lin(c):
        c /= 255
        return c / 12.92 if c <= 0.03928 else ((c + 0.055) / 1.055) ** 2.4
    r, g, b = rgb
    return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)


def _ratio(a, b):
    la, lb = _luminance(a), _luminance(b)
    return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)


def _over(fg, alpha, bg):
    return tuple(fg[i] * alpha + bg[i] * (1 - alpha) for i in range(3))


def _text_token(source, name):
    match = re.search(r"static let %s = dyn\(0x([0-9A-Fa-f]{6}), 0x([0-9A-Fa-f]{6}), "
                      r"light: ([0-9.]+), dark: ([0-9.]+)\)" % name, source)
    if match is None:
        raise AssertionError("ForgeColor.%s is no longer a dyn(light, dark, light:, dark:) token" % name)
    return (_rgb(match.group(1)), float(match.group(3))), (_rgb(match.group(2)), float(match.group(4)))


def _surfaces(source):
    """Every canvas, surface and inset the profiles and the ForgeHex chrome declare, split by appearance."""
    light, dark = [], []
    for name in ("canvas", "surface", "surfaceTop", "surfaceBottom", "inset"):
        for m in re.finditer(r"\b%s: pair\(\"(#[0-9A-Fa-f]{6})\", \"(#[0-9A-Fa-f]{6})\"\)" % name, source):
            light.append(_rgb(m.group(1)))
            dark.append(_rgb(m.group(2)))
    block = source[source.index("enum ForgeHex"):]
    for name in ("canvas", "surface", "surfaceTop", "surfaceBottom", "inset"):
        m = re.search(r"static let %s = ChromeHex\.Pair\(light: \"(#[0-9A-Fa-f]{6})\", dark: \"(#[0-9A-Fa-f]{6})\"\)"
                      % name, block)
        if m:
            light.append(_rgb(m.group(1)))
            dark.append(_rgb(m.group(2)))
    return light, dark


class ForgeTextContrastTest(unittest.TestCase):
    def setUp(self):
        with open(THEME, encoding="utf-8") as f:
            self.theme = f.read()
        with open(STYLE, encoding="utf-8") as f:
            self.light, self.dark = _surfaces(f.read())

    def test_the_profiles_were_found(self):
        # Four profiles declare their own pairs and stone uses ForgeHex: at least 25 fills per appearance.
        self.assertGreaterEqual(len(self.light), 25)
        self.assertEqual(len(self.light), len(self.dark))

    def test_secondary_and_tertiary_clear_aa_on_every_surface(self):
        for name in ("secondary", "tertiary"):
            (light_rgb, light_alpha), (dark_rgb, dark_alpha) = _text_token(self.theme, name)
            for bg in self.light:
                r = _ratio(_over(light_rgb, light_alpha, bg), bg)
                self.assertGreaterEqual(r, 4.5, "light %s on %s: %.2f:1" % (name, bg, r))
            for bg in self.dark:
                r = _ratio(_over(dark_rgb, dark_alpha, bg), bg)
                self.assertGreaterEqual(r, 4.5, "dark %s on %s: %.2f:1" % (name, bg, r))

    def test_secondary_stays_at_least_as_strong_as_tertiary(self):
        (_, sec_light), (_, sec_dark) = _text_token(self.theme, "secondary")
        (_, ter_light), (_, ter_dark) = _text_token(self.theme, "tertiary")
        self.assertGreaterEqual(sec_light, ter_light)
        self.assertGreaterEqual(sec_dark, ter_dark)


if __name__ == "__main__":
    unittest.main()
