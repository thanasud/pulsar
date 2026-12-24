#!/usr/bin/env python3
import json
import tempfile
import unittest
from pathlib import Path

import pulsar_languages


class PulsarLanguagesTests(unittest.TestCase):
    def test_only_english_and_thai_stay(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            catalog = root / "Strand/Resources/Localizable.xcstrings"
            catalog.parent.mkdir(parents=True)
            catalog.write_text(json.dumps({"sourceLanguage": "en", "strings": {
                "Sleep": {"localizations": {t: {"stringUnit": {"value": t}} for t in ("en", "th", "de", "zh-Hans")}},
                "Plain": {},
            }}), encoding="utf-8")
            for tag in ("en", "de", "zh-Hant"):
                folder = root / f"Packages/MuscleMap/Resources/{tag}.lproj"
                folder.mkdir(parents=True)
                (folder / "Localizable.strings").write_text("", encoding="utf-8")

            self.assertEqual(pulsar_languages.strip(root), (2, 2))
            strings = json.loads(catalog.read_text(encoding="utf-8"))["strings"]
            self.assertEqual(sorted(strings["Sleep"]["localizations"]), ["en", "th"])
            self.assertEqual(strings["Plain"], {})
            self.assertEqual([p.name for p in root.rglob("*.lproj")], ["en.lproj"])


if __name__ == "__main__":
    unittest.main()
