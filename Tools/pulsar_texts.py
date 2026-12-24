#!/usr/bin/env python3
"""Put Pulsar's own texts, short English and Thai, into the app that is built.

Runs after `pulsar_rename.py` and before `pulsar_languages.py`, and is never committed back: the catalogues in
the repository stay as NOOP Forge ships them, so its updates merge cleanly. `Tools/pulsar_texts.json` holds
`{catalogue: {key: {"th": text, "en": shorter text}}}`; either language may be missing. `"new": true` marks a
text only Pulsar's code has, which is added to the catalogue.

Every entry without a Thai text gets its English one: iOS shows the raw key otherwise, and that is often an
older English text or still says NOOP.
"""
from __future__ import annotations

import copy
import json
import re
import sys
from pathlib import Path

TEXTS = Path(__file__).with_name("pulsar_texts.json")
ROOTS = ("Strand", "StrandiOS", "StrandiOSWidgets", "Packages/StrandDesign")

_PLACEHOLDER = re.compile(r"%(?:(\d+)\$)?[-+0 ]*(?:\.\d+)?(@|lld|llu|ld|lu|lf|d|u|f)")


def placeholders(text: str) -> list[tuple[int, str]]:
    """Which argument is shown how, whatever the order in the text."""
    found = _PLACEHOLDER.findall(text.replace("%%", ""))
    return sorted((int(position) if position else index, kind) for index, (position, kind) in enumerate(found, 1))


def unit(text: str) -> dict:
    return {"stringUnit": {"state": "translated", "value": text}}


def apply_catalog(strings: dict, texts: dict) -> list[str]:
    """Writes the texts into one catalogue's entries and returns what is wrong with them."""
    problems = []
    for key, own in texts.items():
        own = dict(own)
        entry = strings.setdefault(key, {}) if own.pop("new", False) else strings.get(key)
        if entry is None:
            problems.append(f"no longer in the catalogue: {key!r}")
            continue
        for language, text in own.items():
            if placeholders(text) != placeholders(key):
                problems.append(f"{language} has other placeholders: {key!r}")
                continue
            entry.setdefault("localizations", {})[language] = unit(text)
        entry.pop("shouldTranslate", None)
    for key, entry in strings.items():
        languages = entry.setdefault("localizations", {})
        if "th" not in languages:
            languages["th"] = copy.deepcopy(languages.get("en") or unit(key))
    return problems


def apply(root: Path, texts: dict) -> tuple[int, list[str]]:
    count, problems = 0, []
    for top in ROOTS:
        for path in sorted((root / top).rglob("*.xcstrings")):
            if ".build" in path.parts:
                continue
            name = path.relative_to(root).as_posix()
            catalog = json.loads(path.read_text(encoding="utf-8"))
            problems += apply_catalog(catalog["strings"], texts.get(name, {}))
            count += len(texts.get(name, {}))
            path.write_text(json.dumps(catalog, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    return count, problems


if __name__ == "__main__":
    count, problems = apply(Path(sys.argv[1] if len(sys.argv) > 1 else "."), json.loads(TEXTS.read_text(encoding="utf-8")))
    print(f"put in {count} texts of Pulsar's own")
    # A text Forge has since reworded is only reported: the app then shows Forge's English one.
    for problem in problems:
        print("  " + problem)
