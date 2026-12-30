"""Android's "All in" lists, the iPhone's own rows and the searches of both draw the app's pages from one table (`AppPages`).

On 2026-12-23 seven rows were missing from Android's lists and seven pages were found by neither search ("Weekly report"
among them), because each list was kept by hand. The names, words, order and colours are the table's now. What a phone
still adds is how a page opens: the iPhone's switch over the ids does not compile when one is missing, and this test
says the same for Android's `MoreDest`. Android's lists have actions too (a sheet of the tab), handed over by each tab,
which no compiler checks.

Since 13.8.0 the iPhone has no "All in" list: every page is kept on one tab (`AppPages.home`) and has a row there. This
test holds each page to its row, so a page cannot be left with the search as its only way in.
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

    def test_each_action_is_handed_over_on_android(self):
        _, listed, actions = table()
        self.assertEqual(actions - listed, set())
        android = "".join(p.read_text(encoding="utf-8") for p in FORGE.glob("*.kt") if p.name != "ForgeAllIn.kt")
        icons = (FORGE / "ForgeAllIn.kt").read_text(encoding="utf-8")
        for action in sorted(actions):
            self.assertIn(f'"{action}" to {{', android, f"Android's list would leave out {action}")
            self.assertIn(f'"{action}" to Icons', icons)

    def test_every_android_tab_draws_its_list(self):
        android = "".join(p.read_text(encoding="utf-8") for p in FORGE.glob("*.kt"))
        for tab in ("today", "training", "nutrition", "sleep", "health"):
            self.assertRegex(android, rf"ForgeAllInFooter\(\s*AllInTab\.{tab}\b")

    def test_every_iphone_page_has_a_row_on_its_tab(self):
        """Each page's row by its id in the table (`AppPages.title(.x)`, or a helper that takes the id). The search does
        not count. The pages without a row of that kind are named with what opens them instead."""
        files = {
            "today": "ForgeTodayView ForgeTodayHero ForgeActivityStatus ForgeCoachButton ForgeTheme",
            "training": "ForgeTrainingView ForgePlanView",
            "nutrition": "Food/ForgeFoodView Food/FoodEnergyWaterCard Food/Plan/DietPlanView",
            "sleep": "ForgeSleepView",
            "health": "ForgeHealthView ForgeCycleFertile ForgeHealthEveryday ForgeHeartPage ForgeTrendsView ForgeVitalsCard",
        }
        otherwise = {
            "charge": "ForgeRoute.charge", "messages": "Messages ", "coach": "struct ForgeCoachButton",
            "arrangeToday": "ForgeRoute.arrangeToday", "food": "struct ForgeFoodView",
            "vitals": "ForgeRoute.vitalBands", "live": "case .live", "heartRhythm": "case .rhythm", "cycle": "ForgeRoute.cycle",
        }
        text = read("Strand/Data/AppPages.swift")
        body = text[text.index("static func home("):]
        body = body[:body.index("static func place(")]
        kept = {tab: re.findall(r"\.(\w+)", cases)
                for cases, tab in re.findall(r"case ((?:\.\w+,?\s*)+):\s*return \.(\w+)", body)}
        self.assertEqual(set(kept), set(files), "the table was not read")
        self.assertGreater(sum(map(len, kept.values())), 35)
        for tab, pages in kept.items():
            source = "".join(p.read_text(encoding="utf-8") for name in files[tab].split()
                             if (p := ROOT / f"StrandiOS/Forge/{name}.swift").exists())
            for page in pages:
                found = otherwise[page] in source if page in otherwise else re.search(rf"\.{page}[,)]", source)
                self.assertTrue(found, f"{page} has no row on the {tab} tab")

    def test_an_android_overlay_page_can_open_another_tab(self):
        """The host draws overlay pages outside the place that opened them, so the tab switch has to be handed over."""
        source = "".join(p.read_text(encoding="utf-8") for p in (ROOT / "android/app/src/main/java/com/noop/ui").rglob("*.kt")
                         if "fun ForgeOverlayPage(" in p.read_text(encoding="utf-8"))
        body = source[source.index("fun ForgeOverlayPage("):][:1200]
        self.assertIn("LocalForgeTabSelect provides", body)


if __name__ == "__main__":
    unittest.main()
