"""docs/fork/pages.json against the start-route tables of both apps.

Every launch item the tables resolve (iOS --demo-tab / --demo-route / --demo-screen in RootTabView.swift and
StrandiOSApp.swift, Android demo_tab / demo_route in ForgeDemoStart.kt) belongs to exactly one page, a declared
prefix family or the not_pages list; every item the registry names opens something. A route added without a
registry entry fails here, and so does an entry whose route was renamed, instead of a capture that photographs
the wrong page. The generalised successor of the name checks in test_parity_shots.py.
"""
import json
import unittest

from screens import registry, routes


class RouteParserFloorTests(unittest.TestCase):
    """A table that changed shape parses to few items rather than failing; these floors make that loud."""

    def test_ios_tables_parse(self):
        items = routes.ios_items()
        self.assertGreaterEqual(sum(k.startswith("tab:") for k in items), 7)
        self.assertGreaterEqual(sum(k.startswith("route:") for k in items), 200)
        self.assertGreaterEqual(sum(k.startswith("screen:") for k in items), 40)
        self.assertEqual(items["route:settings"], "ForgeSettingsView")
        self.assertEqual(items["route:settings-hub"], "ForgeSettingsView")
        self.assertEqual(items["route:goals"], "TabRoute.goals")
        self.assertEqual(items["route:page-languageunits"], "SettingsPage.languageUnits")

    def test_android_tables_parse(self):
        items = routes.android_items()
        self.assertGreaterEqual(sum(k.startswith("tab:") for k in items), 7)
        self.assertGreaterEqual(sum(k.startswith("route:") for k in items), 80)
        self.assertEqual(items["route:settings"], "ForgeSettings")
        self.assertEqual(items["route:you"], "Target.You")
        self.assertEqual(items["route:page-languageunits"], "ForgeSettingsPage.LanguageUnits")

    def test_android_known_routes_lists_every_resolved_route(self):
        # knownRoutes() is the app's own self-check; a name added to resolveRoute but not there is invisible to it.
        resolved = {k.split(":", 1)[1] for k in routes.android_routes() if not k.startswith("route:page-")}
        self.assertEqual(sorted(resolved - routes.android_known_routes()), [])

    def test_android_route_names_exist_on_ios(self):
        # Android takes iOS's names; a name iOS does not know at all was renamed on one side only.
        swift = routes.ROOT_TAB_VIEW.read_text(encoding="utf-8")
        literals = set(__import__("re").findall(r'"([a-z][a-z0-9-]*)"', swift))
        names = {k.split(":", 1)[1] for k in routes.android_items() if not k.startswith("route:page-")}
        self.assertEqual(sorted(n for n in names if n not in literals), [])


class RegistryTests(unittest.TestCase):
    def setUp(self):
        self.reg = registry.load()

    def test_registry_is_sound(self):
        self.assertEqual(registry.validate(self.reg), [])

    def test_every_ios_item_is_registered(self):
        self.assertEqual(registry.unregistered(self.reg, "ios", routes.ios_items()), [],
                         "iOS start routes without a page in docs/fork/pages.json (python3 -m screens.registry --suggest)")

    def test_every_android_item_is_registered(self):
        self.assertEqual(registry.unregistered(self.reg, "android", routes.android_items()), [],
                         "Android start routes without a page in docs/fork/pages.json (python3 -m screens.registry --suggest)")

    def test_core_tier_stays_a_size_ci_can_run(self):
        # The emulator job runs the core tier in every language on each push (owner decision E3); about 40
        # pages is what the plan budgets.
        core = [p for p in self.reg["pages"] if p["tier"] == "core"]
        self.assertGreaterEqual(len(core), 25)
        self.assertLessEqual(len(core), 60)
        self.assertGreaterEqual(sum(p["android"]["status"] == "opens" for p in core), 25)

    def test_tabs_are_registered_by_their_tab_id(self):
        ids = registry.by_id(self.reg)
        for tab in ("today", "health", "training", "sleep", "nutrition"):
            page = ids[f"tab:{tab}"]
            self.assertEqual(page["ios"]["launch"], f"tab:{tab}")
            self.assertEqual(page["android"]["launch"], f"tab:{tab}")

    def test_launch_arguments(self):
        page = registry.by_id(self.reg)["forgecycle"]
        self.assertEqual(registry.ios_launch_args(page, self.reg),
                         ["--demo-data", "--demo-cycle", "--demo-route", "forgecycle"])
        self.assertEqual(registry.android_extras(page), ["--es", "demo_route", "forgecycle"])
        today = registry.by_id(self.reg)["tab:today"]
        self.assertEqual(registry.android_extras(today), ["--es", "demo_tab", "today"])

    def test_the_settings_name_is_one_page(self):
        # Until 13.8.0 "settings" opened the You page on iOS; since then it is Settings on both.
        ids = registry.by_id(self.reg)
        for platform in ("ios", "android"):
            self.assertIn("route:settings", registry.items_of(ids["settings-hub"], platform))

    def test_dedupe_by_destination_keeps_the_first(self):
        pages = [{"id": "a", "android": {"launch": "route:x"}}, {"id": "b", "android": {"launch": "route:y"}},
                 {"id": "c", "android": {"launch": "route:z"}}]
        keep, same = registry.dedupe_by_destination(pages, "android", {"route:x": "D1", "route:y": "D1", "route:z": "D2"})
        self.assertEqual([p["id"] for p in keep], ["a", "c"])
        self.assertEqual(same, {"b": "a"})

    def test_select_rejects_unknown_ids(self):
        with self.assertRaises(KeyError):
            registry.select(self.reg, "android", ids=["no-such-page"])


class ValidateCatchesDriftTests(unittest.TestCase):
    """validate() itself, on a small synthetic registry, so a loosened check cannot pass silently."""

    def reg(self, **page):
        base = {"id": "goals", "title": "Goals", "group": None, "tier": "core", "scrolls": True,
                "ios": {"status": "opens", "launch": "route:goals"},
                "android": {"status": "opens", "launch": "route:goals"}}
        base.update(page)
        return {"pages": [base], "families": [], "not_pages": {}}

    def check(self, reg, ios=None, android=None):
        return registry.validate(reg, ios if ios is not None else {"route:goals": "G"},
                                 android if android is not None else {"route:goals": "G"}, groups={"goals"})

    def test_clean(self):
        self.assertEqual(self.check(self.reg()), [])

    def test_route_without_entry(self):
        problems = self.check(self.reg(), ios={"route:goals": "G", "route:new": "N"})
        self.assertTrue(any("'route:new'" in p and "no registry entry" in p for p in problems), problems)

    def test_entry_without_route(self):
        problems = self.check(self.reg(), android={})
        self.assertTrue(any("opens nothing" in p for p in problems), problems)

    def test_missing_needs_reason_and_no_launch(self):
        problems = self.check(self.reg(android={"status": "missing"}), android={})
        self.assertTrue(any("without a reason" in p for p in problems), problems)
        problems = self.check(self.reg(android={"status": "missing", "reason": "x", "launch": "route:goals"}))
        self.assertTrue(any("names a launch item" in p for p in problems), problems)

    def test_unknown_group_and_screen_on_android(self):
        problems = self.check(self.reg(group="nope"))
        self.assertTrue(any("screen-map.json" in p for p in problems), problems)
        problems = self.check(self.reg(android={"status": "opens", "launch": "screen:goals"}),
                              android={"screen:goals": "X", "route:goals": "G"})
        self.assertTrue(any("no --demo-screen" in p for p in problems), problems)

    def test_family_members_need_no_entry(self):
        reg = self.reg()
        reg["families"] = [{"platform": "ios", "prefix": "route:metric-", "note": "n"}]
        self.assertEqual(self.check(reg, ios={"route:goals": "G", "route:metric-hrv": "M"}), [])

    def test_item_claimed_twice(self):
        reg = self.reg()
        reg["pages"].append(dict(reg["pages"][0], id="goals2"))
        problems = self.check(reg)
        self.assertTrue(any("already claimed" in p for p in problems), problems)


class RegistryFileTests(unittest.TestCase):
    def test_json_loads_and_lists_pages_in_one_block_each(self):
        text = registry.REGISTRY.read_text(encoding="utf-8")
        data = json.loads(text)
        self.assertGreater(len(data["pages"]), 100)
        self.assertIn("_about", data)


if __name__ == "__main__":
    unittest.main()
