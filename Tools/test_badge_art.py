"""Checks that StrandiOS/Resources/Badges.xcassets matches GoalMotivation and holds safe SVGs."""

import pathlib
import re
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
CATALOG = ROOT / "StrandiOS" / "Resources" / "Badges.xcassets"
MOTIVATION = ROOT / "Packages" / "StrandAnalytics" / "Sources" / "StrandAnalytics" / "GoalMotivation.swift"
FACTS = ROOT / "Packages" / "StrandAnalytics" / "Sources" / "StrandAnalytics" / "GoalBadgeFacts.swift"

FORBIDDEN_TAGS = ("<text", "<filter", "<image", "<foreignObject")


def parse_special_days() -> list[int]:
    text = FACTS.read_text(encoding="utf-8")
    match = re.search(r"public enum SpecialDay\b[^{]*\{(.*?)\n\s*\}", text, re.S)
    assert match, "SpecialDay enum not found"
    values: list[int] = []
    current = 0
    for line in match.group(1).splitlines():
        case = re.match(r"\s*case\s+\w+(?:\s*=\s*(\d+))?\s*$", line)
        if not case:
            continue
        current = int(case.group(1)) if case.group(1) else current + 1
        values.append(current)
    return values


def parse_thresholds() -> dict[str, list[int]]:
    text = MOTIVATION.read_text(encoding="utf-8")
    match = re.search(r"public static let thresholds:\s*\[BadgeFamily:\s*\[Int\]\]\s*=\s*\[(.*?)\n\s*\]", text, re.S)
    assert match, "thresholds dictionary not found"
    result: dict[str, list[int]] = {}
    for line in match.group(1).splitlines():
        entry = re.match(r"\s*\.(\w+):\s*\[([^\]]+)\]", line)
        if not entry:
            continue
        family, raw_values = entry.group(1), entry.group(2)
        if family == "specialDays":
            continue
        result[family] = [int(v.replace("_", "").strip()) for v in raw_values.split(",") if v.strip()]
    return result


class BadgeArtTests(unittest.TestCase):
    def setUp(self) -> None:
        self.assertTrue(CATALOG.is_dir(), f"Missing asset catalog: {CATALOG}")
        self.imagesets = {
            p.stem: p for p in CATALOG.iterdir() if p.is_dir() and p.suffix == ".imageset"
        }

    def test_expected_badges_and_no_leftovers(self) -> None:
        thresholds = parse_thresholds()
        specials = parse_special_days()
        expected: set[str] = set()
        for family, levels in thresholds.items():
            for level in levels:
                expected.add(f"badge-{family}-{level}")
            expected.add(f"badge-{family}-ahead")
        for raw in specials:
            expected.add(f"badge-specialDays-{raw}")
            expected.add(f"badge-specialDays-{raw}-ahead")

        non_food = {name for name in self.imagesets if not name.startswith("badge-food-")}
        self.assertEqual(sorted(expected - non_food), [], "Missing badge imagesets")
        self.assertEqual(sorted(non_food - expected), [], "Unexpected leftover badge imagesets")

    def test_food_badges_have_both_states(self) -> None:
        food = {name for name in self.imagesets if name.startswith("badge-food-")}
        earned = {name for name in food if not name.endswith("-ahead")}
        ahead = {name.removesuffix("-ahead") for name in food if name.endswith("-ahead")}
        self.assertEqual(sorted(earned - ahead), [], "Food badges missing -ahead imageset")
        self.assertEqual(sorted(ahead - earned), [], "Food -ahead imagesets missing earned imageset")

    def test_svgs_have_no_forbidden_tags(self) -> None:
        bad: list[str] = []
        for name, imageset in sorted(self.imagesets.items()):
            svg = imageset / f"{name}.svg"
            self.assertTrue(svg.is_file(), f"Missing SVG file: {svg}")
            content = svg.read_text(encoding="utf-8")
            for tag in FORBIDDEN_TAGS:
                if re.search(rf"{re.escape(tag)}\b", content):
                    bad.append(f"{name}.svg contains {tag}")
        self.assertEqual(bad, [])


if __name__ == "__main__":
    unittest.main()
