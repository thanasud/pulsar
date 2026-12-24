#!/usr/bin/env python3
"""Rename user-facing NOOP / NOOP Forge strings to Pulsar in Apple String Catalogs.

Intended to run during release CI before `xcodegen generate`, never committed back to the repo.
Modifies localization VALUES only (never keys), preserves variations/substitutions, clears
`shouldTranslate: false` on modified entries, and skips attributions, verbs, and historical notes.
"""
from __future__ import annotations

import argparse
import json
import re
from dataclasses import dataclass
from pathlib import Path

TARGET_DIRS = (
    "Strand/Resources",
    "StrandiOS/Resources",
    "StrandiOSWidgets",
    "Packages/StrandDesign",
)

SKIP_SUBSTRINGS = (
    "ryanbr",
    "dx23876",
    "adopted",
    "builds on noop",
    "required notice",
    "fork",
    "noop forge release on github",
    "new name noop forge",
    "noop forge, with honest calories",
)

_RE_NOOP_FORGE = re.compile(r"NOOP Forge")
_RE_NOOP_WORD = re.compile(r"\bNOOP\b")
_RE_FORGE_WORD = re.compile(r"\bForge\b")


@dataclass
class Counts:
    files_scanned: int = 0
    files_modified: int = 0
    entries_scanned: int = 0
    entries_skipped: int = 0
    values_changed: int = 0
    en_added: int = 0
    should_translate_cleared: int = 0


def rename_text(text: str) -> str:
    """Replace NOOP Forge, then whole-word NOOP and Forge, with Pulsar."""
    out = _RE_NOOP_FORGE.sub("Pulsar", text)
    out = _RE_NOOP_WORD.sub("Pulsar", out)
    out = _RE_FORGE_WORD.sub("Pulsar", out)
    return out


def should_skip(key: str, entry: dict) -> bool:
    """True when an entry gives credit, names the upstream project, or uses Forge as a verb."""
    english = entry.get("localizations", {}).get("en", {}) if isinstance(entry, dict) else {}
    haystack = (key + "\n" + json.dumps(english, ensure_ascii=False)).lower()
    return any(marker in haystack for marker in SKIP_SUBSTRINGS)


def _rename_loc_node(node: dict) -> int:
    """Recursively rename stringUnit values inside a localization, variations, or substitutions node."""
    changed = 0
    su = node.get("stringUnit")
    if isinstance(su, dict):
        val = su.get("value")
        if isinstance(val, str):
            new_val = rename_text(val)
            if new_val != val:
                su["value"] = new_val
                changed += 1

    variations = node.get("variations")
    if isinstance(variations, dict):
        for category_map in variations.values():
            if isinstance(category_map, dict):
                for variant_node in category_map.values():
                    if isinstance(variant_node, dict):
                        changed += _rename_loc_node(variant_node)

    substitutions = node.get("substitutions")
    if isinstance(substitutions, dict):
        for sub_node in substitutions.values():
            if isinstance(sub_node, dict):
                changed += _rename_loc_node(sub_node)

    return changed


def process_entry(key: str, entry: dict, counts: Counts) -> bool:
    """Update a single string catalog entry in place. Returns True if modified."""
    counts.entries_scanned += 1
    if not isinstance(entry, dict) or should_skip(key, entry):
        counts.entries_skipped += 1
        return False

    modified = False
    locs = entry.get("localizations")
    if not isinstance(locs, dict):
        locs = None

    # Create an English value from the key only when "en" is completely absent and renaming changes it.
    # Never overwrite an existing "en" node that holds variations/substitutions.
    renamed_key = rename_text(key)
    if (locs is None or "en" not in locs) and renamed_key != key:
        if locs is None:
            locs = {}
            entry["localizations"] = locs
        locs["en"] = {"stringUnit": {"state": "translated", "value": renamed_key}}
        counts.en_added += 1
        counts.values_changed += 1
        modified = True

    if locs is not None:
        for loc_node in locs.values():
            if isinstance(loc_node, dict):
                n = _rename_loc_node(loc_node)
                if n:
                    counts.values_changed += n
                    modified = True

    if modified and entry.get("shouldTranslate") is False:
        entry.pop("shouldTranslate", None)
        counts.should_translate_cleared += 1

    return modified


def catalog_paths(root: Path) -> list[Path]:
    """Return sorted *.xcstrings files under the iOS app, widgets, and StrandDesign."""
    found: list[Path] = []
    for rel in TARGET_DIRS:
        base = root / rel
        if base.is_dir():
            found.extend(sorted(base.rglob("*.xcstrings")))
    return sorted(set(found))


def rename_repo(root: Path) -> Counts:
    """Process all target catalogs under `root` and write modified files back."""
    counts = Counts()
    for path in catalog_paths(root):
        counts.files_scanned += 1
        data = json.loads(path.read_text(encoding="utf-8"))
        strings = data.get("strings")
        if not isinstance(strings, dict):
            continue
        file_modified = False
        for key, entry in strings.items():
            if process_entry(key, entry, counts):
                file_modified = True
        if file_modified:
            counts.files_modified += 1
            path.write_text(
                json.dumps(data, ensure_ascii=False, indent=2) + "\n",
                encoding="utf-8",
            )
    return counts


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", nargs="?", default=".", help="Repository root path")
    args = parser.parse_args()
    counts = rename_repo(Path(args.root).resolve())
    print(
        f"pulsar_rename: files_scanned={counts.files_scanned} "
        f"files_modified={counts.files_modified} "
        f"entries_scanned={counts.entries_scanned} "
        f"entries_skipped={counts.entries_skipped} "
        f"values_changed={counts.values_changed} "
        f"en_added={counts.en_added} "
        f"should_translate_cleared={counts.should_translate_cleared}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
