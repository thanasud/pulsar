#!/usr/bin/env python3
"""Every Android plural carries the forms its language needs.

Android lint fails on a missing one, but it runs only at the end of the Android workflow, some 45 minutes after a push,
and `Tools/local-tests.sh` does not run it: two plurals without their `many` form turned `main` red on 2026-12-23.
This asks the same question in a second, for the languages the app is translated into.
"""

from __future__ import annotations

import re
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path

RES = Path(__file__).resolve().parent.parent / "android" / "app" / "src"

# CLDR's categories for whole numbers, as lint asks for them. Chinese has only `other`.
ROMANCE = {"one", "many", "other"}
SLAVIC = {"one", "few", "many", "other"}
NEEDED = {"es": ROMANCE, "fr": ROMANCE, "it": ROMANCE, "pt": ROMANCE, "pl": SLAVIC, "ru": SLAVIC,
          "de": {"one", "other"}, "zh": {"other"}}


def missing_forms(xml: str, language: str) -> dict[str, list[str]]:
    out = {}
    for plural in ET.fromstring(xml).iter("plurals"):
        gone = NEEDED[language] - {item.get("quantity") for item in plural.iter("item")}
        if gone:
            out[plural.get("name")] = sorted(gone)
    return out


class PluralFormTests(unittest.TestCase):
    def test_every_plural_has_its_languages_forms(self):
        files = [(re.match(r"values-([a-z]{2})(?:-r[A-Z]{2})?$", p.parent.name), p) for p in RES.glob("*/res/values-*/*.xml")]
        files = [(m[1], p) for m, p in files if m]
        self.assertGreaterEqual(len({language for language, _ in files}), 8, "found no translations to check")
        bad = {str(p.relative_to(RES)): gone for language, p in files if (gone := missing_forms(p.read_text("utf-8"), language))}
        self.assertEqual(bad, {})

    def test_the_missing_form_is_named(self):
        xml = '<resources><plurals name="n"><item quantity="one">a</item><item quantity="other">b</item></plurals></resources>'
        self.assertEqual(missing_forms(xml, "fr"), {"n": ["many"]})
        self.assertEqual(missing_forms(xml, "de"), {})


if __name__ == "__main__":
    unittest.main()
