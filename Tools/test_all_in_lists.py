"""Both phones draw the tabs' "All in" lists and search the app's pages from one table (`AppPages`, Strand/Data).

On 2026-12-23 seven rows were missing from Android's lists and seven pages were found by neither search ("Weekly report"
among them), because each list was kept by hand. The names, words, order and colours are the table's now. What a phone
still adds is how a page opens: the iPhone's switch over the ids does not compile when one is missing, and this test
says the same for Android's `MoreDest`. The actions of the lists (a sheet of the tab) are handed over by each tab, which
no compiler checks on either phone.
"""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FORGE = ROOT / "android/app/src/main/java/com/noop/ui/forge"


def read(path) -> str:
    return (ROOT / path).read_text(encoding="utf-8")


def table() -> tuple[set[str], set[str], set[str]]:
    """The table's ids, those that stand in a tab's list, and the actions among them."""
    text = read("Strand/Data/AppPages.swift")
    ids = {i.strip() for line in re.findall(r"^        case ([\w, ]+)$", text[:text.index("var isAction")], re.M) for i in line.split(",")}
    actions = set(re.findall(r"\.(\w+)", re.search(r"var isAction: Bool \{ \[([^\]]+)\]", text)[1]))
    return ids, set(re.findall(r"Row\(id: \.(\w+)", text)), actions


class AllInLists(unittest.TestCase):
    def test_android_opens_every_page_of_the_lists(self):
        ids, listed, actions = table()
        self.assertGreater(len(listed), 35, "the table was not read")
        pages = re.findall(r'page = "(\w+)"', (FORGE / "ForgeMoreIndex.kt").read_text(encoding="utf-8"))
        self.assertEqual(len(pages), len(set(pages)), "two destinations stand for one page")
        self.assertEqual(set(pages) - ids, set(), "a page id the table does not have")
        self.assertEqual(listed - actions - set(pages), set(), "a row Android's lists would leave out")

    def test_each_action_is_handed_over_on_both_phones(self):
        _, listed, actions = table()
        self.assertEqual(actions - listed, set())
        ios = "".join(p.read_text(encoding="utf-8") for p in (ROOT / "StrandiOS/Forge").rglob("*.swift"))
        android = "".join(p.read_text(encoding="utf-8") for p in FORGE.glob("*.kt") if p.name != "ForgeAllIn.kt")
        icons = (FORGE / "ForgeAllIn.kt").read_text(encoding="utf-8")
        for action in sorted(actions):
            self.assertRegex(ios, rf"\.{action}: ", f"the iPhone's list would leave out {action}")
            self.assertIn(f'"{action}" to {{', android, f"Android's list would leave out {action}")
            self.assertIn(f'"{action}" to Icons', icons)

    def test_every_tab_draws_its_list(self):
        ios = "".join(p.read_text(encoding="utf-8") for p in (ROOT / "StrandiOS/Forge").rglob("*.swift"))
        android = "".join(p.read_text(encoding="utf-8") for p in FORGE.glob("*.kt"))
        for tab in ("today", "training", "nutrition", "sleep", "health"):
            if tab != "today":
                self.assertIn(f"ForgeAllIn.groups(.{tab}", ios)
            self.assertRegex(android, rf"ForgeAllInFooter\(\s*AllInTab\.{tab}\b")

    def test_the_iphones_today_still_opens_every_page_of_its_list(self):
        """Since 13.5.0 the iPhone's Today has a short list of its own at its foot, so each row of the table is opened there,
        by the score, or by the bell."""
        rows = re.search(r"case \.today:\s+return \[Group\((.*?)\]\)\]", read("Strand/Data/AppPages.swift"), re.S)[1]
        hero = read("StrandiOS/Forge/ForgeTodayHero.swift")
        links = hero[hero.index("struct ForgeTodayLinks"):]
        today = read("StrandiOS/Forge/ForgeTodayView.swift") + hero
        opened = {"charge": "ForgeRoute.charge" in today, "momentum": "MoreDestination.momentum" in links,
                  "messages": "ForgeBellButton()" in today,
                  "arrangeToday": "ForgeRoute.arrangeToday" in links}
        self.assertEqual(set(re.findall(r"Row\(id: \.(\w+)", rows)), set(opened))
        self.assertEqual([page for page, there in opened.items() if not there], [])

    def test_an_android_overlay_page_can_open_another_tab(self):
        """The host draws overlay pages outside the place that opened them, so the tab switch has to be handed over."""
        source = "".join(p.read_text(encoding="utf-8") for p in (ROOT / "android/app/src/main/java/com/noop/ui").rglob("*.kt")
                         if "fun ForgeOverlayPage(" in p.read_text(encoding="utf-8"))
        body = source[source.index("fun ForgeOverlayPage("):][:1200]
        self.assertIn("LocalForgeTabSelect provides", body)


if __name__ == "__main__":
    unittest.main()
