# Android counterpart map for the "lebendig" work

Read-only survey of branch `feature/lebendig` (2026-12-17). Paths are relative to the worktree root. Line numbers are
from this tree and drift; (?) marks anything not confirmed by reading the code itself.

Abbreviations: `A/` = `android/app/src/main/java/com/noop/`, `N/` = `Packages/NoopCoreJNI/Sources/NoopCore/`,
`F/` = `A/ui/forge/`.

## 0. How sharing works here (read first)

- `N/Shared/` is a folder of **symlinks to app-target Swift** (`Strand/AI`, `Strand/Data`, `Strand/Forge`, ...), compiled
  into the Android core. So a file under `Strand/` that is symlinked there (e.g. `ForgeTimeline.swift`,
  `LivelyMomentsText.swift`, `MomentumBuilder.swift`, `AppMessages.swift`, `CoachDailyLetters.swift`,
  `SessionRPEEntry.swift`, `ProactiveCoach.swift`) is already one implementation for both phones. A new shared Strand
  file needs its symlink in `N/Shared/` (?: confirm the exact add procedure in `android/swift-core/build-swift-core.sh`
  and `Packages/NoopCoreJNI/Package.swift` comment on line 7). View code (`StrandiOS/`, SwiftUI) is never shared.
- Kotlin never has an `external fun` per feature. There is **one** native entry, `SwiftCore.nativeCall(op, args)`
  (`A/core/SwiftCore.kt:68`, `@_cdecl Java_com_noop_core_SwiftCore_nativeCall` at `N/JNIExports.swift:205`), and ops are
  string-keyed JSON in / JSON out, dispatched by the big `switch` in `N/CoreCall.swift` (`perform`, line 31; chain
  of `performHevy/Training/Misc/Goals/Health/Read` at lines 500-505).
- Parity gate: `docs/fork/android/screen-map.json` groups (`today`, `settings`, `coach`, `journal`, `momentum`,
  `training-studio`, ...). A commit touching a mapped iOS file must touch the Android side or carry
  `Android: <why>` / `Android-follow-up: <what>` (`Tools/check_platform_parity.py`). **A new iOS screen needs its map
  entry in the same commit.** Notably `Strand/Forge/ForgeTimeline.swift`, `ForgeNotices.swift` and
  `Strand/AI/CoachDailyLetters.swift` are in no group (?) so the gate does not see them.

## 1. Today screen

| iOS piece | iOS ref | Android | Shared / duplicated |
|---|---|---|---|
| Screen shell | `StrandiOS/Forge/ForgeTodayView.swift` (2610 lines; `body` ~l.170-240) | `F/ForgeToday.kt` `ForgeTodayScreen` l.133; column l.468-640 | UI duplicated; data via core |
| Rings hero | `hero` l.352 | `Hero` l.755, `ScoreSlot` l.828, `HeroRingLayout` l.937, `OrganicRing.kt` | Rings figures shared: core op `today.snapshot` (`N/CoreTodaySnapshot.swift`, `N/CoreCall+Read.swift:215`, Kotlin `A/core/CoreTodaySnapshot.kt`). Ring drawing duplicated |
| Health alert banner | `HealthAlertBanner()` l.179 (`Strand/Screens/...`) | `ForgeToday.kt:478-479` -> `com.noop.ui.IllnessBanner` (`A/ui/TodayReadinessSections.kt:707`); state `AppViewModel.healthAlert` l.677 / `illnessAlertMessage` l.2795 | Text from core (`CoreIllness.alertMessage`); gating (14 days, switch, window) in Kotlin (`IllnessAlertNotifier.withWindow`) |
| Strap sync warning | `StrapSyncWarningCard()` l.181 (`StrandiOS/Forge/StrapSyncWarningCard.swift`) | `F/StrapSyncWarningCard.kt`, call `ForgeToday.kt:483` | UI twin; rule (?) Kotlin-side |
| First week line | `snapshot.firstWeek` l.125-190, `ForgeFirstWeekLine` | `ForgeToday.kt:484-496`, `F/ForgeHelpPage.kt:189` `ForgeFirstWeekLine`; ops `CoreHelp.firstWeek()` / `dismissFirstWeek()` (`N/CoreCall+Read.swift:205-220`) | Text + dismiss state in core |
| todayCard (advice + Momentum top + hints + proposal) | `todayCard` l.1236-1290; `MomentumDoneToday` l.2574; `TodayCardHidden` l.2598 | `F/ForgeTodayHint.kt` `ForgeTodayCard` l.265; `TodayNotices` l.76; `TodayHints`; swipe-away `TodayCardHidden` l.305/507; call `ForgeToday.kt:574-581` | Momentum feed from core (`momentum.feed`); advice words `CoreCoach.adviceWords`; assembly of hints and the "top = first message unless a Momentum tile is on board" rule **duplicated in Kotlin** (`ForgeTodayHint.kt:~290-300`) |
| Momentum tile | tile in tile board | `ForgeToday.kt:391` `ForgeTodayMomentum` -> `F/ForgeMomentum.kt:144` | see 4 |
| Timeline (`ForgeTimeline`, `ForgeNotices`, `TimelineFeed`) | `ForgeTodayView.swift` l.546-1100 (rail, entries, notice cards, coach cards); builder `Strand/Forge/ForgeTimeline.swift` `build` l.236; notices `Strand/Forge/ForgeNotices.swift`; cooldown `Packages/StrandAnalytics/.../TimelineFeed.swift` | `F/ForgeTodayTimeline.kt` (547 lines): `TodayTimeline.entries` l.123 (assembly), `ForgeTodayTimeline` l.173, `CoachNoteCard` l.352, `CoachWhySheet` l.389; notices in `ForgeTodayHint.kt` (`TodayNotices`) | **Only the cooldown is shared**: op `timeline.admit` (`N/CoreCall...:184`, `TodayNotices` l.127 passes `lessOften`). The entry assembly (`ForgeTimeline.build`) is **re-implemented in Kotlin** although `ForgeTimeline.swift` is symlinked into `N/Shared` and not exposed as an op. Coach notes come from op `coach.notes` (`N/CoreCoach.swift:256`, `A/core/CoreCoach.kt:263`) |
| Coach note controls | thumbs `rate` l.799, "hear it less often" l.999, entry menu hide/mute l.748-766, `answer`/`followUps` l.1113-1158 | `CoachNoteCard` has Why sheet, follow-ups, reply chips (-> coach chat). **No thumbs, no "less often" ask, no per-entry menu (?)**. `LESS_OFTEN_KEY`/`MUTED_KEY` exist in `TodayNotices` but I found no Android UI writing them (?) | gap |

Gaps: coach-note thumbs and ask-less-often flow; per-entry hide/mute menu (?); inline answer to a note (`answer(entry, reply)` l.1113 writes into the note, Android replies open the chat instead). Anything new on Today should be a core op returning ready words, since the timeline/hint assembly already drifts between platforms.

## 2. Journal morning sheet and "last night" header

| iOS | Android | Shared |
|---|---|---|
| `Strand/Screens/Journal/JournalMorningSheet.swift` `JournalMorning.due` l.14-40 (switch `journal.morning.enabled`, shownOn `journal.morning.shownOn`) | `A/ui/JournalBook.kt:1288-1313` `object JournalMorning.due`, sheet `JournalMorningSheet` l.~1317 | Rule `JournalBook.morningDue` in `Packages/StrandCore/.../Journal/JournalBook.swift`; JNI op `journal.morningDue` (`N/CoreJournal.swift:143`), Kotlin `A/core/CoreJournal.kt:232`. Kotlin keeps the 4-12 o'clock window (`hour !in 4 until 12`, l.1305) in front of the core call, so the window is **duplicated** (?: the core also takes `hour`) |
| Opened from `RootTabView` shell | `F/ForgeRoot.kt:142-196` `ForgeMorningJournalHost` (ON_RESUME observer, then a popup letter if the journal is not due) | Kotlin-only host |
| `ForgeLastNightHeader` `StrandiOS/Forge/ForgeMorningSheet.swift:38`; rule `ForgeMorningSheet.fresh` l.27, `ratingQuestion = "How did you sleep?"` stored as numeric journal entry 1/2/3 | `F/ForgeMorningSheet.kt` `fresh` l.109, `dayOf` l.119, `latestNight` l.123, `ForgeLastNightHeader` l.135, `MorningRatingCard` l.203; writes via `repo.journal(...)` | `fresh` gate is a Kotlin copy of the Swift one (14 h, same local day). Not in the core. |

The morning sleep rating exists a second time inside LivelyMoments (see 3, scale `sleep_quality_felt`, mapped 1..3 <-> 2..4 by `LivelyMoments.scale(forAnswer:)`). Two writers of the same fact (journal "How did you sleep?" vs `sleep_quality_felt`): check that `LivelyMoments.sleepAnswer` reads the journal row (?; `LivelyMoments.swift:252`).

Gaps: none in function; iOS-only: nothing found. Opportunity: moving `fresh` and the 4-12 window into the core would make the header and the Momentum morning talk read one fact.

## 3. LivelyMoments (morning talk, workout moment)

- Core logic: `Packages/StrandCore/Sources/StrandCore/Moments/LivelyMoments.swift` (`morning` l.56, `workout` l.148, `read` l.205, `answerMorning` l.265, `answerWorkout` l.271, `feelCursor` l.195, `Shown` repeat log l.287+). Wording: `Strand/Data/LivelyMomentsText.swift` (symlinked in `N/Shared`): `messages` l.15, `experimentReminders` l.51, `message(_:Morning)` l.98, `message(_:Workout)` l.140, `answering` l.151, `answer` l.167.
- They surface as `MomentumMessage`s with `answers`, `answerKey`, `answered`, inside the **Momentum feed**: `N/CoreMomentum.swift` `feed` builds `c.moments = LivelyMomentsText.messages(...)` and encodes `answers/answerKey/answered` (l.~110-140).
- JNI: `momentum.feed`, `momentum.answer` (`N/CoreCall+Goals.swift:142` -> `CoreMomentum.answer` -> `LivelyMomentsText.answer`), `momentum.snooze`, `momentum.tileHidden`, `momentum.day`.
- Kotlin: wrapper `A/core/CoreMomentum.kt` (`Message.answers`, `answerKey`, `answered`; `answer(kind,key,value)` l.~33 calls `momentum.answer`; `feed(context, dismissedWorkouts, live)`). UI: `MomentumAnswers` `F/ForgeMomentum.kt:352` (chips; tap -> `CoreMomentum.answer` -> `onAnswered()` bumps `retry` to refetch), used by `MomentumFrontCard` (l.312) and `MomentumMessageCard` (`F/ForgeMomentumCard.kt:99`, not in `compact`).
- So Android already shows and answers both moments with **no extra code**, wherever a Momentum message is shown (Today card, Momentum tile, Momentum page). Only the settings the core cannot see are passed from Kotlin (`dismissedWorkouts`, `patternsShown`, `distanceSystem`).
- Gaps: no notification/lock-screen surface for either moment on either platform (?). iOS twin tests: `Packages/NoopCoreJNI/Tests/NoopCoreTests/PatternSuggestionsCoreTests.swift:142`. If a new moment kind is added: add the `MomentumKind` case in `Packages/StrandAnalytics/.../MomentumFeed.swift:25`, wording in `LivelyMomentsText`, and Kotlin only needs an icon in `momentumIcon` (`ForgeMomentumCard.kt:131`) and a destination string handled in the page's `onDestination` (`ForgeToday.kt:243` region).

## 4. Momentum, inbox, letters, coach notes

| Piece | iOS | Android | Shared |
|---|---|---|---|
| Momentum feed | `Strand/Data/MomentumBuilder.swift`, `MomentumResolver.swift`, `MomentumCopy.swift`, `Packages/StrandAnalytics/.../MomentumFeed.swift` | `A/core/CoreMomentum.kt`; core `N/CoreMomentum.swift` | Fully shared (build, rank, word). Dwell/snooze bookkeeping keys live in Kotlin prefs under Apple's keys |
| Momentum page | `Strand/Screens/MomentumView.swift` | `F/ForgeMomentum.kt:225` `ForgeMomentumPage`, stack l.274 | UI twin |
| Momentum tile | tile board | `F/ForgeMomentum.kt:144` | UI twin |
| Done-today ticks | `MomentumDoneToday` (`ForgeTodayView.swift:2574`) | `MomentumDoneToday` in Kotlin (used `ForgeTodayHint.kt:~290`) | **duplicated** |
| Inbox | `Strand/Screens/UpdatesInboxView.swift:14`; store `Strand/Data/AppMessages.swift` (`AppMessageKind` l.39) | `A/ui/UpdatesInboxScreen.kt:104`; store `A/ui/UpdateStore.kt:107` (JSON blob in prefs); wrapper `A/core/CoreMessages.kt` (ops `messages.post/list/read/readAll/dismiss/remove/removeAnswered/letter/answerQuestion/popupLetter/setLetter/tip/words`, `N/CoreMessages.swift`) | Logic shared (`AppMessages.swift` symlinked); storage format opaque in Kotlin; pickers in Kotlin |
| Letters | `Strand/Screens/CoachLetterView.swift`; `Strand/AI/CoachDailyLetters.swift` (`morningDue` l.105, `dailyLetterIfDue` l.265), `CoachLetters.swift` | `A/ui/CoachLetterPage.kt:57`, `CoachLetterDialog` `UpdatesInboxScreen.kt:783`; wrapper `CoreCoach.dailyLetter` (`A/core/CoreCoach.kt:~406`), switches `coach.letters` (l.402); trigger in `A/notif/AppMessageNotifier.kt:~314-330` (twin of `dailyLetterIfDue`); popup letter after the morning page in `F/ForgeRoot.kt:~170` | Writing and due rule shared; scheduling/trigger Kotlin |
| Coach notes on Today | `AICoach+ForgeNotes.swift` `runForgeNotesIfDue` l.29; `Strand/Forge/ForgeCoachNotes.swift` | op `coach.notes` (list) + `CoachNoteCard`; generation runs in the core (`N/CoreCoach.swift:~1428` morning note) | shared; see gaps in 1 |

Gaps: inbox is Android-complete as far as I saw (letters, questions, week recap channel). Coach-note thumbs (1). Android has no `GoalMaintenance` notice (`Strand/AI/GoalMaintenance.swift`; grep for `GoalMaintenance` in `A/` empty), though `GoalMaintenanceMomentum.swift` is symlinked into the core so its Momentum message does arrive.

## 5. Workout feel / session RPE, Studio completion

- iOS `Strand/Screens/SessionRPECard.swift:14` (used from `WorkoutDetailView.swift:138,841`, `StrengthSessionDetailView.swift:82`, `TrainingWorkoutSummaryView.swift:95`); model `Strand/Data/SessionRPEEntry.swift` (`record` l.55, `read` l.31, `timing` l.41; table `training_session_rating` via `WhoopStore.replaceTrainingSessionRating`). Reminder notification inside the card file (`UNUserNotificationCenter`).
- Android: rating UI inside `F/ForgeTrainingSessionDetail.kt:~160-195` (RPE slider, edit); op `training.sessionRating` (`N/CoreCall+Training.swift:329` -> `CoreTrainingSession.rate`), wrapper `A/core/CoreTrainingSession.kt:~33` `rate(id, rpe, remove, dismissed)`; reminder `A/notif/SessionRatingReminderWorker.kt` (reads `CoreTrainingReminders.Candidate`, op `training.sessionReminders`), prefs `F/ForgeSessionRatingPreferences.kt:18`. Table is reached **only through core ops** (no entity in `Entities.kt`).
- Whether Android shows the rating card on a plain (non-strength) workout detail: I found `.rate(` only in `ForgeTrainingSessionDetail.kt`, `CoachViewModel`, `CoachChatParts`, `ForgeYesterdayCheck` (?). `F/ForgeWorkouts.kt` has no rpe match, so cardio/detected workout detail may lack the card: **possible gap (?)**.
- Studio completion: iOS `StrandiOS/Forge/Studio/StudioCompletionView.swift`; Android `F/studio/ForgeStudioSessionCompletion.kt` (feeling chips l.151-160 from `feelings` the core returns, answers JSON `{effort, feeling, length, sore, liked}` l.230, op `studio.session.completion` l.86 via `CoreStudio.call` in `A/core/CoreStudio.kt`); logic in `N/CoreStudioSession.swift` (`StudioCompletionLogic`, `StudioCompletionAnswers`, l.279-330, symlink `StudioSessionLogic.swift`). Shared logic, UI twin.
- Note: Studio "How did it feel?" (`feeling` -2..2 chip) and `LivelyMoments` workout feel (`feelCursor`, `answerWorkout`) are two different stores (?). Decide which one is the single readout before adding a third.

## 6. Settings pages, and homes for new pages

- iOS hub: `StrandiOS/Forge/ForgeSettingsHubs.swift`, `ForgeSettingsView.swift`; notifications `Strand/Screens/NotificationSettingsView.swift` (this one is the **wrist alerts** mirror: master toggle, per-category, quiet, behaviour), automations `Strand/Screens/AutomationsView.swift`; coach proactivity `Strand/Screens/CoachSettingsView.swift` + `Strand/AI/ProactiveCoach.swift` (`ProactiveLevel`, key `ai.proactiveLevel`).
- Android: hub model in `F/ForgeSettings.kt`: `enum ForgeSettingsPage` l.182 (Notifications l.192, WristAlerts, QuietHours, Coach l.191 `hosted = true`), `HUB_GROUPS` l.208, sub pages `enum ForgeSettingsSub` l.226, page `when` l.551 (`Notifications -> NotificationsSection`) and l.716 (`Coach -> CoachSettingsPages`), hub rows l.451-463, search index `F/ForgeSettingsSearch.kt` (`SettingsSearchEntry`).
  - Notifications page body: `F/ForgeSettingsAlerts.kt:515` `NotificationsSection` (battery, daily reports, health alerts, report, shortcuts to training/food/wind-down/body/journal/goals/coach contact l.555 `CoachContactShortcut`). Wrist alerts: `WristAlertsSection` l.397; classic `A/ui/NotificationsSettingsScreen.kt:154`. Automations: `A/ui/AutomationsScreen.kt` (nap detection card etc.).
  - Coach: `F/ForgeSettingsShell.kt:56` `CoachSettingsPages` hub of five pages; sections enum `A/ui/CoachSettingsScreen.kt:57` (`All, Hub, Connection, Coaching, Privacy, Chat, Contact`); proactive level picker `CoachSettingsCards.kt:74` (`ChoiceCard(... "proactive")`, in `Contact`, "When the coach gets in touch"); letters `CoachSettingsCards.kt:~79`; settings values are core-owned (`vm.updateCoachSettings(JSONObject)`, `CoreCoach`).
- **Where a "voice dial" page would live (proposal):** a new row in the Coach hub (`CoachSettingsPages`, next to Coaching/Contact), reusing `ChoiceCard`/`Segmented`/`ToggleRow` (`CoachSettingsCards.kt:278-311`) with the setting stored in the core's coach settings (`coach.settings` via `updateCoachSettings`), as proactive and length already are. iOS counterpart: a section in `CoachSettingsView`. Alternatively a top-level `ForgeSettingsPage` entry plus `HUB_GROUPS` row, a `when` branch and a search entry (five touch points in `ForgeSettings.kt`/`ForgeSettingsSearch.kt`).
- **"What the app learned" page (proposal):** closest existing pieces: coach memory page (`A/ui/CoachMemoryPage.kt`, iOS memory page, core `CoreCoachMemory`), hidden patterns (`A/core/CoreHiddenPatterns.kt`, iOS `HiddenPatternsCard`), `Packages/StrandCore/.../ModelLearning.swift`, `AthleteModel*.swift` (no Android op for these found, (?): grep `ModelLearning`/`AthleteModel` in `N/` before assuming). Home: Settings > Data group next to `YourData` (`F/ForgeYourData.kt`, `ForgeSettingsSub.YourData`), or a section inside the memory page. Needs a core op returning ready-worded lines (like `journal.coachLines`).
- Both platforms must add the page in the same commit (`settings` group in `screen-map.json`) or carry an `Android-follow-up:` line.

## 7. How a new core API reaches Kotlin (worked example: `today.snapshot`)

Commit pair `031e4c356` (core) + `56cc1f664` (Android), plus `4022e48b6`.

1. **Core function** (Swift): `Packages/StrandAnalytics`/`StrandCore` holds the pure logic (`TodaySnapshot`). The JNI-side adapter `N/CoreTodaySnapshot.swift` (76 lines): `enum CoreTodaySnapshot { struct Out: Encodable; static func snapshot(reader:day:hrvEpoch:recoveryEpoch:suppressedWakeDays:now:) }`, reading the store with `StoreReader`.
2. **Op registration** (no `@_cdecl` needed): add a `case "today.snapshot":` to the group switch, here `N/CoreCall+Read.swift:215`:
   `return CoreRead.json(CoreTodaySnapshot.out(await CoreTodaySnapshot.snapshot(reader: reader, day: ..., hrvEpoch: double("hrvEpoch", 0), ...)))`. Args arrive as `[String: Any]` with helpers `string/int/double/bool`; `ok(true)` for acks; return `nil` falls through to the next group. Groups are chained at `N/CoreCall.swift:447-505`.
3. **Swift test**: `Packages/NoopCoreJNI/Tests/NoopCoreTests/CoreTodaySnapshotTests.swift` (real in-memory store).
4. **Kotlin wrapper**: `A/core/CoreTodaySnapshot.kt`: `object` with a `data class Snapshot`, `read(context, day)` building `JSONObject` args (prefs the core cannot see, e.g. epochs from `NoopPrefs`), `SwiftCore.call("today.snapshot", args.toString())`, `parse(json)` that returns null on `{"error":...}`. Guard `if (!SwiftCore.available) return null`. Blocking: call from `Dispatchers.IO`.
5. **Kotlin test**: `android/app/src/test/java/com/noop/core/CoreTodaySnapshotTest.kt` pins the JSON shape (`parse`).
6. **Compose usage**: `A/ui/TodayScores.kt`, `A/ui/TodayScoring.kt`, `F/ForgeToday.kt` read it inside `produceState`/`withContext(Dispatchers.IO)`, re-keyed on `CoreShadow.dataRevision` (`ForgeTodayHint.kt:~273`) so a store change refreshes it.
7. Copy this for any new feature: one Swift file in `N/`, one `case`, one Kotlin `object` in `A/core/`, one JSON-shape test each side. Strings that the core words come back already localized (`CoreLocalization`); new Android string resources are only for Kotlin-owned UI (i18n gate: `Tools/i18n_audit.py --ci origin/main`).

**New WhoopStore table:**
- Add a `WhoopStore` migration (+ test); Android runs the same GRDB migrations (`docs/fork/AGENT_RULES.md`: "never a Room entity/DAO/migration").
- `schema_oracle.json` exists twice and must be identical: `Packages/WhoopStore/Tests/WhoopStoreTests/Resources/schema_oracle.json` and `android/app/src/test/resources/schema_oracle.json` (checked by `SchemaOracleTests.swift`; also `AndroidDaoColumnsTests.swift`). A new table changes both.
- **Preferred path**: reach the table only through core ops (e.g. `training_session_rating` is not in `Entities.kt`/`WhoopDao.kt` at all; Android reads it through `training.sessionRating`/`training.sessionDetail`).
- **DAO path** (legacy tables only): `Tools/gen_core_dao.py` reads the Room-style annotated interfaces `A/data/WhoopDao.kt`, `DeviceRegistryDao.kt` and classes `Entities.kt`, `PairedDevice.kt`, and writes `A/data/CoreWhoopDao.kt` (SQL runs in the core through `CoreDb`). `python3 Tools/gen_core_dao.py` regenerates, `--check` is run by the Tools tests. Only needed when Kotlin must run its own SQL on the table; columns missing from the store go in `CORE_ABSENT`. Raw SQL escape hatch: `N/CoreSql.swift` / `A/core/CoreDb.kt` (?).
- Analysis-affecting new derived data: record `Analysis migration required: yes/no`; if yes add a `AnalysisRecipe.RebuildStep` rather than a migration of its own (AGENT_RULES).

## 8. Notifiers and workers: Android vs iOS

| Android (`A/notif/` unless noted) | iOS twin | Notes |
|---|---|---|
| `AppMessageNotifier.kt` (raise/withdraw/deliver, night-missing, not-worn, sleep-debt, week recap, personal best, daily letters trigger l.~314) | `Strand/System/AppMessageNotifier.swift`, `AICoach+ForgeNotes.swift`, `CoachDailyLetters.swift` | texts/rules from core `messages.*` |
| `MorningAdviceNotifier.kt` | `Strand/System/MorningAdviceNotifier.swift` | called from `AppViewModel.kt:1244` |
| `A/ui/CoachBriefScheduler.kt` (WorkManager) | `Strand/System/CoachBriefScheduler.swift` | |
| `A/ui/CoachReminders.kt` (check-in, plan reminder) | `Strand/System/CoachCheckIn.swift`, `Strand/AI/PlanReminder.swift` | |
| `IllnessAlertNotifier.kt` | `Strand/System/IllnessNotifier.swift` | |
| `StrainTargetNotifier.kt`, `TrainingLoadNotifier.kt` | same names in `Strand/System/` | |
| `BatteryAlertNotifier.kt`, `StaleBatteryWorker.kt` | `Strand/System/BatteryNotifier.swift` | |
| `GoalNoticeNotifier.kt` | `Strand/AI/GoalEventNotifier.swift` | `GoalMaintenance.swift` has none (?) |
| `ActivitySuggestionNotifier.kt` | `Strand/System/ActivitySuggestionNotifier.swift` | |
| `StressCheckInNotifier.kt` | (?) in `AppModel.swift` | |
| `SessionRatingReminderWorker.kt` | in `SessionRPECard.swift` | core `training.sessionReminders` |
| `JournalReminder.kt`, `A/ui/JournalReminder.kt`, `F/ForgeJournalReminder.kt` | `Strand/System/JournalReminder.swift` | |
| `BodyMeasurementReminder.kt`, `FertileReminder.kt` | same names in `Strand/System/` | |
| `SmartAlarmNotifier.kt` + `A/alarm/*` | `AppModel.postSmartAlarm`, `WindDownNudge.swift` | |
| `ReportAnswerNotifier.kt` | `Strand/System/ProjectReportWatcher.swift` | |
| `A/ui/forge/studio/StudioReminderScheduler.kt` | `StrandiOS/Forge/Studio/StudioReminderScheduler.swift` | |
| food reminders (`F/ForgeFood*.kt`, `ForgeFoodNotes.kt`) | `StrandiOS/Forge/Food/FoodReminders.swift` | |
| `A/ai/CoachMemoryWorker.kt` | `SemanticMemoryBackgroundTask` | |
| `A/core/StoreCompactionWorker.kt`, `A/push/SelfHostedPushWorker.kt`, `HevyAutoImportScheduler`, `DebugExportScheduler` | n/a or other | Android housekeeping |
| `WristNotifications.kt`, `NoopWristChannels.kt`, `NotifPrefs.kt`, `NotifText.kt`, `QuietHoursDnd.kt` | wrist alerts / `NotificationPresenter.swift` | channel registry: new channels go in `NoopWristChannels` (l.39-51 lists the `MESSAGES_CHANNEL`, `MorningAdviceNotifier.CHANNEL`, ...) |

iOS notifiers with **no Android twin found**: `WorkoutWarningNotifier.swift` (only `ui/WorkoutVoice.kt` mentions it), `SyncReminder.swift`, `TrainingRestNotification.swift` (Android has an in-app `ForgeRestTimer.kt`/`ForgeLiftLogger.kt` mention, (?) not a notification), `GoalMaintenance.swift` notifications, `StrandApp.swift`/`OnboardingWizard.swift` permission flows (Android has its own). Android-only: `InactivityNotifier`, `PhoneCallReceiver`, `NoopNotificationListener` (wrist mirror).
Pattern for a new Android notifier: object with `check(context)`/`postIfDue(context)` called from `AppViewModel` after a refresh or from a WorkManager worker; findings/words come from a core op (`messages.nightCheck`, `messages.sleepDebtCheck`, `messages.weekRecap`, `messages.streakCheck`, `N/CoreMessages.swift:40-83`), posted through `AppMessageNotifier.raise`; quiet hours are the core's own rule (`ForgeCoachNotes.isQuiet`, `CoreCoach.kt:419`).

## Summary of main gaps and risks

1. Timeline/hint assembly is duplicated in Kotlin (`TodayTimeline.entries`, `TodayHints`, `MomentumDoneToday`) while `ForgeTimeline.swift` is already symlinked into the core: expose it as an op before adding new entry kinds.
2. Coach-note thumbs / ask-less-often / entry menu absent on Android (?).
3. Morning "fresh night" gate and the 4-12 o'clock window are Kotlin copies.
4. Session RPE card on non-strength workout detail may be missing on Android (?).
5. No Android twins for `WorkoutWarningNotifier`, `SyncReminder`, rest-timer notification, `GoalMaintenance` notices.
6. `ForgeTimeline.swift`, `ForgeNotices.swift`, `CoachDailyLetters.swift` are outside any `screen-map.json` group (?), so the parity gate will not warn.
