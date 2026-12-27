"""The help source keeps its wording in every language (onboarding round 7, owner 2026-11-28: the texts must stay
good in other languages too).

Every title, text and label `HelpCatalog` and `CoreHelp` can show must be translated into all nine app languages,
differ from the English source and carry no dashes. Android reads the same sentences through the core, so this
guards both apps.
"""

import json
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCES = [ROOT / "Strand/Help/HelpCatalog.swift", ROOT / "Packages/NoopCoreJNI/Sources/NoopCore/CoreHelp.swift",
           ROOT / "Strand/Data/FirstWeekLine.swift", ROOT / "Strand/Onboarding/OnboardingPackage.swift",
           ROOT / "Packages/NoopCoreJNI/Sources/NoopCore/CoreOnboarding.swift", ROOT / "Strand/Forge/ForgeLook.swift",
           ROOT / "Strand/Help/HelpTour.swift"]
CATALOG = ROOT / "Strand/Resources/Localizable.xcstrings"
LANGUAGES = ["de", "es", "fr", "it", "pl", "pt-PT", "ru", "zh-Hans", "zh-Hant"]
# Short words the app already translated elsewhere, where a language may keep the English word.
SHARED = {"Today", "Training"}


def help_sentences(catalog: dict | None = None) -> list[str]:
    keys: list[str] = []
    for source in SOURCES:
        found = re.findall(r'String\(localized: "((?:[^"\\]|\\.)*)"\)', source.read_text(encoding="utf-8"))
        # An interpolation is stored under its catalogue format: a count as %lld, a text as %@ (the source does not
        # say which, so the form the catalogue holds wins).
        for k in found:
            k = k.replace("%", "%%")  # a literal percent sign is stored doubled in the catalogue
            count = re.sub(r"\\\([^)]*\)", "%lld", k)
            text = re.sub(r"\\\([^)]*\)", "%@", k)
            keys.append(text if catalog is not None and count not in catalog and text in catalog else count)
    return sorted(set(keys))


class HelpWordingTests(unittest.TestCase):
    def setUp(self):
        self.catalog = json.loads(CATALOG.read_text(encoding="utf-8"))["strings"]
        self.keys = help_sentences(self.catalog)

    def test_the_source_has_the_help_sentences(self):
        self.assertGreaterEqual(len(self.keys), 45, "the parser found too few sentences: it no longer reads the source")

    def test_every_sentence_is_translated_into_every_language(self):
        for key in self.keys:
            entry = self.catalog.get(key)
            self.assertIsNotNone(entry, f"missing from the catalogue: {key}")
            for lang in LANGUAGES:
                value = entry.get("localizations", {}).get(lang, {}).get("stringUnit", {}).get("value", "")
                self.assertTrue(value, f"{lang} missing for: {key}")
                if key not in SHARED and len(key) > 12:
                    self.assertNotEqual(value, key, f"{lang} is still English for: {key}")

    def test_no_dashes_in_any_language(self):
        for key in self.keys:
            for lang, loc in self.catalog[key].get("localizations", {}).items():
                value = loc.get("stringUnit", {}).get("value", "")
                self.assertNotIn("–", value, f"{lang}: {value}")
                self.assertNotIn("—", value, f"{lang}: {value}")

    def test_german_has_no_comma_before_und(self):
        for key in self.keys:
            value = self.catalog[key]["localizations"]["de"]["stringUnit"]["value"]
            self.assertNotIn(", und", value, f"de: {value}")


if __name__ == "__main__":
    unittest.main()
