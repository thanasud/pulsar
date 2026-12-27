"""A reminder may not wait for the notification centre on the main thread (seen 2026-12-25: the app stood still at launch).

`Strand/System/NotificationQueue.swift` is the way in. The files below talk to the centre themselves because the call
already runs off the main thread, on a queue of its own, or before the app opens anything.
"""
import pathlib
import re
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
CALL = re.compile(r"\.(removePendingNotificationRequests|removeDeliveredNotifications|"
                  r"removeAllPendingNotificationRequests|removeAllDeliveredNotifications)\b")
ALLOWED = {
    "Strand/System/NotificationQueue.swift": "the queue itself",
    "Strand/App/AppModel.swift": "the smart alarm's own queue",
    "Strand/System/SyncReminder.swift": "its own queue",
    "Strand/Data/FullErase.swift": "runs before the app opens anything, on purpose",
    "Strand/Screens/SessionRPECard.swift": "async functions outside the main actor",
    "Strand/System/CoachBriefScheduler.swift": "inside the centre's own callback",
    "StrandiOS/Forge/Studio/StudioReminderScheduler.swift": "a nonisolated async function",
}


class NotificationQueueTests(unittest.TestCase):
    def test_removals_go_through_the_queue(self):
        users = set()
        for folder in ("Strand", "StrandiOS", "StrandiOSShared"):
            for path in (ROOT / folder).rglob("*.swift"):
                code = "\n".join(l for l in path.read_text(encoding="utf-8").splitlines()
                                 if not l.lstrip().startswith("//"))
                if CALL.search(code):
                    users.add(path.relative_to(ROOT).as_posix())
        self.assertEqual(users - set(ALLOWED), set(),
                         "call NotificationQueue instead, or say in ALLOWED why the main thread cannot wait there")
        self.assertEqual(set(ALLOWED) - users, set(), "no longer calls the centre itself: drop it from ALLOWED")


if __name__ == "__main__":
    unittest.main()
