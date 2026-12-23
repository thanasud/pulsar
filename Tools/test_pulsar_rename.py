"""Tests for Tools/pulsar_rename.py."""
from __future__ import annotations

import json
import sys
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "Tools"))

import pulsar_rename  # noqa: E402


def write_catalog(base: Path, rel: str, strings: dict) -> Path:
    path = base / rel
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(
        json.dumps({"sourceLanguage": "en", "strings": strings, "version": "1.0"}, indent=2) + "\n",
        encoding="utf-8",
    )
    return path


class PulsarRenameTests(unittest.TestCase):
    def test_renames_values_only_adds_missing_en_and_is_idempotent(self):
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            cat = write_catalog(
                root,
                "Strand/Resources/Localizable.xcstrings",
                {
                    "Welcome to NOOP Forge": {
                        "localizations": {
                            "de": {"stringUnit": {"state": "translated", "value": "Willkommen bei NOOP Forge"}},
                        }
                    },
                    "Once a day, NOOP asks GitHub for the latest version number.": {
                        "localizations": {
                            "de": {"stringUnit": {"state": "translated", "value": "Einmal am Tag fragt NOOP GitHub."}},
                        }
                    },
                    "NOOP": {
                        "shouldTranslate": False,
                    },
                    "Unrelated": {
                        "localizations": {
                            "en": {"stringUnit": {"state": "translated", "value": "Unrelated"}},
                        }
                    },
                },
            )
            # Catalog outside TARGET_DIRS (e.g. Watch) must not be touched.
            watch = write_catalog(
                root,
                "NOOPWatch/Localizable.xcstrings",
                {"NOOP": {}},
            )

            first = pulsar_rename.rename_repo(root)
            self.assertEqual(first.files_scanned, 1)
            self.assertEqual(first.files_modified, 1)
            self.assertEqual(first.en_added, 3)
            self.assertEqual(first.should_translate_cleared, 1)

            data = json.loads(cat.read_text(encoding="utf-8"))
            # Keys never change.
            self.assertIn("Welcome to NOOP Forge", data["strings"])
            self.assertIn("NOOP", data["strings"])

            welcome = data["strings"]["Welcome to NOOP Forge"]["localizations"]
            self.assertEqual(welcome["en"]["stringUnit"]["value"], "Welcome to Pulsar")
            self.assertEqual(welcome["de"]["stringUnit"]["value"], "Willkommen bei Pulsar")

            github = data["strings"]["Once a day, NOOP asks GitHub for the latest version number."]["localizations"]
            self.assertEqual(github["en"]["stringUnit"]["value"], "Once a day, Pulsar asks GitHub for the latest version number.")
            self.assertEqual(github["de"]["stringUnit"]["value"], "Einmal am Tag fragt Pulsar GitHub.")

            noop_entry = data["strings"]["NOOP"]
            self.assertNotIn("shouldTranslate", noop_entry)
            self.assertEqual(noop_entry["localizations"]["en"]["stringUnit"]["value"], "Pulsar")

            # Watch catalog untouched.
            self.assertNotIn("localizations", json.loads(watch.read_text(encoding="utf-8"))["strings"]["NOOP"])

            # Idempotent second run.
            second = pulsar_rename.rename_repo(root)
            self.assertEqual(second.files_modified, 0)
            self.assertEqual(second.values_changed, 0)
            self.assertEqual(second.en_added, 0)

    def test_handles_variations_and_substitutions_without_overwriting_en(self):
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            cat = write_catalog(
                root,
                "StrandiOSWidgets/Localizable.xcstrings",
                {
                    "%lld NOOP nights": {
                        "localizations": {
                            "en": {
                                "variations": {
                                    "plural": {
                                        "one": {"stringUnit": {"state": "translated", "value": "%lld NOOP night"}},
                                        "other": {"stringUnit": {"state": "translated", "value": "%lld NOOP nights"}},
                                    }
                                }
                            }
                        }
                    },
                    "Device message": {
                        "localizations": {
                            "en": {
                                "variations": {
                                    "device": {
                                        "iphone": {"stringUnit": {"state": "translated", "value": "NOOP on iPhone"}},
                                    }
                                },
                                "substitutions": {
                                    "count": {
                                        "argNum": 1,
                                        "formatSpecifier": "lld",
                                        "variations": {
                                            "plural": {
                                                "one": {"stringUnit": {"state": "translated", "value": "%arg Forge tip"}},
                                                "other": {"stringUnit": {"state": "translated", "value": "%arg Forge tips"}},
                                            }
                                        },
                                    }
                                },
                            }
                        }
                    },
                },
            )

            counts = pulsar_rename.rename_repo(root)
            self.assertEqual(counts.en_added, 0)
            self.assertEqual(counts.values_changed, 5)

            data = json.loads(cat.read_text(encoding="utf-8"))
            en_plural = data["strings"]["%lld NOOP nights"]["localizations"]["en"]
            self.assertNotIn("stringUnit", en_plural)
            self.assertEqual(en_plural["variations"]["plural"]["one"]["stringUnit"]["value"], "%lld Pulsar night")
            self.assertEqual(en_plural["variations"]["plural"]["other"]["stringUnit"]["value"], "%lld Pulsar nights")

            en_dev = data["strings"]["Device message"]["localizations"]["en"]
            self.assertNotIn("stringUnit", en_dev)
            self.assertEqual(en_dev["variations"]["device"]["iphone"]["stringUnit"]["value"], "Pulsar on iPhone")
            self.assertEqual(
                en_dev["substitutions"]["count"]["variations"]["plural"]["other"]["stringUnit"]["value"],
                "%arg Pulsar tips",
            )

    def test_skips_attributions_verbs_and_historical_notes_and_respects_word_boundaries(self):
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            cat = write_catalog(
                root,
                "Packages/StrandDesign/Sources/StrandDesign/Resources/Localizable.xcstrings",
                {
                    "NOOP Forge builds on NOOP by ryanbr": {},
                    "Credits for DX23876": {},
                    "People whose work NOOP Forge adopted": {},
                    "Required Notice: Copyright 2026": {},
                    "Under its own licence through NOOP": {},
                    "This fork of NOOP": {},
                    "A download is a public file from the NOOP Forge release on GitHub.": {},
                    "The setup guide lives in the project wiki on GitHub.": {},
                    "Gym visual attribution for NOOP": {},
                    "Forge your form, day by day.": {},
                    "under the new name NOOP Forge.": {},
                    "NOOP Forge, with honest calories": {},
                    "NOOP_RAW_KEY": {
                        "localizations": {
                            "en": {"stringUnit": {"state": "translated", "value": "NoopButtonStyle and NOOP"}},
                        }
                    },
                },
            )

            counts = pulsar_rename.rename_repo(root)
            self.assertEqual(counts.entries_skipped, 12)
            self.assertEqual(counts.values_changed, 1)

            data = json.loads(cat.read_text(encoding="utf-8"))
            self.assertEqual(
                data["strings"]["NOOP_RAW_KEY"]["localizations"]["en"]["stringUnit"]["value"],
                "NoopButtonStyle and Pulsar",
            )
            self.assertNotIn("localizations", data["strings"]["Forge your form, day by day."])


if __name__ == "__main__":
    unittest.main()
