# Plan: Rhova 13.4.0

## Why
Moving from Pulsar 13.3.0 to Rhova 13.3.1 showed what a move loses (the coach's language, letter and sleep settings), and
the owner finds the coach chat confusing: which chat holds the morning letter, when a new chat starts, what is remembered.
Two rows in the coach's settings do nothing or double another one, and the body-scan import is hard to find.

## Out of scope
Light-sleep wake, exercise recognition (both wait for recordings), an iCloud container, the time-sensitive entitlement,
Xcode 27, Android UI. No push, no version upload.

## Rules for every builder
Smallest change that solves the step. No new dependencies. `Strand/` and `Packages/` must still compile for macOS 13; iOS
target 17.0. Every new `Strand` UI string goes through `String(localized:)`/`Text("…")`. Do NOT edit
`Tools/pulsar_texts.json`, the string catalogs, release notes or this plan: list each new English string with a short plain
Thai translation in the report. Commit per step, messages end with `Analysis migration required: no.` and the builder's
own Co-Authored-By line. No push. Notes in English. Stop and report a problem instead of improvising.
App-target tests (`StrandTests`, `StrandiOSTests`) cannot run on this Mac; they are only type-checked. Checks (one at a
time, the script waits for its lock, last line `RESULT ok`):
`V=/Users/thanasudratanathaworn/Desktop/whoop/pulsar/.git/pulsar-tools/verify.sh`
`bash $V <worktree> ios` | `bash $V <worktree> all` | `bash $V <worktree> test <Package> [filter]`

## Part A. Coach chat, one line of talk per day (Claude)
Files: `Strand/AI/AICoach.swift`, `AICoach+ForgeNotes.swift`, `CoachDailyLetters.swift`, `CoachLetters.swift`,
`Strand/Screens/CoachView.swift`, `UpdatesInboxView.swift`, `StrandiOS/App/RootTabView.swift`, `StrandTests/*Coach*`.
- A1 The day turns at 04:00 (`LogicalDay`), not at midnight, and also when the app was closed in between.
  `conversationDay: Int?` is replaced by the last activity of the active chat: stale when `LogicalDay.key(last) <
  LogicalDay.key(now)` AND the last message is more than 60 minutes old, so a talk going on over 04:00 is not cut.
  The first load at start applies the same rule. A chat the wearer opened from the history or from a letter counts as
  today's until the day turns. A clock that moves back never retires a chat. Remove `localEpochDay` if unused.
- A2 A letter lands in the day's chat: the chat that already holds today's brief or evening recap; else the active chat if
  it is not private and is empty or from today; else a new chat, which becomes the active one only when the active one is
  empty or stale. The letter never writes into a private chat or an old one. `writeDailyLetter`'s append is the only caller.
- A3 "Talk about it" on a daily letter opens the chat that holds that letter (same day and origin `.brief`/`.evening`,
  text containing the letter) instead of copying the letter into a new chat. Other letters, or one whose chat is gone, keep
  today's behaviour.
- A4 One morning text: while the morning letter is on and may still be written (`forgeNotesAllowed`, today's letter not
  attempted, or being written now), opening the chat writes no brief of its own. After the letter failed for the day, or
  when the wearer asks to write it again, the brief still works.
- A5 An empty chat offers "Continue the last chat" (newest chat that is not private, not archived and has a turn by the
  wearer), above "Earlier conversations". Between 00:00 and 05:00 the greeting is "What would you like to know?".
- A6 Starter cards and chips do not show through under the text box (composer background).
Done when: unit tests cover A1 to A4's rules as pure functions; `verify.sh all` ok; seen in the simulator.

## Part B. What a move loses, and the strap tap (Gemini, worktree `pulsar-gem`)
Allowed: `Strand/AI/CoachBackup.swift`, `StrandTests/CoachBackupTests.swift`,
`Packages/WhoopStore/Sources/WhoopStore/BackupSettings.swift` and its tests,
`android/app/src/main/java/com/noop/data/BackupSettings.kt` and `BackupSettingsCodecTest.kt`,
`Strand/System/PhoneAlarm.swift`, `Strand/App/AppModel.swift`, `Strand/Screens/OlderStrapRecordsCard.swift`,
`Strand/Data/OlderStrapRecordsText.swift`, `Strand/Data/DataBackup.swift`, `Strand/Screens/BackupSyncView.swift`.
- B1 `CoachBackup.carriedKeys` also carries: `coach.chat.replyLanguage`, `coach.chat.keepDays`, `coach.chat.autoReadAloud`,
  `coach.chat.dailyQuestionLimit`, `coach.chat.showSuggestions`, `coachLetters.length`, `coachLetters.morning.enabled`,
  `coachLetters.evening.enabled`, `coachBrief.timeMinutes`. Not `sendAudio` (a consent), not `voiceIdentifier` (a voice
  installed on that phone), no `lastDay`/`rewritten`/`sleptMinutes` stamps. Use the existing key constants where they
  are reachable. Test: a round trip carries them, the stamps stay out.
- B2 `BackupSettings` carries `sleep.motionAwareWake` (bool, iOS key `noopMotionAwareWake`) and `sleep.hrvWindow` (string,
  iOS key `hrv.window`), with the same canonical keys in the Kotlin whitelist mapped to Android's own preference names.
  If Android stores either one outside `NoopPrefs`, or the parity tests need more than the two lists, report it.
  An unknown `hrvWindow` value must fall back to whole night, as today. Tests on the Swift side via `test WhoopStore`.
- B3 `OlderStrapRecordsModel.keep` logs why a Keep failed (error text only, no data). While
  `LiveStoreReplacement.happened` is true (a restore was done and the app not restarted), Keep and Delete are not run and
  the notice says to close and reopen the app first.
- B4 The message after a restore also says: "Alarms are not part of a backup. Set yours again." (one place, the shared
  result text; check every caller).
- B5 A double tap on the strap stops the loud iPhone alarm while it RINGS: `PhoneAlarm.stopRinging()` calls
  `AlarmManager.shared.stop(id:)` for our seven ids whose `state == .alerting`, returns whether one was stopped.
  `handleDoubleTap` asks it right after `ble.tapStopsWristRepeat()` and, if it stopped one, logs and does nothing else.
  Never `cancel` (that would drop the weekly alarm), never touch an alarm that is not ringing, no change off iOS 26.1.
  The normal action must stay synchronous when no alarm can be ringing (loud alarm off).
Done when: `verify.sh <wt> test WhoopStore BackupSettings` and `verify.sh <wt> all` ok.

## Part C. Coach settings, app guide and scan import (Grok, worktree `pulsar-grok`)
Allowed: `Strand/Screens/CoachSettingsView.swift`, `Strand/Screens/CoachSettingsView+Routines.swift`,
`Strand/Help/HelpCatalog.swift`, `Strand/Data/AppPages.swift`, `StrandiOS/App/RootTabView.swift` (HelpTarget mapping only),
`Strand/Screens/BodyView.swift`, `Strand/Screens/LabBookView.swift`, `Strand/AI/CoachTools.swift` (description only),
`Packages/NoopCoreJNI/Tests/NoopCoreTests/HelpCatalogTests.swift` and the macOS target mapping if the enum needs it.
- C1 On iPhone the row "Morning suggestion on Today" goes (nothing there reads it; the Mac keeps it). "Daily check-in" is
  hidden while the morning letter is on and the check-in is off; if it is on it stays, so it can be switched off.
  When `coach.proactiveLevel == .off`, the letters card says "Letters are only written while proactive messages are on."
- C2 A new help topic `bodyScan` in section values: "Add a body scan": the Body page has "Import a scan", which reads a
  PDF or photo on the phone, shows the values to check, then saves them. Its target opens the Body page.
- C3 The Body page gets a button "Import a scan" in both states (empty and filled) under the measure button. It opens the
  existing "Review PDF or photo" flow of Health records (reuse `LabBookView`, e.g. an initializer flag that opens the
  importer once on appear). No second importer.
- C4 The coach's guide names every page: `coachClause` gets one more block built from `AppPages` ("PAGES", one line per
  tab: titles in the wearer's language, pages without a tab under "Search"), and the rule may cite it. Keep it under 2,500
  characters in English and Thai; pages that are switched off by default must not be promised as visible.
- C5 The body-measurement tool's description names every kind its result really returns (read the result builder); if muscle
  mass, lean mass or visceral fat are stored but not returned, report it, do not extend the result.
Done when: `verify.sh <wt> test NoopCoreJNI HelpCatalog` (or the package that holds the test) and `verify.sh <wt> all` ok.

## Part D. Together (Claude)
Thai texts, release note 13.4.0 (with the battery pack's charge, `01d332970`), version numbers, a look at the flaky
`SleepPresentationStoreTests` case, the whole check, a walk through in the simulator.

## Revisions after the review (these override the steps)
Review by gemini-4-neon-xhigh, 22 findings, 2026-12-28.
- Accepted, Part A (Claude): letters are matched without regard to line breaks; a letter waits until a running answer is
  finished before it is put in the chat; an empty private chat is never reused for a letter, a brief or a new chat; the
  rewrite path skips private chats; no second brief while a letter is being written; the chat's day is checked when the
  chat opens and before a photo, a check-in or a card question; reminders that a letter replaces come back when proactive
  messages are off (`CoachCheckIn`, `CoachBriefScheduler`, `WindDownNudge`); the retired Kotlin check of the old iOS text goes.
- Rejected: `noteSources` shared by background turns (older than this plan, own task); the plan's worry about `init`
  (nothing is retired in `init`).
- **B0 (new, first):** `applyStagedRestoreIfPresent` applies the settings of `coach.json` (its `defaults`) BEFORE
  `applyChats`, because `applyChats` prunes with `coach.chat.keepDays`; files and thread digests still go in after the
  chats with the known summaries. Test: a payload with a longer `keepDays` than the device keeps its old chats.
- **B1:** without `coach.chat.autoReadAloud` (a restored device must not start speaking private answers aloud); add it to
  the forbidden list in `CoachBackupTests`.
- **B2:** also wire both keys into `BackupSettingsBridge.snapshotJson` and `apply` in the Kotlin file and add them to its
  round-trip test. Android is not built on this Mac unless `android/gradlew` works offline; say which it was.
- **B3:** `refresh(app:)` returns early while `LiveStoreReplacement.happened` is true, so the ticker neither keeps nor
  scores; the card then shows the notice instead of its buttons, so nobody types DELETE for nothing.
- **B4:** `BackupSyncView` shows the sentence after a restore only (not after an undo, not in `AppRestart.explanation`
  itself). The onboarding's "Backup restored" page (`Strand/Onboarding/OnboardingWizard.swift`, now allowed) shows it too.
- **B5:** `stopRinging()` is synchronous and `@discardableResult -> Bool`: `guard isAuthorized`, read `alarms`, `stop(id:)`
  per id in its own do/catch. It does not wait for `tail`. Skip it when the loud alarm is off.
- **C1:** the hide rule is iOS only and reads "the morning letter is on and proactive messages are not off"; the same rule
  decides `morningBriefBar`. On the Mac nothing changes.
- **C2, C3:** the topic `bodyScan` exists only outside the shared core (`#if !NOOP_CORE`), since Android has no such
  button; the count in `HelpCatalogTests` stays. In the empty state the measure button and the scan button both show. The
  classic layout gets the scan button below its header. Open `LabBookView` by a push (`NavigationLink`/destination), and
  present its importer only after it has appeared, once. The Body page reloads when it comes back.
- **C4:** 2,500 characters is the cap for the new PAGES block alone, tested in `HelpCatalogTests`. Leave out actions
  (`isAction`), pages off by default, and `.appleHealth`/`.siri` under `#if NOOP_CORE`. `Tab` gets a localized title that
  reuses strings that already exist ("Today", "Training", "Nutrition", "Sleep", "Health").
