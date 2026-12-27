#!/usr/bin/env python3
"""The guard against cards that start empty and never load (`empty_card_lint.py`)."""

import pathlib
import sys
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))

import empty_card_lint as lint  # noqa: E402


def found(source: str) -> list[str]:
    return [name for _, _, name in lint.scan({"Card.swift": source})]


def card(body: str, extra: str = "") -> str:
    return "struct Card: View {\n    @State private var words: String?\n    var body: some View {\n%s\n    }\n%s\n}\n" % (body, extra)


class EmptyCardLintTest(unittest.TestCase):
    def test_no_card_in_the_app_loads_from_a_view_that_can_be_empty(self):
        self.assertEqual(lint.scan(lint.tree()), [], "see the head of Tools/empty_card_lint.py for the way out")

    def test_the_guard_reads_every_place_with_swiftui(self):
        paths = list(lint.tree())
        for root in ("Strand/", "StrandiOS/", "StrandiOSShared/", "StrandiOSWidgets/", "NOOPWatch/",
                     "NOOPWatchComplications/", "Packages/StrandDesign/"):
            self.assertTrue(any(p.startswith(root) for p in paths), f"nothing read under {root}")

    def test_the_shape_that_was_dead(self):
        self.assertEqual(found(card("Group { if let words { Text(words) } }\n    .task { words = await load() }")), ["task"])

    def test_every_modifier_that_needs_a_view(self):
        for use in ("task(id: day) { }", "onAppear { }", "onChange(of: day) { _, _ in }", "sheet(isPresented: $on) { }",
                    "padding(8)\n    .animation(.snappy, value: words)\n    .task { }"):
            with self.subTest(use=use):
                self.assertEqual(len(found(card("Group {\n if let words { Text(words) }\n}\n." + use))), 1)

    def test_the_other_ways_to_come_out_empty(self):
        for name, content in {
            "several ifs": "if a { Text(x) }\n if b { Text(y) }",
            "else if without else": "if a { Text(x) } else if b { Text(y) }",
            "an empty case": "switch state {\n case .hidden: EmptyView()\n case .shown(let s): Text(s)\n }",
            "a loop": "ForEach(rows) { Text($0) }",
            "one empty branch": "if a { Text(x) } else { EmptyView() }",
            "inside #if": "#if os(iOS)\n if a { Text(x) }\n #endif",
            "after a let": "let n = rows.count\n if n > 0 { Text(x) }",
        }.items():
            with self.subTest(name):
                self.assertEqual(found(card("Group {\n%s\n}\n.task { }" % content)), ["task"])

    def test_an_empty_property_and_an_empty_view_of_another_file(self):
        part = "    @ViewBuilder private var part: some View {\n        if a { Text(x) }\n    }"
        self.assertEqual(found(card("part\n    .task { }", part)), ["task"])
        page = "struct Page: View { var body: some View { VStack { Text(t); Card().task { } } } }"
        files = {"A.swift": card("if a { Text(x) }"), "B.swift": page}
        self.assertEqual([(p, n) for p, _, n in lint.scan(files)], [("B.swift", "task")])

    def test_the_apps_own_modifier_around_one_of_them(self):
        own = "extension View { func onNews(_ f: @escaping () -> Void) -> some View { self.onChange(of: 1) { _ in f() } } }\n"
        self.assertEqual(found(own + card("Group { if a { Text(x) } }.onNews { }")), ["onNews"])

    def test_what_is_fine(self):
        for name, body in {
            "the modifier made for it": "Group { if let words { Text(words) } }\n    .taskEvenWhileEmpty(id: 1) { }",
            "something in the else": "Group { if a { Text(x) } else { Text(y) } }\n    .task { }",
            "something beside it": "Group {\n Text(t)\n if a { Text(x) }\n}\n.task { }",
            "a stack": "VStack { if a { Text(x) } }\n    .task { }",
            "inside the if": "Group { if a { Text(x).task { } } }",
            "a full switch": "Group { switch s {\n case .a: Text(x)\n case .b: Text(y)\n } }\n.task { }",
            "a subscription": "Group { if a { Text(x) } }\n    .onReceive(news) { _ in }",
            "a comment": "// Group { if a { Text(x) } }.task { }\n Text(t)",
            "a string": "Text(\"Group { if a { } }.task { }\")",
            "a reason given": "Group { if a { Text(x) } }\n    // empty-card: opened from the card\n    .sheet(item: $x) { _ in }",
        }.items():
            with self.subTest(name):
                self.assertEqual(found(card(body)), [])


if __name__ == "__main__":
    unittest.main()
