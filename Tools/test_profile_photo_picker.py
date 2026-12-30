"""The profile photo pickers must have a loader that is drawn whenever they are.

Settings has two pickers bound to one selection, `avatarPickerItem`: the new design's head
(`forgeProfileHead`) and the shipped design's row (`profilePhotoRow`). A pick only sets the selection; the
`onChange` that reads the bytes and stores them is what changes the photo. In 13.1.0 that `onChange` sat on
`profilePhotoRow`, which the new design does not draw, so a photo picked on the iPhone's Profile page was
never read and the NOOP mark stayed. The loader now sits on `profileCard`, the card every profile page draws,
outside any skin branch; this test holds it there.
"""

from __future__ import annotations

import re
import unittest
from pathlib import Path


REPO_ROOT = Path(__file__).resolve().parents[1]
PAGE = REPO_ROOT / "Strand/Screens/SettingsView.swift"
# The Profile card and its photo rows live in their own file since the 2026-12-17 split.
PAGE_PARTS = [PAGE, REPO_ROOT / "Strand/Screens/SettingsView+Profile.swift"]
CATALOG = REPO_ROOT / "Strand/Screens/SettingsSearchCatalog.swift"

LOADER = re.compile(r"\.onChangeCompat\(of:\s*avatarPickerItem\b")


def strip_comments(source: str) -> str:
    return "\n".join(line.split("//")[0] for line in source.splitlines())


def property_body(source: str, name: str) -> str:
    """The text between the braces of `var <name>: some View { ... }` (private or internal)."""
    match = re.search(r"(?:private )?var " + re.escape(name) + r": some View \{", source)
    if match is None:
        raise AssertionError(f"`{name}` is gone from SettingsView.swift; the test must follow it")
    start = match.end()
    depth = 1
    for index in range(start, len(source)):
        char = source[index]
        if char == "{":
            depth += 1
        elif char == "}":
            depth -= 1
            if depth == 0:
                return source[start:index]
    raise AssertionError(f"unbalanced braces after `{name}`")


def depth_at(body: str, position: int) -> int:
    """How many braces are open at `position` inside a property body (0 = the body itself)."""
    return body[:position].count("{") - body[:position].count("}")


class ProfilePhotoPickerTest(unittest.TestCase):
    def setUp(self) -> None:
        self.page = strip_comments("\n".join(part.read_text(encoding="utf-8") for part in PAGE_PARTS))

    def test_one_loader_for_the_selection(self) -> None:
        self.assertEqual(
            len(LOADER.findall(self.page)), 1,
            "exactly one onChange must read avatarPickerItem: none drops the pick, two store it twice",
        )

    def test_the_loader_sits_on_the_profile_card_outside_any_branch(self) -> None:
        card = property_body(self.page, "profileCard")
        match = LOADER.search(card)
        self.assertIsNotNone(
            match,
            "the avatarPickerItem onChange must sit on profileCard, the card every profile page draws",
        )
        self.assertEqual(
            depth_at(card, match.start()), 0,
            "the avatarPickerItem onChange must be a modifier of profileCard itself, not of a child that a "
            "skin or edit branch can leave out",
        )

    def test_the_skin_gated_photo_row_carries_no_loader(self) -> None:
        self.assertIsNone(
            LOADER.search(property_body(self.page, "profilePhotoRow")),
            "profilePhotoRow is not drawn in the new design, so a loader on it never runs there",
        )

    def test_every_picker_is_drawn_beside_the_profile_card(self) -> None:
        pickers = re.findall(r"(?:private )?var (\w+): some View \{", self.page)
        bound = [name for name in pickers
                 if "PhotosPicker(selection: $avatarPickerItem" in property_body(self.page, name)]
        self.assertEqual(sorted(bound), ["forgeProfileHead", "profilePhotoRow"],
                         "a new avatar picker must be drawn where profileCard is; extend this test for it")
        # The row lives inside the card.
        self.assertIn("profilePhotoRow", property_body(self.page, "profileCard"))
        # The head is drawn only on the Profile page, whose cards are the profile card.
        self.assertRegex(self.page, r"if initialPage == \.profile \{\s*forgeProfileHead\b[^}]*\}")
        catalog = CATALOG.read_text(encoding="utf-8")
        self.assertRegex(catalog, r"case \.profile: return \[\.profile\]")
        self.assertRegex(self.page, r"case \.profile: profileCard")


if __name__ == "__main__":
    unittest.main()
