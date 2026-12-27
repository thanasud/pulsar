"""The menu-colour table is one table on both phones (owner, 2026-12-18).

iOS `MenuTopic` (Packages/StrandDesign/Sources/StrandDesign/MenuHues.swift) and Android `MenuTopic`
(android/app/src/main/java/com/noop/ui/forge/ForgeMenuHues.kt) must name the same topics with the same hues.
That no group of the tabs' lists shows a hue twice is `CoreAppPagesTests` (NoopCoreJNI), which reads the lists themselves.
"""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SWIFT = ROOT / "Packages/StrandDesign/Sources/StrandDesign/MenuHues.swift"
KOTLIN = ROOT / "android/app/src/main/java/com/noop/ui/forge/ForgeMenuHues.kt"


def swift_table():
    text = SWIFT.read_text(encoding="utf-8")
    body = text[text.index("public var role: AppleInspiredColorRole"):]
    return dict(re.findall(r"case \.(\w+): return \.(\w+)", body[: body.index("public var color")]))


def kotlin_table():
    text = KOTLIN.read_text(encoding="utf-8")
    body = text[text.index("enum class MenuTopic"):]
    return dict(re.findall(r"^\s*(\w+)\(MenuHue\.(\w+)\)", body, re.M))


class MenuHuesParity(unittest.TestCase):
    def test_both_phones_share_one_topic_table(self):
        ios, android = swift_table(), kotlin_table()
        self.assertGreaterEqual(len(ios), 12, "the iOS MenuTopic table was not found")
        self.assertEqual(ios, android)


if __name__ == "__main__":
    unittest.main()
