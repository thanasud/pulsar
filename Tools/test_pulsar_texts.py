#!/usr/bin/env python3
import json
import unittest
from pathlib import Path

import pulsar_texts
from pulsar_texts import apply_catalog, placeholders


class PulsarTextsTests(unittest.TestCase):
    def test_own_texts_win_and_the_rest_shows_english(self):
        strings = {
            "Long text %@": {"shouldTranslate": False},
            "Charge": {"localizations": {"en": {"stringUnit": {"value": "Recovery"}}}},
            "Plain": {},
        }
        problems = apply_catalog(strings, {"Long text %@": {"en": "%@", "th": "สั้น %@"}})
        value = lambda key, tag: strings[key]["localizations"][tag]["stringUnit"]["value"]
        self.assertEqual(problems, [])
        self.assertEqual((value("Long text %@", "en"), value("Long text %@", "th")), ("%@", "สั้น %@"))
        self.assertEqual((value("Charge", "th"), value("Plain", "th")), ("Recovery", "Plain"))
        self.assertNotIn("shouldTranslate", strings["Long text %@"])

    def test_a_text_of_pulsars_own_is_added_and_a_vanished_one_is_reported(self):
        strings = {}
        problems = apply_catalog(strings, {"Ours": {"new": True, "th": "ของเรา"}, "Gone": {"th": "หาย"}})
        self.assertEqual(strings, {"Ours": {"localizations": {"th": {"stringUnit": {"state": "translated", "value": "ของเรา"}}}}})
        self.assertEqual(len(problems), 1)

    def test_a_text_with_other_placeholders_is_refused(self):
        strings = {"%lld of %@": {}}
        self.assertEqual(len(apply_catalog(strings, {"%lld of %@": {"th": "%@ จาก %lld"}})), 1)
        self.assertEqual(apply_catalog({"%lld of %@": {}}, {"%lld of %@": {"th": "%2$@ จาก %1$lld"}}), [])
        self.assertEqual(placeholders("100%% of %1$.1f"), [(1, "f")])

    def test_every_text_fits_its_catalogue(self):
        root = Path(__file__).resolve().parent.parent
        texts = json.loads(pulsar_texts.TEXTS.read_text(encoding="utf-8"))
        for name, own in texts.items():
            strings = json.loads((root / name).read_text(encoding="utf-8"))["strings"]
            self.assertEqual(apply_catalog(strings, own), [], name)


if __name__ == "__main__":
    unittest.main()
