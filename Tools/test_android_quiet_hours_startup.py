"""Guard the first Swift library load against Android Quiet Hours startup work."""
import unittest
from pathlib import Path


class QuietHoursStartupTest(unittest.TestCase):
    def test_quiet_hours_waits_for_main_thread_swift_and_database_setup(self):
        root = Path(__file__).resolve().parents[1]
        source = (root / "android/app/src/main/java/com/noop/NoopApplication.kt").read_text(encoding="utf-8")
        startup = source.split("override fun onCreate() {", 1)[1].split("\n    }", 1)[0]
        # Both DND restoration and warming the sleep window can reach CoreRead.open.
        restore = startup.index("QuietHoursDnd.restore(this)")
        for setup in ("SwiftCore.start(this)", "CoreDb.init(this)"):
            self.assertLess(startup.index(setup), restore, f"{setup} must precede Quiet Hours restoration")
