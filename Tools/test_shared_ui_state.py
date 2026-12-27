#!/usr/bin/env python3
"""Every Android `object` that holds Compose state is created at launch (`SharedUiState.kt`).

An object made by a background thread while a screen is being composed ends the app when that screen reads its state
("Reading a state that was created after the snapshot was taken").
"""

import pathlib
import re
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
SOURCES = ROOT / "android/app/src/main/java"
LIST = SOURCES / "com/noop/ui/SharedUiState.kt"

OBJECT = re.compile(r"^(?:(?:private|internal|public|data) )*object (\w+)[^\n]*\{", re.M)
STATE = re.compile(r"\b(?:mutable(?:Int|Long|Float|Double)?State(?:Of|ListOf|MapOf)|CoreTable)\s*(?:<[^\n]*>)?\s*\(")
TOP_LEVEL = re.compile(r"^(?:\w+ )*va[lr] [^\n]*\bmutable(?:Int|Long|Float|Double)?State(?:Of|ListOf|MapOf)\b", re.M)


def holders(source: str) -> list[str]:
    """The top-level objects in one file that hold state themselves; state a composable remembers is not theirs."""
    found = []
    for match in OBJECT.finditer(source):
        end = source.find("\n}", match.end())
        lines = source[match.end():end].split("\n")
        if any(STATE.search(line) and "remember" not in line and not line.lstrip().startswith(("*", "//", "/*"))
               for line in lines):
            found.append(match.group(1))
    return found


class SharedUiStateTest(unittest.TestCase):
    def test_every_object_with_state_is_made_at_launch(self):
        listed = LIST.read_text(encoding="utf-8").split("fun prepare", 1)[1]
        names = [n for p in SOURCES.rglob("*.kt") for n in holders(p.read_text(encoding="utf-8"))]
        self.assertGreater(len(names), 20, "the search finds nothing any more")
        missing = [n for n in names if not re.search(rf"\b{n}\b", listed)]
        self.assertEqual(missing, [], "add them to SharedUiState.prepare")

    def test_no_state_lies_at_the_top_of_a_file(self):
        found = [str(p.relative_to(ROOT)) for p in SOURCES.rglob("*.kt") if TOP_LEVEL.search(p.read_text(encoding="utf-8"))]
        self.assertEqual(found, [], "put it into an object and list that in SharedUiState.prepare")

    def test_it_runs_before_the_app_starts_work_of_its_own(self):
        app = (SOURCES / "com/noop/NoopApplication.kt").read_text(encoding="utf-8")
        body = app.split("override fun onCreate()", 1)[1]
        self.assertLess(body.index("SharedUiState.prepare(this)"), body.index("Thread("))

    def test_the_shapes(self):
        self.assertEqual(holders("object A {\n    var a by mutableStateOf(1)\n}\n"), ["A"])
        self.assertEqual(holders("internal object B {\n    private val t = CoreTable(0) { 1 }\n}\n"), ["B"])
        self.assertEqual(holders("object C {\n    fun f() { val x = remember { mutableStateOf(1) } }\n}\n"), [])
        self.assertEqual(holders("class D {\n    var a by mutableStateOf(1)\n}\n"), [])


if __name__ == "__main__":
    unittest.main()
