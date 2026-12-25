#!/usr/bin/env python3
"""Audit user-facing text for translation gaps across both platforms.

The gate (`--ci <base>` on every push and pull request, `--strict` before a release) checks every way
English can reach a translated screen that a static check can see:

1. Hardcoded literals: a `Text("Charge")`-style call that never goes through any localization mechanism
   (Kotlin has no auto-extraction like SwiftUI's LocalizedStringKey). Ratcheted per (file, literal) in
   `Tools/i18n_audit_baseline.json`.
2. Coverage: every String Catalog entry and every Android string exists in EVERY offered language. The
   languages are read from `AppLanguageCatalog` (StrandCore) and the generated Android picker
   (`AppLanguage.kt`), never from a list in this file.
3. Echoes, per key: a translation equal to the ENGLISH VALUE (not only the key), in every plural, device
   and substitution variation, single words included. Allowed only by the glossary
   (`docs/fork/i18n/glossary.json`), by a reasoned entry in `Tools/i18n_allow.json`, or by the backlog
   (`Tools/i18n_backlog.json`), which may only shrink.
4. Format placeholders, and Android string resources leaning on edge whitespace.
5. Stale catalog entries: an entry Xcode marks `stale` must still be referenced from source.
6. The shared core: `String(localized:)` keys in the core packages need a catalog entry, and plain English
   sentences there are ratcheted per site in `Tools/i18n_core_baseline.json`.

Rules, file formats and the translation workflow: `docs/fork/i18n/README.md`.

Usage: python3 Tools/i18n_audit.py [--platform ios|android|all] [--full]
       python3 Tools/i18n_audit.py --ci BASE_REF | --strict
       python3 Tools/i18n_audit.py --backlog-export LANG | --glossary-report [LANG] | --prune
"""
from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
import unicodedata
import xml.etree.ElementTree as ET
from dataclasses import dataclass
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

# ---------------------------------------------------------------------------
# Offered languages: one source for both platforms
# ---------------------------------------------------------------------------
#
# The audit used to carry its own `LANGS` (five "focus" languages) and gated the other four against a
# soft ceiling, so Italian, Russian and both Chinese could gain gaps unnoticed until the ceiling broke.
# The languages the app offers are declared once, in `AppLanguageCatalog`; Android offers the subset its
# generated picker lists (`Tools/gen_app_languages.py`). Every one of them is hard-checked.

LANGUAGE_CATALOG_PATH = ROOT / "Packages/StrandCore/Sources/StrandCore/AppLanguageCatalog.swift"
ANDROID_LANGUAGE_PATH = ROOT / "android/app/src/main/java/com/noop/ui/AppLanguage.kt"


@dataclass(frozen=True)
class OfferedLanguage:
    tag: str                    # BCP-47 tag the picker stores
    apple: str                  # how the String Catalogs spell it (`zh-Hans` for the tag `zh`)
    android: str | None         # `values-<qualifier>` qualifier, None for English
    english_name: str
    autonym: str = ""

    @property
    def latin(self) -> bool:
        """Written in Latin script, judged by the language's own name ("Deutsch" yes, "Русский" no)."""
        return any(ch.isalpha() and unicodedata.name(ch, "").startswith("LATIN") for ch in self.autonym)


def _matching_paren(text: str, open_index: int) -> int:
    """Index of the `)` closing the `(` at `open_index`, string literals skipped."""
    depth = 0
    i = open_index
    while i < len(text):
        ch = text[i]
        if ch == '"':
            i += 1
            while i < len(text) and text[i] != '"':
                i += 2 if text[i] == "\\" else 1
        elif ch == "(":
            depth += 1
        elif ch == ")":
            depth -= 1
            if depth == 0:
                return i
        i += 1
    return len(text)


def offered_languages(path: Path = LANGUAGE_CATALOG_PATH) -> list[OfferedLanguage]:
    """Every language `AppLanguageCatalog.offered` declares, in its order (English first)."""
    text = path.read_text(encoding="utf-8")
    start = text.find("static let offered")
    if start < 0:
        raise ValueError(f"no `static let offered` in {path}")
    out: list[OfferedLanguage] = []
    for match in re.finditer(r"\.init\(", text[start:]):
        open_index = start + match.end() - 1
        body = text[open_index + 1:_matching_paren(text, open_index)]
        args = {name: value for name, value, _nil in
                re.findall(r'(\w+):\s*(?:"((?:[^"\\]|\\.)*)"|(nil))', body)}
        if "tag" not in args:
            continue
        out.append(OfferedLanguage(
            tag=args["tag"],
            apple=args.get("appleCatalogCode") or args["tag"],
            android=args.get("androidQualifier") or None,
            english_name=args.get("englishName", args["tag"]),
            autonym=args.get("autonym", ""),
        ))
    if not out:
        raise ValueError(f"no languages found in {path}; the catalogue's shape changed")
    return out


def android_offered_tags(path: Path = ANDROID_LANGUAGE_PATH) -> list[str] | None:
    """Tags the generated Android picker offers, or None when there is no Android tree."""
    if not path.is_file():
        return None
    text = path.read_text(encoding="utf-8")
    begin, end = text.find("BEGIN generated"), text.find("END generated")
    block = text[begin:end] if 0 <= begin < end else text
    return re.findall(r'^\s*[A-Z][A-Z0-9_]*\("([^"]+)"', block, re.M)


def _language_tables() -> tuple[list[OfferedLanguage], dict[str, str], str | None]:
    try:
        offered = offered_languages()
    except (OSError, ValueError) as error:
        return [], {}, str(error)
    android_tags = android_offered_tags()
    android_dirs = {
        lang.apple: f"values-{lang.android}"
        for lang in offered
        if lang.android and android_tags is not None and lang.tag in android_tags
    }
    return offered, android_dirs, None


OFFERED, ANDROID_LOCALE_DIRS, LANGUAGE_ERROR = _language_tables()
#: Every offered target language, as the String Catalogs spell it, in the catalogue's order.
LANGS = [lang.apple for lang in OFFERED if lang.tag != "en"]
LANGUAGE_NAMES = {lang.apple: lang.english_name for lang in OFFERED}
#: Languages in Latin script. An echo there must match the English case for case (German capitalises its
#: nouns, so "1 Minute" for "1 minute" is a translation); elsewhere case is ignored ("sauna" in ru is English).
LATIN_LANGS = {lang.apple for lang in OFFERED if lang.latin}

# Strings that are legitimately identical across all languages (symbols,
# format-only placeholders, brand name, units) — mirrors the exclude
# reasoning already established in Tools/translate-de.py. Extend as needed;
# false positives here just mean noise in the report, not a wrong fix.
UNIVERSAL = {
    "", "-", "–", "—", "·", "•", "✓", "→", "↔",
    "NOOP", "bpm", "BPM", "HRV", "SpO2", "SpO₂", "OK", "ID",
    # Training-load acronyms — universal training-science terms, identical in every language (like HRV).
    "CTL", "ATL", "TSB",
}

# A bare printf/String.format conversion specifier, e.g. "%.1f" or "%02d" — a
# format string, not translatable copy. `re.search(r"[A-Za-z]", s)` alone
# can't tell these apart from real text, since the conversion character
# itself (f/d/s/...) counts as a letter.
PURE_FORMAT_SPEC = re.compile(r"^%[-+0 #,(]*\d*(?:\.\d+)?[sdifoxXeEgGcC]$")


def is_probably_ui_text(s: str) -> bool:
    """Filter out obvious non-UI-text matches (identifiers, tags, formats)."""
    if s in UNIVERSAL:
        return False
    if not re.search(r"[A-Za-z]", s):
        return False  # pure symbols/numbers/format specifiers
    if PURE_FORMAT_SPEC.fullmatch(s):
        return False
    # snake_case / dotted / slashed identifiers (testTags, routes, keys) —
    # real UI copy almost always has a space or is a capitalized single word.
    if re.fullmatch(r"[a-z][a-z0-9_./]*", s) and " " not in s:
        return False
    if s.startswith("http://") or s.startswith("https://"):
        return False
    return True


# ---------------------------------------------------------------------------
# Balanced-span scanning helpers (shared by Android and Apple below)
# ---------------------------------------------------------------------------
#
# A flat regex that requires the literal to sit immediately after the opening
# paren/`=` only sees `Text("Save")`. `Text(if (saved) "Saved" else "Save")` —
# a real, shipped shape (#540) — slides straight past: `Text(` is followed by
# `if`, not `"`. These walk the actual bracket structure instead, so a literal
# anywhere inside a call/kwarg's OWN argument expression is visible regardless
# of what control-flow construct (if/else, when, ?:, .let) puts it there —
# without also sweeping into an unrelated NESTED composable's own slot lambda
# (a `title = { Column { /* a separate, separately-scanned subtree */ } }`),
# which is a different bug (489 spurious findings, not 7) than the one this
# is fixing.


def _skip_string_literal(text: str, i: int) -> int:
    """`text[i]` is the opening `"` of a string literal; return the index just
    past its closing `"`, honoring backslash escapes AND Kotlin/Swift string-
    template interpolation (`${expr}` / `\\(expr)`), which can itself contain
    a nested string literal (e.g. the pluralization idiom
    `"${if (n == 1) "day" else "days"}"`) — a naive scan for the next `"`
    would end the OUTER literal early on the interpolated one's opening quote."""
    i += 1
    while i < len(text):
        ch = text[i]
        if ch == "\\" and i + 1 < len(text):
            i += 2
            continue
        if ch == "$" and i + 1 < len(text) and text[i + 1] == "{":
            i += 2
            depth = 1
            while i < len(text) and depth:
                c2 = text[i]
                if c2 == '"':
                    i = _skip_string_literal(text, i)
                    continue
                if c2 == "{":
                    depth += 1
                elif c2 == "}":
                    depth -= 1
                i += 1
            continue
        if ch == '"':
            return i + 1
        i += 1
    return i


def _argument_span_end(text: str, start: int) -> int:
    """`start` is just after a call's `(` or a kwarg's `=`; return the index
    where that single argument's expression ends — the next top-level comma,
    or the bracket that closes the enclosing call/lambda."""
    depth = 0
    i = start
    while i < len(text):
        ch = text[i]
        if ch == '"':
            i = _skip_string_literal(text, i)
            continue
        if ch in "({[":
            depth += 1
        elif ch in ")}]":
            if depth == 0:
                return i
            depth -= 1
        elif ch == "," and depth == 0:
            return i
        i += 1
    return i


_TRANSPARENT_BARE_KEYWORDS = {"else", "try", "finally", "when"}
_TRANSPARENT_PAREN_KEYWORDS = {"if", "when", "catch"}


def _word_before(text: str, end: int, limit: int) -> tuple[str, int]:
    """The identifier/keyword ending just before `end` (not before `limit`),
    and the index of its first character."""
    start = end
    while start > limit and (text[start - 1].isalnum() or text[start - 1] == "_"):
        start -= 1
    return text[start:end], start


def _brace_is_transparent(text: str, brace_idx: int, span_start: int) -> bool:
    """Should the literal-extraction walk look INSIDE `text[brace_idx]` (a
    `{`), or skip its whole balanced body untouched?

    Transparent for the Kotlin idioms that this codebase actually uses to
    conditionally pick a string: `if (...) { }`, `when (...) { }` / bare
    `when { }`, `catch (...) { }`, bare `else`/`try`/`finally`, and
    `.let { }` / `?.let { }` (used as a null-coalescing ternary substitute
    here, typically paired with `?:`). Opaque for everything else — an
    assignment's trailing lambda, a `Column { }` or other composable slot —
    because that is a SEPARATE, independently-composed subtree that the
    file-wide call/kwarg scan discovers and scans on its own when it reaches
    the calls nested inside it directly; sweeping it again from here is how
    the first cut at this fix produced 489 findings instead of a few dozen.

    Deliberately no fixed lookback window (an early draft's 60-char window
    sat exactly on the edge of a real `when (...)` subject in this codebase
    — see RhythmScreen.kt:309): walks backward through at most one balanced
    `(...)` and checks the keyword immediately behind it.
    """
    i = brace_idx - 1
    while i >= span_start and text[i].isspace():
        i -= 1
    if i < span_start:
        return False
    if text[i] == ")":
        depth = 1
        j = i - 1
        while j >= span_start and depth:
            if text[j] == ")":
                depth += 1
            elif text[j] == "(":
                depth -= 1
            j -= 1
        k = j
        while k >= span_start and text[k].isspace():
            k -= 1
        word, _ = _word_before(text, k + 1, span_start)
        return word in _TRANSPARENT_PAREN_KEYWORDS
    word, word_start = _word_before(text, i + 1, span_start)
    if word in _TRANSPARENT_BARE_KEYWORDS:
        return True
    if word == "let" and word_start > span_start and text[word_start - 1] == ".":
        return True
    return False


#: A literal that is the first argument of these calls is a key, not copy: `StudioText.t` reads the shared
#: catalogue through the core, and the JSON accessors name a field of a core view model.
_CATALOGUE_OR_FIELD_CALL = re.compile(
    r"(?:\bStudioText\.t|\.(?:optString|optJSONObject|optJSONArray|optInt|optLong|optDouble|optBoolean|"
    r"getString|getInt|getJSONObject|getJSONArray|has|isNull|str|int|dbl|bool))\(\s*\Z")


def _extract_literals(text: str, start: int, end: int) -> list[tuple[int, str]]:
    """(offset, content) for every literal directly reachable within
    text[start:end] — descending transparently through `(`/`[` and through
    any `{` that `_brace_is_transparent` calls a control-flow block, skipping
    the whole balanced body of any other `{` untouched. Skips a literal whose
    nearest preceding non-whitespace token is `+`: string concatenation
    (typically `uiString(R.string.x) + "hardcoded suffix"`) is a real but
    DIFFERENT, larger bug (partial localization via an engineered prefix) —
    deliberately out of scope here, tracked separately. Also skips a literal
    that is a whole subscript key (`labels["errorTitle"]`): it names a word
    the shared core already translated, it is not shown itself."""
    out: list[tuple[int, str]] = []
    i = start
    while i < end:
        ch = text[i]
        if ch == '"':
            j = _skip_string_literal(text, i)
            prev = i - 1
            while prev >= start and text[prev].isspace():
                prev -= 1
            after = j
            while after < end and text[after].isspace():
                after += 1
            is_key = prev >= start and text[prev] == "[" and after < len(text) and text[after] == "]"
            # A catalogue key read through `StudioText.t` (the core's `l10n.format`, checked to exist by
            # `Tools/check_studio_parity.py`), or a field name of a core view model (`optString("title")`):
            # neither is shown as written.
            is_key = is_key or _CATALOGUE_OR_FIELD_CALL.search(text, max(0, i - 48), i) is not None
            if (prev < start or text[prev] != "+") and not is_key:
                out.append((i, text[i + 1:j - 1]))
            i = j
            continue
        if ch == "{":
            if _brace_is_transparent(text, i, start):
                i += 1
                continue
            depth = 1
            i += 1
            while i < end and depth:
                c2 = text[i]
                if c2 == '"':
                    i = _skip_string_literal(text, i)
                    continue
                if c2 in "({[":
                    depth += 1
                elif c2 in ")}]":
                    depth -= 1
                i += 1
            continue
        i += 1
    return out


# ---------------------------------------------------------------------------
# Android: hardcoded Compose literals
# ---------------------------------------------------------------------------

ANDROID_DIRS = [
    ROOT / "android/app/src/main/java/com/noop/ui",
    ROOT / "android/app/src/main/java/com/noop/widget",
    ROOT / "android/app/src/main/java/com/noop/ble",
    ROOT / "android/app/src/main/java/com/noop/notif",
]

# `AlertDialog` is deliberately NOT in this list: confirmed (all 22 call sites
# in this codebase) it never takes its text as a positional argument, only as
# `title=`/`text=` kwargs — those are covered by ANDROID_KWARG_PATTERN below.
# `Snackbar(`/`TopAppBar(` do not currently appear anywhere in this codebase;
# kept for whatever future call sites use them, since `Text(` always does
# take its content as the first argument here.
# The Compose constructors whose FIRST argument is copy. The second group is this fork's own:
# `SectionHeader("Night detail", …)` is how every Forge screen writes its section titles, and
# none of them was visible here, so 32 headings on Health, Sleep, Stress, Insights, Compare and
# Workouts shipped in English on every device while this gate printed OK. Only components whose
# first argument is the copy are listed, because that is all `record` reads.
ANDROID_CALL_PATTERN = re.compile(r"\b(?:Text|Snackbar|TopAppBar|setContentTitle|setContentText"
                                  r"|SectionHeader|ToggleRow|LinkRow|SettingRow|SettingsCard"
                                  r"|PageTitle|Hosted)\s*\(")
# `overline` and `trailing` are the two lines a `SectionHeader` carries beside its title. Adding
# them is not tidiness: with only the titles translated, a German phone showed a German heading
# over an English overline, which reads worse than leaving both alone.
ANDROID_KWARG_PATTERN = re.compile(
    r"\b(?:title|label|text|contentDescription|placeholder|overline|trailing)\s*=\s*")

# `contentDescription = <expr>` is UI accessibility text wherever it is ASSIGNED. Unlike the general
# kwargs it most often sits inside a `Modifier.semantics { }` lambda, whose `{` is NOT an argument
# boundary — so the kwarg pass skips it and the a11y copy stays invisible in a green audit (#571). Scan
# the assignment on its own: a bare `contentDescription =` that is not a `==` comparison, a `.member`
# read, or a `val`/`var` local declaration is a UI-text site. Only its OWN value span is read (via
# `_argument_span_end`, which stops at the enclosing `}`), so unrelated lambda content is never swept in.
ANDROID_A11Y_ASSIGN_PATTERN = re.compile(r"(?<![.\w])contentDescription\s*=(?!=)\s*")
_LOCAL_DECL_BEFORE = re.compile(r"\b(?:val|var)\s+\Z")
_SIMPLE_IDENTIFIER = re.compile(r"[A-Za-z_]\w*\Z")
_LOCAL_VAL_PATTERN = re.compile(r"\bval\s+([A-Za-z_]\w*)\s*=\s*")


def _mask_comments(text: str) -> str:
    """`text` with `//...` and `/* ... */` comment BODIES blanked out (same
    length, spaces, newlines preserved) so a quoted-looking phrase inside a
    comment can never be mistaken for a real string literal — and so a stray
    bracket inside a comment can't confuse the depth-tracking helpers above.
    String-literal-aware: a `//`/`/*` that appears inside an actual string
    isn't a comment start."""
    out = list(text)
    i = 0
    n = len(text)
    while i < n:
        ch = text[i]
        if ch == '"':
            i = _skip_string_literal(text, i)
            continue
        if ch == "/" and i + 1 < n and text[i + 1] == "/":
            j = i
            while j < n and text[j] != "\n":
                out[j] = " "
                j += 1
            i = j
            continue
        if ch == "/" and i + 1 < n and text[i + 1] == "*":
            j = i
            while j < n and not (text[j] == "*" and j + 1 < n and text[j + 1] == "/"):
                if text[j] != "\n":
                    out[j] = " "
                j += 1
            if j < n:
                out[j] = out[j + 1] = " "
                j += 2
            i = j
            continue
        i += 1
    return "".join(out)


def _brace_stack_at(text: str, end: int) -> tuple[int, ...]:
    """Opening `{` offsets whose scopes contain `end`, ignoring string
    contents. Used for the deliberately small bit of Kotlin name resolution
    below: a local `val` is visible only while its declaring brace is still
    open at the use site."""
    stack: list[int] = []
    i = 0
    while i < end:
        ch = text[i]
        if ch == '"':
            i = _skip_string_literal(text, i)
            continue
        if ch == "{":
            stack.append(i)
        elif ch == "}" and stack:
            stack.pop()
        i += 1
    return tuple(stack)


def _statement_span_end(text: str, start: int) -> int:
    """End of a Kotlin `val` initializer.

    Newlines before the expression are allowed; once the expression starts, a
    newline or semicolon at top level ends it unless Kotlin syntax clearly
    continues on the next line (for example `"prefix" +` followed by an
    `if`). Balanced calls and `when { }` / `if { }` expressions can span lines
    without exposing the following statements to literal extraction.
    """
    depth = 0
    saw_expression = False
    i = start
    while i < len(text):
        ch = text[i]
        if ch == '"':
            saw_expression = True
            i = _skip_string_literal(text, i)
            continue
        if ch in "({[":
            depth += 1
            saw_expression = True
        elif ch in ")}]":
            if depth == 0:
                return i
            depth -= 1
        elif depth == 0 and ch == ";":
            return i
        elif depth == 0 and ch == "\n" and saw_expression:
            previous = i - 1
            while previous >= start and text[previous].isspace():
                previous -= 1
            following = i + 1
            while following < len(text) and text[following].isspace():
                following += 1
            trails_operator = (
                previous >= start and text[previous] in "+-*/%&|?:,.="
            )
            starts_continuation = (
                text.startswith(".", following)
                or text.startswith("?:", following)
                or re.match(r"else\b", text[following:]) is not None
            )
            if not trails_operator and not starts_continuation:
                return i
        elif not ch.isspace():
            saw_expression = True
        i += 1
    return i


def _visible_val_initializer(
    text: str, name: str, use_offset: int
) -> tuple[int, int] | None:
    """Initializer span for the nearest preceding `val name = ...` visible at
    `use_offset`.

    This is intentionally lexical rather than general Kotlin dataflow. It
    covers the common Compose shape `val a11y = when { ... }; semantics {
    contentDescription = a11y }`, while declining parameters, properties
    outside a braced scope, computed references, and declarations in sibling
    blocks. The nearest visible declaration wins, matching local shadowing.
    """
    use_scopes = set(_brace_stack_at(text, use_offset))
    declarations = list(_LOCAL_VAL_PATTERN.finditer(text, 0, use_offset))
    for declaration in reversed(declarations):
        if declaration.group(1) != name:
            continue
        declaration_scopes = _brace_stack_at(text, declaration.start())
        if not declaration_scopes or declaration_scopes[-1] not in use_scopes:
            continue
        start = declaration.end()
        return start, _statement_span_end(text, start)
    return None


# Only an argument in actual call-argument position (right after `(` or `,`,
# modulo whitespace) — excludes `val text = when { "Awake" -> ...; ... }`,
# a plain local declaration this keyword list would otherwise also match.
_PRECEDED_BY_ARG_BOUNDARY = re.compile(r"[(,]\s*\Z")


def scan_android() -> list[tuple[str, int, str]]:
    findings = []
    for base in ANDROID_DIRS:
        if not base.exists():
            continue
        for path in sorted(base.rglob("*.kt")):
            raw = path.read_text(encoding="utf-8", errors="replace")
            text = _mask_comments(raw)
            seen: set[int] = set()

            def record(span_start: int, span_end: int) -> None:
                for offset, literal in _extract_literals(text, span_start, span_end):
                    if offset in seen or not is_probably_ui_text(literal):
                        continue
                    seen.add(offset)
                    line_no = text.count("\n", 0, offset) + 1
                    findings.append((path.relative_to(ROOT).as_posix(), line_no, literal))

            # The call's own first (content) argument only — catches
            # `Text(if (x) "a" else "b")` — never the whole call span, which
            # would also sweep in an unrelated later argument's own nested
            # composables (see module docstring above `_extract_literals`).
            for m in ANDROID_CALL_PATTERN.finditer(text):
                open_paren = m.end() - 1
                record(open_paren + 1, _argument_span_end(text, open_paren + 1))

            # `title = if (x) "a" else "b"` / `AlertDialog(text = { Text(if
            # (x) "a" else "b") })` — any call this scanner doesn't otherwise
            # recognize by name, including AlertDialog's named slots.
            for m in ANDROID_KWARG_PATTERN.finditer(text):
                if not _PRECEDED_BY_ARG_BOUNDARY.search(text, 0, m.start()):
                    continue
                record(m.end(), _argument_span_end(text, m.end()))

            # `Modifier.semantics { contentDescription = if (x) "a" else "b" }` and friends — the a11y
            # assignment the kwarg pass above cannot see (its `{` isn't an arg boundary). (#571)
            for m in ANDROID_A11Y_ASSIGN_PATTERN.finditer(text):
                if _LOCAL_DECL_BEFORE.search(text, 0, m.start()):
                    continue
                span_end = _argument_span_end(text, m.end())
                record(m.end(), span_end)

                # The remaining #571 case: the assignment contains no literal
                # because a local `val` launders it. Follow only a bare
                # identifier to the nearest lexically-visible declaration;
                # pass-through parameters and arbitrary expressions remain
                # outside this targeted audit rule.
                reference = text[m.end():span_end].strip()
                if _SIMPLE_IDENTIFIER.fullmatch(reference):
                    initializer = _visible_val_initializer(text, reference, m.start())
                    if initializer is not None:
                        record(*initializer)

    return findings


# Keys that are deliberately identical in every language, so their absence from a locale file is not
# a gap. ONE definition, so the coverage gate and the per-key model below cannot disagree.
ANDROID_EXEMPT_KEYS = {"app_name"}  # brand name

ANDROID_RES = ROOT / "android/app/src/main/res"
ANDROID_CATALOG = "android/app/src/main/res"
#: Suffix of the score names in the app language (`strings_score_names.xml`, commit 049de67). A locale
#: needs them only when it carries its own score-name table; without one the English names are the
#: owner's default, not a gap (decision E2 in docs/fork/I18N_CI_PLAN.md).
NATIVE_SUFFIX = "__native"


def android_translatable_base_keys(path: Path) -> set[str]:
    """String and plural keys Android actually offers to locale resources."""
    root = ET.parse(path).getroot()
    return {
        item.attrib["name"]
        for item in root
        if item.tag in {"string", "plurals"} and "name" in item.attrib
        and item.attrib.get("translatable") != "false"
    }


@dataclass(frozen=True)
class AndroidEntry:
    file: str                   # file name inside the values folder, e.g. "strings.xml"
    tag: str                    # string | plurals | string-array
    forms: dict                 # variation -> text ("" for a string, "plural.<q>", "item.<i>")


def android_entries(folder: Path) -> dict[str, AndroidEntry]:
    """Every translatable string, plural and string array in one `values*` folder, all files merged.

    Android merges every XML file of a folder, so reading only `strings.xml` (as this audit once did)
    left `steps_view.xml` and the score-name table unchecked in every locale.
    """
    out: dict[str, AndroidEntry] = {}
    for path in sorted(folder.glob("*.xml")):
        try:
            root = ET.parse(path).getroot()
        except ET.ParseError:
            continue
        for node in root:
            name = node.attrib.get("name")
            if not name or node.tag not in {"string", "plurals", "string-array"}:
                continue
            if node.attrib.get("translatable") == "false":
                continue
            if node.tag == "string":
                forms = {"": "".join(node.itertext())}
            elif node.tag == "plurals":
                forms = {f"plural.{item.attrib.get('quantity', '')}": "".join(item.itertext())
                         for item in node.findall("item")}
            else:
                forms = {f"item.{index}": "".join(item.itertext())
                         for index, item in enumerate(node.findall("item"))}
            out[name] = AndroidEntry(path.name, node.tag, forms)
    return out


def _android_base() -> dict[str, AndroidEntry]:
    base = ROOT / "android/app/src/main/res/values"
    return android_entries(base) if (base / "strings.xml").is_file() else {}


def android_required_keys(base: dict[str, AndroidEntry], locale: dict[str, AndroidEntry]) -> set[str]:
    """Base keys a locale must carry. `__native` score names only when the locale has its own table."""
    has_native_table = any(name.endswith(NATIVE_SUFFIX) for name in locale)
    return {
        name for name in base
        if name not in ANDROID_EXEMPT_KEYS and (has_native_table or not name.endswith(NATIVE_SUFFIX))
    }


def android_strings_xml_gaps() -> dict[str, set[str]]:
    """Per offered Android language: base keys missing from its `values-<qualifier>/` folder.

    A missing Android string falls back to English at run time without any warning, so this is the
    Android half of the coverage gate. Every XML file of the folder counts, not only `strings.xml`.
    """
    base = _android_base()
    if not base:
        return {}   # no Android tree in this checkout: nothing to compare
    gaps: dict[str, set[str]] = {}
    for lang, locale_dir in ANDROID_LOCALE_DIRS.items():
        folder = ROOT / "android/app/src/main/res" / locale_dir
        if not (folder / "strings.xml").exists():
            gaps[lang] = {"<entire %s/ directory is missing>" % locale_dir}
            continue
        locale = android_entries(folder)
        missing = android_required_keys(base, locale) - set(locale)
        if missing:
            gaps[lang] = missing
    return gaps


ANDROID_STRING_PATTERN = re.compile(r'<string name="([^"]+)"[^>]*>(.*?)</string>', re.S)


def android_edge_whitespace() -> dict[str, list[str]]:
    """Resource keys whose value starts or ends in whitespace, per locale directory.

    AAPT2 trims leading and trailing whitespace from an unquoted string resource, so that
    whitespace never reaches the device. Copy that leans on it renders two words run together
    (the caption that read "scoredagainst your own calm hours today"). A resource that really
    does need an edge space has to be wrapped in double quotes, which this check honours; the
    reliable fix for a split sentence is to keep the joining space in the code instead.
    """
    out: dict[str, list[str]] = {}
    for path in sorted((ROOT / "android/app/src/main/res").glob("values*/strings.xml")):
        offenders = [
            key
            for key, value in (
                (m.group(1), m.group(2)) for m in ANDROID_STRING_PATTERN.finditer(path.read_text(encoding="utf-8"))
            )
            if value != value.strip() and not value.strip().startswith('"')
        ]
        if offenders:
            out[path.parent.name] = offenders
    return out


ANDROID_FORMAT_PATTERN = re.compile(r"%[1-9]\d*\$[-+0 #,(]*\d*(?:\.\d+)?([sdif])")


def android_format_gaps() -> dict[str, list[str]]:
    """Resource keys whose translated Formatter arguments differ from English, per offered language.

    A placeholder the translation drops or invents is a crash or a wrong number at run time, so this
    holds every offered language at zero, not only a focus set.
    """
    base = _android_base()
    if not base:
        return {}

    def signature(value: str) -> list[str]:
        return sorted(ANDROID_FORMAT_PATTERN.findall(value))

    def representative(entry: AndroidEntry) -> str:
        # Compare ONE representative form across languages, never the concatenated set: the signature is a
        # MULTISET, so folding would make it depend on how many quantity categories a language HAS (Polish
        # one/few/many/other against English one/other). `other` is the CLDR fallback every language has.
        if entry.tag == "plurals":
            return entry.forms.get("plural.other", next(iter(entry.forms.values()), ""))
        return "".join(entry.forms.values())

    gaps: dict[str, list[str]] = {}
    for lang, locale_dir in ANDROID_LOCALE_DIRS.items():
        folder = ROOT / "android/app/src/main/res" / locale_dir
        if not folder.is_dir():
            continue
        locale = android_entries(folder)
        mismatched = []
        for key, entry in locale.items():
            source = base.get(key)
            if source is None:
                continue
            if signature(representative(source)) != signature(representative(entry)):
                mismatched.append(key)
            # Every quantity form of ONE plural must carry the same placeholders as its siblings: catches
            # the translator who dropped %1$d from just the `one` form, which the comparison above cannot.
            elif entry.tag == "plurals" and len({tuple(signature(x)) for x in entry.forms.values()}) > 1:
                mismatched.append(key)
        if mismatched:
            gaps[lang] = sorted(mismatched)
    return gaps


# ---------------------------------------------------------------------------
# Apple: catalog drift + un-extracted literals
# ---------------------------------------------------------------------------

CATALOGS = [
    (
        [ROOT / "Packages/StrandDesign/Sources/StrandDesign"],
        ROOT / "Packages/StrandDesign/Sources/StrandDesign/Resources/Localizable.xcstrings",
    ),
    (
        [ROOT / "NOOPWatch"],
        ROOT / "NOOPWatch/Localizable.xcstrings",
    ),
    (
        [ROOT / "NOOPWatchComplications"],
        ROOT / "NOOPWatchComplications/Localizable.xcstrings",
    ),
    (
        [ROOT / "Strand", ROOT / "StrandiOS", ROOT / "StrandiOSShared"],
        ROOT / "Strand/Resources/Localizable.xcstrings",
    ),
    (
        [ROOT / "StrandiOSWidgets", ROOT / "StrandiOSShared"],
        ROOT / "StrandiOSWidgets/Localizable.xcstrings",
    ),
]

# The SwiftUI constructors that localize their first argument, plus this fork's own components that
# do the same. The second group is not decoration: `ForgeListGroup`, `ForgeLinkRow` and the rest take
# `LocalizedStringKey`, Xcode extracts their literals like any other, and this audit could not see a
# single one of them. A whole new screen (the four project pages) therefore shipped with 55 literals
# that had no catalog entry at all, in English on every device, while this gate printed OK — the
# "a gate must be able to fail on the change that caused it" rule, one layer down: the gate could not
# see the call shape the fork writes its screens in.
SWIFT_CALL_START_PATTERN = re.compile(
    r"\b(?:Text|Button|Label|Toggle|Menu|Picker|ProgressView|SectionHeader"
    r"|ForgeListGroup|ForgeLinkRow|ForgeActionRow|ForgeActionLabel|ForgeToggleRow|ForgeFactRow"
    r"|ForgeValueTile|ForgeEffectRow|ForgeFilterChip|ForgeTileRow|ForgeSectionHeading|ScreenScaffold|PageLoading"
    r"|ComingSoon|DataPendingNote|TextField|SecureField"
    r")\s*\("
    r"|"
    r"\.(?:navigationTitle|confirmationDialog|alert|accessibilityLabel|help)\s*\("
    r"|"
    # `String(localized:)` is the sanctioned spelling for copy that has to be a `String`, and it
    # still has to EXIST in the catalog to render in anything but English. Without this alternative
    # the spelling was invisible here, so nothing checked its key: 242 of them resolve to no catalog
    # entry and ship English in every locale, the app's legal terms among them. The lookahead keeps
    # `String(format:)`/`String(describing:)` out, which are not copy.
    r"\bString\s*\((?=\s*localized:)"
)

# A computed property that RETURNS user-facing copy as a `String`, e.g.
# `var label: String { ... }` on a screen's scope/mode enum.
#
# These are invisible to SWIFT_CALL_START_PATTERN above, because the literal sits
# in a `return`, not inside a `Text(`/`Picker(` argument. That is not a harmless
# miss: a bare literal returned as a String reaches `Text` already resolved, so it
# renders in English on every device forever, and nothing flags it. It shipped
# exactly once that way (a Workouts "Current"/"Archived" tab pair) while the gate
# passed, having caught only the accessibility label beside it.
#
# The repository's own convention already avoids this, either `String(localized:)`
# for a value that must be a String, or `LocalizedStringKey` when the value only
# ever reaches `Text`. Both are recognised: the first because the literal sits in
# a `localized:` argument, the second because `LocalizedStringKey` resolves in the
# view environment. So this rule has no pre-existing findings to baseline; it
# exists to keep it that way.
#
# Deliberately narrow. It matches only property names that ARE copy (label, title,
# caption, subtitle) and only literals that are returned, so the many String
# helpers that build keys, symbol names, trace tokens and log lines stay out.
# `LocalizedStringResource` is beside `String` here for the same reason: it IS the sanctioned type,
# but a literal returned as one still needs a catalog entry to render in anything but English, and the
# entry only appears when somebody builds in Xcode. The settings search catalogue returns its page
# subtitles this way, and the Project page's one shipped as English under a German heading.
SWIFT_COPY_PROPERTY_PATTERN = re.compile(
    r"\bvar\s+\w*(?:label|title|caption|subtitle)\w*\s*:\s*(?:String|LocalizedStringResource)\s*\{",
    re.IGNORECASE,
)

# A placeholder generated by Swift's LocalizedStringKey interpolation. The
# precise conversion depends on the interpolated value's static type, so the
# source-side audit deliberately accepts any valid String Catalog placeholder
# at that position instead of trying to reproduce compiler type inference.
CATALOG_PLACEHOLDER_PATTERN = r"%(?:(?:\d+)\$)?(?:@|[-+0 #']*(?:\d+|\*)?(?:\.\d+|\.\*)?(?:hh|h|ll|l|q|z|t|j)?[diuoxXfFeEgGaAcCsSp])"


def _skip_swift_string_literal(text: str, i: int) -> int:
    """`text[i]` is the opening `"` of a Swift string literal; return the
    index just past its closing `"`, honoring backslash escapes AND
    `\\(expr)` interpolation, which can itself contain a nested string
    literal (`Text("\\(String(format: "%.1f", value)) bpm")`) — a naive scan
    for the next `"` would end the OUTER literal early on that one."""
    i += 1
    while i < len(text):
        ch = text[i]
        if ch == "\\" and i + 1 < len(text):
            if text[i + 1] == "(":
                i += 2
                depth = 1
                while i < len(text) and depth:
                    c2 = text[i]
                    if c2 == '"':
                        i = _skip_swift_string_literal(text, i)
                        continue
                    if c2 == "(":
                        depth += 1
                    elif c2 == ")":
                        depth -= 1
                    i += 1
                continue
            i += 2
            continue
        if ch == '"':
            return i + 1
        i += 1
    return i


def _swift_argument_span_end(text: str, start: int) -> int:
    """`start` is just after a call's `(`; return the index where its first
    argument's expression ends — the next top-level comma, or the bracket
    that closes the call."""
    depth = 0
    i = start
    while i < len(text):
        ch = text[i]
        if ch == '"':
            i = _skip_swift_string_literal(text, i)
            continue
        if ch in "({[":
            depth += 1
        elif ch in ")}]":
            if depth == 0:
                return i
            depth -= 1
        elif ch == "," and depth == 0:
            return i
        i += 1
    return i


def swift_string_literals(text: str):
    """Yield (offset, literal contents) for every literal directly reachable
    in a localized SwiftUI call's FIRST argument — descends transparently
    through `(`/`[` (so `cond ? "a" : "b"` and nested calls are visible) but
    skips any `{...}` untouched (a SwiftUI trailing closure, e.g.
    `Button(action: { ... }) { Text("...") }`'s `action:` closure — not text,
    and whatever real text a trailing closure DOES carry, like that
    example's `Text("...")`, is found independently when the file-wide scan
    reaches it directly). Previously required the literal immediately after
    the call's `(`, so `Text(cond ? "Off" : "On")` was invisible — not just
    to this audit, but functionally: that ternary resolves to SwiftUI's
    non-localizing `Text<S: StringProtocol>` overload, so it was always
    English regardless of device language (#540).
    """
    for match in SWIFT_CALL_START_PATTERN.finditer(text):
        open_paren = match.end() - 1
        end = _swift_argument_span_end(text, open_paren + 1)
        i = open_paren + 1
        while i < end:
            ch = text[i]
            if ch == '"':
                j = _skip_swift_string_literal(text, i)
                yield i, text[i + 1:j - 1]
                i = j
                continue
            if ch == "{":
                depth = 1
                i += 1
                while i < end and depth:
                    c2 = text[i]
                    if c2 == '"':
                        i = _skip_swift_string_literal(text, i)
                        continue
                    if c2 in "({[":
                        depth += 1
                    elif c2 in ")}]":
                        depth -= 1
                    i += 1
                continue
            i += 1


# A named argument that IS copy. `swift_string_literals` deliberately reads only a call's first
# argument, which is right for `Text(...)` and wrong for every row component in this fork: the
# `subtitle:` under a title is a sentence the wearer reads, and it was invisible here. Matched by
# argument name rather than by component, for the same reason `SWIFT_COPY_PROPERTY_PATTERN` matches
# property names: these words mean copy wherever they appear, and only literals are yielded, so a
# computed subtitle stays out.
# `detail:` is deliberately NOT here: in this codebase it is the word for a diagnostic payload
# (`CircadianTrace.rejectedLine(detail:)`, `OuraSyncProgress(detail:)`), and reporting those as
# untranslated copy would put lines nobody reads into the baseline beside lines somebody does.
COPY_ARGUMENT_PATTERN = re.compile(r"\b(?:subtitle|note|caption|footnote|line|blurb):\s*\"")


def swift_copy_argument_literals(text: str):
    """Yield (offset, literal) for a literal handed to a copy-named argument.

    Reads the literal directly after the colon and no further. A conditioned subtitle
    (`subtitle: canWrite ? "The long way…" : "A redacted file…"`) is therefore still invisible here;
    reading the whole argument span instead was tried and pulled in half of `CoachSemanticMemory`,
    where `text:` and `note:` build prompts rather than copy. Narrow and silent beats wide and noisy:
    the ternary case is listed in the project pages' own test instead.
    """
    for match in COPY_ARGUMENT_PATTERN.finditer(text):
        i = match.end() - 1
        j = _skip_swift_string_literal(text, i)
        yield i, text[i + 1:j - 1]


def swift_returned_copy_literals(text: str):
    """Yield (offset, literal) for copy RETURNED as a String from a `var label: String { ... }`-shaped
    property, e.g. `case .current: return "Current"`.

    Separate from `swift_string_literals`, and applied to SCREEN files only, because the same shape means
    something else elsewhere: `Commands.swift` names BLE opcodes through a `var label: String`, and those
    are diagnostics rather than copy a wearer reads. That directory restriction is what keeps this rule at
    zero pre-existing findings instead of 71.

    Only literals at the property's own brace level are yielded, so one nested inside a closure or a
    helper call stays out and string building is not flagged.
    """
    for match in SWIFT_COPY_PROPERTY_PATTERN.finditer(text):
        body_start = match.end() - 1
        depth = 0
        i = body_start
        while i < len(text):
            ch = text[i]
            if ch == '"':
                literal_end = _skip_swift_string_literal(text, i)
                prefix = text[max(body_start, i - 60):i]
                line = prefix.rsplit("\n", 1)[-1]
                # Returned copy, in the spellings a label property actually uses: a `switch` arm
                # (`case .a: return "Alpha"`, or the implicit-return form), or a ternary.
                #
                # A bare "ends with a colon" test is NOT enough to spot a case arm: every argument label
                # ends the same way, so `joined(separator: ", ")` looked like returned copy and the
                # separator was reported as untranslated UI.
                #
                # Keyed on the RETURN, not on brace depth. Depth alone looked right and silently missed
                # the commoner shape: a `switch` opens a second brace level, so every `case ... return`
                # arm sat a level deeper than the ternary this rule was first written against, and the
                # dominant form in this repository went unchecked.
                stripped = line.lstrip()
                returned = (
                    "return" in line                       # `return "Alpha"`
                    or "?" in line                         # `cond ? "Alpha" : "Beta"`
                    or stripped.startswith(("case ", "default"))  # `case .a: "Alpha"` (implicit return)
                )
                # `String(localized: "...")` is the sanctioned spelling for a String-typed value, so this
                # rule leaves it alone. SWIFT_CALL_START_PATTERN is what checks its catalog key, a
                # delegation that was only asserted in this comment until it was made true.
                if returned and "localized:" not in prefix:
                    yield i, text[i + 1:literal_end - 1]
                i = literal_end
                continue
            if ch == "{":
                depth += 1
            elif ch == "}":
                depth -= 1
                if depth == 0:
                    break
            i += 1


# `#Preview { … }`, the old `PreviewProvider`, and a harness struct named for what it is: this tree
# has `StressPreviewHarness: View`, whose sample tiles read "54 bpm" and "low-stress days · 30d".
#
# Deliberately NOT every `View` with "Preview" in its name. Six of those are shipped screens whose
# subject happens to be a preview — `TrainingRoutineImportPreviewView`, `GoalSessionPreviewNote`,
# `OnboardingPreview` — and masking them would quietly shrink this gate instead of sharpening it.
PREVIEW_START_PATTERN = re.compile(
    r"#Preview\b[^{\n]*\{"
    r"|struct\s+\w*\s*:\s*PreviewProvider\b"
    r"|struct\s+\w*PreviewHarness\w*\s*:")


def mask_swift_previews(text: str) -> str:
    """`text` with the body of every `#Preview { ... }` and `PreviewProvider` blanked out.

    Preview copy never reaches a device, so flagging it buys nothing and costs the gate its
    credibility: of the first findings the widened patterns above produced, a handful were sample
    strings like `n = 12` and `<day> · <source> · <state>`, written to make a canvas legible. A
    baseline full of those is a baseline nobody reads.
    """
    out = list(text)
    for match in PREVIEW_START_PATTERN.finditer(text):
        i = text.find("{", match.start())
        if i < 0:
            continue
        depth, j = 0, i
        n = len(text)
        while j < n:
            ch = text[j]
            if ch == '"':
                nxt = _skip_swift_string_literal(text, j)
                for k in range(j, min(nxt, n)):
                    if out[k] != "\n":
                        out[k] = " "
                j = nxt
                continue
            if ch == "{":
                depth += 1
            elif ch == "}":
                depth -= 1
                if depth == 0:
                    break
            j += 1
    return "".join(out)


def swift_catalog_pattern(literal: str) -> re.Pattern[str] | None:
    """Turn a Swift source literal into a regex for its compiled catalog key."""
    parts: list[str] = []
    cursor = 0
    i = 0
    found_interpolation = False
    while i < len(literal):
        if literal.startswith("\\(", i):
            found_interpolation = True
            static = swift_unescape(literal[cursor:i]).replace("%", "%%")
            parts.append(re.escape(static))
            depth = 1
            i += 2
            in_string = False
            while i < len(literal) and depth:
                ch = literal[i]
                if in_string:
                    if ch == "\\" and i + 1 < len(literal):
                        i += 2
                        continue
                    if ch == '"':
                        in_string = False
                elif ch == '"':
                    in_string = True
                elif ch == "(":
                    depth += 1
                elif ch == ")":
                    depth -= 1
                i += 1
            parts.append(CATALOG_PLACEHOLDER_PATTERN)
            cursor = i
        else:
            i += 1
    if not found_interpolation:
        return None
    parts.append(re.escape(swift_unescape(literal[cursor:]).replace("%", "%%")))
    return re.compile("^" + "".join(parts) + "$")


def swift_unescape(value: str) -> str:
    """Decode the Swift escapes that can appear in catalog source text."""
    value = re.sub(r"\\u\{([0-9A-Fa-f]+)\}", lambda m: chr(int(m.group(1), 16)), value)
    replacements = {
        r'\"': '"',
        r"\'": "'",
        r"\n": "\n",
        r"\r": "\r",
        r"\t": "\t",
        r"\\": "\\",
    }
    for escaped, decoded in replacements.items():
        value = value.replace(escaped, decoded)
    return value


def swift_catalog_lookup(cat: dict, literal: str) -> dict | None:
    """Find a direct or compiler-normalized String Catalog entry."""
    direct = catalog_lookup(cat, swift_unescape(literal))
    if direct is not None:
        return direct
    pattern = swift_catalog_pattern(literal)
    if pattern is None:
        return None
    for key, entry in cat.get("strings", {}).items():
        if pattern.fullmatch(key):
            return entry
    return None


APPLE_FORMAT_PATTERN = re.compile(
    r"%(?:(?:\d+)\$)?(@|(?:hh|h|ll|l|q|z|t|j)?[diuoxXfFeEgGaAcCsSp])"
)


def _string_units(entry: dict, lang: str) -> list[dict]:
    """Every stringUnit a localization carries — plain value OR plural variations.

    An xcstrings localization is either

        localizations.<lang>.stringUnit

    or, once the string has plural forms,

        localizations.<lang>.variations.plural.<category>.stringUnit

    (device variations nest the same way, and the two can combine). Reading only the FIRST shape makes
    every pluralised entry look untranslated to this gate — so converting a hand-rolled ternary into real
    plural variations would red-flag the string in every language. Walk both shapes.
    """
    loc = (entry.get("localizations", {}) or {}).get(lang) or {}
    units: list[dict] = []
    unit = loc.get("stringUnit")
    if isinstance(unit, dict):
        units.append(unit)

    def walk(node: object) -> None:
        if not isinstance(node, dict):
            return
        for key, value in node.items():
            if key == "stringUnit" and isinstance(value, dict):
                units.append(value)
            elif isinstance(value, dict):
                walk(value)

    walk(loc.get("variations") or {})
    return units


def _is_translated(entry: dict, lang: str) -> bool:
    """True when the localization exists AND every one of its stringUnits is translated — so a plural
    with one category still marked `new` is correctly reported as a gap, not silently accepted."""
    units = _string_units(entry, lang)
    return bool(units) and all(u.get("state") == "translated" for u in units)


def apple_format_gaps(cat: dict, lang: str) -> list[str]:
    """Catalog keys whose localized printf arguments differ from the source."""
    def signature(value: str) -> list[str]:
        return sorted(APPLE_FORMAT_PATTERN.findall(value))

    mismatched = []
    for key, entry in cat.get("strings", {}).items():
        if entry.get("shouldTranslate") is False:
            continue
        # Compare EVERY form independently against the key, never a folded concatenation: folding would
        # make the signature depend on how many plural categories the language HAS (ru/pl carry four,
        # zh one), so a correct translation would read as a format mismatch purely for having more forms.
        # An ABSENT localization is a coverage gap, reported by the missing/allowance counters, and
        # must not be read as a format mismatch. `or [""]` used to make one look like the other: the
        # empty signature differs from any key carrying a specifier. That never showed for the focus
        # languages, which are held at zero missing, and it turned every ratcheted gap in it/ru/pl
        # into a false format failure the moment this check was widened past them.
        values = [u.get("value", "") for u in _string_units(entry, lang)]
        if not values:
            continue
        if any(signature(key) != signature(v) for v in values):
            mismatched.append(key)
    return mismatched


def load_catalog(path: Path) -> dict:
    return json.loads(path.read_text(encoding="utf-8"))


def catalog_lookup(cat: dict, key: str) -> dict | None:
    return cat.get("strings", {}).get(key)


def scan_ios() -> tuple[list[tuple[str, int, str]], dict[str, list[str]]]:
    hardcoded: list[tuple[str, int, str]] = []  # not in any catalog at all
    lang_gaps: dict[str, list[str]] = {lang: [] for lang in LANGS}

    for dirs, catalog_path in CATALOGS:
        cat = load_catalog(catalog_path)
        for base in dirs:
            if not base.exists():
                continue
            for path in sorted(base.rglob("*.swift")):
                # Comments are masked FIRST, and not as housekeeping: a doc comment explaining a
                # caption quotes it, so `COPY_ARGUMENT_PATTERN` read three of them as code — one of
                # them a German word in a comment about why it is not used ("Herzfrequenz").
                text = mask_swift_previews(
                    _mask_comments(path.read_text(encoding="utf-8", errors="replace")))
                literals = list(swift_string_literals(text))
                literals += list(swift_copy_argument_literals(text))
                # Screen files only: see `swift_returned_copy_literals` for why the same shape
                # elsewhere (BLE opcode names, design-system internals) is not copy.
                if "/Screens/" in path.as_posix() or "/Liquid/" in path.as_posix():
                    literals += list(swift_returned_copy_literals(text))
                for offset, literal in literals:
                    if not is_probably_ui_text(literal):
                        continue
                    entry = swift_catalog_lookup(cat, literal)
                    line_no = text.count("\n", 0, offset) + 1
                    rel = path.relative_to(ROOT).as_posix()
                    if entry is None:
                        hardcoded.append((rel, line_no, literal))
                        continue
                    if entry.get("shouldTranslate") is False:
                        continue
                    for lang in LANGS:
                        if not _is_translated(entry, lang):
                            lang_gaps[lang].append(f"{catalog_path.relative_to(ROOT).as_posix()} :: {literal!r}")
    for lang in lang_gaps:
        lang_gaps[lang] = sorted(set(lang_gaps[lang]))
    return hardcoded, lang_gaps


def shipped_apple_langs(cat: dict) -> set[str]:
    """Every non-English localization a catalog actually carries (to spot one nobody offers)."""
    langs: set[str] = set()
    for v in cat.get("strings", {}).values():
        langs |= set((v.get("localizations") or {}).keys())
    return langs - {"en"}


def shipped_android_locale_dirs() -> list[str]:
    """Every `values-<locale>` directory with strings on disk."""
    res = ROOT / "android/app/src/main/res"
    return sorted(d.name for d in res.glob("values-*") if (d / "strings.xml").exists())


# ---------------------------------------------------------------------------
# Catalogs the per-key model reads
# ---------------------------------------------------------------------------

#: Catalogs with no source folder to scan for literals, audited for coverage, format and echoes like the
#: others. The App Shortcuts phrases are read by the system rather than by a `Text(...)`.
EXTRA_CATALOGS = [ROOT / "StrandiOS/Resources/AppShortcuts.xcstrings"]

#: The score names in the app language: a second table overriding some keys of its base catalog while the
#: wearer's switch is on (commit 049de67). Not a catalog to complete: it carries only the languages that
#: have native score names, German so far (decision E2 in docs/fork/I18N_CI_PLAN.md). Its keys mark the
#: "score-name" context of the glossary: where they appear, Recovery, Strain and Sleep are names.
SCORE_NAME_TABLES = {
    "Strand/Resources/Localizable.xcstrings": "Strand/Resources/ScoreNames.xcstrings",
    "StrandiOSWidgets/Localizable.xcstrings": "StrandiOSWidgets/ScoreNames.xcstrings",
}

#: Where `String(localized:)` in the shared core resolves: the app's main catalog on Apple, and the
#: tables the Android build splits from these two (`buildCoreLocalization` in android/app/build.gradle.kts).
CORE_CATALOGS = [
    ROOT / "Strand/Resources/Localizable.xcstrings",
    ROOT / "Packages/StrandDesign/Sources/StrandDesign/Resources/Localizable.xcstrings",
]


def audited_catalogs() -> list[Path]:
    """Every String Catalog the gate holds to full coverage, each once."""
    out: list[Path] = []
    for _dirs, path in CATALOGS:
        if path not in out:
            out.append(path)
    for path in EXTRA_CATALOGS:
        if path not in out:
            out.append(path)
    return out


def _rel(path: Path) -> str:
    try:
        return path.relative_to(ROOT).as_posix()
    except ValueError:
        return path.as_posix()


_CATALOG_CACHE: dict[Path, dict] = {}


def cached_catalog(path: Path) -> dict:
    """A parsed catalog, read once per run (the main one is 23 MB)."""
    if path not in _CATALOG_CACHE:
        _CATALOG_CACHE[path] = load_catalog(path)
    return _CATALOG_CACHE[path]


def score_name_keys(catalog_rel: str) -> set[str]:
    table = SCORE_NAME_TABLES.get(catalog_rel)
    if not table or not (ROOT / table).is_file():
        return set()
    return set(cached_catalog(ROOT / table).get("strings", {}))


#: The 2026-12-07 rename: catalog keys kept the old score names, the English values took WHOOP's.
SCORE_RENAMES = {"Charge": "Recovery", "Effort": "Strain", "Rest": "Sleep"}
_SCORE_OLD_NAME = re.compile(r"\b(" + "|".join(SCORE_RENAMES) + r")\b")


def is_renamed_score_sentence(key: str, english: str) -> bool:
    """Whether an English value is its key with the old score names replaced by the new ones, which marks
    a score-name sentence in a catalog that has no ScoreNames table (the watch, the complications)."""
    return english != key and _SCORE_OLD_NAME.sub(lambda m: SCORE_RENAMES[m.group(1)], key) == english


def is_android_score_name(name: str, english: str, base: dict) -> bool:
    """An Android score-name string: it has a `__native` twin, or its resource name carries an old score
    name (`jb_outcome_charge`) and its English the new one."""
    if (name + NATIVE_SUFFIX) in base:
        return True
    tokens = set(name.split("_"))
    return any(old.lower() in tokens and re.search(r"\b" + new + r"\b", english)
               for old, new in SCORE_RENAMES.items())


# ---------------------------------------------------------------------------
# Units: one translation of one key in one language, per variation
# ---------------------------------------------------------------------------
#
# A unit is the smallest thing a translation can get wrong: one leaf `stringUnit` of a String Catalog
# entry (plain, or one plural / device / substitution form), or one Android `<string>`, plural quantity
# or array item. Every rule below speaks in units, so the backlog and the allowlist name exactly the
# form that still reads English, never a count.

#: printf-style placeholders on both platforms, plus String Catalog substitution tokens (`%#@arg@`) and
#: App Intents parameters (`${applicationName}`). Stripped before deciding whether text has words.
PLACEHOLDER_PATTERN = re.compile(
    r"%%|%#@\w+@|\$\{\w+\}"
    r"|%(?:\d+\$)?[-+ 0#']*(?:\d+|\*)?(?:\.\d+|\.\*)?(?:hh|h|ll|l|q|z|t|j|L)?[@diuoxXfFeEgGaAcCsSp]"
)
_LETTER = re.compile(r"[^\W\d_]")


def strip_placeholders(text: str) -> str:
    return PLACEHOLDER_PATTERN.sub(" ", text)


def _norm(text: str, keep_case: bool = False) -> str:
    """Comparison form: positional indices dropped (`%1$@` is `%@`), whitespace collapsed, case folded
    unless `keep_case`."""
    folded = " ".join(re.sub(r"%(\d+)\$", "%", text).split())
    return folded if keep_case else folded.casefold()


@dataclass(frozen=True)
class Unit:
    catalog: str            # repo-relative catalog path, or ANDROID_CATALOG
    key: str                # catalog key, or Android resource name
    lang: str               # catalog language code (`zh-Hans`), also for Android
    variation: str          # "" plain; "plural.one", "device.iphone.plural.other", "item.2", ...
    value: str              # the translation as displayed
    english: str            # the English text this form shows
    state: str              # stringUnit state ("translated" for Android)
    score_context: bool     # the key is one of the score names' sentences (see SCORE_NAME_TABLES)
    comment: str = ""

    @property
    def ident(self) -> tuple[str, str, str, str]:
        return (self.catalog, self.lang, self.key, self.variation)


def leaf_units(node: object, path: tuple[str, ...] = ()):
    """(variation path, stringUnit) for every leaf under one localization."""
    if not isinstance(node, dict):
        return
    unit = node.get("stringUnit")
    if isinstance(unit, dict):
        yield path, unit
    for kind, variants in (node.get("variations") or {}).items():
        if isinstance(variants, dict):
            for name, sub in variants.items():
                yield from leaf_units(sub, path + (kind, name))
    for name, sub in (node.get("substitutions") or {}).items():
        yield from leaf_units(sub, path + ("substitutions", name))


def english_forms(key: str, entry: dict) -> dict[tuple[str, ...], str]:
    en = (entry.get("localizations") or {}).get("en")
    return {path: unit.get("value", key) for path, unit in leaf_units(en)} if en else {}


def english_for(key: str, forms: dict[tuple[str, ...], str], path: tuple[str, ...]) -> str:
    """The English a form shows: the same English form, else English `other` of the same plural, else
    English's plain value, else the key (a catalog without an `en` localization shows the key)."""
    if path in forms:
        return forms[path]
    if path and path[:-1] + ("other",) in forms:
        return forms[path[:-1] + ("other",)]
    if () in forms:
        return forms[()]
    return key


def catalog_units(catalog_rel: str, cat: dict, langs: list[str], score_keys: set[str] = frozenset()):
    """Every target-language unit of one catalog (entries marked shouldTranslate=false skipped)."""
    for key, entry in (cat.get("strings") or {}).items():
        if entry.get("shouldTranslate") is False:
            continue
        forms = english_forms(key, entry)
        comment = entry.get("comment", "") or ""
        localizations = entry.get("localizations") or {}
        score = key in score_keys or any(is_renamed_score_sentence(key, english) for english in forms.values())
        for lang in langs:
            for path, unit in leaf_units(localizations.get(lang)):
                yield Unit(catalog_rel, key, lang, ".".join(path), unit.get("value", ""),
                           english_for(key, forms, path), unit.get("state", "translated") or "translated",
                           score, comment)


_ANDROID_UNESCAPES = {"n": "\n", "t": "\t", "'": "'", '"': '"', "@": "@", "?": "?", "\\": "\\"}


def android_unescape(raw: str) -> str:
    """Display text of a resource value: AAPT's surrounding quotes and backslash escapes resolved."""
    text = raw.strip()
    if len(text) >= 2 and text.startswith('"') and text.endswith('"'):
        text = text[1:-1]
    out, i = [], 0
    while i < len(text):
        ch = text[i]
        if ch == "\\" and i + 1 < len(text):
            nxt = text[i + 1]
            if nxt == "u" and re.fullmatch(r"[0-9A-Fa-f]{4}", text[i + 2:i + 6] or ""):
                out.append(chr(int(text[i + 2:i + 6], 16)))
                i += 6
                continue
            out.append(_ANDROID_UNESCAPES.get(nxt, nxt))
            i += 2
            continue
        out.append(ch)
        i += 1
    return "".join(out)


def android_units(base: dict[str, AndroidEntry], locales: dict[str, dict[str, AndroidEntry]]):
    """Every translated Android form of every offered language, in the same shape as catalog units."""
    for lang, entries in locales.items():
        for name, entry in entries.items():
            source = base.get(name)
            if source is None:
                continue
            score = is_android_score_name(name, android_unescape(next(iter(source.forms.values()), "")), base)
            for variation, raw in entry.forms.items():
                english = source.forms.get(variation)
                if english is None and variation.startswith("plural."):
                    english = source.forms.get("plural.other", next(iter(source.forms.values()), ""))
                if english is None:
                    continue
                yield Unit(ANDROID_CATALOG, name, lang, variation, android_unescape(raw),
                           android_unescape(english), "translated", score)


def is_echo(unit: Unit) -> bool:
    """A translated form that reads exactly as its English, and the English has a letter to translate.

    Compared with the English VALUE, not the key: a key whose English was reworded (the score names,
    `Charge` showing "Recovery") is an echo when the translation repeats the new English. Positional
    indices and runs of whitespace do not matter ("%1$@ is open" and "%@ is open" are the same English).
    Case matters in a Latin-script language, where a translator's capitalisation is a decision (German
    "1 Minute" for "1 minute"), and is ignored in any other script, where Latin letters of any case are
    left-over English ("sauna" in Russian). Text whose
    English is only placeholders, numbers, punctuation and symbols ("%@ · %lld", "100%") has nothing to
    translate and is never an echo. A single word is checked like a sentence: "Settings" left in English
    is as visible as a paragraph.
    """
    if unit.state not in ("translated", ""):
        return False    # an untranslated state is a coverage gap, reported there
    if _norm(unit.value, unit.lang in LATIN_LANGS) != _norm(unit.english, unit.lang in LATIN_LANGS):
        return False
    return bool(_LETTER.search(strip_placeholders(unit.english)))


# ---------------------------------------------------------------------------
# Glossary: which terms keep their English form, per language
# ---------------------------------------------------------------------------

GLOSSARY_PATH = ROOT / "docs/fork/i18n/glossary.json"
GLOSSARY_FIELDS = {"term", "spellings", "kind", "context", "all", "note", "native"}
GLOSSARY_KINDS = {"brand", "unit", "term", "product", "score", "name"}
GLOSSARY_CONTEXTS = {"score-name"}


@dataclass
class GlossaryTerm:
    term: str
    spellings: tuple[str, ...]
    kind: str
    context: str | None
    renderings: dict[str, str]
    note: str = ""

    def alternatives(self, lang: str) -> list[str]:
        """The accepted renderings in a language (`a|b` while a choice is open); "keep" is the term itself."""
        rendering = self.renderings.get(lang)
        if rendering is None:
            return []
        return [self.term if alt.strip() == "keep" else alt.strip() for alt in rendering.split("|") if alt.strip()]

    def keeps(self, lang: str) -> bool:
        """Whether the term may stay in its English form in this language."""
        spellings = {s.casefold() for s in self.spellings}
        return any(alt.casefold() in spellings for alt in self.alternatives(lang))

    def rendering(self, lang: str) -> str | None:
        alternatives = self.alternatives(lang)
        return "|".join(alternatives) if alternatives else None


class Glossary:
    def __init__(self, terms: list[GlossaryTerm], problems: list[str] | None = None):
        self.terms = terms
        self.problems = problems or []
        self._keep_cache: dict[tuple[str, bool], re.Pattern[str] | None] = {}

    @classmethod
    def from_json(cls, data: dict, langs: list[str]) -> "Glossary":
        terms: list[GlossaryTerm] = []
        problems: list[str] = []
        seen: set[tuple[str, str | None]] = set()
        for index, raw in enumerate(data.get("terms") or []):
            where = f"glossary term #{index + 1}"
            term = raw.get("term") if isinstance(raw, dict) else None
            if not isinstance(term, str) or not term.strip():
                problems.append(f"{where}: needs a non-empty `term`")
                continue
            where = f"glossary term {term!r}"
            kind = raw.get("kind")
            if kind not in GLOSSARY_KINDS:
                problems.append(f"{where}: `kind` must be one of {sorted(GLOSSARY_KINDS)}")
            context = raw.get("context")
            if context is not None and context not in GLOSSARY_CONTEXTS:
                problems.append(f"{where}: unknown `context` {context!r}")
            if (term, context) in seen:
                problems.append(f"{where}: listed twice")
            seen.add((term, context))
            unknown = set(raw) - GLOSSARY_FIELDS - set(langs)
            if unknown:
                problems.append(f"{where}: unknown field(s) {sorted(unknown)}: not an offered language")
            renderings = {}
            for lang in langs:
                value = raw.get(lang, raw.get("all"))
                if not isinstance(value, str) or not value.strip():
                    problems.append(f"{where}: no rendering for {lang} (a word, or \"keep\")")
                    continue
                renderings[lang] = value
            spellings = tuple(raw.get("spellings") or [term])
            if term not in spellings:
                spellings = (term,) + spellings
            terms.append(GlossaryTerm(term, spellings, kind or "", context, renderings, raw.get("note", "")))
        return cls(terms, problems)

    def _keep_pattern(self, lang: str, score_context: bool) -> re.Pattern[str] | None:
        cache_key = (lang, score_context)
        if cache_key not in self._keep_cache:
            spellings = sorted({
                spelling
                for term in self.terms
                if term.keeps(lang) and (term.context is None or (term.context == "score-name" and score_context))
                for spelling in term.spellings
            }, key=len, reverse=True)
            self._keep_cache[cache_key] = re.compile(
                r"(?<![^\W_])(?:" + "|".join(re.escape(s) for s in spellings) + r")(?![^\W_])"
            ) if spellings else None
        return self._keep_cache[cache_key]

    def covers(self, english: str, lang: str, score_context: bool = False) -> bool:
        """Whether English text is made only of terms that stay English in `lang` (plus placeholders,
        numbers and punctuation), so an identical translation is correct."""
        rest = strip_placeholders(english)
        pattern = self._keep_pattern(lang, score_context)
        if pattern is not None:
            rest = pattern.sub(" ", rest)
        return not _LETTER.search(rest)

    def terms_in(self, english: str, score_context: bool = False) -> list[GlossaryTerm]:
        found = []
        for term in self.terms:
            if term.context == "score-name" and not score_context:
                continue
            if any(re.search(r"(?<![^\W_])" + re.escape(s) + r"(?![^\W_])", english) for s in term.spellings):
                found.append(term)
        return found


def load_glossary(path: Path | None = None) -> Glossary:
    path = path or GLOSSARY_PATH
    if not path.is_file():
        return Glossary([], [f"{_rel(path)} is missing"])
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except json.JSONDecodeError as error:
        return Glossary([], [f"{_rel(path)} is not valid JSON: {error}"])
    return Glossary.from_json(data, LANGS)


# ---------------------------------------------------------------------------
# Allowlist: reasoned exceptions, per key
# ---------------------------------------------------------------------------

ALLOW_PATH = ROOT / "Tools/i18n_allow.json"
#: Why an English form may stand in a translation. Anything else is a missing translation.
ALLOW_KINDS = {
    "brand": "a brand or product name",
    "unit": "a unit or symbol",
    "term": "a technical term or acronym the language uses as is",
    "name": "a proper name (a person, a technique, a place, a title)",
    "cognate": "the English word is also the right word in this language",
    "code": "a code identifier, URL, hex value or sample that is shown verbatim",
    "owner": "an owner decision (name it in the reason)",
}
CORE_EXEMPT_KINDS = {"prompt", "developer", "data", "table"}


@dataclass(frozen=True)
class AllowEntry:
    catalog: str
    key: str
    langs: frozenset[str] | None    # None: every language
    variation: str | None           # None: every variation
    kind: str
    reason: str

    def matches(self, unit: Unit) -> bool:
        return ((self.langs is None or unit.lang in self.langs)
                and (self.variation is None or self.variation == unit.variation))


class Allowlist:
    def __init__(self) -> None:
        self.echo: dict[tuple[str, str], list[AllowEntry]] = {}
        self.stale: dict[tuple[str, str], str] = {}
        self.core_files: dict[str, tuple[str, str]] = {}
        self.problems: list[str] = []

    @property
    def echo_entries(self) -> list[AllowEntry]:
        return [entry for entries in self.echo.values() for entry in entries]

    def allows(self, unit: Unit) -> AllowEntry | None:
        for entry in self.echo.get((unit.catalog, unit.key), ()):
            if entry.matches(unit):
                return entry
        return None

    @classmethod
    def from_json(cls, data: dict, langs: list[str]) -> "Allowlist":
        allow = cls()
        for index, raw in enumerate(data.get("echo") or []):
            where = f"echo allowance #{index + 1}"
            if not isinstance(raw, dict) or not isinstance(raw.get("catalog"), str) or not isinstance(raw.get("key"), str):
                allow.problems.append(f"{where}: needs `catalog` and `key`")
                continue
            where = f"echo allowance {raw['catalog']} :: {raw['key']!r}"
            lang = raw.get("lang", "*")
            if lang == "*":
                entry_langs = None
            else:
                entry_langs = frozenset([lang] if isinstance(lang, str) else lang)
                unknown = sorted(entry_langs - set(langs))
                if unknown:
                    allow.problems.append(f"{where}: unknown language(s) {unknown}")
            kind = raw.get("kind")
            if kind not in ALLOW_KINDS:
                allow.problems.append(f"{where}: `kind` must be one of {sorted(ALLOW_KINDS)}")
            reason = raw.get("reason")
            if not isinstance(reason, str) or len(reason.strip()) < 3:
                allow.problems.append(f"{where}: needs a `reason`")
            entry = AllowEntry(raw["catalog"], raw["key"], entry_langs, raw.get("variation"), kind or "",
                               reason or "")
            allow.echo.setdefault((entry.catalog, entry.key), []).append(entry)
        for index, raw in enumerate(data.get("stale") or []):
            if not isinstance(raw, dict) or not raw.get("catalog") or "key" not in raw or not raw.get("reason"):
                allow.problems.append(f"stale allowance #{index + 1}: needs `catalog`, `key` and `reason`")
                continue
            allow.stale[(raw["catalog"], raw["key"])] = raw["reason"]
        for index, raw in enumerate(data.get("core") or []):
            if (not isinstance(raw, dict) or not raw.get("file") or raw.get("kind") not in CORE_EXEMPT_KINDS
                    or not raw.get("reason")):
                allow.problems.append(f"core exemption #{index + 1}: needs `file`, `kind` "
                                      f"(one of {sorted(CORE_EXEMPT_KINDS)}) and `reason`")
                continue
            allow.core_files[raw["file"]] = (raw["kind"], raw["reason"])
        return allow


def load_allowlist(path: Path | None = None) -> Allowlist:
    path = path or ALLOW_PATH
    if not path.is_file():
        return Allowlist()
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except json.JSONDecodeError as error:
        allow = Allowlist()
        allow.problems.append(f"{_rel(path)} is not valid JSON: {error}")
        return allow
    return Allowlist.from_json(data, LANGS)


# ---------------------------------------------------------------------------
# Backlog: today's echoes and Android gaps, per key, may only shrink
# ---------------------------------------------------------------------------

BACKLOG_PATH = ROOT / "Tools/i18n_backlog.json"
#: (section, catalog, lang, key, variation); section is "echo" or "missing".
BacklogKey = tuple[str, str, str, str, str]
BACKLOG_SECTIONS = ("echo", "missing")
BACKLOG_ABOUT = [
    "Translations that still read as English on the day the per-key gate started, and Android strings",
    "an offered language lacks. One entry per catalog, language, key and variation; nothing else is",
    "allowed to read English (Tools/i18n_audit.py). This file may only SHRINK: the gate fails on an",
    "entry that is not in the base commit's copy, and on an entry that is fixed but still listed",
    "(`python3 Tools/i18n_audit.py --prune` drops those). Work list for a language:",
    "`python3 Tools/i18n_audit.py --backlog-export <lang>`; apply with Tools/i18n_apply.py.",
    "An entry is a key, or [key, variation] for one plural/device form or Android plural/array item.",
]


def parse_backlog(data: dict) -> set[BacklogKey]:
    out: set[BacklogKey] = set()
    for section in BACKLOG_SECTIONS:
        for catalog, by_lang in (data.get(section) or {}).items():
            for lang, items in (by_lang or {}).items():
                for item in items or []:
                    if isinstance(item, str):
                        out.add((section, catalog, lang, item, ""))
                    elif isinstance(item, list) and len(item) == 2:
                        out.add((section, catalog, lang, item[0], item[1]))
    return out


def dump_backlog(entries: set[BacklogKey]) -> str:
    """The backlog in a diff-friendly form: one entry per line, sorted, stable."""
    lines = ["{", '  "about": ' + json.dumps(BACKLOG_ABOUT, ensure_ascii=False) + ","]
    sections = []
    for section in BACKLOG_SECTIONS:
        tree: dict[str, dict[str, list[tuple[str, str]]]] = {}
        for sec, catalog, lang, key, variation in entries:
            if sec == section:
                tree.setdefault(catalog, {}).setdefault(lang, []).append((key, variation))
        catalog_blocks = []
        for catalog in sorted(tree):
            lang_blocks = []
            for lang in sorted(tree[catalog]):
                items = sorted(set(tree[catalog][lang]))
                rendered = [
                    "        " + json.dumps(key if not variation else [key, variation], ensure_ascii=False)
                    for key, variation in items
                ]
                lang_blocks.append(f"      {json.dumps(lang)}: [\n" + ",\n".join(rendered) + "\n      ]")
            catalog_blocks.append(f"    {json.dumps(catalog)}: {{\n" + ",\n".join(lang_blocks) + "\n    }")
        body = ("{\n" + ",\n".join(catalog_blocks) + "\n  }") if catalog_blocks else "{}"
        sections.append(f'  "{section}": {body}')
    lines.append(",\n".join(sections))
    lines.append("}")
    return "\n".join(lines) + "\n"


def load_backlog(path: Path | None = None) -> set[BacklogKey]:
    path = path or BACKLOG_PATH
    if not path.is_file():
        return set()
    return parse_backlog(json.loads(path.read_text(encoding="utf-8")))


def write_backlog(entries: set[BacklogKey], path: Path | None = None) -> None:
    (path or BACKLOG_PATH).write_text(dump_backlog(entries), encoding="utf-8")


def git_show(base_ref: str, path: Path) -> str | None:
    """`path` as it is in `base_ref`, or None when the base has no such file."""
    result = subprocess.run(["git", "-C", str(ROOT), "show", f"{base_ref}:{_rel(path)}"],
                            capture_output=True, text=True)
    return result.stdout if result.returncode == 0 else None


def base_is_readable(base_ref: str) -> bool:
    result = subprocess.run(["git", "-C", str(ROOT), "rev-parse", "--verify", "--quiet", f"{base_ref}^{{commit}}"],
                            capture_output=True, text=True)
    return result.returncode == 0


# ---------------------------------------------------------------------------
# Classification: every echo and gap is explained, or it fails
# ---------------------------------------------------------------------------


@dataclass(frozen=True)
class Missing:
    catalog: str
    lang: str
    key: str
    variation: str = ""

    @property
    def backlog_key(self) -> BacklogKey:
        return ("missing", self.catalog, self.lang, self.key, self.variation)


@dataclass
class Classification:
    echoes: list[Unit]
    by_glossary: list[Unit]
    by_allow: list[tuple[Unit, AllowEntry]]
    needs_backlog: dict[BacklogKey, object]     # key -> the Unit or Missing it stands for
    new: list[object]                           # Units and Missings the backlog does not cover
    fixed: set[BacklogKey]                      # backlog entries nothing needs any more
    unused_allow: list[AllowEntry]


def classify(units, missing: list[Missing], glossary: Glossary, allow: Allowlist,
             backlog: set[BacklogKey]) -> Classification:
    echoes, by_glossary, by_allow = [], [], []
    needs: dict[BacklogKey, object] = {}
    used: set[int] = set()
    for unit in units:
        if not is_echo(unit):
            continue
        echoes.append(unit)
        if glossary.covers(unit.english, unit.lang, unit.score_context):
            by_glossary.append(unit)
            continue
        entry = allow.allows(unit)
        if entry is not None:
            by_allow.append((unit, entry))
            used.add(id(entry))
            continue
        needs[("echo",) + unit.ident] = unit
    for item in missing:
        needs[item.backlog_key] = item
    new = [item for key, item in needs.items() if key not in backlog]
    fixed = backlog - set(needs)
    unused = [entry for entry in allow.echo_entries if id(entry) not in used]
    return Classification(echoes, by_glossary, by_allow, needs, new, fixed, unused)


def apple_missing(catalog_rel: str, cat: dict, langs: list[str]) -> list[Missing]:
    return [
        Missing(catalog_rel, lang, key)
        for key, entry in (cat.get("strings") or {}).items()
        if entry.get("shouldTranslate") is not False
        for lang in langs
        if not _is_translated(entry, lang)
    ]


def android_missing() -> list[Missing]:
    return [Missing(ANDROID_CATALOG, lang, key)
            for lang, keys in android_strings_xml_gaps().items() for key in sorted(keys)]


def collect_units(langs: list[str] | None = None) -> list[Unit]:
    """Every unit of every audited catalog and every offered Android language."""
    langs = LANGS if langs is None else langs
    units: list[Unit] = []
    for path in audited_catalogs():
        if not path.is_file():
            continue
        rel = _rel(path)
        units.extend(catalog_units(rel, cached_catalog(path), langs, score_name_keys(rel)))
    base = _android_base()
    if base:
        locales = {}
        for lang, locale_dir in ANDROID_LOCALE_DIRS.items():
            if lang in langs and (ANDROID_RES / locale_dir).is_dir():
                locales[lang] = android_entries(ANDROID_RES / locale_dir)
        units.extend(android_units(base, locales))
    return units


def collect_missing(langs: list[str] | None = None) -> list[Missing]:
    langs = LANGS if langs is None else langs
    missing: list[Missing] = []
    for path in audited_catalogs():
        if path.is_file():
            missing.extend(apple_missing(_rel(path), cached_catalog(path), langs))
    missing.extend(m for m in android_missing() if m.lang in langs)
    return missing


def current_classification() -> Classification:
    return classify(collect_units(), collect_missing(), load_glossary(), load_allowlist(), load_backlog())


# ---------------------------------------------------------------------------
# Source literals: what the code can still look up (stale entries, core keys)
# ---------------------------------------------------------------------------

_SWIFT_ESCAPES = {"n": "\n", "t": "\t", "r": "\r", "0": "\0", "\\": "\\", '"': '"', "'": "'"}
#: Marks an interpolation (`\(x)` in Swift, `${x}` in Kotlin) inside a decoded literal.
INTERPOLATION = "\x00"


def _swift_interpolation_end(text: str, i: int) -> int:
    """`text[i]` is the `(` after a backslash; the index just past its matching `)`."""
    depth = 0
    while i < len(text):
        ch = text[i]
        if ch == '"':
            _value, i = _scan_swift_literal(text, i)
            continue
        if ch == "(":
            depth += 1
        elif ch == ")":
            depth -= 1
            if depth == 0:
                return i + 1
        i += 1
    return len(text)


def _scan_swift_literal(text: str, i: int, hashes: int = 0) -> tuple[str, int]:
    """Decode the literal whose opening quote is `text[i]`: (value, index past the closing delimiter).

    Escapes are resolved and every interpolation becomes INTERPOLATION, so the value can be compared with
    a catalog key whose placeholders are mapped the same way. Handles `#"raw"#` and `\"\"\"` blocks, whose
    indentation is removed the way the compiler removes it.
    """
    n = len(text)
    multiline = text.startswith('"""', i)
    close = ('"""' if multiline else '"') + "#" * hashes
    escape = "\\" + "#" * hashes
    j = i + (3 if multiline else 1)
    out: list[str] = []
    while j < n:
        if text.startswith(close, j):
            j += len(close)
            break
        if not multiline and text[j] == "\n":
            break
        if text.startswith(escape, j) and j + len(escape) < n:
            k = j + len(escape)
            c = text[k]
            if c == "(":
                out.append(INTERPOLATION)
                j = _swift_interpolation_end(text, k)
                continue
            if c == "u" and text.startswith("{", k + 1):
                end = text.find("}", k)
                try:
                    out.append(chr(int(text[k + 2:end], 16)))
                except ValueError:
                    pass
                j = end + 1
                continue
            if multiline and c == "\n":
                out.append("\x01\n")      # line continuation, joined after the indentation is removed
                j = k + 1
                continue
            out.append(_SWIFT_ESCAPES.get(c, c))
            j = k + 1
            continue
        out.append(text[j])
        j += 1
    value = "".join(out)
    if multiline:
        if value.startswith("\n"):
            value = value[1:]
        lines = value.split("\n")
        indent = lines[-1] if lines and not lines[-1].strip() else ""
        body = lines[:-1] if lines and not lines[-1].strip() else lines
        value = "\n".join(line[len(indent):] if line.startswith(indent) else line.lstrip() for line in body)
        value = value.replace("\x01\n", "").replace("\x01", "")
    return value, j


def swift_literals(text: str):
    """(offset, decoded value) for every string literal in Swift source; comments are skipped."""
    i, n = 0, len(text)
    while i < n:
        ch = text[i]
        if ch == "/" and text.startswith("//", i):
            end = text.find("\n", i)
            i = n if end < 0 else end
            continue
        if ch == "/" and text.startswith("/*", i):
            depth = 0
            while i < n:
                if text.startswith("/*", i):
                    depth += 1
                    i += 2
                elif text.startswith("*/", i):
                    depth -= 1
                    i += 2
                    if depth == 0:
                        break
                else:
                    i += 1
            continue
        if ch == "#" and i + 1 < n and text[i + 1] in '#"':
            k = i
            while k < n and text[k] == "#":
                k += 1
            if k < n and text[k] == '"':
                value, j = _scan_swift_literal(text, k, k - i)
                yield i, value
                i = j
                continue
        if ch == '"':
            value, j = _scan_swift_literal(text, i)
            yield i, value
            i = j
            continue
        i += 1


_KOTLIN_LITERAL = re.compile(r'"""(.*?)"""|"((?:[^"\\\n]|\\.)*)"', re.S)


def kotlin_literals(text: str):
    for match in _KOTLIN_LITERAL.finditer(text):
        raw = match.group(1) if match.group(1) is not None else match.group(2)
        value = re.sub(r"\$\{[^}]*\}|\$[A-Za-z_]\w*", INTERPOLATION, raw)
        yield match.start(), android_unescape(value) if match.group(2) is not None else value


def key_shape(key: str) -> str:
    """A catalog key with each placeholder as INTERPOLATION and `%%` as `%`, the form an interpolated
    source literal decodes to."""
    return PLACEHOLDER_PATTERN.sub(lambda m: "%" if m.group(0) == "%%" else INTERPOLATION, key)


#: Translation tables, not consumers: a key listed there is looked up by nobody at run time.
REFERENCE_EXCLUDED = ("docs/", "Tools/translations/", "Tools/translate-", "Tools/i18n/", "Tools/i18n_",
                      "android/app/src/test/resources/core_parity/")


class SourceIndex:
    """Every string literal of the tracked source, to answer "does anything still spell this key?"."""

    def __init__(self) -> None:
        self.plain: dict[str, set[str]] = {}
        self.shapes: dict[str, set[str]] = {}

    def add(self, value: str, origin: str) -> None:
        target = self.shapes if INTERPOLATION in value else self.plain
        target.setdefault(value, set()).add(origin)

    def references(self, key: str) -> set[str]:
        found = set(self.plain.get(key, ()))
        shape = key_shape(key)
        found |= self.shapes.get(shape, set())
        if shape != key:
            found |= self.plain.get(shape, set())
        return found

    @classmethod
    def build(cls, kinds: tuple[str, ...] = ("swift",)) -> "SourceIndex":
        import ast
        index = cls()
        for rel in tracked_files():
            if rel.startswith(REFERENCE_EXCLUDED) or "/.build/" in rel:
                continue
            path = ROOT / rel
            suffix = path.suffix
            try:
                if suffix == ".swift" and "swift" in kinds:
                    for _offset, value in swift_literals(path.read_text(encoding="utf-8", errors="replace")):
                        index.add(value, rel)
                elif suffix in {".kt", ".kts", ".gradle"} and "kotlin" in kinds:
                    for _offset, value in kotlin_literals(path.read_text(encoding="utf-8", errors="replace")):
                        index.add(value, rel)
                elif suffix == ".py" and "python" in kinds:
                    tree = ast.parse(path.read_text(encoding="utf-8"))
                    for node in ast.walk(tree):
                        if isinstance(node, ast.Constant) and isinstance(node.value, str):
                            index.add(node.value, rel)
                elif suffix == ".json" and "json" in kinds and "/Resources/" in f"/{rel}":
                    stack = [json.loads(path.read_text(encoding="utf-8"))]
                    while stack:
                        node = stack.pop()
                        if isinstance(node, str):
                            index.add(node, rel)
                        elif isinstance(node, list):
                            stack.extend(node)
                        elif isinstance(node, dict):
                            stack.extend(node.keys())
                            stack.extend(node.values())
            except (OSError, SyntaxError, ValueError):
                continue
        return index


def tracked_files() -> list[str]:
    """Tracked files plus untracked ones that are not ignored, so work not yet committed still counts as a
    reference."""
    result = subprocess.run(["git", "-C", str(ROOT), "ls-files", "--cached", "--others", "--exclude-standard"],
                            capture_output=True, text=True)
    if result.returncode == 0 and result.stdout.strip():
        return [line for line in result.stdout.splitlines() if line]
    return [p.relative_to(ROOT).as_posix() for p in ROOT.rglob("*") if p.is_file() and ".git" not in p.parts]


# ---------------------------------------------------------------------------
# Stale catalog entries (Ü9)
# ---------------------------------------------------------------------------


@dataclass(frozen=True)
class StaleVerdict:
    catalog: str
    key: str
    status: str         # "swift" (still spelled in Swift), "allowed", "unreferenced"
    detail: str


def stale_entries() -> list[tuple[str, str]]:
    out = []
    for path in audited_catalogs():
        if not path.is_file():
            continue
        for key, entry in (cached_catalog(path).get("strings") or {}).items():
            if entry.get("extractionState") == "stale":
                out.append((_rel(path), key))
    return out


def classify_stale(entries: list[tuple[str, str]], index: SourceIndex, allow: Allowlist) -> list[StaleVerdict]:
    """A stale entry is fine while Swift still spells its key (the package sources Xcode's extraction does
    not see, or a literal handed to a lookup outside a localizing call), or while the allowlist names a
    reason. Anything else is an entry no code can reach: dead weight that hides real echoes."""
    verdicts = []
    for catalog, key in entries:
        refs = index.references(key)
        swift_refs = sorted(r for r in refs if r.endswith(".swift"))
        if swift_refs:
            verdicts.append(StaleVerdict(catalog, key, "swift", swift_refs[0]))
        elif (catalog, key) in allow.stale:
            verdicts.append(StaleVerdict(catalog, key, "allowed", allow.stale[(catalog, key)]))
        else:
            verdicts.append(StaleVerdict(catalog, key, "unreferenced", ", ".join(sorted(refs)[:2])))
    return verdicts


def write_catalog(path: Path, catalog: dict) -> None:
    """Write a String Catalog exactly as Xcode does (two-space indent, `" : "`, UTF-8, trailing newline);
    a load and write of an untouched catalog is byte-identical."""
    path.write_text(json.dumps(catalog, indent=2, ensure_ascii=False, separators=(",", " : ")) + "\n",
                    encoding="utf-8")


# ---------------------------------------------------------------------------
# The shared core (Q5): displayable English must go through the catalog
# ---------------------------------------------------------------------------

CORE_PACKAGES = ("StrandCore", "StrandAnalytics", "StrandTraining", "StrandImport", "NoopCoreJNI")
CORE_BASELINE_PATH = ROOT / "Tools/i18n_core_baseline.json"
#: A file whose literals never reach a screen: `// i18n: prompt` (model prompts), `developer` (errors and
#: diagnostics for developers), `data` (input to match, not output), `table` (carries its own wording per
#: language). Must stand alone on a line within the first 40 lines.
CORE_FILE_MARKER = re.compile(r"^\s*//\s*i18n:\s*(prompt|developer|data|table)\b", re.M)
#: `// i18n: ignore <why>` on the literal's line or the line above it.
CORE_LINE_MARKER = re.compile(r"//\s*i18n:\s*ignore\b")
_CORE_LOCALIZED_CONTEXT = re.compile(
    r"(?:\bString\s*\(\s*localized:|\blocalized:|\bLocalizedStringResource\s*\(|\bLocalizationValue\s*\("
    r"|\bNSLocalizedString\s*\()\s*\Z")
_CORE_NOT_COPY_CONTEXT = re.compile(r"(?:\bdefaultValue:|\bcomment:)\s*\Z")
_CORE_LOG_CALL = re.compile(
    r"\b(?:print|debugPrint|NSLog|os_log|fatalError|precondition|preconditionFailure|assert|assertionFailure"
    r"|dump|trace)\s*\("
    r"|\b(?:logger|log|Log|Logger|signposter)\s*\.\s*\w+\s*\("
    r"|\.(?:debug|info|notice|warning|error|fault|critical)\s*\(")
_SQL_START = re.compile(r"(?:SELECT|INSERT|UPDATE|DELETE|CREATE|ALTER|DROP|WITH|PRAGMA|REPLACE)\b")


def core_source_files() -> list[Path]:
    """The core packages' own Swift sources. NoopCoreJNI's `Shared/` files are symlinks into `Strand/`,
    which the app scan already covers, so they are not counted twice."""
    out = []
    for package in CORE_PACKAGES:
        for path in sorted((ROOT / "Packages" / package / "Sources").rglob("*.swift")):
            if not path.is_symlink() and "/.build/" not in path.as_posix():
                out.append(path)
    return out


def looks_like_sentence(value: str) -> bool:
    """The heuristic for displayable English: starts with a capital letter and has three or more words.
    Identifiers, keys, paths, URLs and SQL have no spaces or start otherwise."""
    text = value.replace(INTERPOLATION, " ").strip()
    if not text or not text[0].isupper() or "://" in text or _SQL_START.match(text):
        return False
    return sum(1 for token in text.split() if _LETTER.search(token)) >= 3


@dataclass
class CoreScan:
    missing_keys: list[tuple[str, int, str]]       # String(localized:) with no catalog entry
    sentences: list[tuple[str, int, str]]          # plain English sentences, not exempt
    exempt: dict[str, int]                         # why the rest were left alone, counted
    plural_keys: int                               # localized core keys whose entry has plural forms


def scan_core(files: list[Path] | None = None, allow: Allowlist | None = None,
              catalogs: list[dict] | None = None) -> CoreScan:
    files = core_source_files() if files is None else files
    allow = load_allowlist() if allow is None else allow
    catalogs = [cached_catalog(p) for p in CORE_CATALOGS if p.is_file()] if catalogs is None else catalogs
    keys = {key for cat in catalogs for key in cat.get("strings", {})}
    shapes = {key_shape(key) for key in keys}
    missing, sentences = [], []
    exempt: dict[str, int] = {}
    plural = 0

    def lookup(value: str) -> dict | None:
        for cat in catalogs:
            entry = cat.get("strings", {}).get(value)
            if entry is not None:
                return entry
        if INTERPOLATION in value:
            for cat in catalogs:
                for key, entry in cat.get("strings", {}).items():
                    if key_shape(key) == value:
                        return entry
        return None

    for path in files:
        rel = _rel(path)
        text = path.read_text(encoding="utf-8", errors="replace")
        head = "\n".join(text.splitlines()[:40])
        file_marker = CORE_FILE_MARKER.search(head)
        file_exempt = allow.core_files.get(rel)
        lines = text.split("\n")
        for offset, value in swift_literals(text):
            before = text[max(0, offset - 80):offset]
            line_no = text.count("\n", 0, offset) + 1
            if _CORE_LOCALIZED_CONTEXT.search(before):
                entry = lookup(value)
                if entry is None:
                    missing.append((rel, line_no, value.replace(INTERPOLATION, "\\(…)")))
                elif any("variations" in (loc or {}) for loc in (entry.get("localizations") or {}).values()):
                    plural += 1
                continue
            if _CORE_NOT_COPY_CONTEXT.search(before) or not looks_like_sentence(value):
                continue
            line_start = text.rfind("\n", 0, offset) + 1
            line_text = lines[line_no - 1] if line_no - 1 < len(lines) else ""
            previous = lines[line_no - 2] if line_no >= 2 else ""
            if file_marker:
                why = f"file marker ({file_marker.group(1)})"
            elif file_exempt:
                why = f"allowlist ({file_exempt[0]})"
            elif CORE_LINE_MARKER.search(line_text) or CORE_LINE_MARKER.search(previous):
                why = "line marker"
            elif _CORE_LOG_CALL.search(text[line_start:offset]):
                why = "log or assertion"
            elif value in keys or (INTERPOLATION in value and value in shapes):
                why = "catalog key (the UI translates it)"
            else:
                sentences.append((rel, line_no, value.replace(INTERPOLATION, "\\(…)")))
                continue
            exempt[why] = exempt.get(why, 0) + 1
    return CoreScan(missing, sentences, exempt, plural)


def load_core_baseline(path: Path | None = None, text: str | None = None) -> set[tuple[str, str]]:
    if text is None:
        path = path or CORE_BASELINE_PATH
        if not path.is_file():
            return set()
        text = path.read_text(encoding="utf-8")
    data = json.loads(text)
    return {(file, literal) for file, literals in (data.get("sites") or {}).items() for literal in literals}


def write_core_baseline(sites: set[tuple[str, str]], path: Path | None = None) -> None:
    by_file: dict[str, list[str]] = {}
    for file, literal in sites:
        by_file.setdefault(file, []).append(literal)
    about = [
        "English sentences in the shared core's own sources (Packages/StrandCore, StrandAnalytics,",
        "StrandTraining, StrandImport, NoopCoreJNI) that are neither String(localized:) nor a catalog key",
        "the UI translates. Keyed by file and literal text, never by line. May only SHRINK. Move a site",
        "to String(localized:) with every language, return a state the UI translates, or mark text that",
        "never reaches a screen with `// i18n: ignore <why>` (see docs/fork/i18n/README.md).",
    ]
    lines = ["{", '  "about": ' + json.dumps(about, ensure_ascii=False) + ",", '  "sites": {']
    blocks = []
    for file in sorted(by_file):
        items = ",\n".join("      " + json.dumps(lit, ensure_ascii=False) for lit in sorted(set(by_file[file])))
        blocks.append(f"    {json.dumps(file)}: [\n{items}\n    ]")
    lines.append(",\n".join(blocks))
    lines.append("  }")
    lines.append("}")
    (path or CORE_BASELINE_PATH).write_text("\n".join(lines) + "\n", encoding="utf-8")


# The pre-2026-12 echo rule: a translation equal to the KEY with two or more words, counted per catalog.
# The gate no longer uses it (see `is_echo` and the glossary); it stays so that
# Tools/i18n/measure/echo_breakdown.py can reproduce the numbers of docs/fork/I18N_CI_PLAN.md.

#: Format specifiers stripped before deciding whether a string has translatable words in it.
FORMAT_SPECIFIER_PATTERN = re.compile(r"%(?:\d+\$)?[@#0\-+ ]*[\d.]*(?:ll|l|h)?[@dfsu]|%%")


# Multi-word product names that travel verbatim into Latin-script locales. The two-word floor below
# already lets a ONE-word brand through ("HRV", "Strava"); it cannot see a two-word one, so "iCloud
# Drive" repeated verbatim in German reads as an untranslated echo when it is the correct rendering.
# Only strings that are ENTIRELY brand are exempted (see `_is_pure_brand_phrase`), so "Apple Health
# sync" stays gated on its translatable word. CJK locales that DO translate these are unaffected —
# they differ from the source, so they were never counted as echoes in the first place.
BRAND_PHRASES = ("iCloud Drive", "Apple Health", "Garmin Connect", "WHOOP Blue", "WHOOP MG", "NOOP Forge",
                 "Open Food Facts")

# Single words the product deliberately keeps in English in every locale, plus the unit abbreviations
# that travel with them. The two-word floor below lets ONE such word through on its own ("HRV"); it
# cannot see a string made of TWO of them, so "Charge · cal" reads as an untranslated echo when it is
# the correct German. "Charge" is here because the owner named the three daily scores on 2026-11-19:
# Effort and Rest are translated (Belastung, Erholung), Charge keeps its name, because the German word
# for it ("Energie") is already the name of the app's calorie feature. As with [BRAND_PHRASES], only a
# string that is ENTIRELY these terms is exempt, so "Charge adds the context" stays gated.
TRAVELLING_TERMS = ("Charge", "Effort", "Rest", "bpm", "kcal", "cal")


def _strip_travelling_terms(text: str) -> str:
    """Remove whole-word [TRAVELLING_TERMS]. Whole words only: "Rest" is a score name here, and a
    substring replace would also eat the "Rest" inside "Restzeit" and misjudge that string."""
    return re.sub(r"\b(?:" + "|".join(TRAVELLING_TERMS) + r")\b", " ", text)


def _is_pure_brand_phrase(text: str) -> bool:
    """Whether a string is nothing but brand names, placeholders and punctuation."""
    stripped = FORMAT_SPECIFIER_PATTERN.sub(" ", text)
    for brand in BRAND_PHRASES:
        stripped = stripped.replace(brand, " ")
    stripped = _strip_travelling_terms(stripped)
    return not re.search(r"[^\W\d_]{2,}", stripped, flags=re.UNICODE)


def _has_translatable_words(text: str) -> bool:
    """Whether a string carries enough real words that an identical translation is suspicious.

    Strips format specifiers first: "%@ · n = %lld" / "%1$s: %2$s" are placeholders and punctuation
    with nothing to translate, so a locale repeating them verbatim is CORRECT, not a gap. Two words is
    the floor — one word is very often a term that legitimately travels ("HRV", "Yoga", a brand name).
    A string that is entirely a multi-word brand is the same case one size up (see [BRAND_PHRASES]).
    """
    if _is_pure_brand_phrase(text):
        return False
    stripped = FORMAT_SPECIFIER_PATTERN.sub(" ", text)
    # A term the product keeps in English contributes no translatable word, so it must not push a
    # string over the two-word floor on its own: "HRV \u2194 Charge" has nothing in it to translate.
    # Only [TRAVELLING_TERMS] are removed here, never [BRAND_PHRASES] \u2014 "Apple Health sync" stays
    # gated on "sync", which is the case that rule exists for.
    stripped = _strip_travelling_terms(stripped)
    return len(re.findall(r"[^\W\d_]{2,}", stripped, flags=re.UNICODE)) >= 2



BASELINE_PATH = ROOT / "Tools/i18n_audit_baseline.json"


def load_baseline() -> dict[str, set[tuple[str, str]]]:
    """Pre-existing hardcoded-literal findings, keyed by (path, literal) —
    not line number, which drifts on any unrelated edit to the same file.

    #540's scanner fix went from missing whole classes of conditionally-
    hidden literals (7 known Android sites) to correctly finding 248 real
    ones once it could see through if/else, when, and .let — far more than
    one PR can respect while writing careful, non-machine-slop translations
    for (see #543 on what rushing that produces). This baseline lets the
    scanner itself land immediately — CI blocks any NEW hardcoded literal
    from this point on — while the pre-existing backlog is closed
    incrementally in separate, appropriately-sized follow-up PRs. Regenerate
    with `--update-baseline` after closing some of it; an entry that no
    longer appears in a fresh scan is simply inert, not an error."""
    if not BASELINE_PATH.exists():
        return {"android": set(), "ios": set()}
    data = json.loads(BASELINE_PATH.read_text(encoding="utf-8"))
    return {
        "android": {(p, lit) for p, lit in data.get("android", [])},
        "ios": {(p, lit) for p, lit in data.get("ios", [])},
    }


def write_baseline() -> None:
    android = sorted({(p, lit) for p, _line, lit in scan_android()})
    ios_hardcoded, _gaps = scan_ios()
    ios = sorted({(p, lit) for p, _line, lit in ios_hardcoded})
    BASELINE_PATH.write_text(
        json.dumps({"android": android, "ios": ios}, indent=2, ensure_ascii=False) + "\n",
        encoding="utf-8",
    )
    print(f"Wrote {len(android)} android + {len(ios)} ios entries to {BASELINE_PATH.relative_to(ROOT)}")




# ---------------------------------------------------------------------------
# The gate: --ci BASE (every push and pull request) and --strict (releases)
# ---------------------------------------------------------------------------


class Report:
    """Prints the gate's verdicts. Every FAIL says what to do about it."""

    LIMIT = 30

    def __init__(self, full: bool = False) -> None:
        self.failed = False
        self.full = full

    def section(self, title: str) -> None:
        print(f"\n--- {title} ---")

    def ok(self, message: str) -> None:
        print(f"  OK {message}")

    def note(self, message: str, items: list[str] | tuple = ()) -> None:
        print(f"  NOTE {message}")
        self._items(items)

    def fail(self, message: str, items: list[str] | tuple = ()) -> None:
        self.failed = True
        print(f"FAIL {message}")
        self._items(items)

    def _items(self, items: list[str] | tuple) -> None:
        items = list(items)
        shown = items if self.full else items[:self.LIMIT]
        for item in shown:
            print(f"    {item}")
        if len(items) > len(shown):
            print(f"    ... and {len(items) - len(shown)} more (--full lists all)")


def describe(item: object) -> str:
    if isinstance(item, Unit):
        form = f" <{item.variation}>" if item.variation else ""
        return f"{item.catalog} [{item.lang}] {item.key!r}{form} = {item.value!r}"
    if isinstance(item, Missing):
        return f"{item.catalog} [{item.lang}] {item.key!r} missing"
    return repr(item)


def describe_backlog_key(key: BacklogKey) -> str:
    section, catalog, lang, name, variation = key
    form = f" <{variation}>" if variation else ""
    return f"{section}: {catalog} [{lang}] {name!r}{form}"


def _ratchet_growth(report: Report, base_ref: str | None, path: Path, current: set, parse, what: str,
                    remedy: str) -> None:
    """Fail when a may-only-shrink file holds entries its copy in the base commit does not."""
    if base_ref is None:
        return
    text = git_show(base_ref, path)
    if text is None:
        report.note(f"{_rel(path)} is not in {base_ref}: first introduction, nothing to compare")
        return
    try:
        before = parse(text)
    except (ValueError, KeyError, TypeError):
        report.note(f"{_rel(path)} in {base_ref} is unreadable; growth not checked")
        return
    grown = sorted(current - before, key=repr)
    if grown:
        report.fail(f"{_rel(path)} gained {len(grown)} {what} over {base_ref}; it may only shrink. {remedy}",
                    [repr(x) for x in grown])
    else:
        report.ok(f"{_rel(path)} did not grow over {base_ref} ({len(before) - len(current & before)} fewer)")


def gate(base_ref: str | None, strict: bool, full: bool = False) -> int:
    """The whole translation gate. `base_ref` enables the may-only-shrink comparisons (--ci); `strict`
    also fails on ratchet and allowlist entries that no longer match anything (--strict)."""
    report = Report(full)
    print(f"i18n gate ({'strict, whole tree' if strict else 'ci'}"
          f"{', base ' + base_ref if base_ref else ''})")
    if base_ref is not None and not base_is_readable(base_ref):
        report.fail(f"cannot read the base commit {base_ref!r} (a shallow clone? the workflow needs "
                    f"`fetch-depth: 0`): the may-only-shrink checks cannot run, so the gate refuses to pass")
        base_ref = None

    # --- languages ----------------------------------------------------------------------------------
    report.section("Offered languages (AppLanguageCatalog, AppLanguage.kt)")
    if LANGUAGE_ERROR:
        report.fail(f"cannot read the offered languages from {_rel(LANGUAGE_CATALOG_PATH)}: {LANGUAGE_ERROR}. "
                    f"The gate reads them there instead of keeping its own list; fix the parser or the file.")
    else:
        report.ok(f"Apple: {len(LANGS)} languages, every one hard-checked: {', '.join(LANGS)}")
        if (ROOT / "android").is_dir():
            report.ok(f"Android: {len(ANDROID_LOCALE_DIRS)} languages offered by the picker: "
                      f"{', '.join(f'{k} ({v})' for k, v in ANDROID_LOCALE_DIRS.items())}")
            for lang in LANGS:
                if lang not in ANDROID_LOCALE_DIRS:
                    report.note(f"{lang} is offered on Apple only (AppLanguage.kt lists it as left out): "
                                f"Android is not checked for it until a values folder exists")
            for folder in shipped_android_locale_dirs():
                if folder not in ANDROID_LOCALE_DIRS.values():
                    report.note(f"res/{folder} exists but no picker offers it: not checked "
                                f"(run Tools/gen_app_languages.py)")
    for path in audited_catalogs():
        if path.is_file():
            extra = sorted(shipped_apple_langs(cached_catalog(path)) - set(LANGS))
            if extra:
                report.note(f"{_rel(path)} carries {extra}, which no picker offers: not checked")

    glossary = load_glossary()
    allow = load_allowlist()
    backlog = load_backlog()
    if glossary.problems:
        report.fail(f"{_rel(GLOSSARY_PATH)} is inconsistent; fix it:", glossary.problems)
    if allow.problems:
        report.fail(f"{_rel(ALLOW_PATH)} has invalid entries; every allowance needs catalog, key, kind and "
                    f"reason:", allow.problems)

    baseline = load_baseline()

    # --- Android ------------------------------------------------------------------------------------
    if (ROOT / "android").is_dir():
        report.section("Android: hardcoded UI copy, placeholders, edge whitespace")
        android_literals = scan_android()
        android_found = {(p, lit) for p, _line, lit in android_literals}
        android_new = [f for f in android_literals if (f[0], f[2]) not in baseline["android"]]
        if android_new:
            report.fail(f"{len(android_new)} NEW hardcoded literal(s) in Compose UI: move each to "
                        f"res/values/strings.xml with every offered language and read it with stringResource()",
                        [f"{p}:{line}: {lit!r}" for p, line, lit in android_new])
        else:
            report.ok(f"no new hardcoded literals ({len(android_found)} pre-existing, tracked in the baseline)")
        gone = baseline["android"] - android_found
        if gone:
            (report.fail if strict else report.note)(
                f"{len(gone)} hardcoded-literal baseline entries no longer found: run "
                f"`python3 Tools/i18n_audit.py --prune` to shrink {_rel(BASELINE_PATH)}")
        for lang, keys in sorted(android_format_gaps().items()):
            report.fail(f"{ANDROID_LOCALE_DIRS[lang]}: {len(keys)} string(s) whose placeholders differ from "
                        f"English (a crash or a wrong number at run time); give the translation the same "
                        f"%1$s/%1$d arguments", keys)
        edge = android_edge_whitespace()
        for locale_dir, keys in edge.items():
            report.fail(f"{locale_dir}: {len(keys)} string(s) whose edge whitespace AAPT2 strips; keep the "
                        f"joining space in code, or quote the resource", sorted(keys))
        if not edge:
            report.ok("no string resource leans on edge whitespace")
    else:
        report.section("Android")
        report.note("no android/ tree in this checkout: skipped")

    # --- Apple --------------------------------------------------------------------------------------
    report.section("Apple: un-extracted UI copy, placeholders")
    ios_literals, _gaps = scan_ios()
    ios_found = {(p, lit) for p, _line, lit in ios_literals}
    ios_new = [f for f in ios_literals if (f[0], f[2]) not in baseline["ios"]]
    if ios_new:
        report.fail(f"{len(ios_new)} NEW literal(s) absent from their target catalog: build in Xcode so the "
                    f"key is extracted, then translate it into every offered language",
                    [f"{p}:{line}: {lit!r}" for p, line, lit in ios_new])
    else:
        report.ok(f"no new un-extracted literals ({len(ios_found)} pre-existing, tracked in the baseline)")
    gone = baseline["ios"] - ios_found
    if gone:
        (report.fail if strict else report.note)(
            f"{len(gone)} un-extracted-literal baseline entries no longer found: run "
            f"`python3 Tools/i18n_audit.py --prune` to shrink {_rel(BASELINE_PATH)}")
    format_failures = 0
    for path in audited_catalogs():
        if not path.is_file():
            continue
        cat = cached_catalog(path)
        for lang in LANGS:
            mismatched = apple_format_gaps(cat, lang)
            if mismatched:
                format_failures += 1
                report.fail(f"{_rel(path)} [{lang}]: {len(mismatched)} translation(s) whose placeholders differ "
                            f"from the key (a crash or a wrong value at run time)", mismatched)
    if not format_failures:
        report.ok(f"placeholders match in {len(audited_catalogs())} catalogs x {len(LANGS)} languages")
    _ratchet_growth(report, base_ref, BASELINE_PATH,
                    {("android",) + x for x in baseline["android"]} | {("ios",) + x for x in baseline["ios"]},
                    lambda text: {(platform,) + tuple(x) for platform in ("android", "ios")
                                  for x in json.loads(text).get(platform, [])},
                    "hardcoded literal(s)", "Localize the literal instead of baselining it.")

    # --- coverage and echoes, per key -----------------------------------------------------------------
    cls = classify(collect_units(), collect_missing(), glossary, allow, backlog)
    report.section("Coverage: every key in every offered language")
    new_missing = [item for item in cls.new if isinstance(item, Missing)]
    tracked_missing = [k for k in cls.needs_backlog if k[0] == "missing" and k in backlog]
    if new_missing:
        report.fail(f"{len(new_missing)} string(s) have no translation in an offered language, so they show "
                    f"English: add every offered language in the same change", [describe(m) for m in new_missing])
    else:
        report.ok(f"no new gaps ({len(tracked_missing)} pre-existing, listed in {_rel(BACKLOG_PATH)})")

    report.section("Echoes: translations that read exactly as their English")
    new_echoes = [item for item in cls.new if isinstance(item, Unit)]
    tracked_echoes = sum(1 for k in cls.needs_backlog if k[0] == "echo" and k in backlog)
    if new_echoes:
        report.fail(f"{len(new_echoes)} translation(s) read exactly as their English value. Translate each "
                    f"(work list: --backlog-export <lang>; apply with Tools/i18n_apply.py). If the English is "
                    f"right in that language, add an entry with kind and reason to {_rel(ALLOW_PATH)}; for a "
                    f"term that stays English wherever it appears, to {_rel(GLOSSARY_PATH)}. The backlog takes "
                    f"no new entries.", [describe(u) for u in new_echoes])
    else:
        report.ok(f"no new echoes ({len(cls.echoes)} identical to English: {len(cls.by_glossary)} by the "
                  f"glossary, {len(cls.by_allow)} allowlisted, {tracked_echoes} in the backlog)")
    if cls.unused_allow:
        (report.fail if strict else report.note)(
            f"{len(cls.unused_allow)} allowance(s) in {_rel(ALLOW_PATH)} match no echo any more: remove "
            f"them (`python3 Tools/i18n_audit.py --prune` does)",
            [f"{e.catalog} :: {e.key!r} [{'*' if e.langs is None else ','.join(sorted(e.langs))}]"
             for e in cls.unused_allow])

    report.section(f"Backlog ({_rel(BACKLOG_PATH)}): may only shrink")
    if cls.fixed:
        report.fail(f"{len(cls.fixed)} backlog entries no longer read English (translated, allowed, or the "
                    f"key is gone) but are still listed, so they could regress unseen. Run "
                    f"`python3 Tools/i18n_audit.py --prune` and commit the smaller backlog.",
                    [describe_backlog_key(k) for k in sorted(cls.fixed)])
    else:
        per_lang: dict[str, int] = {}
        for key in backlog:
            per_lang[key[2]] = per_lang.get(key[2], 0) + 1
        report.ok(f"every entry still stands for an English form: {len(backlog)} in all "
                  f"({', '.join(f'{k} {v}' for k, v in sorted(per_lang.items()))})")
    _ratchet_growth(report, base_ref, BACKLOG_PATH, backlog, lambda text: parse_backlog(json.loads(text)),
                    "entries", "Translate the string (or allowlist it with a reason) instead.")

    # --- stale catalog entries --------------------------------------------------------------------------
    report.section("Stale catalog entries (Xcode no longer extracts the key)")
    index = SourceIndex.build(("swift",))
    verdicts = classify_stale(stale_entries(), index, allow)
    dead = [v for v in verdicts if v.status == "unreferenced"]
    if dead:
        report.fail(f"{len(dead)} stale entries whose key no Swift source spells and no allowance explains: "
                    f"nothing shows them, and they hide real echoes. `python3 Tools/i18n_audit.py --remove-stale` "
                    f"removes the ones no source or resource spells at all; a key built at run time goes under "
                    f"`stale` in {_rel(ALLOW_PATH)} with the reason.",
                    [f"{v.catalog} :: {v.key!r}" for v in dead])
    else:
        counts = {s: sum(1 for v in verdicts if v.status == s) for s in ("swift", "allowed")}
        report.ok(f"{len(verdicts)} stale entries, each still spelled in Swift ({counts['swift']}, mostly "
                  f"package sources Xcode does not extract) or allowlisted with a reason ({counts['allowed']})")
    live_stale = {(v.catalog, v.key) for v in verdicts}
    unused_stale = sorted(set(allow.stale) - live_stale)
    if unused_stale:
        (report.fail if strict else report.note)(
            f"{len(unused_stale)} `stale` allowance(s) name no stale entry any more: remove them "
            f"(`--prune` does)",
            [f"{c} :: {k!r}" for c, k in unused_stale])

    # --- the shared core ----------------------------------------------------------------------------------
    report.section("Shared core: " + ", ".join(CORE_PACKAGES))
    core = scan_core(allow=allow)
    if core.missing_keys:
        report.fail(f"{len(core.missing_keys)} String(localized:) key(s) in the core have no catalog entry, so "
                    f"they show English on both platforms: add each to Strand/Resources/Localizable.xcstrings "
                    f"with every offered language (Xcode does not extract package sources; the entry stays "
                    f"`stale`, which is expected for core keys)",
                    [f"{f}:{line}: {lit!r}" for f, line, lit in core.missing_keys])
    else:
        report.ok("every String(localized:) key in the core has a catalog entry")
    core_baseline = load_core_baseline()
    found_sites = {(f, lit) for f, _line, lit in core.sentences}
    new_sites = [s for s in core.sentences if (s[0], s[2]) not in core_baseline]
    if new_sites:
        report.fail(f"{len(new_sites)} NEW English sentence(s) in core source that can reach a screen untranslated: "
                    f"use String(localized:) with a catalog entry in every language, or return a state the UI "
                    f"translates. Text that never reaches a screen (a log, a model prompt, a developer error) "
                    f"takes `// i18n: ignore <why>` on its line, or `// i18n: prompt|developer|data|table` near "
                    f"the top of the file", [f"{f}:{line}: {lit!r}" for f, line, lit in new_sites])
    else:
        exempt = ", ".join(f"{why}: {n}" for why, n in sorted(core.exempt.items()))
        report.ok(f"no new English sentences ({len(found_sites)} pre-existing in {_rel(CORE_BASELINE_PATH)}; "
                  f"left alone: {exempt})")
    gone_sites = core_baseline - found_sites
    if gone_sites:
        report.fail(f"{len(gone_sites)} core baseline entries no longer found (translated, marked or moved): "
                    f"run `python3 Tools/i18n_audit.py --prune` so they cannot come back unseen",
                    [f"{f}: {lit!r}" for f, lit in sorted(gone_sites)])
    _ratchet_growth(report, base_ref, CORE_BASELINE_PATH, core_baseline,
                    lambda text: load_core_baseline(text=text), "site(s)",
                    "Localize the sentence or mark why it never reaches a screen.")
    missing_core_exempt = sorted(f for f in allow.core_files if not (ROOT / f).is_file())
    if missing_core_exempt:
        (report.fail if strict else report.note)(
            f"{len(missing_core_exempt)} `core` exemption(s) in {_rel(ALLOW_PATH)} name no file: remove "
            f"them (`--prune` does)",
            missing_core_exempt)

    # --- what this gate cannot see ----------------------------------------------------------------------
    report.section("Not visible to this gate")
    report.note("text composed at run time (a `+` suffix, Text(String) holding core text, a value read from a "
                "data file) is not visible to a static check; the runtime screen scan (I18N_CI_PLAN.md §3.3) is "
                "what sees it")
    report.note("the core check finds capitalised sentences of three or more words; a shorter label or a "
                "lower-case fragment in core source is not seen")
    gradle = ROOT / "android/app/build.gradle.kts"
    if gradle.is_file() and core.plural_keys:
        body = gradle.read_text(encoding="utf-8")
        start = body.find("buildCoreLocalization by")
        if start >= 0 and "variations" not in body[start:start + 4000]:
            report.note(f"{core.plural_keys} core key(s) have plural forms, and buildCoreLocalization copies plain "
                        f"values only: on Android they read English in every language (I18N_CI_PLAN.md Ü5)")
    for base_rel, table in SCORE_NAME_TABLES.items():
        if (ROOT / table).is_file():
            langs = sorted(shipped_apple_langs(cached_catalog(ROOT / table)))
            report.note(f"{table} names the scores in {', '.join(langs) or 'no language'}; elsewhere the switch "
                        f"\"score names in my language\" keeps English names (owner decision E2, not gated)")

    print(f"\ni18n gate: {'FAIL' if report.failed else 'PASS'}")
    return 1 if report.failed else 0


def ci_check(base_ref: str) -> int:
    """The workflow's entry point (`--ci BASE`), kept under its old name."""
    return gate(base_ref, strict=False)


# ---------------------------------------------------------------------------
# Maintenance: prune, seed, stale removal
# ---------------------------------------------------------------------------


def prune() -> int:
    """Drop every ratchet entry and every allowance that no longer stands for anything. Never adds one."""
    cls = current_classification()
    backlog = load_backlog()
    kept = backlog - cls.fixed
    write_backlog(kept)
    print(f"{_rel(BACKLOG_PATH)}: {len(backlog)} -> {len(kept)}")
    core = scan_core()
    sites = load_core_baseline()
    found = {(f, lit) for f, _line, lit in core.sentences}
    write_core_baseline(sites & found)
    print(f"{_rel(CORE_BASELINE_PATH)}: {len(sites)} -> {len(sites & found)}")
    if ALLOW_PATH.is_file():
        raw = json.loads(ALLOW_PATH.read_text(encoding="utf-8"))
        unused = {(e.catalog, e.key, e.langs, e.variation) for e in cls.unused_allow}

        def ident(item: dict) -> tuple:
            lang = item.get("lang", "*")
            langs = None if lang == "*" else frozenset([lang] if isinstance(lang, str) else lang)
            return (item.get("catalog"), item.get("key"), langs, item.get("variation"))

        live_stale = set(stale_entries())
        kept = {
            "echo": [i for i in raw.get("echo") or [] if ident(i) not in unused],
            "stale": [i for i in raw.get("stale") or [] if (i.get("catalog"), i.get("key")) in live_stale],
            "core": [i for i in raw.get("core") or [] if (ROOT / str(i.get("file", ""))).is_file()],
        }
        if any(len(kept[s]) != len(raw.get(s) or []) for s in kept):
            print(f"{_rel(ALLOW_PATH)}: " + ", ".join(f"{s} {len(raw.get(s) or [])} -> {len(kept[s])}" for s in kept))
            raw.update(kept)
            write_allowlist(raw)
    if BASELINE_PATH.is_file():
        baseline = load_baseline()
        android = {(p, lit) for p, _line, lit in scan_android()} if (ROOT / "android").is_dir() else set()
        ios = {(p, lit) for p, _line, lit in scan_ios()[0]}
        kept_android = sorted(baseline["android"] & android)
        kept_ios = sorted(baseline["ios"] & ios)
        BASELINE_PATH.write_text(json.dumps({"android": kept_android, "ios": kept_ios}, indent=2,
                                            ensure_ascii=False) + "\n", encoding="utf-8")
        print(f"{_rel(BASELINE_PATH)}: {len(baseline['android']) + len(baseline['ios'])} -> "
              f"{len(kept_android) + len(kept_ios)}")
    return 0


def seed_ratchets() -> int:
    """Write the backlog and the core baseline from today's tree. Adds entries: the gate rejects growth
    over the base commit, so this is for the first seed and for an owner-approved reset only."""
    cls = current_classification()
    write_backlog(set(cls.needs_backlog))
    write_core_baseline({(f, lit) for f, _line, lit in scan_core().sentences})
    print(f"wrote {len(cls.needs_backlog)} backlog entries and the core baseline")
    return 0


def stale_report(remove: bool) -> int:
    """Classify every stale entry against all tracked source and resources; with `remove`, delete the ones
    nothing spells and write the reason for every kept one that Swift does not spell into the allowlist."""
    allow = load_allowlist()
    entries = stale_entries()
    broad = SourceIndex.build(("swift", "kotlin", "python", "json"))
    swift = SourceIndex.build(("swift",))
    removable: dict[str, list[str]] = {}
    keep_reasons: dict[tuple[str, str], str] = {}
    counts: dict[str, int] = {}
    for catalog, key in entries:
        if swift.references(key):
            counts["spelled in Swift"] = counts.get("spelled in Swift", 0) + 1
            continue
        refs = sorted(broad.references(key))
        if refs:
            kinds = sorted({Path(r).suffix.lstrip(".") or r for r in refs})
            reason = f"spelled in {', '.join(kinds)} source ({refs[0]})"
            counts["spelled outside Swift"] = counts.get("spelled outside Swift", 0) + 1
        elif not re.search(r"\s", key.strip()):
            reason = "a single word, which may be built at run time (an enum case or a raw value spelled differently)"
            counts["single word, may be built at run time"] = counts.get("single word, may be built at run time", 0) + 1
        else:
            removable.setdefault(catalog, []).append(key)
            counts["removed: spelled nowhere"] = counts.get("removed: spelled nowhere", 0) + 1
            continue
        keep_reasons[(catalog, key)] = allow.stale.get((catalog, key), reason)
    for why, n in sorted(counts.items()):
        print(f"  {why}: {n}")
    for catalog, keys in sorted(removable.items()):
        print(f"  {catalog}: {len(keys)} removable")
        for key in sorted(keys)[:10]:
            print(f"    {key[:100]!r}")
    if not remove:
        return 0
    for catalog, keys in removable.items():
        path = ROOT / catalog
        data = load_catalog(path)
        for key in keys:
            data["strings"].pop(key, None)
        write_catalog(path, data)
    raw = json.loads(ALLOW_PATH.read_text(encoding="utf-8")) if ALLOW_PATH.is_file() else {}
    raw["stale"] = [{"catalog": c, "key": k, "reason": r} for (c, k), r in sorted(keep_reasons.items())]
    write_allowlist(raw)
    print(f"removed {sum(len(k) for k in removable.values())} entries; {len(keep_reasons)} kept with a reason "
          f"in {_rel(ALLOW_PATH)}")
    return 0


def write_allowlist(raw: dict) -> None:
    """The allowlist with one entry per line, so additions and removals read as one-line diffs."""
    out = ["{"]
    keys = [k for k in raw if k not in ("echo", "stale", "core")]
    for key in keys:
        value = raw[key]
        if isinstance(value, list):
            body = ",\n".join("    " + json.dumps(item, ensure_ascii=False) for item in value)
            out.append(f"  {json.dumps(key)}: [\n{body}\n  ],")
        else:
            out.append(f"  {json.dumps(key)}: {json.dumps(value, ensure_ascii=False)},")
    for section in ("echo", "stale", "core"):
        items = raw.get(section) or []
        body = ",\n".join("    " + json.dumps(item, ensure_ascii=False) for item in items)
        out.append(f'  "{section}": [\n{body}\n  ]' + ("," if section != "core" else ""))
    out.append("}")
    ALLOW_PATH.write_text("\n".join(out) + "\n", encoding="utf-8")


# ---------------------------------------------------------------------------
# Translation work: export, glossary report
# ---------------------------------------------------------------------------


def backlog_export(lang: str, out_path: str | None = None) -> int:
    """The backlog of one language as a work list a translator (person or agent) fills in.

    Each item carries the English, the current value, the catalog comment and the glossary terms it
    contains with their rendering in this language. Fill `translation`, or, when the English is right,
    `keep` with an allowlist kind and reason. Apply with `python3 Tools/i18n_apply.py <file>`.
    """
    if lang not in LANGS:
        print(f"unknown language {lang!r}; offered: {', '.join(LANGS)}", file=sys.stderr)
        return 2
    glossary = load_glossary()
    backlog = {k for k in load_backlog() if k[2] == lang}
    units = {u.ident: u for u in collect_units([lang])}
    base = _android_base()
    items = []
    for section, catalog, _lang, key, variation in sorted(backlog):
        unit = units.get((catalog, lang, key, variation))
        if section == "echo" and unit is None:
            continue
        if unit is not None:
            english, current, comment, score = unit.english, unit.value, unit.comment, unit.score_context
        elif catalog == ANDROID_CATALOG:
            entry = base.get(key)
            english = android_unescape(next(iter(entry.forms.values()), "")) if entry else ""
            current, comment, score = None, "", (key + NATIVE_SUFFIX) in base
            if entry and entry.tag != "string":
                english = {v: android_unescape(t) for v, t in entry.forms.items()}
        else:
            cat = cached_catalog(ROOT / catalog)
            entry = cat.get("strings", {}).get(key, {})
            english = english_for(key, english_forms(key, entry), ())
            current, comment, score = None, entry.get("comment", ""), False
        hints = [
            {"term": t.term, "rendering": t.rendering(lang), "keep": t.keeps(lang)}
            for t in glossary.terms_in(english if isinstance(english, str) else " ".join(english.values()), score)
        ]
        items.append({
            "kind": section,
            "catalog": catalog,
            "key": key,
            "variation": variation,
            "english": english,
            "current": current,
            "comment": comment,
            "score_name_sentence": score,
            "placeholders": sorted(PLACEHOLDER_PATTERN.findall(english if isinstance(english, str) else "")),
            "glossary": hints,
            "translation": None,
            "keep": None,
        })
    document = {
        "lang": lang,
        "language": LANGUAGE_NAMES.get(lang, lang),
        "instructions": [
            "Fill `translation` with the text in this language, keeping every placeholder of `english`",
            "(same count and type; positional %1$@ may be reordered). Follow `glossary`: a term marked keep stays",
            "in English, any other term uses its rendering. score_name_sentence: Recovery, Strain and Sleep are",
            "score names here and stay English (owner decision, commit 049de67).",
            "When the English is already right in this language (a brand, unit, name or cognate), leave",
            "`translation` null and set `keep` to {\"kind\": <brand|unit|term|name|cognate|owner>, \"reason\": \"...\"}.",
            "Android `english` may be an object of plural/array forms: give `translation` as an object with the",
            "same form names (plural.one, plural.few, ... as the language needs).",
            "Apply: python3 Tools/i18n_apply.py <this file>",
        ],
        "items": items,
    }
    text = json.dumps(document, ensure_ascii=False, indent=2) + "\n"
    if out_path:
        Path(out_path).write_text(text, encoding="utf-8")
        print(f"wrote {len(items)} item(s) for {lang} to {out_path}")
    else:
        sys.stdout.write(text)
    return 0


def glossary_report(only_lang: str | None = None, full: bool = False) -> int:
    """Translations that render a glossary term differently from the glossary. Informs translation work;
    it does not fail the gate (yet)."""
    glossary = load_glossary()
    for problem in glossary.problems:
        print(f"  glossary problem: {problem}")
    langs = [only_lang] if only_lang else LANGS
    units = [u for u in collect_units(langs) if u.state in ("translated", "")]
    total = 0
    score_spellings = {s for term in glossary.terms if term.context == "score-name" for s in term.spellings}
    for term in glossary.terms:
        patterns = [re.compile(r"(?<![^\W_])" + re.escape(s) + r"(?![^\W_])") for s in term.spellings]
        for lang in langs:
            expected = term.rendering(lang)
            if not expected:
                continue
            accepted = [alt.casefold() for alt in term.alternatives(lang)]
            if term.keeps(lang):
                accepted += [s.casefold() for s in term.spellings]
            offenders = []
            for unit in units:
                if unit.lang != lang:
                    continue
                if term.context == "score-name" and not unit.score_context:
                    continue
                # In a score name's sentence the word is the score's name, not the general term.
                if term.context is None and unit.score_context and set(term.spellings) & score_spellings:
                    continue
                if not any(p.search(unit.english) for p in patterns):
                    continue
                value = unit.value.casefold()
                if not any(alt in value for alt in accepted):
                    offenders.append(unit)
            if offenders:
                total += len(offenders)
                print(f"{term.term} [{lang}] expected {expected!r}: {len(offenders)} translation(s) differ")
                for unit in (offenders if full else offenders[:5]):
                    print(f"    {unit.catalog} :: {unit.key[:70]!r} = {unit.value[:90]!r}")
    print(f"\n{total} translation(s) render a glossary term differently (report only, not gated)")
    return 0


def catalog_summary() -> None:
    print("\n--- Apple catalogs: translated-key coverage (existing keys, any source) ---")
    for _dirs, catalog_path in CATALOGS:
        cat = load_catalog(catalog_path)
        strings = cat.get("strings", {})
        total = len(strings)
        line = f"{catalog_path.relative_to(ROOT)} ({total} keys):"
        # #844: report every locale the catalog actually ships, not just the focus four. Showing only
        # LANGS is very likely WHY the drift went unnoticed for so long — this summary read 100% across
        # the board while `it` sat at 14 of 95. The gate and the human-readable view must see the same
        # set, or the view quietly reassures you about languages nobody is checking.
        for lang in sorted(set(LANGS) | shipped_apple_langs(cat)):
            missing = 0
            for v in strings.values():
                if v.get("shouldTranslate") is False:
                    continue
                # Via `_is_translated`, NOT a bare `localizations[lang].stringUnit.state` read: a
                # pluralised entry keeps its units under `variations.plural.<category>.stringUnit`, so the
                # flat lookup returns None and scores a fully-translated plural as a gap. That is the exact
                # trap `_string_units` was written for, and this summary was the one caller still falling
                # into it — reporting de/es/fr/pt-PT missing=4 and pl missing=5 on the Strand catalog when
                # every one of those entries was translated in every form. Worse than a wrong number: it
                # sent a reader to re-translate strings that were already done, and it made Polish look
                # like the worst-covered language precisely BECAUSE it correctly carries one/few/many/other
                # where the others need only a flat unit.
                if not _is_translated(v, lang):
                    missing += 1
            line += f"  {lang} missing={missing}"
        print(" ", line)




def main() -> int:
    ap = argparse.ArgumentParser(description="Translation audit and gate; see docs/fork/i18n/README.md.")
    ap.add_argument("--platform", choices=["ios", "android", "all"], default="all")
    ap.add_argument("--full", action="store_true", help="print every finding, not just the first 30")
    ap.add_argument("--ci", metavar="BASE_REF",
                    help="the gate for pushes and pull requests; BASE_REF is the commit the may-only-shrink "
                         "files (backlog, baselines) are compared with")
    ap.add_argument("--strict", nargs="?", const="", metavar="BASE_REF",
                    help="the release gate over the whole tree: also fails on allowlist and baseline entries "
                         "that no longer match anything (optional BASE_REF as for --ci)")
    ap.add_argument("--update-baseline", action="store_true",
                    help="rewrite Tools/i18n_audit_baseline.json from the current hardcoded-literal scan; the gate "
                         "rejects growth over the base, so this only helps after literals moved or were fixed")
    ap.add_argument("--prune", action="store_true",
                    help="drop backlog and baseline entries that no longer stand for anything (never adds)")
    ap.add_argument("--seed-ratchets", action="store_true",
                    help="write the backlog and the core baseline from today's tree (first seed, owner-approved "
                         "reset); the gate rejects any entry the base commit does not have")
    ap.add_argument("--backlog-export", metavar="LANG", help="the backlog of one language as a JSON work list")
    ap.add_argument("--out", metavar="PATH", help="with --backlog-export: write to this file")
    ap.add_argument("--glossary-report", nargs="?", const="", metavar="LANG",
                    help="translations that render a glossary term differently (report only)")
    ap.add_argument("--stale-report", action="store_true", help="classify the catalogs' stale entries")
    ap.add_argument("--remove-stale", action="store_true",
                    help="remove stale entries no source or resource spells; keep the rest with a reason")
    args = ap.parse_args()

    if args.update_baseline:
        write_baseline()
        return 0
    if args.prune:
        return prune()
    if args.seed_ratchets:
        return seed_ratchets()
    if args.backlog_export:
        return backlog_export(args.backlog_export, args.out)
    if args.glossary_report is not None:
        return glossary_report(args.glossary_report or None, args.full)
    if args.stale_report or args.remove_stale:
        return stale_report(args.remove_stale)
    if args.strict is not None:
        return gate(args.strict or None, strict=True, full=args.full)
    if args.ci:
        return gate(args.ci, strict=False, full=args.full)

    if args.platform in ("android", "all"):
        print("=== Android: hardcoded UI literals (never localized) ===")
        findings = scan_android()
        print(f"{len(findings)} hardcoded literal(s) found under android/app/.../ui|widget")
        if args.full:
            for rel, line_no, literal in findings:
                print(f"  {rel}:{line_no}: {literal!r}")
        else:
            for rel, line_no, literal in findings[:25]:
                print(f"  {rel}:{line_no}: {literal!r}")
            if len(findings) > 25:
                print(f"  ... and {len(findings) - 25} more (use --full)")

        print("\n=== Android: string resources leaning on stripped edge whitespace ===")
        edge = android_edge_whitespace()
        if not edge:
            print("  none")
        for locale_dir, keys in edge.items():
            print(f"  {locale_dir}: {len(keys)} string(s)")
            if args.full:
                for k in sorted(keys):
                    print(f"    {k}")

        print("\n=== Android: values-<locale>/ key gaps (every offered language) ===")
        gaps = android_strings_xml_gaps()
        if not gaps:
            print("  none")
        for lang, keys in gaps.items():
            print(f"  {lang}: {len(keys)} gap(s)")
            if args.full:
                for k in sorted(keys):
                    print(f"    {k}")

    if args.platform in ("ios", "all"):
        print("\n=== Apple: hardcoded/un-extracted Swift literals (not in any catalog) ===")
        hardcoded, lang_gaps = scan_ios()
        print(f"{len(hardcoded)} literal(s) not present in their target's String Catalog")
        if args.full:
            for rel, line_no, literal in hardcoded:
                print(f"  {rel}:{line_no}: {literal!r}")
        else:
            for rel, line_no, literal in hardcoded[:25]:
                print(f"  {rel}:{line_no}: {literal!r}")
            if len(hardcoded) > 25:
                print(f"  ... and {len(hardcoded) - 25} more (use --full)")

        print("\n=== Apple: catalog keys present but not translated, per language ===")
        for lang in LANGS:
            entries = lang_gaps[lang]
            print(f"  {lang}: {len(entries)} gap(s)")
            if args.full:
                for e in entries:
                    print(f"    {e}")

        catalog_summary()

    print("\n=== Backlog per language (Tools/i18n_backlog.json) ===")
    per: dict[tuple[str, str], int] = {}
    for section, _catalog, lang, _key, _variation in load_backlog():
        per[(lang, section)] = per.get((lang, section), 0) + 1
    for lang in LANGS:
        print(f"  {lang}: echo={per.get((lang, 'echo'), 0)} missing={per.get((lang, 'missing'), 0)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
