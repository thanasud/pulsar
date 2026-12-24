#!/usr/bin/env python3
"""Keep only English and Thai in the app that is built.

Runs before `xcodegen generate` in the release and smoke workflows, like `pulsar_rename.py`, and is never
committed back: the other languages stay in the repository so that updates from NOOP Forge merge cleanly.
"""
from __future__ import annotations

import json
import shutil
import sys
from pathlib import Path

KEEP = {"en", "th", "base"}
ROOTS = ("Strand", "StrandiOS", "StrandiOSWidgets", "NOOPWatch", "NOOPWatchComplications", "Packages")


def strip_catalog(path: Path) -> int:
    catalog = json.loads(path.read_text(encoding="utf-8"))
    removed = 0
    for entry in catalog.get("strings", {}).values():
        languages = entry.get("localizations", {})
        for tag in [t for t in languages if t.lower() not in KEEP]:
            del languages[tag]
            removed += 1
    if removed:
        path.write_text(json.dumps(catalog, ensure_ascii=False, indent=2, separators=(",", " : ")) + "\n",
                        encoding="utf-8")
    return removed


def strip(root: Path) -> tuple[int, int]:
    """Removes every other language below `root`; returns the values and the .lproj folders removed."""
    values = folders = 0
    for top in ROOTS:
        for path in sorted((root / top).rglob("*")):
            if ".build" in path.parts or not path.exists():
                continue
            if path.suffix == ".xcstrings":
                values += strip_catalog(path)
            elif path.suffix == ".lproj" and path.stem.lower() not in KEEP:
                shutil.rmtree(path)
                folders += 1
    return values, folders


if __name__ == "__main__":
    values, folders = strip(Path(sys.argv[1] if len(sys.argv) > 1 else "."))
    print(f"kept English and Thai: removed {values} values and {folders} folders")
