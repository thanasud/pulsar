#!/usr/bin/env python3
"""Catch SwiftUI cards that start empty and therefore never load.

`Group { if let words { Text(words) } }.task { words = await load() }` reads as a card that loads its own
words. It never does: `Group` hands its modifiers to its children, an empty Group has none, so nothing
appears, the task never starts, the state stays nil and the card never shows. Measured 2026-12-22 on
macOS 27, iOS 17.5 and iOS 27, in VStack, LazyVStack, HStack, ZStack, List and Section alike. It compiles,
it logs nothing and no test sees it: ten cards were written this way.

The same goes for every view that can come out empty (a `@ViewBuilder` property or a custom view of `if`s
without `else`, a `switch` with an `EmptyView()` case, a `ForEach` over nothing) and for every modifier that
needs a view to hang on (`.task`, `.onAppear`, `.onChange`, `.sheet`, ...). `.onReceive` subscribes even then,
so it is not listed.

Put this in its place, which adds nothing to the page while the card is empty:

    Group { if let words { Text(words) } }
        .taskEvenWhileEmpty(id: key) { words = await load() }     // StrandDesign/TaskEvenWhileEmpty.swift

A stack around the card also works, but costs one extra gap in the page's spacing. A load that repeats for ever goes on
a view that always stands (`ForgeStrapClockTicker`). Where the plain modifier is right, say why in the line or the one
above: `// empty-card: <reason>`.

Known limit: a view is judged from its source text. A generic container, a view in a package or one built in
another type's property counts as not empty.

Usage:  python3 Tools/empty_card_lint.py
Exit 0 when nothing is found, 1 otherwise (with file:line for each).
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

GLOBS = ("Strand/**/*.swift", "StrandiOS/**/*.swift", "StrandiOSShared/**/*.swift", "StrandiOSWidgets/**/*.swift",
         "NOOPWatch/**/*.swift", "NOOPWatchComplications/**/*.swift", "Packages/StrandDesign/Sources/**/*.swift")

#: Modifiers that do their work only while a view is on screen.
NEEDS_A_VIEW = {"task", "onAppear", "onDisappear", "onChange", "sheet", "fullScreenCover", "popover", "alert",
                "confirmationDialog", "fileImporter", "fileExporter", "navigationDestination"}

#: The app's own modifiers that only animate what is drawn, so nothing is lost while nothing is.
DRAWS_ONLY = {"staggeredAppear", "coachBreathHalo", "dashboardAnimationVisibility", "revealWhenVisible"}

#: The word in a line that says why it is fine: `// empty-card: <reason>` on the line itself or the one above.
REASON = "empty-card:"

OPEN = "{(["
IDENT = re.compile(r"[A-Za-z_]\w*")
TYPE = re.compile(r"\b(?:struct|class|enum|extension|actor|protocol)\s+([A-Za-z_][\w.]*)[^{}]*\{")
VIEW_PROPERTY = re.compile(r"\bvar\s+(\w+)\s*:\s*some\s+View\s*\{")
VIEW_FUNCTION = re.compile(r"\bfunc\s+(\w+)\s*(?:<[^>]*>)?\s*(\()")


def mask(src: str) -> str:
    """The source with comments and string contents blanked, same length and same lines."""
    out = list(src)
    i, n = 0, len(src)

    def blank(a: int, b: int) -> None:
        for k in range(a, min(b, n)):
            if out[k] != "\n":
                out[k] = " "

    def string_end(i: int) -> int:
        """Index after the string literal opening at `i` (which may be a `#`)."""
        hashes = 0
        while src[i + hashes] == "#":
            hashes += 1
        q = i + hashes
        quote = '"""' if src.startswith('"""', q) else '"'
        closing, escape = quote + "#" * hashes, "\\" + "#" * hashes
        j = q + len(quote)
        while j < n:
            if src.startswith(escape + "(", j):
                j += len(escape) + 1
                depth = 1
                while j < n and depth:
                    if src[j] == '"':
                        j = string_end(j)
                        continue
                    depth += {"(": 1, ")": -1}.get(src[j], 0)
                    j += 1
            elif src.startswith(escape, j):
                j += len(escape) + 1
            elif src.startswith(closing, j):
                return j + len(closing)
            elif quote == '"' and src[j] == "\n":
                return j
            else:
                j += 1
        return n

    opener = re.compile(r'//|/\*|#*"')
    while i < n:
        here = opener.search(src, i)
        if not here:
            break
        i = here.start()
        if src.startswith("//", i):
            j = src.find("\n", i)
            j = n if j < 0 else j
            blank(i, j)
        elif src.startswith("/*", i):
            depth, j = 1, i + 2
            while j < n and depth:
                if src.startswith("/*", j):
                    depth, j = depth + 1, j + 2
                elif src.startswith("*/", j):
                    depth, j = depth - 1, j + 2
                else:
                    j += 1
            blank(i, j)
        else:
            j = string_end(i)
            blank(i + 1, j - 1)
            out[i] = out[max(i, j - 1)] = '"'
        i = max(j, i + 1)
    text = "".join(out)
    # `#if` branches read as one block after the other.
    return re.sub(r"(?m)^[ \t]*#(?:if|elseif|else|endif)\b.*$", lambda m: " " * len(m.group()), text)


class Source:
    def __init__(self, path: str, src: str):
        self.path, self.raw, self.text = path, src, mask(src)
        self.lines = src.splitlines()
        self.match: dict[int, int] = {}
        stack: list[int] = []
        for m in re.finditer(r"[(){}\[\]]", self.text):
            i, c = m.start(), m.group()
            if c in OPEN:
                stack.append(i)
            elif stack:
                self.match[stack.pop()] = i
        self.types = [(m.end() - 1, self.match.get(m.end() - 1, len(src)), m.group(1).split(".")[-1])
                      for m in TYPE.finditer(self.text)]

    def owner(self, at: int) -> str | None:
        inside = [t for t in self.types if t[0] < at < t[1]]
        return max(inside)[2] if inside else None

    def space(self, i: int, end: int) -> int:
        while i < end and (self.text[i].isspace() or self.text[i] == ";"):
            i += 1
        return i

    def next_brace(self, i: int, end: int) -> int:
        while i < end and self.text[i] != "{":
            i = self.match.get(i, i) + 1 if self.text[i] in "([" else i + 1
        return i

    def expression_end(self, i: int, end: int) -> int:
        """The end of the statement at `i`: a line end at depth zero that the next line does not continue."""
        t = self.text
        while i < end:
            c = t[i]
            if c in OPEN:
                i = self.match.get(i, end) + 1
            elif c == ";":
                return i
            elif c == "\n":
                j = self.space(i, end)
                before = t[:i].rstrip()[-2:]
                if j >= end:
                    return j
                goes_on = (t[j] in ".?:&|{=" or before[-1:] in ("=", ",", "?", ":") or before in ("&&", "||", "??")
                           or re.match(r"else\b", t[j:j + 5]))
                if not goes_on:
                    return i
                i = j
            else:
                i += 1
        return end

    def statements(self, start: int, end: int):
        """('if'|'switch'|'let'|'expr', from, to, inner blocks, exhaustive) for each statement of a block."""
        i = self.space(start, end)
        while i < end:
            word = IDENT.match(self.text, i)
            w = word.group() if word else ""
            if w == "return":
                i = self.space(word.end(), end)
                continue
            if w == "if":
                blocks, j, closed = [], i, False
                while True:
                    b = self.next_brace(j, end)
                    if b >= end:
                        break
                    blocks.append((b + 1, self.match.get(b, end)))
                    j = self.match.get(b, end) + 1
                    k = self.space(j, end)
                    if not re.match(r"else\b", self.text[k:k + 5]):
                        break
                    j = k + 4
                    if not re.match(r"\s*if\b", self.text[j:j + 40]):
                        b = self.next_brace(j, end)
                        blocks.append((b + 1, self.match.get(b, end)))
                        j, closed = self.match.get(b, end) + 1, True
                        break
                yield "if", i, j, blocks, closed
                i = self.space(max(j, i + 1), end)
                continue
            if w == "switch":
                b = self.next_brace(i, end)
                close = self.match.get(b, end)
                yield "switch", i, close + 1, self.cases(b + 1, close), True
                i = self.space(close + 1, end)
                continue
            j = max(self.expression_end(i, end), i + 1)
            kind = "let" if w in {"let", "var", "guard", "func", "struct", "enum", "case", "private", "static",
                                  "fileprivate", "typealias", "defer", "for", "while", "do", "import"} \
                or self.text[i] == "@" else "expr"
            yield kind, i, j, [], False
            i = self.space(j, end)

    def cases(self, start: int, end: int):
        marks, i = [], start
        while i < end:
            if self.text[i] in OPEN:
                i = self.match.get(i, end) + 1
                continue
            m = re.compile(r"\b(case|default)\b").match(self.text, i)
            if m and not self.text[i - 1] in "._" and not self.text[i - 1].isalnum():
                j = i
                while j < end and self.text[j] != ":":
                    j = self.match.get(j, j) + 1 if self.text[j] in OPEN else j + 1
                marks.append((i, j + 1))
                i = j + 1
            else:
                i += 1
        return [(b, marks[k + 1][0] if k + 1 < len(marks) else end) for k, (_, b) in enumerate(marks)]

    def chain(self, i: int, end: int):
        """(name, closures, modifiers) of `Name(args) { } .a() .b { }`; modifiers as (name, position)."""
        t = self.text
        m = re.compile(r"(?:self\s*\.\s*)?([A-Za-z_]\w*)").match(t, i)
        if not m:
            return None
        name, i = m.group(1), m.end()
        closures: list[tuple[int, int]] = []
        modifiers: list[tuple[str, int]] = []
        while True:
            j = self.space(i, end)
            if j >= end:
                break
            c = t[j]
            label = re.compile(r"\w+\s*:\s*\{").match(t, j)
            if c in "([" and j == i:
                i = self.match.get(j, end) + 1
            elif c == "{" or label:
                b = label.end() - 1 if label else j
                if not modifiers:
                    closures.append((b + 1, self.match.get(b, end)))
                i = self.match.get(b, end) + 1
            elif c == "<" and j == i:
                i = t.find(">", j) + 1
            elif c == ".":
                m = re.compile(r"\.\s*(\w+)").match(t, j)
                if not m:
                    return None
                modifiers.append((m.group(1), j))
                i = m.end()
            else:
                return None     # an operator: a ternary, a comparison, not a plain view
        return name, closures, modifiers


class Emptiness:
    """Which views can come out empty, over all sources at once."""

    def __init__(self, sources: list[Source]):
        self.sources = sources
        self.parsed: dict = {}
        self.members: dict[tuple[str, str], list[tuple[Source, int, int]]] = {}
        for s in sources:
            blocks = [(m.group(1), m.end() - 1) for m in VIEW_PROPERTY.finditer(s.text)]
            for m in VIEW_FUNCTION.finditer(s.text):
                close = s.match.get(m.start(2))
                r = close and re.compile(r"\s*->\s*some\s+View\s*\{").match(s.text, close + 1)
                if r:
                    blocks.append((m.group(1), r.end() - 1))
            for name, brace in blocks:
                self.members.setdefault((s.owner(brace) or "", name), []).append((s, brace + 1, s.match.get(brace, brace)))
        self.needs_a_view = NEEDS_A_VIEW | self.wrappers()
        self.empty: set[tuple[str, str]] = set()
        while True:
            more = {k for k, bodies in self.members.items() if k not in self.empty
                    and any(self.block(s, a, b, k[0]) for s, a, b in bodies)}
            if not more:
                break
            self.empty |= more

    def wrappers(self) -> set[str]:
        """The app's own modifiers (`extension View { func x() }`) that put one of those on what they are given."""
        def direct(s: Source, a: int, b: int, names: set[str]) -> bool:
            for _, p, q, blocks, _ in s.statements(a, b):
                if blocks:
                    if any(direct(s, x, y, names) for x, y in blocks):
                        return True
                    continue
                chain = s.chain(p, q)
                if chain and (chain[0] in names or any(m in names for m, _ in chain[2])) \
                        and (chain[0] in ("self", "content") or chain[0][0].islower()):
                    return True
            return False

        modifiers = {k[0] for s in self.sources for m in re.finditer(r"\bfunc\s+body\s*\(\s*content[^)]*\)\s*->\s*some\s+View\s*\{", s.text)
                     for k in [(s.owner(m.end() - 1) or "",)] if direct(s, m.end(), s.match.get(m.end() - 1, m.end()), NEEDS_A_VIEW)}
        names: set[str] = set()
        for (owner, name), bodies in self.members.items():
            if owner != "View":
                continue
            for s, a, b in bodies:
                applied = re.match(r"\s*(?:self\s*\.\s*)?modifier\s*\(\s*(\w+)", s.text[a:b])
                if direct(s, a, b, NEEDS_A_VIEW) or (applied and applied.group(1) in modifiers):
                    names.add(name)
        return names - DRAWS_ONLY

    def block(self, s: Source, a: int, b: int, owner: str | None) -> bool:
        if (s, a, b) not in self.parsed:
            self.parsed[s, a, b] = [x for x in s.statements(a, b) if x[0] != "let"]
        views = self.parsed[s, a, b]
        return bool(views) and all(self.statement(s, x, owner) for x in views)

    def statement(self, s: Source, x, owner: str | None) -> bool:
        kind, a, b, blocks, exhaustive = x
        if kind in ("if", "switch"):
            return not exhaustive or any(self.block(s, p, q, owner) for p, q in blocks)
        chain = s.chain(a, b)
        return bool(chain) and self.view(s, chain, owner)

    def view(self, s: Source, chain, owner: str | None) -> bool:
        name, closures, _ = chain
        if name == "EmptyView":
            return True
        if name == "ForEach":
            return True
        if name == "Group":
            return bool(closures) and self.block(s, *closures[0], owner)
        return (owner or "", name) in self.empty if name[0].islower() else (name, "body") in self.empty

    def findings(self) -> list[tuple[str, int, str]]:
        uses = re.compile(r"\.\s*(?:%s)\b" % "|".join(sorted(self.needs_a_view)))
        out = set()
        for s in self.sources:
            braces = sorted((a, b) for a, b in s.match.items() if s.text[a] == "{")
            # A use belongs to the statement of the innermost block around it.
            for brace, close in {max((x for x in braces if x[0] < m.start() < x[1]), default=(0, 0))
                                 for m in uses.finditer(s.text)}:
                owner = s.owner(brace + 1)
                for kind, a, b, _, _ in s.statements(brace + 1, close):
                    chain = s.chain(a, b) if kind == "expr" else None
                    if not chain or not self.view(s, chain, owner):
                        continue
                    for name, at in chain[2]:
                        line = s.text.count("\n", 0, at) + 1
                        if name in self.needs_a_view and not any(REASON in x for x in s.lines[max(0, line - 2):line]):
                            out.add((s.path, line, name))
        return sorted(out)


def scan(files: dict[str, str]) -> list[tuple[str, int, str]]:
    """(path, line, modifier) for every modifier that hangs on a view that can be empty."""
    return Emptiness([Source(p, t) for p, t in files.items()]).findings()


def tree() -> dict[str, str]:
    paths = sorted({p for g in GLOBS for p in ROOT.glob(g) if "/.build/" not in str(p)})
    return {str(p.relative_to(ROOT)): p.read_text(encoding="utf-8") for p in paths}


def main() -> int:
    found = scan(tree())
    for path, line, name in found:
        print(f"{path}:{line}: .{name} hangs on a view that can be empty, so it may never run; "
              "use .taskEvenWhileEmpty (see the head of Tools/empty_card_lint.py)")
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main())
