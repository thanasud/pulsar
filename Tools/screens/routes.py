"""The debug start routes both apps read, parsed from their source.

iOS reads `--demo-tab`, `--demo-route` (RootTabView.swift) and `--demo-screen` (StrandiOSApp.swift, DemoScreens);
Android reads the Intent extras `demo_tab` and `demo_route` (ForgeDemoStart.kt). Each parser returns a map from a
launch item to the destination it resolves to, as a short source-level description:

    "tab:today"        -> "tab 0"
    "route:goals"      -> "TabRoute.goals"
    "screen:library"   -> "DemoExerciseLibraryHost"

A launch item is "<kind>:<name>" with kind tab, route or screen, the notation Tools/parity_shots.sh uses. Names
that a table accepts by prefix (`page-<SettingsPage>`, `metric-<key>`, ...) are expanded over the enum or catalog
they are checked against, so the result lists every name that opens something. The registry test
(Tools/test_screen_registry.py) holds docs/fork/pages.json to these maps.

Pure text parsing; nothing here builds or runs an app.
"""
from __future__ import annotations

import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
ROOT_TAB_VIEW = ROOT / "StrandiOS/App/RootTabView.swift"
IOS_APP = ROOT / "StrandiOS/App/StrandiOSApp.swift"
SETTINGS_CATALOG = ROOT / "Strand/Screens/SettingsSearchCatalog.swift"
METRIC_CATALOG = ROOT / "Strand/Data/MetricCatalog.swift"
FORGE_DEMO_START = ROOT / "android/app/src/main/java/com/noop/ui/forge/ForgeDemoStart.kt"
FORGE_SETTINGS_KT = ROOT / "android/app/src/main/java/com/noop/ui/forge/ForgeSettings.kt"

KINDS = ("tab", "route", "screen")


class RouteParseError(AssertionError):
    """A table this module reads changed shape; the message names which."""


def _need(match, what: str, where: Path):
    if not match:
        raise RouteParseError(f"{what} not found in {where.relative_to(ROOT)}; the table changed shape")
    return match


def _dict_body(text: str, header: str, where: Path) -> str:
    """The text between the `[` after `header` and its matching `]`."""
    start = _need(re.search(re.escape(header) + r"\s*\[", text), header, where).end()
    depth, i = 1, start
    while depth and i < len(text):
        c = text[i]
        if c == '"':
            i = text.index('"', i + 1)
        elif c == "[":
            depth += 1
        elif c == "]":
            depth -= 1
        i += 1
    return text[start:i - 1]


# --- iOS ---------------------------------------------------------------------------------------------------

def swift_string_enum_cases(text: str, enum: str) -> list[str]:
    """Case names of a Swift enum without associated values or explicit raw values, in declaration order."""
    m = re.search(r"\benum " + re.escape(enum) + r"\b[^{]*\{", text)
    if not m:
        raise RouteParseError(f"enum {enum} not found")
    body, depth, i = [], 1, m.end()
    while depth and i < len(text):
        c = text[i]
        depth += c == "{"
        depth -= c == "}"
        if depth == 1:
            body.append(c)
        i += 1
    cases: list[str] = []
    for line in "".join(body).splitlines():
        line = line.split("//")[0].strip()
        if line.startswith("case "):
            cases += [c.strip() for c in line[5:].split(",") if re.fullmatch(r"[A-Za-z_]\w*", c.strip())]
    return cases


def ios_settings_pages() -> list[str]:
    """`SettingsPage` raw values (the case names: it is a String enum without explicit raw values)."""
    return swift_string_enum_cases(SETTINGS_CATALOG.read_text(encoding="utf-8"), "SettingsPage")


def ios_metric_keys() -> list[str]:
    """Every `MetricCatalog.all` key, in catalog order, without repeats."""
    keys = re.findall(r'^\s*d\("([a-z0-9_]+)",', METRIC_CATALOG.read_text(encoding="utf-8"), re.M)
    return list(dict.fromkeys(keys))


def ios_tabs(text: str | None = None) -> dict[str, str]:
    text = text if text is not None else ROOT_TAB_VIEW.read_text(encoding="utf-8")
    body = _dict_body(text, "let demoTabs =", ROOT_TAB_VIEW)
    tabs = {f"tab:{n}": f"tab {v.strip()}" for n, v in re.findall(r'"([a-z]+)"\s*:\s*([^,\]]+)', body)}
    if re.search(r'lowercased\(\) == "coach"\s*\{\s*_showCoach', text):
        tabs["tab:coach"] = "sheet coach"
    return tabs


def _swift_route_block(text: str) -> str:
    start = _need(re.search(r'firstIndex\(of: "--demo-route"\)', text), "--demo-route block", ROOT_TAB_VIEW).start()
    end = text.index("#endif", start)
    return text[start:end]


def ios_routes(text: str | None = None, settings_pages: list[str] | None = None,
               metric_keys: list[str] | None = None) -> dict[str, str]:
    """Every `--demo-route` name RootTabView resolves, with its destination."""
    text = text if text is not None else ROOT_TAB_VIEW.read_text(encoding="utf-8")
    pages = settings_pages if settings_pages is not None else ios_settings_pages()
    metrics = metric_keys if metric_keys is not None else ios_metric_keys()
    block = _swift_route_block(text)
    out: dict[str, str] = {}

    def put(name: str, dest: str) -> None:
        out.setdefault(f"route:{name}", dest)

    # The switch's literal cases come first: they win over every table below. Each sets a piece of the
    # shell's state or pushes onto the You sheet's stack; that names what the case opens.
    sw_start = _need(re.search(r"switch args\[i \+ 1\]\.lowercased\(\) \{", block), "route switch", ROOT_TAB_VIEW).end()
    sw_end = _need(re.search(r"\n\s*case let key where", block[sw_start:]), "route switch end", ROOT_TAB_VIEW).start()
    switch = block[sw_start:sw_start + sw_end]
    for m in re.finditer(r'\n\s*case ((?:"[a-z0-9-]+",?\s*)+):(.*?)(?=\n\s*case |\Z)', switch, re.S):
        names, body = re.findall(r'"([a-z0-9-]+)"', m.group(1)), m.group(2)
        if "let sub: [String: ForgeSettingsPage]" in body:
            table = dict(re.findall(r'"([a-z0-9-]+)"\s*:\s*\.(\w+)', _dict_body(body, "let sub: [String: ForgeSettingsPage] =", ROOT_TAB_VIEW)))
            for name in names:
                put(name, f"ForgeSettingsPage.{table[name]}" if name in table else "ForgeSettingsView")
            continue
        push = re.search(r"paths\[4\]\.append\((\w+\.\w+)\)", body)
        quick = re.search(r"_quickAction = State\(initialValue: \.(\w+)\)", body)
        if push:
            dest = push.group(1)
        elif quick:
            dest = f"QuickAction.{quick.group(1)}"
        elif "_showAllFeatures" in body:
            dest = "ForgeSettingsView"
        else:
            dest = " ".join(body.split())[:60]
        for name in names:
            put(name, dest)
    subs = _dict_body(block, "let subs: [String: (SettingsPage, SettingsSubpage)] =", ROOT_TAB_VIEW)
    for name, page, sp in re.findall(r'"([a-z0-9-]+)"\s*:\s*\(\.(\w+),\s*\.(\w+)\)', subs):
        put(name, f"SettingsSubpage.{sp}")
    _need(re.search(r'key\.hasPrefix\("page-"\)', block), "page- prefix", ROOT_TAB_VIEW)
    for p in pages:
        put("page-" + p.lower(), f"SettingsPage.{p}")
    forge = _dict_body(block, "let routes: [String: ForgeRoute] =", ROOT_TAB_VIEW)
    for name, case in re.findall(r'"([a-z0-9-]+)"\s*:\s*\.(\w+)', forge):
        put(name, f"ForgeRoute.{case}")
    shared = _dict_body(block, "let shared: [String: (Int, (inout NavigationPath) -> Void)] =", ROOT_TAB_VIEW)
    for name, _tab, expr in re.findall(r'"([a-z0-9-]+)"\s*:\s*\((\d+),\s*\{\s*\$0\.append\((.*?)\)\s*\}\)', shared):
        put(name, _normalise_dest(expr))
    # demoAuditRoute: prefixed families over the tables inside it.
    audit = text[_need(re.search(r"static func demoAuditRoute", text), "demoAuditRoute", ROOT_TAB_VIEW).start():]
    for name, case in re.findall(r'"([a-z0-9]+)"\s*:\s*\.(\w+)', _dict_body(audit, "let more: [String: MoreDestination] =", ROOT_TAB_VIEW)):
        put("more-" + name, f"MoreDestination.{case}")
    for name, case in re.findall(r'"([a-z0-9]+)"\s*:\s*\.(\w+)', _dict_body(audit, "let tab: [String: TabRoute] =", ROOT_TAB_VIEW)):
        put("tab-" + name, f"TabRoute.{case}")
    # `settings-page-<raw>` compares against the raw value after the route was lowercased, so only the
    # single-word pages resolve; `page-<raw>` is the form that reaches every page.
    if re.search(r'hasPrefix\("settings-page-"\)', audit):
        for p in pages:
            if p == p.lower():
                put("settings-page-" + p, f"SettingsPage.{p}")
    if re.search(r'hasPrefix\("metric-"\)', audit):
        for k in metrics:
            put("metric-" + k, f"TabRoute.metric({k})")
    if re.search(r'hasPrefix\("category-"\)', audit):
        for name, case in re.findall(r'"([a-z]+)"\s*:\s*\.(\w+)', _dict_body(audit, "let c: [String: MoreCategory] =", ROOT_TAB_VIEW)):
            put("category-" + name, f"MoreDestination.category({case})")
    for name, expr in re.findall(r'key == "([a-z0-9-]+)" \{ return \(\d+, \{ \$0\.append\((.*?)\) \}\) \}', audit):
        put(name, _normalise_dest(expr))
    return out


def _normalise_dest(expr: str) -> str:
    """`TabRoute.metric("hrv")` -> `TabRoute.metric(hrv)`; `ForgeRoute.focus(.sleep)` -> `ForgeRoute.focus(sleep)`."""
    expr = expr.strip()
    expr = re.sub(r'\("([^"]*)"\)', r"(\1)", expr)
    expr = re.sub(r"\(\.(\w+)\)", r"(\1)", expr)
    return expr


def ios_screens(text: str | None = None, settings_pages: list[str] | None = None,
                metric_keys: list[str] | None = None) -> dict[str, str]:
    """Every `--demo-screen` name (`DemoScreens` in StrandiOSApp.swift), with the view it renders."""
    text = text if text is not None else IOS_APP.read_text(encoding="utf-8")
    pages = settings_pages if settings_pages is not None else ios_settings_pages()
    metrics = metric_keys if metric_keys is not None else ios_metric_keys()
    start = _need(re.search(r"enum DemoScreens\b", text), "enum DemoScreens", IOS_APP).start()
    end = text.index("default:", start)
    block = text[start:end]
    out: dict[str, str] = {}
    for name, view in re.findall(r'case "([a-z0-9-]+)":\s*return AnyView\((?:NavigationStack \{ )?(\w+)', block):
        out[f"screen:{name}"] = view
    if 'route.hasPrefix("metric-")' in block:
        for k in metrics:
            out.setdefault(f"screen:metric-{k}", f"MetricDetailView({k})")
    if 'route.hasPrefix("settings-")' in block:
        for p in pages:
            out.setdefault(f"screen:settings-{p.lower()}", f"SettingsPageDestination({p})")
    return out


def ios_items() -> dict[str, str]:
    """Every iOS launch item: tabs, routes and harness screens."""
    pages, metrics = ios_settings_pages(), ios_metric_keys()
    items = dict(ios_tabs())
    items.update(ios_routes(settings_pages=pages, metric_keys=metrics))
    items.update(ios_screens(settings_pages=pages, metric_keys=metrics))
    return items


# --- Android -----------------------------------------------------------------------------------------------

def kotlin_enum_entries(text: str, enum: str) -> list[str]:
    """Entry names of a Kotlin `enum class`, in declaration order."""
    m = re.search(r"enum class " + re.escape(enum) + r"\b[^{]*\{", text)
    if not m:
        raise RouteParseError(f"enum class {enum} not found")
    depth, i, names = 1, m.end(), []
    paren = 0
    token_start = m.end()
    while depth and i < len(text):
        c = text[i]
        if c == '"':
            i = text.index('"', i + 1)
        elif c == "(":
            paren += 1
        elif c == ")":
            paren -= 1
        elif c == "{":
            depth += 1
        elif c == "}":
            depth -= 1
        elif c == ";" and depth == 1 and paren == 0:
            break
        i += 1
    body = text[m.end():i]
    # Strip comments, then take every identifier that starts an entry (at depth 0 of parentheses).
    body = re.sub(r"//[^\n]*", "", body)
    body = re.sub(r"/\*.*?\*/", "", body, flags=re.S)
    depth = 0
    current = ""
    for c in body:
        if c == "(":
            depth += 1
        elif c == ")":
            depth -= 1
        elif c == "," and depth == 0:
            names.append(current.strip())
            current = ""
            continue
        if depth == 0 and c not in "()":
            current += c
    if current.strip():
        names.append(current.strip())
    return [n.split()[0] for n in names if n and re.match(r"[A-Z]\w*", n.split()[0])]


def android_settings_pages() -> list[str]:
    return kotlin_enum_entries(FORGE_SETTINGS_KT.read_text(encoding="utf-8"), "ForgeSettingsPage")


def android_tabs(text: str | None = None) -> dict[str, str]:
    text = text if text is not None else FORGE_DEMO_START.read_text(encoding="utf-8")
    body = _need(re.search(r"fun resolveTab\(name: String\): ForgeTab\? = when \(name\.lowercase\(\)\) \{(.*?)\n    \}", text, re.S),
                 "resolveTab", FORGE_DEMO_START).group(1)
    return {f"tab:{n}": f"ForgeTab.{v}" for n, v in re.findall(r'"([a-z]+)"\s*->\s*ForgeTab\.(\w+)', body)}


def android_routes(text: str | None = None, settings_pages: list[str] | None = None) -> dict[str, str]:
    """Every `demo_route` name ForgeDemoStart resolves, with its destination."""
    text = text if text is not None else FORGE_DEMO_START.read_text(encoding="utf-8")
    pages = settings_pages if settings_pages is not None else android_settings_pages()
    out: dict[str, str] = {}
    resolve = _need(re.search(r"internal fun resolveRoute\(name: String\): Target\? \{(.*?)\n    \}", text, re.S),
                    "resolveRoute", FORGE_DEMO_START).group(1)
    for name, dest in re.findall(r'key == "([a-z0-9-]+)" -> (.+)', resolve):
        out[f"route:{name}"] = _kotlin_target(dest)
    if 'key.startsWith("page-")' in resolve:
        for p in pages:
            out.setdefault(f"route:page-{p.lower()}", f"ForgeSettingsPage.{p}")
    subs = _need(re.search(r"private val settingsSubs: Map<String, ForgeSettingsSub> = mapOf\((.*?)\n    \)", text, re.S),
                 "settingsSubs", FORGE_DEMO_START).group(1)
    for name, case in re.findall(r'"([a-z0-9-]+)" to ForgeSettingsSub\.(\w+)', subs):
        out.setdefault(f"route:{name}", f"ForgeSettingsSub.{case}")
    more = _need(re.search(r"private val moreRoutes: Map<String, MoreDest> = mapOf\((.*?)\n    \)", text, re.S),
                 "moreRoutes", FORGE_DEMO_START).group(1)
    for name, case in re.findall(r'"([a-z0-9-]+)" to MoreDest\.(\w+)', more):
        out.setdefault(f"route:{name}", f"MoreDest.{case}")
    return out


def _kotlin_target(expr: str) -> str:
    expr = expr.strip()
    m = re.match(r"Target\.Settings\(ForgeSettingsPage\.(\w+), null\)", expr)
    if m:
        return f"ForgeSettingsPage.{m.group(1)}"
    if expr.startswith("Target.Settings(null, null)"):
        return "ForgeSettings"
    m = re.match(r"Target\.(\w+)", expr)
    return f"Target.{m.group(1)}" if m else expr


def android_known_routes(text: str | None = None) -> set[str]:
    """The names `ForgeDemoStart.knownRoutes()` reports, which the app's own self-check uses."""
    text = text if text is not None else FORGE_DEMO_START.read_text(encoding="utf-8")
    body = _need(re.search(r"internal fun knownRoutes\(\): Set<String> =(.*?)\n\n", text, re.S),
                 "knownRoutes", FORGE_DEMO_START).group(1)
    names = set(re.findall(r'"([a-z0-9-]+)"', body))
    if "moreRoutes.keys" in body:
        names |= {k.split(":", 1)[1] for k, v in android_routes(text).items() if v.startswith("MoreDest.")}
    if "settingsSubs.keys" in body:
        names |= {k.split(":", 1)[1] for k, v in android_routes(text).items() if v.startswith("ForgeSettingsSub.")}
    return names


def android_items() -> dict[str, str]:
    items = dict(android_tabs())
    items.update(android_routes())
    return items


def split_item(item: str) -> tuple[str, str]:
    """`"tab:today"` -> `("tab", "today")`; a bare name is a route, as in parity_shots.sh."""
    kind, sep, name = item.partition(":")
    if not sep:
        return "route", item
    if kind not in KINDS:
        raise ValueError(f"unknown launch kind in {item!r}")
    return kind, name


if __name__ == "__main__":
    import json
    import sys
    which = sys.argv[1] if len(sys.argv) > 1 else "ios"
    print(json.dumps(ios_items() if which == "ios" else android_items(), indent=1, sort_keys=True))
