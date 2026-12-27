# Where the work stands

Updated at every checkpoint (rules: [`AGENT_RULES.md`](AGENT_RULES.md), "Living state"). Newest facts only;
history lives in git and in [`decisions.md`](decisions.md).

Last updated: 2026-12-25 (release round for 13.2 on `fix/round-four`: the whole change since `origin/main` a43a820d9 is reviewed, notes and version are ready, build 338)

## Fourth round (2026-12-25, branch `fix/round-four`, not pushed)

On top of `fix/round-three` at c0b604def, which passed `Tools/local-tests.sh` and the `Tools/` tests; that commit is the one
offered for the push. Analysis migration required: no.

- "Plan the next weeks" after the first four kept only how many days the wearer trained, not which: Tuesday, Thursday and
  Sunday could become Monday, Wednesday and Saturday. The days stay now (`StudioAvailability.quick(keeping:)`), and so do the
  machines a beginner started on and the exercises they swapped away (`StudioBuilderState.open(after:)`). Both phones.
- Looked at and left: more Android screens on `rememberDataKey` (issue 119). Those left read daily values, which change with
  nearly every sync, so little would be saved and a stale figure risked.
- The first four weeks' short path counts its real steps and early weeks stay lighter (559eaa90c).
- Tester reports of 2026-12-24 (Discord, 5.0/MG on iPhone), both phones: the missing consent for the 5.0 alarm stands at the
  top of the alarm page and turning the alarm on gives it; Today's date has an arrow to yesterday and a calendar (iPhone:
  `ForgeTodayDayPage`, Android turns Today itself, whose rings now open the shown day); a sleep correction finds a night
  that was detected again or already corrected (`SleepNightEdit.successor`), and the page says that the times are saved; the
  strap in use without a link reads "Not connected" with a Reconnect button.
- Review of the whole change for 13.2, two passes. Fixed: dragging from Today's date scrolls the page again (iPhone); a
  coach's draft on Android starts only with the plan of the chosen day; a 5.0/MG out of reach counts as one on Android's alarm
  page too, so switching the alarm on there gives the consent it needs (`AppViewModel.strapIsFiveMg`).
- Pushed to `origin/main` as f7bac4f05 (2026-12-25). Core Linux went red there: the later rebuild of `spo2PctSample` failed
  where SQLite checks triggers on a rename (Android and Linux; Apple's build does not). Fixed on top, the test now runs in
  the strict setting on the Mac too. The 13.2 release waits for this fix on `main` with every check green.
- The theme branch `feature/aura-theme` is not part of 13.2.
- Open from the same reports: why the link drops after about an hour and why the app feels slower. Neither can be told
  without a strap log; the reply asks for it.
- A past day on Android's Today lists its night, heart figures, breathing, steps and workouts like the iPhone's page
  (`ForgePastDayFacts`); before, only the pinned tiles stood under its rings.
- Seen on the emulator in German: a past day with and without a workout, the alarm page of a 5.0 without its consent and
  after switching on, the devices page with "Not connected" and Reconnect. Seen on the iPhone simulator: Today's date, a
  past day, the alarm card.
- Not checked: the hand-over on a screen; the alarm and the link on a real strap; the watch on a screen. The full local test
  runs on the commit that carries this line; its stamp lives in the git directory.
- After 13.2: magnetarQ's pull requests 185 to 188 are not read yet; 185 touches the same 4.0 alarm repair as ours.

## Third review round (2026-12-25, branch `fix/round-three`, not pushed)

On top of `fix/next-round` at edbde2a11, which passed `Tools/local-tests.sh` as a whole. Read: "Begin today", the reminders'
queue, the last watch fix and Android's workout page. Analysis migration required: no.

- A strength or health plan begun today opened with the week's walk, on a Friday or Saturday with nothing else before the
  first full week. It opens with strength now; a running plan still opens easy (`PlanStart.opening`).
- A change made on the first full week of the review was missing after a switch to "Today" (`StudioBuilderState.change`).
- A race in a plan's own first week stays when its first session comes forward (no plan the solver makes had one; a coach's
  could).
- Deleting, restoring or detecting again an old night on Android names its wake day too (missed in edbde2a11).
- `Tools/test_android_edit_rescore.py` read the old wording and failed on edbde2a11: never push that commit by itself.
  `Tools/local-tests.sh` does not run the `Tools/` tests, so run them beside it.
- Rating a session on Android no longer empties its page for a moment and scrolls to the top.

## Android scores what an edit touched (2026-12-25, branch `fix/next-round`, not pushed)

On top of `fix/notification-waits` at 5ecfe137b, which passed `Tools/local-tests.sh` as a whole. Analysis migration
required: no.

- Android names the workouts it added, changed, merged or deleted (`editedWorkouts`), so the core derives only their days,
  as on the iPhone. Deleting one asked for no pass at all; it does now. Removing an import still derives every day.
- Android names the wake days of nights it corrected, deleted, restored or added (`editedSleepDays`), so the pass reaches a
  night older than 21 days. A changed night often moves the learned habits, and then every day is derived all the same.
- `HostWriteReuseTests` compares both with a full recalculation of the same store.
- The alarm lines @lukelangleyai sent on 2026-12-25 (issue 165) fit the repair on `feature/training-first-steps`: the strap
  kept its first alarm and rolled it forward a day. Still not seen on a real strap.

## Reminders off the main thread, second review (2026-12-25, branch `fix/notification-waits`, not pushed)

On top of `feature/training-first-steps` at 388f8e543, which passed `Tools/local-tests.sh` as a whole.

- Every reminder talks to the notification centre through `NotificationQueue` (one serial queue); the iPhone app stood still
  at launch when the centre was slow. Seen in the simulator right after boot: the queue waited, the main thread did not.
  `Tools/test_notification_queue.py` keeps it that way.
- Review findings fixed: Android's Rest, day and sleep-time reads carry the corrected rows (`CoreRead`); a refused strap alarm is not
  cleared in the three minutes after it rang; Android stays awake while an alarm is cleared and sent again; the background
  refresh waits for the queue before it ends.
- Left as it is: Compare and the coach show a corrected night's new Rest only after the pass that follows (seconds).
- Not checked: the alarm repeat on a real WHOOP 4.0.

## First steps in training (2026-12-24, branch `feature/training-first-steps`, not pushed)

Six gaps between the training app and a newcomer, closed on both phones with the logic in the core:

- "Build my first week" asks for time and place before the goal, offers up to 120 minutes and says when a question is still
  open. Strength sessions stay near fifty minutes whatever the day allows (their sets end them); a long run uses the time.
- An exercise done for the first time says how to find a weight (`FirstTimeGuide`).
- Exercise instructions in ten languages as text (`exercise-instructions.<code>.json`). The pictures are the owner's work.
- "Machine is taken" is the first row of the exercise menu. The stand-in is marked (`EquipmentSnapshot.standIn`) and not
  suggested for the routine afterwards.
- One sentence after a workout says what it was (`SessionTakeaway`). Android opens the session's page after a
  cardio workout too, once the recording is stored (`finishedWorkout`, `ForgeRoot`); not seen on a screen yet.
- A session of the last three days that was not done is offered once (`PlanAdaptation.missedSession`), today too when the
  plan's own days are full.
- Checked: the core tests, all Android unit tests, the i18n and `Tools/` tests, and the main points in the iPhone simulator in German. Not checked: StrandTests, the Mac
  build and `Tools/local-tests.sh`.

### The three ideas on the same branch (owner's yes of 2026-12-24; pictures and videos are the owner's own work)

- **Train first, plan afterwards, and the first four weeks.** Three questions (what for, minutes, place) make one workout that
  starts at once; afterwards the wearer picks days for four gentle weeks and gets one line a week, then what they can do now.
  Rules `StudioFirstSteps`, steps `StudioController+FirstSteps`, bridge `studio.first.*`, pages `StudioFirstViews.swift` and
  `ForgeStudioFirst.kt`. The planner now prefers a main press and pull; the persona golden of `golfer68` was rewritten for it.
- **Guided, Normal, Full** (`WorkoutDetail`, setting `training.detail`): only the running strength workout and the summaries.
  Guided shows one set and one button. Nobody is switched: without a choice everything shows as before, and the logger offers
  Guided within the first two workouts and Normal after eight guided ones, each once.
- **The night after** (`SessionEcho`): a workout's page places the night's resting heart rate and HRV beside the 30 nights
  before, and states the wearer's own pattern once eight nights after demanding and eight after easy days exist and differ
  clearly. Checked on one wearer's 151 nights: +4 bpm after demanding days in both halves of the period. One night is never
  called the workout's effect, and the evening is left out because ordinary moving changes it more. The Training tab shows one
  row the morning after a workout that was not a walk.

Analysis migration required: no for all three.

### Added on 2026-12-25 (same branch, not pushed)

- The 4.0 alarm (issue 165): a wake time the strap did not keep is cleared and sent again, at most twice, and Android's
  Alarms page warns like the iPhone's. Open: a real 4.0, and why the strap ignored the second time.
- The morning greeting names the night's length the Sleep page shows (it read the wake day's row, `LivelyMoments.read`).
- The iPhone food test that failed on 25 December only is fixed.
- Ten outside pull requests are merged into this branch with their authors' commits (173, 174, 175, 177 to 180, 182 to 184; the
  owner's yes of 2026-12-25). Changed on top: a 4.0 that sends v25 only is named in the strap log (173), the unconfirmed 4.0
  byte stays out of the blood oxygen table (175), the plain Today advice is "Train as usual today" from the core and every other
  case keeps its reason, the quick choice of sport and the swipe hint are back (179), Android's progress card follows the core
  (`CoreAnalysisMaintenance.announces`) and Rest follows a corrected night in the shared read (`exploreSeries`, 180).
- 176 goes back to its author (records of a strap with a restarted clock were dropped in a test), 181 stays open. The messages are
  drafts with the owner. Nothing is posted; GitHub shows the ten as merged once this branch is pushed.
- `fix/pr-review-round` was the trial merge of all twelve: never push it.

### Begin today, and the review of the branch (2026-12-25)

- **A plan can begin today** (`PlanStart`, `StudioBeginLogic`): under the finished plan and on a draft the wearer picks between
  today and the plan's own first day. The rest of this week becomes a short week in front; every later week keeps its date and
  its content, so a race stays where it is. When the plan has nothing today, one session moves there if the days around it
  allow it, else the choice is not shown. The growth limits leave the short week out (`PlanStart.weeksBefore`). The next
  week's start stays the first choice.
- A review by a fresh agent gave 16 findings; 15 are fixed. The 16th was no fault: a swapped exercise opens on the wearer's own last weight
  for the new exercise, and only without one on an empty field with the help for a first weight.
- What changed with it: engine 5 (plans of an older engine keep their exercises), the way in shows only up to two workouts in 28 days,
  Guided is counted from the first guided workout, a first workout keeps one day of grace, a workout before 04:00 belongs to
  the evening before, a race or a fixed date is never offered as made up.
- **A yes to strength is kept.** Beside a running or cycling goal alone, the yes brought no strength at all: only the balanced
  plan's WHO floor asked for it and the next run always outweighed it. Now it is a floor in every strategy
  (`SolverDemands.promisedStrengthSessions`): two sessions once two days stay for the sport (three before a race), else one,
  with two sets per exercise. The question therefore no longer promises "two". Found by trying the short way in the simulator.
- The minimal plan's long session starts at 40 minutes instead of 20, so it is longer than its 30-minute quality session. Four
  persona goldens (cyclist, hybrid, riderPower, swimmer) were rewritten; their minimal plans cover the goals better or the same.
- `CoreGoalsTests` failed on a Friday on `origin/main` too: the pinned snapshot lacked `todayLine`, which only some weekdays carry.
- Seen on the Android emulator in German: the way in, the first workout guided with a swap, the summary, the four weeks, the
  quick plan with strength begun today, the setting, the night after a run. Found there and fixed: the empty plan every store is
  born with hid the way in from every new Android user (`isUntouchedHolder`), and a first workout saved after less than five
  minutes could not be started again on either phone (`StudioController.firstRoutine`).
- Android's page of an endurance workout now follows the iPhone's (`ForgeWorkoutDetail.kt`); the classic sheet is gone. Seen on
  the emulator with a run and a ride; no demo workout has a route, so height and splits are only covered by tests.

### The watch while training, after a tester's report (2026-12-25)

- The workout list on the watch jumped back to today's plan with every update from the phone, so nothing could be picked. It
  keeps its place now.
- Phone and watch follow one strength session: an end, a discard or a pause on one side reaches the other, "End" on the wrist
  gets an answer (saved, no set done yet, not saved, no such session) and works with the phone's logger closed or the phone
  out of reach. A phone woken by the message reopens its session first.
- A workout from the watch is stored once per id and stays on the watch until the phone really stored it (a full disk leaves it
  waiting). A strength recording carries the session's id, so one restarted after a flat battery is paired with its sets.
- On the watch: undo of the last set, sets added to the right exercise, laps, splits and climb that survive a restart, a session
  forgotten for four hours is closed.
- Two reviews by fresh agents: twelve findings, then ten more on those fixes, all fixed. The worst one could have left an outdoor
  recording without route and laps; it depends on the order of two HealthKit callbacks and needs a real watch to confirm.
- Today's timeline shows "11:29 a" in full where a 12 hour clock was cut off.
- A weekly goal made in the middle of the week no longer lists earlier workouts as counted, and their pages no longer say
  "Counts toward Workouts: 0/2". A workout with an average pulse no longer says no pulse was recorded.
- Not checked: the watch by eye or on a wrist (simulator access was not granted), StrandTests, the Mac build,
  `Tools/local-tests.sh`, a real strap, the morning row of the night after by eye.

Analysis migration required: no.

## Tester reports of 2026-12-24 (branch `feature/forge-polish-1223`)

- Heart rate zones: `hr_zones13_min`, `hr_zones45_min` and `hr_zones_all_min` came only from a WHOOP export. Days it does not
  cover now take the minutes NOOP counts itself (`HeartZoneMinutes`, core, both phones).
- A second Apple Watch in Devices: an older build wrote the old `apple-watch` row back after the id migration had run. The row
  is folded away at every start (`foldOldWatchRow`), and Health's row names the wearable it really read.
- Devices and Strap pages follow one order on both phones. "Restart strap" is a row on the Strap page of both (connected
  5.0/MG only; a 4.0 cannot be restarted from the app). Android has the sync line, "Sync now" and "Keep screen on".
- Favourite exercises: a star in the library and the picker, favourites first, in the backup
  (`training.favoriteExerciseIds`).
- Pull requests #171 and #172 by @andynilson are merged. #171 (signed optical base) was checked on stored windows of a WHOOP MG:
  242 of 242 pairs across zero only fit when read signed. Rows stored before keep the unsigned value; its author plans a
  separate change for them.
- Issue 165, second report: a 4.0's live frame counted as the extended battery probe's reply every 256 seconds. Both phones now
  want a COMMAND_RESPONSE and a probe in flight. Open there: the strap answered 11:00 to an alarm set for 07:00, probably the
  alarm set before; needs the strap log.
- Android's Strap page says for a 5.0/MG that renaming is not supported; the iPhone shows nothing there yet.
- Not compared yet: Strap Actions and the Test Centre. Not checked on a real strap. The full `Tools/local-tests.sh` has not run on
  this round.

## Navigation round (2026-12-23, branch `feature/forge-next`, not pushed)

- One page table for both phones, `AppPages` (Strand/Data, reaches Android through `pages.all`): titles, explaining lines,
  search words, places, and the five "All in" lists with order and colours. Each app adds the symbol and the route. Before
  this, seven rows were missing from Android's lists and neither search found seven pages, "Weekly report" among them.
- Android: a tab asked for by a page over the tabs (search, "You", the coach) now opens; it did nothing before.
- Checked: `CoreAppPagesTests`, `SearchWordsTests` and the touched `Tools/` tests pass, the iPhone app builds at 906d48e98,
  its search and Health's list were tried in the simulator in German. A full `Tools/local-tests.sh` is still to come.
- The Training Studio and the race are pages of their own (`StudioHomePage` on both phones), first in Training's list and found
  by the search. With a followed plan they show it or its race (until a month after its day, `StudioController.shownRace`);
  without one they say what they are for and open the chooser or the builder with a race. No jump button on Today or Health
  (owner's decision).
- The year letter is a page (`YearLetterPage`, shared core): key figures, a bar per month for sleep, Charge and training, the
  biggest change, the goals; the inbox shows one line. `YearReview` keeps the months' figures; the sentences are the coach's.
- Pull requests 166 to 170 (@magnetarQ) and the re-submitted head of 155 are merged here, not pushed. 153 stays open: it moves
  two settings pages on Android only and conflicts. @Partixel was asked (2026-12-23) to wait for 13.2 and then build both
  pages for iPhone and Android, with shared logic in the core; do not build them here.
- All 17 open issues were answered on GitHub on 2026-12-23, none closed. Left open on purpose: 127 (an H10 off the strap cannot
  be recognised), 141 and 142 (HRV changes that need reference nights), the rest of 119, 140 and 87.
- Issue 119: an Android tab opened again within ten seconds waits before it reads unchanged figures again
  (`ForgeTabCache.waitBeforeReading`).
- Android's backup copy could hold remains of records set aside from before pairing; pages built in reused memory are now
  cleared (defc99cfc). Core Linux is red on 0377b8258 for this and stays so until the next push.

## Strap and trends round (2026-12-23, on `origin/main` as 0377b8258, goes into 13.2)

- Merged locally: heartbeat placeholders of the WHOOP 4.0 no longer count (AI-42, the one bump of 13.2); the 4.0's clock is
  set step by step and read back, with a replay of a synthetic strap for tests; the page Strap Health on both phones;
  Trends rebuilt as "how are you developing"; records from before a strap was paired are set aside, acknowledged and wait
  for Keep or Delete (migration v132, `strapPairing` and `olderStrapRecord`, left out of backups).
- Checked narrowly: the touched tests of WhoopProtocol, WhoopStore, StrandAnalytics, StrandCore and NoopCoreJNI pass on
  their own branches; `Tools/` tests, i18n gate and doc comment lint on the merged tree.
- Strap Health and Today's warning stay calm while the strap is apart for under six hours or still handing over (de8e97e5d).
- Photo round of the merged apps on both phones: Trends, Devices, Strap Health in every state, the Keep or Delete card. It
  found an Android crash on Today's first drawing, fixed for every shared object in 921aaa547 (`SharedUiState`).
- `Tools/local-tests.sh` passed on bea8db461. A review of the whole branch then gave ten findings, all about older strap
  records, Strap Health and the missing-night message; the commit with this note fixes them (Delete reaches every copy on
  the phone, a resumed Keep outlives its page, no night is called missing while the strap catches up). Its tree gets a
  full run of its own.
- Not checked: any real strap, the Mac app by eye. Open for a real strap: the 4.0 clock sequence (issue 165), the
  set-aside sync of a strap with older records.
- A strap that loses its link every few minutes is named too (`StrapSyncHealth.keepsDropping`): the time of its links since
  history became overdue is added up, over at least three ended links. The links are kept in memory, so a restart of the app
  starts the count again.
- `12499ff61` on GitHub: Core Linux, i18n and Source Hygiene passed. Android CI failed only on missing plural forms (fixed
  in 1dd721a8d), Tools Python CI on the parity line of PR 155's own commit.

## Big round (2026-12-22, branch `feature/forge-next`)

- Merged locally: the outside pull requests 155 to 164 with corrections, the calm iPhone pages, Android's main-thread
  work, four packages of everyday features, fewer reads in the core, and the core of training stages 1, 2, 3 and 5
  (planning engine 4, course, weather and fuelling models, strength round two, stored sensor values, trainer control,
  export). New migrations v129 (strength) and v130 (session measures).
- Also merged on 2026-12-23: iPhone cards that never loaded, the planner's last fixes, the strength screens, the race page
  with setup and weather (migration v131), sensors, workout analysis, radar and smart trainer, all on both phones.
- Merged too: triathlon, duathlon, open water and food ideas (fd1ce3d0b), their race page (7b3197652), corrections after
  the first photos, and the jet-lag plan after a short trip (50eb5eea7). All planned training packages are in.
- Checked at `9d4176405` (before the screens): StrandTraining 932, StrandCore 1879, NoopCoreJNI 955, WhoopStore 1180,
  StrandAnalytics 3989, StrandImport 473, WhoopProtocol 1017 tests pass. The iPhone app builds at `968d5b1c2` (with the
  strength screens). All 787 `Tools/` tests pass at `193c1b428`.
- Checked on 2026-12-23: Kotlin compiles at fd1ce3d0b, the iPhone app builds at 206394d67; 30 of its pages were looked
  at in the simulator with demo data, in German.
- A review of the whole branch (storage, sensors, planner, pages) gave 29 findings; 28 are fixed in 230ebd84d to
  88ef90edb. One is intended: today is scored on what can be read when a sensor value stays unreadable.
- Checked after those fixes: StrandTraining 967 and NoopCoreJNI 981 tests pass, the touched parts of StrandCore,
  WhoopStore and WhoopProtocol too, and Kotlin compiles.
- Photo round of 2026-12-23 on both phones: about 30 Android and 17 iPhone pages, dark mode and turning on Android. Its
  findings are fixed in 2d0c692e6 and the commit after it.
- 2026-12-23, late: the diet-plan fix below, the Today redesign (sleep, vitals, energy, food, tonight, goals, training load,
  habits, latest workout, cycle, coach note), tapped notifications with a page of their own, two summaries on the iPhone,
  home-screen widgets with Tonight, plain words for Bluetooth, import, backup and sync problems, and small disagreements
  between the phones are merged into `feature/forge-next`. A second review of the
  whole branch gave eight findings, all fixed.
- Two reports from Discord on 2026-12-23: imported lifting sessions can be deleted (`hevy` and `lifting` in
  `removableImportSources`, both lanes at once), and Android sets the strap alarm again when it has rung (the callback
  only posted a notification). The 5.0/MG alarm opt-in now sits on the Alarms page. Neither alarm change was tried on a
  strap, and the reporter's strap and phone are not known yet.
- Third Discord report of 2026-12-23, two nights missing on a WHOOP 4.0: its log shows the strap handing over almost no
  readings and reporting off-wrist from 21 December 14:09, about 13 hours before the testing build was installed. No sign
  of the app dropping records. A missing night now names its reason (`MissingNightRule.Reason`: off the wrist, or handed
  over nearly empty) and says nothing while the night may still be on the strap. The message is unchanged otherwise.
- Goals on Android's Today: cards reading at the same moment lost to each other (`CoreGoalState.change` now tries again on
  the newer image). The test fails without the change; the card and Nutrition were seen on new photos.
- Checked at ea9db7cec and f041f2b61: all seven core packages (9,886 tests at the former, NoopCoreJNI again at the
  latter), the 787 `Tools/` tests, the iPhone app build and the Android photo build.
- Owner decisions open: whether WHOOP 4.0 placeholder intervals (#134) are dropped in 13.2 as AI-42 (testers already have
  AI-41), whether the two iPhone summaries start switched off, and whether Today's Cycle card keeps its log buttons on
  Android only.
- The full `Tools/local-tests.sh` run for a tree is recorded in the git directory's stamp file, not here. Not checked:
  "Calm me" on a strap, any real sensor or trainer (`docs/fork/TRAINER_CONTROL.md` lists that test).
- A `Group` whose only content is an `if` never runs its `.task` while empty (measured on macOS and iOS 27). Cards built
  that way did not load.

## Forge visual checkpoint (2026-12-22)

- Today shows each score's existing interpretation below its ring and keeps the daily guidance closer.
- The Today goal line uses the shared snapshot to compare the measured value with the target for period, cumulative,
  average and measured target goals. Long-term titles have their own line so the comparison can wrap independently.
- The iPhone simulator confirmed Today with demo scores in both appearances, and the two-line goal comparison in
  German. It also showed the new photo in the weekly report and the diet-plan preview.
- The weekly plan shows the schedule before the strain chart on both phones. An open session from an agreed
  coach plan, strength schedule or Studio plan marks the next training day. An empty chart is omitted.
  Demo captures on iPhone and Android confirmed the new order and today's session. Android omitted the empty
  chart. The Android Today capture also confirmed the score interpretation and measured weight-goal comparison.
- A missing night and a carried score share one date stamp on Today. The advice retains its baseline night count.
  Android puts the state line in the rings card, as on iPhone. The shared `LifeEventsCoreTests` passed (7 tests).
  The German Android demo capture confirmed that the ring card shows the carried date once.
- Sleep has links from the night summary to Tonight and History on both phones. They follow the wearer's
  section visibility and do not appear in arrange mode. The iPhone and Android demos confirmed both links in the
  new layout. The iOS app and Android demo APK built successfully.
- Sleep identifies an older night by its actual wake date and separates the clock range below it. The Android demo
  showed the December 1 recording beneath the December 22 tab heading, which explains the waiting notice.
  The duration label is explicit. Both app builds passed. The Android emulator confirmed the historical date and
  duration label; the iPhone screenshot checked the current-night layout.
- The iOS Health tab and vital detail, and the Android Health tab, count only personally evaluated vitals in the
  usual-range headline. The iPhone demo showed four personal verdicts out of four and kept the population comparison
  visible on the oxygen tile. A fresh Android demo showed three of four personal readings in range and labeled the
  oxygen comparison as typical. Android Health shows the date of a carried vital. Both app builds passed.
- Analysis migration required: no.

## Diet plan sets the goals (2026-12-21, merged with the big round, not pushed)

Tester report: on Android the fixed calorie goal and the macro split stayed editable under a diet plan, where they
change nothing. One core rule (`FoodGoalAuthority` in StrandCore) now decides; both platforms ask it.

- Android hides the goal card under a plan and says where the goal comes from, as the iPhone already did.
- The energy plan's own kg per week is locked under a plan on both platforms and shows the pace the plan resolves
  (today's weight, the cap, the holds; `food.planPace` for Android). The iPhone's Today card drops its own target
  row under a plan.
- Ending a plan asks: keep the plan's average day as the fixed goal and split (`food.planTakeover`), or go back to
  the goals from before. Hidden settings are never cleared. When keeping fails (plan not resolved, goal write
  refused) nothing is written, the plan keeps running and an alert says so.
- Code review on 2026-12-21 found five problems; all five are fixed in this change.
- Checked: StrandCore food and diet tests, NoopCoreJNI tests, Android `compileFullDebugKotlin`, Tools Python, i18n
  gate, doc lint; iOS and macOS build under Xcode 27.3 (not the pinned Xcode). Not run: `Tools/local-tests.sh`, no
  simulator or emulator check of the dialogs.
- Open: PR #153 (Partixel) moves the Android Sleep and Nutrition settings and touches the same goal card.

## Strength gaps round (2026-12-21, branch `feature/strength-gaps-1221`, from `feature/integration-1220`, not pushed)

Review of the whole strength path after `4ed2d9482` (planned Studio strength sessions could not be started).

- **Apple Watch:** `WatchTrainingPackBuilder` carried only `plan.routines` and the followed program's routines, so a
  Studio strength session of today (a routine in the resting carrier program) never reached the watch. It now adds
  `StudioPlanSync.todayRoutines` to the pack's routines and planned ids. Same root cause as `4ed2d9482`.
- **Android logger:** the set and exercise menus of the iPhone logger now exist on Android through the core
  (`training.changeDraft`: `moveExercise`, `skipExercise`, `setKind`, `technique`, `duplicateSet`, `addWarmup`). Their
  rules moved from `NativeWorkoutSessionModel` into `NativeWorkoutEngine`. Android also shows the progression line
  and opens the exercise history.
- **Studio, choosing exercises:** the builder's strength step has a "Your exercises" card writing
  `StudioSetup.wanted`. Nothing set it before except a like, and the solver only honoured it when the split had a
  slot of the exercise's movement: an isolation or any "other"-movement exercise (Archer Pull Up, Lateral Raise,
  Barbell Curl in a three-day split) was dropped without a word. `PlanBuilder.placeUnfilledPins` now puts such a
  pin into the shortest session, behind the main lifts, so the time trim cuts the ordinary extras first. The first week on the review step opens
  each session in `StudioSessionSheet` before "Start plan": swap, add, remove, saved through the one validator
  (`saveReviewedSession`, `studio.builder.sessionSave`/`sessionRemove`). iPhone and Android.
- Checked: `swift test` StrandTraining (`WorkoutSetMenuTests`), NoopCoreJNI (`CoreTrainingSetMenuTests`,
  `CoreStudioBuilderWantedTests`), `i18n_audit --ci` and `doc_comment_lint` pass.
- Analysis migration required: no.
- **Plans side by side (owner 2026-12-21, decisions.md O1 to O3):** a followed Studio plan no longer stands down
  the strength programme, the walking plan or the running plan, and a new strength, walking or running plan no
  longer rests the Studio plan (`studio.entry.restActive` removed). The routine of a Studio strength session is
  handed out under the plan's session name in the wearer's language (phone start, watch pack, Android
  `startDraft`), so the logger, the running-workout bar and the history no longer say "Full body A" in German.
- "This week's plan" lists the followed Studio plan's open sessions beside the routines (`StudioWeekSessions`, core
  op `training.weekStudio` for Android). Ladder (walking and running) days are still not listed on that page.
- Walked 2026-12-21 (iPhone simulator, demo data): quick start and "Proven plans" build, show their week and start;
  a second Studio plan replaces the first and the normal plan stays beside it. Found: "3 days, 45 minutes, get
  stronger" gave two 20-minute sessions with one hard set per lift, because a strength goal's coverage counted only the
  weekly frequency of each lift. Fixed (decisions O4): the coverage counts hard sets too, so the recommendation is
  Balanced there; `StudioEngine.version` 3. Not re-walked in the simulator after the change (package tests only).
- Walked the same day: the Studio plan page (chart, weeks, plan options, reminders), editing a session and moving it
  to another day (the page and "This week's plan" follow at once). Not seen in the simulator: Today's cards past the
  first screen. Not walked: Android on an emulator, the watch on a device.
- Plan wizard tiles (goal and eating step) are as tall as the tallest of their row, as on Android (`PlanTileGrid`).
  One German line in the wizard's last step reworded.
- Found in the walk-through, fixed 2026-12-22 (decisions O5, O6): the Kraftplan board put 42 to 48 "sets" a week on
  the legs of a beginner's four-day plan that holds 20. The region figure added up per-muscle credits; it now counts
  each set once per region it trains and the bar has a band per region (legs 18 to 30). The last wizard card's
  suggestion and note sat under the buttons; its tiles are one line now. The plan itself is unchanged; its chest gets
  3 sets a week (one bench day, the other upper day presses overhead), which the bar now shows as under its 6 to 10.
- Not checked: the watch on a real device, the Android screens on an emulator, whether the Today cards and widgets
  count Studio routines as planned.

## Release readiness for 13.2 (2026-12-20, main at `3f2c898b7`)

- On main: the release preparation (`2df7051ae`: notes `docs/fork/releases/v13.2.0.md`, the "What's new" card in
  nine languages, version 13.2.0 build 337), the skin-temperature decision, the closed Android follow-ups and
  the four magnetarQ PRs. `Tools/local-tests.sh` passed on trees `d709d44e7` and `790ee591c`; every workflow
  passed on `b38128fb4`, including `app-build.yml` with the pinned Xcode (run 50628796728, iOS and macOS).
- PRs #135, #136, #138 and #144 (magnetarQ) show as merged. #144 was revised by its author after the first
  merge (log line `hrv dacf1` instead of `hrv jitter`, softer notes, same arithmetic); the revised head came in
  with `3f2c898b7`, again without its Kotlin copy, test and parity fixture.
- Testing build 13.2.0 on `testing-latest` (run 50646530925, all legs green, APK attached), built from
  `b38128fb4`: it carries the first #144 head, so its log line still reads `hrv jitter`.
- Version **13.2.0** (owner, 2026-12-20). Parity debt `--debt --strict` is clear; Health Connect skin
  temperature moves to 13.3 (decisions.md).
- Open: the release itself (tag, `fork-release.yml`, owner's yes) after tester feedback; the tester message
  is drafted in the chat, sent by the owner.
- Not checked on a device: the AI-41 rebuild on a tester's phone (Android battery), the locked-strap reply on a
  real 5/MG, the Apple Watch paths.

## Integration 2026-12-20 (pushed to `origin/main` as `d4eabe290`, from `94d66df2e`)

On the owner's word ("everything finished on main"): merged `feature/nav-prototype` (the 13.2 work branch with
the calm round, intervals.icu, strapless devices, food journal and AI-41, reviewed 2026-12-18),
`feature/locked-strap`, `feature/testing-build-age` and `fix/offload-wrist-log`; took the roadmap commit from
`feature/forge-polish` (its README commits were already on main). Conflicts with the performance round resolved
in the merge commits (live heart rate kept apart from `AppModel`, Forge pages on per-kind reload keys with the
work branch's last-read memory); the Android Food page made lazy again on the merged page. Code review of the
integration: ten findings, nine fixed in `a917672f2`, one not a defect (stated in that commit).

Left out on purpose: the coach branches of August and September (`claude/continue-previous-session-07be89`,
`claude/ai-coach-baustellen-b783e2`, `feature/coach-performance-and-cost`, `claude/semantic-memory-audit-ec0d27`;
the coach analysis was paused on 2026-09-24), `feature/training-load-instruments` (colours never approved),
`local/fw-flash-lab` (local only), `feature/integration-1217` and `claude/website-readme-update-85d35e` (their
content is on main).

Not checked on a device or strap: the locked-strap hello (revision 3) on a real 5/MG, the 4.0 probe line, the
merged live heart rate on a running watch session.

## Performance round (13.2, on main since `94d66df2e`)

Branch `feature/perf-responsive` from `origin/main` `32a581918`, pushed as `94d66df2e`. Owner decisions Q1 to Q12 (grilling
2026-12-19): everything in 13.2, measure before and after on the iPhone (Release, 51 s of scrolling and tab
switches), no recipe bump (`Analysis migration required: no` on every commit). Before: 13 hangs, 13.0 s, longest
2.1 s (trace in `~/NoopBackups/2026-12-19-perf/before.trace`). Committed so far:

- `971b9cd6c` sleep curve memo, Apple Health energy buckets and heartbeat write-back off the main thread, vitals
  readout off the main thread, muscle map and weekday memos, one R-R publish per packet.
- `b6200f71d` change counters per kind of data in `WhoopStore` (`DataRevisions`, transaction observer, tests),
  `Repository.reloadKey`, Today tiles and Strength/Muscles keyed on their kinds, live heart rate out of `AppModel`
  (`LiveHeartRate`), food day-goal memo, training history grouping memo; Android body snapshot memo and a strap-log
  line per analysis pass with the main-thread time held. Android `runBlocking` at screens and BLE: all already off
  the main thread, unchanged.
- `7a5784617` Sleep, Health, Training keyed on their kinds; Strength model reads kept per data change.
- First after-measurement (Release, same flow): 7 hangs, 3.4 s, longest 1.1 s (`after.trace`). Its causes fixed in
  `70b23e865`: one shared muscle-map path cache, Apple Health sample writer and the sleep/heart-rate write-back loops
  off the main actor, the Food page lazy.
- `9ed14a549` Android per-kind keys: core op `store.revisions`, `CoreRevisions`, `rememberDataKey`; only the daily
  pass after a sync is filtered, every other change (`CoreShadow.outsideRevision`) reloads all screens as before.
- `f0abe3efd` Android Food page as a LazyColumn.

Deviation from Q7, told to the owner: the derived-value cache is in memory only, because the counters restart with
each store open; an on-disk cache would need persisted counters (a schema change). Second after-measurement (Release, same flow): 9 hangs, 2.8 s, longest 0.37 s;
what is left is SwiftUI building a whole tab page, under 2 % in NOOP's own code. Photo round, code review and
`Tools/local-tests.sh` done. Open for a later round: Today shared read and tabs keeping their content (D, the way
under 250 ms), R-R read merge in the daytime stress inputs and the Health window re-read (F), the tester message
(`backlog/plans/perf-tester-message-2026-12-19.md`, sent only on the owner's word). Tools Python tests: 764 OK on `9ed14a549` plus the Food page.
The Swift SDK for Android was reinstalled on 2026-12-19 (it was missing; the core build failed without it).

## Checkpoint 2026-12-18 evening (branch `feature/nav-prototype`, review fixes and strapless merged, not pushed)

- Code review of the whole branch: 32 findings in `docs/fork/reviews/2026-12-18-nav-prototype.md`, all fixed by
  five agents and merged.
- `feature/strapless-devices` merged in (`330c4a995`), so one phone build carries everything. The watch's
  registry move is `v128-apple-watch-device-id` (was v122 on the strapless branch; idempotent, a store that ran
  it as v122 runs it once more without change). Both halves of AI-41 (food journal, watch) ride on the one
  unshipped bump; the watch half moves no strap wearer's day. Apple Watch reads "(Beta)" in setup.
- Checked: iOS simulator build (local Xcode, not the pinned one), package tests (StrandCore 1713, WhoopStore
  1141, StrandImport 461, StrandAnalytics 3954, NoopCoreJNI 832), Tools tests 775, i18n gate, doc comment lint,
  Android compile and 5904 unit tests, photos of setup, Live (strap path), Today, Devices.
- Not checked: the Live page in a running watch session (the unsigned simulator build has no Apple Health),
  macOS build, full `Tools/local-tests.sh`, devices, a real intervals.icu account.
- Image prompts for 14 pictures in `artifacts/bilder/PROMPTS.md` (untracked); the owner makes them.

## Checkpoint 2026-12-18 (branch `feature/nav-prototype`, intervals.icu)

- intervals.icu lane built on iPhone and Android per `docs/fork/intervals-icu/PLAN.md`: wellness up, workouts up as FIT, activities down, plan down as heart-rate templates; automatic or on demand.
- Checked: StrandCore 1,622, WhoopStore 1,135, StrandImport 445, Android 5,904 unit tests, i18n gate, Tools tests, iOS simulator build (local Xcode, not the pinned one), one photo of the page.
- Not checked: a real intervals.icu account or the live API, macOS build, full `Tools/local-tests.sh`, Android emulator, device.
- Known gaps: Android has no inbox entry for failures, no send button on the training-hub session page, uploads without GPS route.
- Nothing pushed. Prototypes A to L still behind `--proto-today`.

Last updated: 2026-12-19 (testing build age, local only)

## Release

- Shipped: **13.1.1** (`v13.1.1-dx`, 2026-12-16, run 49729473635 on `e0d532394`, sideload source `b0b5808c0`):
  IPA, full IPA, macOS zip and Android APK. Before it 13.1.0 (2026-12-14). Analysis recipe AI-40, shipped with 13.1.0;
  13.1.1 carries no bump (the edited-night heal from `054bfa4bb` re-stages the affected nights itself).
- Checked for 13.1.1: `Tools/local-tests.sh` on tree `52c9317ba` (NoopCoreJNI, macOS StrandTests, iOS tests, both
  Android builds) under Xcode 27.2, 762 Tools tests, i18n gate; on GitHub the release run (pinned Xcode, all
  package tests) and Android CI, Core Linux, Source Hygiene, i18n Coverage and Tools Python on `e0d532394`.
  Not checked on a device: the 13.1.1 build itself.
- Next analysis change needs AI-41 (AI-40 has shipped).

Sleep edges (2026-12-17 evening, local only, tool and docs): `Tools/SleepPSG --section edges` scores sleep
detection against the lab. A heart-rate trim of the night's edges was measured on sleep-accel and Wearanize+
and rejected (decisions.md, 2026-12-17); the app is unchanged. Open: the WHOOP 4.0 tester's next log, and
whether phone use should also move a night's start (today it marks pre-sleep phone time awake only).

## Testing build age (branch `feature/testing-build-age`, 2026-12-19, local only)

- Trigger: a tester on Discord still ran `testing-latest` of 12 Dec (`da48b60`, carries the #84 WHOOP 4.0 beat gate
  that drops exercise from day Effort) a week after 13.1.0 fixed it. Both read 13.1.0, so the update check said
  "up to date". `testing-latest` is still that build; 13.1.x re-derives only the last 21 days for someone who ran it
  (same recipe AI-40), older days stay gated until AI-41 ships. The #111 reply ("every day is scored again") is
  wrong for testing-build users.
- Built: core `BuildFreshness` (WhoopProtocol) + `build.freshness` (NoopCoreJNI); About line "Testing build from
  … (… ago)" and a hub note from 14 days on (iPhone, Mac, Android); update check counts a later release of the same
  version as newer for a testing build; testing release title leads with its date; `fork-release.yml` job
  `outdate-testing` marks an older `testing-latest` OUTDATED.
- Checked: WhoopProtocol tests, NoopCoreJNI build, Tools Python tests, i18n gate, Android compile + new unit tests,
  macOS build + `UpdateAvailabilityTests` (19/19), NOOPiOS simulator build, all under Xcode 27.2 (not the pinned
  Xcode). Not checked: full `Tools/local-tests.sh`, both workflow changes on GitHub, the screens on a device or
  simulator. Not pushed.

## Working branch

`feature/forge-polish` is the working branch and equals `origin/main` (`b0b5808c0`, 2026-12-16, 13.1.1). The Hermes
worktree `Noop-hermes` beside the main checkout (branch `bot/noop`) is fast-forwarded to the same commit. Cleanup on
2026-12-15: Codex's uncommitted work was committed, `merge-2026-12-12` (phone alarm, sleep history picker,
nightly VACUUM, migration progress, interrupted backups) merged and its worktree removed, the ryanbr worktree
and the finished Codex and design worktrees removed, eight branches deleted. Kept unmerged on purpose:
`feature/strapless-devices` (+ `fix/offload-wrist-log`), `local/fw-flash-lab`, the coach branches
(`claude/continue-previous-session-07be89`, `claude/ai-coach-baustellen-b783e2`,
`claude/semantic-memory-audit-ec0d27`, `feature/coach-performance-and-cost`) and
`feature/training-load-instruments`, for the owner to look at.

Agent bridge (plan 2, branch `feature/agenten-bruecke`, worktree only, unpushed, 2026-12-16): the self-hosted
push moved into the new package `Packages/StrandPush` (protocol 1.1 with the `food` and `foodScore` streams,
registry, cursors, day hashes, cycle, endpoint rule, agent inbox for food blocks handed only to the preview
through `PushFoodInbox`). Android drives it through `push.*` JNI ops (`CorePushBridge.kt`); the Kotlin
protocol, DAO and progress store are gone. The iPhone has the page under Data & Backup (Experimental, off) and
runs on open, after an offload and from a best-effort refresh. Owner decisions 2026-12-16 built in: the inbox
is the one accepted exception to #1314 (decisions.md, FORK_GUIDE), plain HTTP only to numeric local and
Tailscale addresses (names, `*.ts.net` included, need HTTPS), the day's nutrition score pushed as `foodScore`
(`FoodDayScores` in StrandCore, the Food page's `FoodQuality.day`). Review round: food window bound 14,000 /
16 MiB with 1,000 per day (`LOCAL_DAY_TOO_LARGE`), the inbox runs whatever the push outcome, queued blocks
reach a receiver when it installs. Checked: StrandPush 111 tests, NoopCoreJNI `CorePushTests` 9, Tools tests
except the i18n gate (new iOS literals need an Xcode build to enter the catalog). Not checked: Android compile
and unit tests, iOS and macOS build, any device, any real receiver. Plan 1 hooks its preview to
`PushFoodInbox.shared.install(_:)` / `SelfHostedPushRunner.takeFoodBlocksForPreview()` on iOS and
`FoodBlockPreviewHandOff.receiver` on Android, and fills `portionId`.

Pot from ingredients plus agent bridge, joined (branch `feature/topf-und-bruecke`, worktree
`.claude/worktrees/agent-a6d093aaa9800ca0b`, unpushed, 2026-12-16): plan 1 (`feature/topf-aus-zutaten`), plan 2
(`feature/agenten-bruecke`) and the matcher fix (`fix/topf-match`, worktree `.claude/worktrees/topf-match`) merged,
the inbox wired to the block preview. A table food is green only when the chat's check values agree (spec,
Matching); a synonym table and state-aware ranking pick the plain ingredient (67-row table test). The chat block
screens were redone in calm chrome on iOS and Android, all strings in nine languages. Checked: StrandCore 1324 tests,
NOOPiOS simulator build under the local Xcode with demo data (block preview, pot portion, journal portion, score
counting a portion's ingredients), Android `compileFullDebugKotlin` without the Swift core, i18n gate. Not checked:
`Tools/local-tests.sh`, the Android APK with the core and its unit tests, macOS build, any device, any real receiver,
real ChatGPT/Gemini chats against the template.

Wrist alerts (PR #124 by @Partixel, branch `feature/wrist-alerts`, worktree `.claude/worktrees/wrist-alerts`,
unpushed, 2026-12-17): the pull request merged with its commits (`9e86f7597`), then its rules moved into the core
(`QuietHours` with the lead before bedtime and the end at waking, `WristAlertRepeat` with a five-minute hard stop,
`WristAlertPolicy`, `StrapBuzz`, the `wrist.*` JNI ops). Android is the shell around them with the review fixes
(group summaries never buzz, ongoing posts only on their first post, alert-once updates stay silent); goal notices
keep the quiet hours again. The iPhone takes the same quiet hours, an inactivity buzz until tapped and the 4.0 buzz
count. Release notes: thank @Partixel. Checked: StrandAnalytics, WhoopProtocol and NoopCoreJNI tests for the new
pieces, Android `compileFullDebugKotlin` and the `com.noop.notif` unit tests without the Swift core, Tools tests,
i18n gate. Not checked: any Xcode build (iOS, macOS), the Android APK with the core, a real strap's buzz counts,
the notification listener on a phone.

WHOOP 4.0 pull requests by @magnetarQ (2026-12-20, on main after `d4eabe290`): #135 (v24 @79 optical preset and
clip flags), #136 (@86 percent or status byte), #138 (event 32, the wear detector's report) merged as submitted;
#144 (nightly `hrv dacf1 dAcf1=` log line) merged without its Kotlin copy, since Android reads the line from the
core. Decode output and a log line only: nothing stored, gated or scored, no analysis migration. Release notes:
thank @magnetarQ.

Tester fixes on main (Discord, 2026-12-15): sleep times that would not save (two causes reproduced in tests:
a backup restored without a relaunch, and two lanes with one onset; the log now names the cause, every sleep
write refuses a replaced store file), the iPhone profile photo, activity detection settings in the backup,
exercise names in nine languages (core `ExerciseTitles`, 1349 names per language checked for real gym names;
instructions stay English), and the night chart on the Sleep page switchable between lanes and the Mac's
stages graph on iOS and Android. Code-reviewed before the push. Checked: package tests, Tools tests, i18n gate,
Android compile and unit tests, macOS StrandTests and iOS build under Xcode 27.2 (not the pinned Xcode); a
Debug build is on the owner's iPhone without the last review fixes. Not checked on a device: any of the
above. Open: soccer is detected on no platform (nothing to port from the Mac); whether activity detection
should default to on (decided off on 2026-10-31); Android shows no notification for an activity detected in a
background sync; which of the two sleep causes the tester hit (needs their next log).

2026-12-14 evening (calm chrome, branch `feature/forge-polish`, local only): the shared components follow
`docs/fork/design/calm-chrome-2026-12-14.md` on iOS and Android. Tile glow off (only the score rings glow), card and
tile washes off, plain symbols instead of coloured squares and tinted discs, bell with a small dot instead of glow and
pulse, sentence case for ring labels and live heart rate, Today scene and Food photo at 70 % saturation. Checked:
iOS simulator and macOS builds, Android compile, Tools tests, i18n gate, doc lint; Today and Health looked at in the
simulator (light). Not checked: dark mode after the change, Android on a device or emulator, `Tools/local-tests.sh`.
Photo round afterwards (same day): iOS light and dark (Today, Food, Training, Health) and Android Today in the
emulator. Fixed in it: Android section labels in sentence case everywhere (shared overline style, 66 forced capitals
removed), seven filled squares on Android advice and training rows, empty states without a disc on both platforms,
the Training tab in its page's orange on iOS and per-tab colours on Android as on iOS. Seen but open: the Android
demo app hangs ("isn't responding") in the emulator, also before this round (first record 16:43 with the old build);
not looked into further, no root to read the trace.

Coach round (same day, calm chrome): the header's coach button shows the coach's own portrait instead of a
sparkle on every page (iOS `ForgeCoachButton`, Android `ForgeHeaderCoachButton`), the chat's large portrait
lost its blurred glow and thick ring (1 pt hairline on both platforms), the error note keeps red only on its
mark with the retry in the accent, and the not-connected state shows the portrait instead of a sparkle. Checked
in the simulator (light); Android compiled, not photographed. Follow-up the same day with a local stand-in provider (chat and settings seen with
real replies): the chat portrait is about 70 % larger (176 pt / dp in an empty chat), the provider pill in the
coach settings is a plain status line, the follow-up chip "Why is my charge low today?" became "Why is my
Recovery low today?" (German said "deine Charge"), and Today's advice card turns a list item's dash into a
bullet. The Android list follow-up is covered in the Today advice round below.

Today advice round: the default mountain scene fades out above the advice text. The coach's note reads in primary
ink, and list continuations line up with their text. Android uses its existing Coach Markdown renderer for the
note instead of stripping emphasis. The Momentum heading uses a quiet count and a plain check control on both
phones. The iPhone simulator build and photos in light and dark passed under Xcode 27.2.
The Android demo build and nine Coach Markdown tests passed, with a multiline sample note photographed
in light and dark. The carried Recovery caption now uses the canvas text colour below the shorter scene.
On 2026-12-15, the iPhone card gained a preview of up to three list items or a short excerpt, with
Read more opening the original note in Coach. A four-item fixture confirmed the cap in the simulator.
Analysis migration required: no.

Settings round: the index opens on search, then one group for profile and strap. Navigation glyphs and
group surfaces are neutral, with the strap ring still showing its live or last known level. Shared
settings groups use the same flat surfaces, and Android follows the iPhone's page layout with controls
directly under the header. Seven short choices in Language & Units use segmented controls on Android
as on iPhone, and Appearance shows a preview for each theme mode.
The updated iPhone simulator build and Android demo build passed. The Android emulator opened search
from the Settings index, opened Training from its row and changed Appearance to its dark preview.
The photo pass covered 27 paired Settings routes. The Android demo still showed the earlier emulator
ANR on the Goals settings cold start, so that screen could not be visually confirmed there.
All nine macOS Settings search tests and nine Android Coach Markdown tests passed, along with the
translation gate and source checks.
Analysis migration required: no.

Health and icon colour follow-up (2026-12-15): on iOS and Android the Health tab starts with the
vitals summary and any out-of-range card in the default layout. Live readings sit below the
summary and remain available when vitals are hidden. The rearrange hint sits with the page controls.
Forge Settings glyphs follow the Coloured icons preference on flat surfaces.
The iPhone simulator showed a vitals alert above Live readings. The Android emulator showed the
empty vitals summary above Live readings. Settings glyphs were photographed in both switch states
on each platform. The iPhone build, Android demo build, and the Android Coach Markdown suite passed.
Analysis migration required: no.

Vital warning follow-up (2026-12-15): the Health warning card uses the Heart page's range display.
The card names the vital and shows its measurement, direction and deviation, with the point placed
against the verified range. When a matching range cannot be resolved, the card shows the measurement
and an outside-range label. The measurement date and Coach actions remain available.
The summary uses a smaller type hierarchy. A long press on a vital tile opens its editor, and a labelled
control below the grid also opens it. The comparison uses a neutral band and the chosen accent for the
point. The iPhone simulator and Android emulator builds passed and showed below- and above-range examples.
Analysis migration required: no.

Training Load polish (2026-12-15): the usual range is a neutral band with a dot for the current load,
and an entirely unmeasured zero cardio total is omitted beside its explanation. Android opens with
the strength and cardio standing and the weekly calendar, followed by its existing advice and settings.
The iPhone and Android demo builds passed; both views were checked. The Android demo had no
current training data, so its populated comparison bar was not visually checked.
Analysis migration required: no.

Training Load calendar redesign (2026-12-15): Forge opens with two rolling seven-day totals and a
selectable calendar week. Strength and cardio keep separate rows, units and personal comparisons.
Selecting a day reveals recorded sessions or the planned entry, using the existing training-week readout.
The usual range, history and development open on demand below the calendar.
The iOS build (Xcode 27.2), Android demo build, two Android week-reader tests, i18n and source checks
passed. Simulator photos show the calendar and planned entry on both phones. The current demo week
had no measured sessions and the interactive Simulator window was unavailable, so populated bars and
day navigation were not visually checked.
Analysis migration required: no.

Populated calendar photo pass (2026-12-15): a temporary copy of the demo store supplied two lifting
sessions and measured heart-rate traces in both lanes. iOS and Android showed daily bars and the
same rolling totals (42.9 weighted sets and 674 cardio points). The photo pass caught a shifting
bar baseline on iOS when a lane lacked a usual-day line; the iOS simulator rebuild and follow-up
photo confirmed the fix. The original iPhone simulator store was restored and the emulator stopped.
Analysis migration required: no.

Forge load calendar polish (2026-12-15): iOS and Android display the localized date interval,
distinguish the selected day by a quiet surface, and match the comparison key to the dashed line.
The shorter chart and two-line session rows keep the selected day's details together.
The iOS build, Android demo build and calendar reader tests passed. Both populated screenshots
show the compact rows and localized interval. The demo run displays 57 cardio points on iOS and
56 on Android, as in the earlier capture.
Analysis migration required: no.

13.1.0 report follow-up (same branch): the shared training plan tool declares the required exercise ID.
Gemini sends the shared schema in the API's JSON Schema field, which supports the plan's open objects.
Coach settings on Apple and Android explain the eligible ChatGPT Plus or Pro plan before sign-in.
The Android sideload guide names the signed APK, device requirements and checksum for installer reports.
The shared regression failed for all four tool request formats before the fix and passed afterwards.
The focused macOS Gemini tests and iOS simulator build passed under Xcode 27.2.
Android resource compilation and the i18n gate passed.
Live provider requests and the reported APK install on the affected phone remain unverified.
Analysis migration required: no.

## Checkpoint 2026-12-18 afternoon (branch `feature/nav-prototype`, wave 3, not pushed)

Wave 3 closes the rest of the Forge rounds: water, food and the cycle page on the 4 a.m. day (LogicalDay
moved into StrandCore; stored rows keep the day they were written under), the answer beside the figure it
fed on Training Load and Sleep, "After your correction: Sleep 78 instead of 71" once on a corrected night,
missed-goal answers that failed come back and say so, Today's rings draw a quiet track while loading,
one next-weight offer for both phones (GymCoach.nextSet), and a translation pass (score names in sentences
in eight languages, one word per term in it, pl and ru, German Effort sentences say Strain).
Android release builds are profileable (owner's yes). The broken iPhone pull of 2026-12-18 is deleted.

Checked: Tools/local-tests.sh passed on tree of 08bb6ff31's successor (all package legs, macOS StrandTests,
iOS build and StrandiOSTests, Android builds, under the local Xcode, not the pinned one); it caught a macOS
compile error (AppleHealthView read an iOS-only model) and two stale tests (Health Monitor removal,
"target Strain"), all fixed. Android unit tests 5903, Tools 767, i18n gate PASS. Photos: artifacts/round3.
Not checked: a real strap, a real time zone change, Control Center / Live Activity / tiles on a device,
the answer and correction lines on real data (demo data has neither).
Open for the owner: the --proto-today prototypes before any push to main; whether the dial should also
quiet the RIR weight offer; Apple Health and watch water still on calendar days; strap and Lab Book terms
in it and pl.

## Checkpoint 2026-12-18 (branch `feature/nav-prototype`, wave 2, not pushed)

Wave 2 of the Forge rounds (docs/fork/design/forge-rounds-2026-12-17.md) is built, merged and translated on
`feature/nav-prototype`, on top of wave 1. Nine packages: gym coach rules of thumb (labelled heuristic, own
voice), jet-lag plan (phone time zone only, card + page + one notification per trip), Control Center controls
and Android Quick Settings tiles (sync strap, live heart rate), fasting timer (own table v126, Live Activity,
Android ongoing notification, no streaks), long view (2 years and All in Trends drawn by the core, jump to a
date, year letter in January and on demand, heart rate after training card), unlock announcements and
"not yet" lines plus What works on the journal, "How accurate is Forge?" page (lab figures from
`feature/forge-polish` 1148060f6, merged here), speed intervals (os_signpost / android.os.Trace) and a loading
state that is not "no data", and the Android follow-ups of wave 1 (`check_platform_parity --debt` empty).
Hidden patterns stay in the Lab after the real-data count (decisions.md 2026-12-18).

Checked: StrandCore 1539, StrandAnalytics 3933, WhoopStore 1132, StrandDesign 275, NoopCoreJNI 824 tests;
Tools 767; i18n gate PASS (191 iPhone keys in nine languages, 118 Android entries in eight, 15 plural sets);
iOS simulator build under the local Xcode (not the pinned one); Android compileFullDebugKotlin and
testFullDebugUnitTest (5900). Photo round in German: artifacts/round2 (not committed).
Not checked: Tools/local-tests.sh, the macOS build, Android on an emulator, a real strap (ready cue, first-sync
line), Control Center / Live Activity / Quick Settings tiles on a device, a real time zone change, speed numbers.
Open owner questions: profileable Android release builds (manifest line), the gym thresholds, the jet-lag pace
(about one hour a day, so 8 h east starts with a 06:00 local bedtime), the year letter rules.

## Checkpoint 2026-12-17 night (branch `feature/nav-prototype`, not pushed)

Wave 1 of docs/fork/design/forge-rounds-2026-12-17.md is built: packages A (Today), B (undo and logging),
C (one voice), D (coach), E (your data), F (navigation), G (language), H (sleep and access), each merged
with --no-ff, plus the translation round (356 new and 22 older catalog keys in nine languages, 133 Android
strings in eight, 15 count sentences with plural forms).

Checked on this tree: StrandCore 1460, StrandAnalytics 3916, WhoopStore 1130, StrandDesign 271, NoopCoreJNI 815
tests green; Tools Python 767 tests green; i18n gate PASS; iPhone simulator build succeeded under the local
Xcode (not the pinned one); Android compileFullDebugKotlin and testFullDebugUnitTest green; a German photo
round of 15 screens on the simulator (artifacts/round1, not committed).

Not checked: Tools/local-tests.sh full run, the Mac build, a real strap, the Android emulator, the watch.
Open Android follow-ups: first-sync line, Health Connect import end, widget ages and ring links, water and
rating shortcuts, Lab notes, inbox in search, missed-goals block. Open iOS: food and cycle pages on the
logical day, water on the logical day (needs the write side), D's effect note on the training and sleep pages.
Wave 2 (strength coaching, jet lag, Control Center, fasting, year letter, speed, accuracy page, HRR history,
patterns after the real-data count) is not started. The Today prototypes A to L stay behind --proto-today.

## Checkpoint 2026-12-17 evening (branch `feature/lebendig`, local only, not pushed)

Forge as one counterpart (concept artifact "Forge als Gegenüber", decisions in `decisions.md` 2026-12-17, plan and
progress in `docs/fork/lebendig/PLAN.md`). Commits `2a7f119dc` to `3cf724ac4` on `origin/main` 5d1edc787:
conversation ledger (WhoopStore v125), calm morning (letter carried by the morning talk, journal sheet off by default),
voice dial, learned page, today state line, life events (back on your feet, caught up, first Charge), all texts in
nine languages.
Checked: StrandCore 1409, StrandAnalytics 3916, WhoopStore 1130 tests green; NoopCoreJNI filtered suites green;
Tools tests green; i18n gate PASS; macOS Strand and NOOPiOS simulator builds succeed under the local
Xcode (not the pinned one); Android Kotlin and the Swift core for Android compile. Not run: `Tools/local-tests.sh`,
Android unit tests, the photo round. Open for the owner: two after-workout questions (card feel versus 1 to 10 rating),
step 5 needs the iPhone database for the real-data count, receipts after a sleep edit deferred.

## Checkpoint 2026-12-19 (branch `feature/locked-strap`, from origin/main 5d1edc787, not pushed)

Locked-strap detection, commit d1431fcf9: GET_HELLO revision 3 lock state (`HelloLockState`), one resolver
(`StrapHistoryAccess`), warnings at pairing, on the Devices card and in Today's strap warning (cause `locked`),
and the day analysis without a history sync (`AnalysisWithoutSync`, iOS and Mac). Checked: package tests of the
touched suites, Tools tests (764), i18n gate, doc-comment lint, iPhone simulator build (local Xcode, not the
pinned one), Android compile and FramingTest. Not checked: a real strap (the revision-3 reply and its offsets
are re-derived from Strap Lab and unconfirmed on a NOOP capture), the full `Tools/local-tests.sh`, the Mac
build, photos. Open owner question: whether the app may name straplab.org (today it links only the website's
firmware page).

## Checkpoint 2026-12-17 morning (tester report and owner's list, local only, not pushed)

Branch `feature/forge-polish`, 44 commits over `origin/main` (which carries 3 roadmap-feed bot commits on top,
so a rebase comes before any push). `Tools/local-tests.sh` passed on 46a971b62 (stamped tree e42756c7f): every
package, the macOS and iOS apps under Xcode 27.2 (not the pinned Xcode), and Android. The Tools tests pass
after the screen-map fix (762), the i18n audit and the doc comment lint pass.

- A tile and the page it opens state one figure (Discord report: VO2max 46.0 against 52.8, SpO2 93 against
  95 % on Android). VO2max pages read the measured line on both platforms; Android's vital pages read the core
  series their tiles read; fitness age and vitality on Android read `CoreTile.history`; the iPhone's HRV,
  resting HR, breathing and SpO2 pages read the tiles' source precedence (`BodyVitalSigns.precedencePoints`).
  Not checked on the tester's data.
- #129: Charge in the weekly report as daily bars with last week as a mark, both platforms.
- Removed: the journal head on both platforms, six unreachable Android files with their tests, the dormant
  Lift Log's iPhone screens, controller and Live Activity. `LiftSessionEngine` and `LiftSessionPersistence`
  stay (shared into the core) and are now unused: the owner decides whether they go.
- #87: the schema notes say @79 carries the optical saturation bits and @86 does not; a reply to magnetarQ is
  drafted in the backlog, not posted.
- The iPhone time-asleep page takes the newest night from `ForgeRecentSleep.withLatestNight` as its tile does
  (66807d736). `Tools/local-tests.sh` passed again on 66807d736 (stamped tree 243229dc3).
- A Debug build of 7d80ec913's tree plus the #87 notes is on the owner's iPhone (06:41).

## Checkpoint 2026-12-17 night (night shift, second round, local only, not pushed)

Three more commits on top of `1efc45e6f`: `3b9236875` removes the Android files no code or test reaches
(ForgeExerciseProviderAcknowledgements, which AcknowledgementsPage had replaced, TodayDayNav and DayNavBar,
RollingStepsAverage, LiftEntities); `aacd34974` removes Apple code no target reaches (three screens and about
fifty helpers; palette tokens, property wrappers, ProjectInfo, MuscleMap and NoCoachMemoryIndex stay);
`b996f8ade` gives two NoopCoreJNI tests a fixed noon clock, since both failed a run that crossed midnight.
Later the same night `64580a363` removed package functions and types nothing calls (StudioConstants and
nutrition figures stay) and `b2a342397` fixed a source path in PRIVACY_SECURITY.md.
Checked: `Tools/local-tests.sh` passed on `b2a342397` (stamped tree `466a53db1`, every package leg, app and
Android) under Xcode 27.2, not the pinned Xcode.

Third round, same night: `0fe64c92a` removes Android helpers and prefs no code reads (ForgeJournalHead stays: a
finished journal header never placed, the owner decides); `436a65a2d` moves the Profile and About cards out of
SettingsView.swift (5,447 to 4,244 lines); `fdd6513f1` splits CoachSettingsView.swift into four files (3,299 to
1,300); `3c557869e` moves Android's manual workout dialog out of WorkoutsScreen.kt; `769cb3af8` adds the first
tests for StudioCoachReader and fixes StudioDay, which rolled "2026-13-01" or "2026-02-30" into another day;
`9ff4a4893` applies the same rule to the coach's goal target date. `Tools/local-tests.sh` passed on `769cb3af8`
(stamped tree `07c5df6b4`). Merging `feature/strapless-devices` meets one conflict in `CoreCall.swift` (its
three new ops belong in `CoreCall.swift` beside `device.deleteData` and in `CoreCall+Read.swift` beside
`read.tileHistory`); the other open branches merge cleanly.

Fourth round, same night: `86c57d7d4` splits WorkoutsView.swift (2,411 to 1,707 lines), `7f4615506` moves
TrainingLoadModel into its own file, `0135f72ee` adds the code-health report for 2026-12-17 (measured on this
branch), `d9b32a8b3` takes two more groups out of SettingsView.swift (now 3,910 lines; Calculations and Lab stay
because `feature/strapless-devices` changes them), `25603a3c0` removes the private helpers that report found
unused and `74b3ba5aa` corrects the Lift Log note. `Tools/local-tests.sh` passed on `74b3ba5aa` (stamped tree
`2fd2f2b2a`). Open for the owner: whether the dormant Lift Log (decision 2026-09-17) goes entirely, now that
its list screen and session bar are gone. Later `50fae0c18` moved the strap and diagnostics cards into SettingsView+Device.swift
(SettingsView.swift now 3,280 lines); `Tools/local-tests.sh` passed on it (stamped tree `e7337cc40`). Left for the owner: the unreachable Android files that still
carry unit tests (some are parity oracles), and splitting the coach's deep-data tools out of AICoach.swift
while another session works on the coach.

## Checkpoint 2026-12-16 late (night shift, branch `feature/forge-polish`, local only, not pushed)

Ten commits on top of `origin/main` (`88fda00b8`..`7cef91b2b`), none pushed:
- `1f552e0be` coach: a reply cut at the output limit says so on every provider path, the limit is 8192 and
  Gemini 2.5 gets a thinking budget below it (Discord report: Spanish reply cut mid-sentence on Android).
- `ba3ba3ce0` steps: a steps tile opens the fused step history it shows (Refs #131).
- `900aea32f` Android: Today's live heart tile opens Live, Live's "Manage devices" opens Devices (#125, #126).
- Code health 2026-12-14: `4f1b6ec65` CoreCall's store-backed switch in six group files (265 ops before and
  after); `bfe368e06` no `!!` left in com.noop.core (`CoreJson.kt` readers); `b651f87d8` and `03ddddce3` dead
  code on Android and Apple; `2172754ad` i18n baseline pruned; `3793b45ad` TrainingHubView split into four
  files; `7cef91b2b` FiveMGSettingsCard out of SettingsView.
- #133 needed nothing: fixed in 13.1.1 by `959dcea1f`.

Checked: `Tools/local-tests.sh` passed on `7cef91b2b` (stamped tree `14d5986c0`: StrandAnalytics, StrandCore,
NoopCoreJNI, the Tools benches, macOS StrandTests, iOS tests, both Android builds and unit tests) under Xcode
27.2, not the pinned Xcode; 762 Tools tests, i18n gate, doc-comment lint. Not checked on a device: any of it.
Open for the owner: #129 (iOS also draws Charge in the weekly report as a line, bars would be a design
choice), #132 (Calm me buzzes once per target beat and the strap seems to take one command a second; needs a
strap), the Android acknowledgements page lacks the exercise-provider credit (`ForgeExerciseProviderAcknowledgements`
is built but unreached).

## Checkpoint 2026-12-14 later (Today polish round, branch `feature/forge-polish`, local only)

- Audit of Today with every widget, light, dark and card transparency 0, 78 and 100 (unslop). Seven faults
  fixed on iOS and Android: the pinned bar's Charge dot now takes its ring's band colour; the Last night strip
  uses the stage colours its legend names (Android already did); the sleep-debt line reads "this week" in
  German and Russian; the first-run card waits for the store's first refresh; widgets over derived series
  reload when an analysis pass finishes (`Repository.analysisRevision`, `derivedReload`) or the energy model
  commits; the week plan widget counts the training plan's routines as planned; the food targets are no
  longer cached past an energy-model commit.
- Next, decided with the owner: a walk through every tab (light, dark, transparency 0) into one finding list,
  then one direction for the whole app, applied to the shared components first and to both platforms.
  The design findings on Today (tile washes, five tinted header buttons, tracked caps, three night formats,
  glows in dark mode, the daytime sky in dark mode) wait for that round.

## Checkpoint 2026-12-14 (13.1.0 released)

- Second release run 49176537815 passed: package tests, iOS IPA, macOS zip, Android APK, sideload source
  (`4f68a5737`). The journal crash was a test helper (`attributesOfItem[.size] as! Int`) faulting under the
  runner's older Swift runtime; it now reads `URLResourceValues.fileSize`. App code was not affected.
- Still open: replies on #69, #111 and #114; the temporary page /forge/13-1/ to be removed on the owner's word;
  `ci/journal-crash` and `ci/13-1-check` test branches left on origin (push deletions are not allowed here).

## Checkpoint 2026-12-13 late (first 13.1 release run)

- Release run 49165276171 on `b77ad2478` failed in the package tests and published nothing.
- Fixed locally in `a40b80768`, not pushed: six keyed labels showed their key in English, the arrange board
  wiggled under reduced motion, two test expressions too slow to type-check and one SQL digit separator.
- Open: `ActiveWorkoutJournalTests.testAStoreAppendsOnlyNewSamplesAndTheHeaderStaysTheSameSize` ends the run with
  signal 11 on the release runner only. It passes locally with Swift 6.4.1, 6.4.2, under AddressSanitizer and on
  the iOS 17.5 simulator. Next: run it on the runner from a test branch (needs the owner's OK to push).
- Temporary showcase page live at dx23876.github.io/forge/13-1/, to be removed 2026-12-14.

## Checkpoint 2026-12-13 (13.1 release preparation)

- Six new onboarding photographs and five Training Studio photographs ship on both phones. The Studio mappings
  also use the existing activity photos wherever those describe the selected goal or session.
- Android training forms are pages of the overlay host in the app window (`NoopPageSurface`): the dialog window
  left a strip of the page underneath and a dimmed status bar in the emulator. A caller in another window still
  gets a dialog. Start page (with and without a picked sport), past workout and walking plan were photographed.
  The walk/run stage counter appears once its preview is ready and uses the shared translation.
- The last Android emulator log recorded a process start timeout and a separate earlier job timeout. It did not
  establish a cause. The later emulator
  run started the app normally. The new imagery has not been looked at on a device or simulator.
- The iOS release workflow builds the dispatched revision, allows 90 minutes and checks that the separately
  downloaded coach model stays out of the IPA. On 2026-12-13 the download returned HTTP 200 and GitHub's
  asset digest matched the checksum pinned in the apps.
- Strict platform parity reports zero open Android follow-ups since `v13.0.0-dx`. See the separate screen
  verification notes below.
- The iPhoneOS asset catalog and the 12 new or changed Android resources compiled. The 757 Tools tests,
  translation coverage, Studio parity and source hygiene checks passed.
- Android Full and Demo debug APKs built. Both contain all 11 final photos byte for byte and passed the Swift
  core resource check. The Android JVM run recorded 6,816 passes and 6 skips with zero failures.
- Analysis migration required: no. Full `Tools/local-tests.sh` (includes iOS simulator tests), pinned Xcode,
  push and publication remain pending.

## Checkpoint 2026-12-13 (training import, intervals, daily letters, menu bar; branch `feature/gedaechtnis-coach`)

Plan `backlog/plans/TRAINING_INTERVALLE_BRIEFINGS_PLAN.md` (git-ignored), approved 2026-12-12, built in one go with
one test round at the end (owner, 2026-12-13).

- Package 1, import: "Import" (several FIT, GPX or TCX files, `ActivityFileImport`, core kind `activity`) and "Log
  past workout" on the Training tab of both phones; Live page renamed "Live readings" and reached from Health.
- Package 2, intervals: "With intervals" in the start sheet for endurance sports and HIIT (`IntervalTemplate`,
  `IntervalLibrary`, GRDB v121 `intervalTemplate` and `workoutLap`, core ops `intervals.*`), six built-ins, own
  templates with an editor, pause, skip and Longer, pulse phases, 3-2-1 countdown, buzzes, laps on the workout page.
  The standalone interval timer is gone on both phones (`IntervalTimerView`, `IntervalsScreen.kt`, `pages.json`).
- Package 3, daily letters: morning and evening letter from the coach (`CoachDailyLetters`, shared with the core,
  op `coach.dailyLetter`, Android `DailyLetterNotifier`), each on its own switch; the evening letter asks one journal
  question with Yes and No and takes the wind-down reminder's place while the coach is on; the morning letter takes
  the scheduled brief's place. New coach tool `get_tonight_sleep`. A morning waiting for a wake time no longer
  blocks the evening letter (found with the local coach stand-in).
- Briefings (owner, 2026-12-13, plan `backlog/plans/COACH_BRIEFING_PLAN.md`): both letters are now written like
  a personal trainer who looked at the numbers (real figures against the usual, good and bad, a position on the
  day, goals, plan and rest day), by the chat model with the coach's read-only tools when the provider takes them
  (`AICoachEngine.letterReply`; same model with the full data otherwise), up to eight paragraphs. Length setting
  Short, Normal, Detailed (about 120, 250, 450 words, `CoachDailyLetters.Length`, `coachLetters.length`) on both
  phones. The letter page shows the coach's picture large with its name. "Talk about it" only when the coach is
  on and connected (`coach.canChat`). Today's line under the advice skips a short greeting. Not built: an
  app-written overview for people without a coach.
- Mac menu bar: Charge, Effort and Rest rings plus last night's stages.
- Fixes: the brief notification and widget showed `{charge}` (tester report); they now get the filled text.
  ChatGPT sign-in preselects the newest general GPT model for chat and its mini for background work
  (`ChatGPTSignIn.recommendedChatModel`, `recommendedCheapModel`).
- Checked: core tests (NoopCoreJNI letters and inbox, StrandAnalytics intervals, StrandCore sign-in), i18n gate,
  Tools Python tests, NOOPiOS and Strand builds (Xcode 27.2, not the pinned 26.6), iOS photos of import, start sheet
  and Health; Android `compileFullDebugKotlin assembleDemoDebug` and emulator photos of import, intervals, live and
  coach contact; letters on the simulator with the local stand-in (morning and evening, journal answer stored,
  briefing with large picture, length picker). Open: Android photos of the briefing page, `Tools/local-tests.sh`,
  push. Analysis migration required: no.
- Name (2026-12-13): the letters use the profile name; setup asks for it on the "About you" step on both
  phones. Android forms that were small dialogs (start page, past workout, feeling unwell, body part, walk/run
  plan, self tests) are full pages (`NoopPageSurface`), compared with iOS except the self tests.
- Known parity gap, older than this branch: iOS sets a past workout's span on the heart rate curve
  (`WorkoutSpanPicker`, 79c8a9f0c); Android has no such control.


## Gedächtnis-Coach: Fortschritt (branch `feature/gedaechtnis-coach`, local only)

Plan approved 2026-12-12, nine packages in one go, one push at the end (owner's yes). Ideas and decisions:
`backlog/ideas/gesamtplan-gedaechtnis-coach-2026-12-12.md` (git-ignored, on this Mac).

| Package | Share | State |
|---|---|---|
| 1 Memory repaired, visible, in the core | 18 % | done: `CoachSemanticMemory` shared with the Android core, old journal answers folded per question and month, no row limit at night, `IndexingPace` throttle, 15 s wait for a cold model, "Memory always ready", contents card, iOS 26 continued build |
| 2 Memory on Android | 34 % | code written (llama.cpp b9623 for arm64, model download with SHA-256, WorkManager night run, memory card, chat line); Android core builds with llama; full download and overnight indexing on a phone still need verification |
| 2b Model as its own download on both phones (owner, 2026-12-12) | (in 2) | iOS no longer bundles the model (`project.yml`), `CoachMemoryModelDownload` fetches and checks it into Application Support (kept through updates, out of backups); setup step "Give the coach a memory" on both phones; memory card row with delete; Android download runs in the app's own scope. The release asset is reachable |
| 6 Letters, inbox, tips | 42 % | done: weekly review opens as a letter (`CoachLetterView`, `CoachLetterPage`), coach writes it in its own words with the memory (`AICoachEngine.writeLetter`, one attempt a week), popup/inbox/off setting, tips go to the inbox (`HelpTips.inboxTip`, daily for 14 days then weekly "Did you know?"), Today tip card removed. iOS simulator build and Android compile green, core tests green |
| 4 Days like these | 54 % | done: `SimilarDays` (StrandAnalytics, robust spreads, circular bedtimes), `SimilarDaysRead` (nights like this one, read on demand from the daily rows, nothing stored, so no recipe step), card on the sleep page of both phones (`ForgeSimilarNightsCard`, `ForgeSleepSimilarNights.kt`, words shared in `SimilarNightsText`), evening line only for answers clearly more often than usual. "Like on Tuesday: cycling?" (`ActivityLikeBefore`) puts the kind of the wearer's own closest confirmed suggestions first. Checked on the owner's data (2026-12-10 copy): card on 50 of 57 nights, neighbours' Charge 13.5 points off against 19.7 for the plain mean, evening line on 1 night; like-before 74 of 75 right when learning from confirmed suggestions (fewer than half from all workouts, so it learns only from those). Similar training sessions move to package 7 (honouring a workout) |
| 3 Memory learns data and every language | 63 % | done: routing by meaning (`CoachRouteClassifier`, weights trained by `Tools/coach_routes/build_route_vectors.py` from anchor questions in all ten app languages, using the shipped model): it uses the question vector the memory search already has, only adds a route (lexicon first, then meaning, then the cheap model) and also feeds the tool-less context planner. On 80 held-out questions (40 ordinary ones): 76 right, none opened by mistake, none to the wrong tool. New memory kinds: what the coach said with the reply, the coach's unanswered question (open thread), the day in words (`DayPicture`, StrandCore, words only against the own 60-day usual, fixed Charge bands, nightly run on both phones, patterns consent, journal only with its consent). Checked on the owner's data (2026-12-10 copy): 30 days read right after two fixes found there (Charge against fixed bands, one entry per sport); journal lines need 14 journal days in the window (the copy has none since August). Letters reach the memory when opened as a chat. Analysis migration required: no (nothing stored as a derived table) |
| 5 Hidden patterns (owner only) | 75 % | done: `HiddenPatterns` (StrandAnalytics): every factor day against its most similar day without it (same weekday group, each control once), Student's t, Benjamini-Hochberg q 0.10 over the whole run, reverse direction and definitional pairs dropped; a find is dated by the first 28-day cutoff that made it and judged by the next five occasions (one-sided t at 0.10). Synthetic checks: injected effects found with size and lag, a factor that follows a bad morning is not a cause, noise confirmed about once in thirty histories. `HiddenPatternsPass` (StrandCore) derives the feature library (journal answers, bedtime against the usual, hard day, rest day, third training day, load spike, steps, short night; conditions Friday/Saturday evening, short night, hard week), runs weekly and as rebuild step `hiddenPatterns` on AI-40, stores `hiddenPattern` (GRDB v119). Medication, cycle and feelings are never suggestable. Owner list on the memory page of both phones (`HiddenPatternsCard`, Android `CoachMemoryPage.kt`), off by default, with "Did you know that already?". Owner's data (2026-12-10 copy, 2084 days, 89 features, 1687 tests): nothing clears q 0.10 today; two finds from July 2025 were rejected by the days after; on the watch list (q 0.25, never confirmed): earlier bedtime with better sleep performance (+8, +16 after a short night), later bedtime with resting heart rate +2.5 three days later. Search 1.8 s in a debug build. Not built: cycle phase, phone use, time zones, energy balance, free-text causes through the API model |
| 7 Lively moments | 84 % | done: `LivelyMoments` (StrandCore) decides whether there is a moment and which facts it carries; `LivelyMomentsText` (shared, symlinked into the core) words it as Momentum rows on both phones (`MomentumKind.morningTalk`, `.workoutMoment`, tier 1, today only) with answer buttons (`MomentumAnswers` on iOS, `MomentumAnswers` in `ForgeMomentum.kt`, core op `momentum.answer`). Morning talk: once the night is in (same day, 14 hours), the night in one sentence against the usual (median of 14 nights, said from 20 minutes), yesterday's answer as the thread, three answers stored as the journal's felt sleep scale (`sleep_quality_felt` 2, 3, 4) so effects and hidden patterns read it; the older morning rating counts as answered. Honouring a workout: the latest session of at least 10 minutes within 6 hours, only when it is the farthest or longest of its kind in 90 days (3 earlier ones), the hardest of 30 days (5 earlier), a pulse 3 or more beats lower than in 3 similar sessions (same kind, length within 15 %), or a third training day in a row; otherwise silence. "How did it feel?" is kept per session (cursor). Repeat guard: two wordings per moment, a wording that shares 80 % of its words with what the same kind said on another day of the last 21 days is not used again, without a free one the moment stays silent; the log lives in the defaults (`moments.shown`). With a key the coach words these rows through the existing Momentum wording (`wordMomentumIfNeeded`) and still writes its own notes after a workout and in the evening (`runForgeNotesIfDue`); the evening wrap-up is the existing evening report in the Today timeline, so no second readout was added. Not built: the memory search plus API judgement as a second repeat layer (the word guard stands in), counting shown and answered cards for the two-week trial |
| 8 Suggestions and experiments | 92 % | done: `PatternSuggestions` (StrandCore) turns a confirmed, steerable hidden pattern into a suggestion (bedtime, rest day, hard day, training streak, load spike, steps, journal behaviours of drinks, food, supplements, evening, movement and mind, own entries; never medication, cycle, body, a short night or the calendar), at most one a week and none while one waits, the strongest first; "not now" rests 28 days, "not for me" 90 days with an optional reason that goes into the coach's memory as a confirmed preference. "Try it" starts a 14-day experiment, up to three at once and never two on the same factor or outcome. After the last outcome day `PatternExperiment` (StrandAnalytics) compares the days kept with the most similar day before the start that went the old way (the pattern search's own matching, each comparison day once): helped or rather worse at p < 0.1 two-sided and at least a quarter of the outcome's spread, otherwise no clear difference, under five pairs too few days (a factor without effect: at most 7 false claims in 40 synthetic histories). "Keep as a habit" adds a weekly habit goal (five days) for journal factors; derived factors are kept without a goal. Stored in `patternExperiment` (GRDB v120, the wearer's decisions, outside the rebuild); judged and offered in the daily pass after the weekly pattern search. Both letters (`AppMessageKind.coachSuggestion`, `.experimentResult`, letters on the page, never notifications) and the card under the hidden patterns on the memory page of both phones (`PatternSuggestionsCard`, Android `CoachMemoryPage.kt`, core ops `coach.suggestions`, `.answer`, `.letters`) follow the owner's patterns switch. Owner's data: no pattern is confirmed yet (package 5 run), so no suggestion comes yet; the full path runs on a synthetic history in `PatternSuggestionsTests`. A running experiment shows on Today as a Momentum row (`MomentumKind.experimentReminder`, tier 2): its day of the two weeks and what to keep to; adherence is counted from the journal and the strap, no buttons. Not built: non-steerable patterns as planning knowledge for the Training Studio |
| 9 Arrange pages by holding | 97 % | done: `PageSectionLayout` + `ArrangeablePage` (StrandCore, replaces `TrainingTabLayout`; Training keeps its #96 keys), core ops `page.layout.resolve/move/step/hide` (`CorePageLayout`). Holding a section for half a second on Sleep (night, details, tonight, history), Training (the six #96 sections) or Health (vitals, cycle, long term, areas; the vital tiles keep their own hold) turns the page into cards: drag onto another to move, minus hides, hidden ones wait at the bottom with a plus, Done ends (iOS and Android `ForgePageArrange`). Training lost its "Arrange page" dialog and the hold menu on workout rows (the "•••" button stays). Accessibility actions Move earlier and Move later, one shared hint (`pages.arrange.hintSeen`), help topic `arrangePages`. Photographed 2026-12-12 on the iOS simulator (demo data) and the Android emulator (empty store): hold, hide, drag, reset and Done work on both; Android Training no longer leaves a gap for an empty advice card. Seen once on the emulator right after a reinstall: an ANR "No response to onStartJob" (a WorkManager job, not this change), not reproduced |
| Close-out: photos, notes, full tests, push question | 100 % | running: notes done (`a5315c71a`), photos of package 9 done; `Tools/local-tests.sh` on the final tree, then the push question to the owner |

After the nine packages the same branch took (all local, 42 commits ahead of `origin/main` `d8b77a8a6`):
review fixes for the memory coach (`c4a8f6933`, `a0e90e17d` semantic memory ops renamed to `coach.semantic.*` so
Android's remembered facts answer again, `ae5c0f0c4` safer suggestions and experiment verdicts, riding on AI-40);
outside PRs #110, #112, #115 to #118 merged with their authors' commits and credited (`03a593eb1`); exact age for
the stored AgeLess weeks, goals and Studio (`fd04d1023`, `4511885f5`, rides on AI-40); every card follows the
transparency setting and Today lost its own slider (`1cb0cf99e`, `83fd03ad8`); journal taps re-read only the day
(`62a0b437f`); yellow smileys on the feeling scales (`287af005b`); Crown steps on the watch (`a3757f69b`).
Package 2's on-device model download and overnight run remain open.

Review round 2026-12-12 (four review agents, 47 findings; list in the session, not in the repository): all 34 open
findings fixed in `8a69680f2` (page arranging, journal, watch, transparency) and `d68a40622` (memory, letters,
moments). Checked: `swift test` for the touched StrandCore and NoopCoreJNI suites, `compileFullDebugKotlin`, the
Tools Python tests (757), the i18n gate, the doc lint and the NOOPiOS simulator build (Xcode 27.2, not the pinned
26.6). Still to do: a full `Tools/local-tests.sh` on the final tree, then the push question. The Android follow-up
ledger was closed in `93aa96f04` and subsequent commits. The strict debt gate passes.

Not verifiable here: a real night run on the owner's iPhone and an Android device, the coach with a real key.

## Checkpoint 2026-12-12 morning (open issues, branch `fix/open-issues-2026-12-12`)

- Branch from `origin/main` `d8b77a8a6`, local only. Pushing to `origin/main` waits for the owner's yes.
- Discussion #111: the WHOOP 4.0 beat gate (#84) is off by default (`HRBeatSupport.isEnabled`); it took the
  exercise out of day Effort. Rides on AI-40; the day scan's `scoringVersion` is 2 so testing builds re-derive their
  window once. No Lab switch yet.
- #91: killed Android backups no longer leave database copies in `cache/core-backup` (core clears export and restore
  staging, one lock in `CoreBackup.kt`, folder document created after verification, empty snapshots do not count).
- #114: Android widgets show the same 0-21 Effort decimal as Today.
- App suggestions can become public `enhancement` issues (`Tools/publish_reports.py`); the feed workflow checks out the
  current default branch and keeps its own generated file on a rebase conflict.
- Not done: #113/#99 (workout import into Training, several files at once), a feature that needs the import logic in
  the core and a photo round; PR #110 and PR #112 (outside PRs, merging needs the owner).
- Checked: swift test for the touched suites (StrandAnalytics, StrandCore, NoopCoreJNI), Android compile plus widget
  and backup unit tests, Tools Python tests (752), i18n gate, code review (high) with its findings fixed or answered.
  `Tools/local-tests.sh` runs on this tree after this commit.
- Owner's part for suggestions: the secret `NOOP_MODERATION_KEY` is still unset, so no proposal is drafted and no
  suggestion is released automatically.

## Checkpoint 2026-12-12 night (testing build of the Training Studio)

- On `main`: the Studio port and its review fixes (`0fd7db89c`, merges `e3c526a2d`, `bf5740158`), the sleep fix
  `2c04f8db7` (a bedtime tap bounds the night without locking it; repair cursor `sleep.markLockRepair.v1`, no
  recipe bump), `aac9e5ceb` (Xcode 26.6 compile fix: views holding `TrainingWeightUnitSetting` keep an internal
  initializer; `private var x = Default()` makes the memberwise init private under the pinned compiler, not under
  Xcode 27) and `da48b60e0` (iOS leg of the testing build gets 90 minutes; it ran past 60 with the Studio).
- `Tools/local-tests.sh` passed on `2c04f8db7` and on `aac9e5ceb`'s tree (`NOOP_IOS_SIMULATOR="NOOP Goals Demo"`;
  this Mac has no "iPhone 17 Pro" simulator). Push CI green on both.
- Testing build published: run 48917054837 on `da48b60e0`, every job green (core Linux, Android CI, both macOS
  slices, iOS Release in 64 min, publish, APK). `testing-latest` (prerelease, 13.1.0, 2026-12-12) carries the
  Android APK, the macOS zip, the iOS unsigned and full unsigned IPAs and their sha256 files. Two runs before it
  were cancelled: `2c04f8db7` (macOS slice refused the weight-unit views under Xcode 26.6) and `aac9e5ceb` (iOS
  leg past 60 minutes).
- Not checked: the testing build on a real iPhone, Mac or Android phone; the guided Studio session with a real
  strap.

## Checkpoint 2026-12-11 night (Training Studio on Android, branch `feature/training-studio`, local only)

- Owner order: Android 1:1 with the iPhone's Training Studio, no code missing. Built on the shared core: the
  controller moved to `Strand/Data/StudioController.swift` (`StudioRepository`, iOS `Repository` and Android
  `CoreStudio.Host` conform), the rules the iOS views held moved to shared logic files in `Strand/Screens/`
  (`StudioBuilderLogic`, `StudioPlanLogic`, `StudioEditorLogic`, `StudioSessionLogic`, `StudioStartLogic`,
  `StudioUnitText` in `StudioTexts`), the core answers `studio.<group>.*` view models (`CoreStudio*.swift`), Kotlin
  draws them (`ui/forge/studio/*.kt`, texts through `StudioText.t` from the shared catalogue).
- Gate: `Tools/check_studio_parity.py` (every iOS Studio view, modifier, style and shape has its Kotlin function,
  every text an iOS Studio file shows is on Android, every `StudioText.t` key exists); exceptions with reasons in
  `docs/fork/android/studio-parity-exceptions.json`; inventories per group in `docs/fork/android/studio-parity/`.
  `i18n_audit.py` takes `StudioText.t` and view-model field literals as keys.
- Checked: the parity gate clean, `i18n_audit.py --ci origin/main` PASS, Tools tests, NoopCore `swift build`, the
  Android Swift core and `compileFullDebugKotlin`, NOOPiOS simulator build (before the builder group's last iOS
  edits), APK and Android unit tests. Commits `924f3f7ce` (port) and `018123447` (photo-round fixes: Android dates
  and weekdays follow the app language, tied plan-check regions keep one order); NOOPiOS rebuilt after them.
- Photo round (demo data, emulator `noop-check` with software GPU): builder cards, plan, plan check, forecast,
  profile and strength sheet match iOS in structure and text. Not photographed on Android: guided session and
  completion (the demo plan has no endurance session). The athlete profile stays empty on a fresh Android demo
  install until the daily analysis pass has run. The emulator is barely usable on this Mac (start timeouts and ANRs
  in ordinary start-up code while memory is full); Xcode closed for it.
- Not checked yet: macOS `Strand` build, `Tools/local-tests.sh`, real strap, a real Android phone.
- Known gaps (in the inventories): the coach's weekly Studio review switch (Android's coach has no weekly review),
  the step sheet's fixed detents, a few animation details.

## Checkpoint 2026-12-11 evening (demo data for the Studio and AgeLess, branch `feature/training-studio`)

- `DemoDataset` (core, both platforms) now carries one person for 200 days: lifts on NOOP's own exercises with
  sets, effort and double progression (push and pull twice a week), easy, long and time-trial runs with the last
  eight weeks recorded (1 km splits, heart rate), a holiday week, computed-owner days and sleeps plus the
  `rhr_primary_session` series for AgeLess. The athlete model learns 1RMs, weekly gain, volume per region,
  critical speed about 3.8 m/s and decoupling from it; AgeLess reads a full 182-day window (31.8 against 34).
  Today keeps only sessions that are over. Tests in `DemoDatasetTests` (NoopCoreJNI), 18 pass.
- Commits: `fb737fed4`, `02a54b128`, `d8716b0b0`, `480ad3993`, `e5deef63c`, `bf8e47824` (demo) and `8cbe716c6`
  (Studio plan page closes after "Put aside"). All "Analysis migration required: no".
- Tapped through in the simulator (Xcode 27.2, not the pinned 26.6): builder to reveal, quick start (with the
  strength offer), plan page, session sheet with strength and endurance editors, guided run with pace from CS to
  the finish screen and "Not now", your week, plan check, forecast, profile, reminders, put aside, AgeLess.
- Open, not fixed: skipping every step of a guided session at once ends on "Well done, 0 min" and counts as the
  plan's first session; the demo plan title "Upper and lower, twice a week", its routine names and its note are
  English on a German screen; "strength start from the plan sheet" was not found on a Studio strength sheet
  (it has no start button for a day that is not today). Checks passed: `swift test` StrandCore (1097) and
  StrandTraining (643), `swift build` NoopCoreJNI, Tools tests (746), i18n gate, doc lint. Not checked: Android, a real iPhone,
  `Tools/local-tests.sh`. The simulator's device-level prefs had a stale max HR override (195) from earlier
  debugging; deleted there, nothing in the tree.

## Checkpoint 2026-12-11 later still (S63, learned power and swim threshold, branch `feature/training-studio`)

- The owner answered the open question: critical power and the swim threshold learn from recorded workouts, as
  an offer with a range (S63). Not built: NOOP stores no watts and no swim laps, and the real-data copy holds 20
  rides without power and no swim, so a fit would have nothing to read. First step when wanted: store power
  (sensor watts in the recording, or Apple Health cycling power) and Apple Health swim lengths; then the fit and
  the offer. Stated values stay the only source meanwhile.

## Checkpoint 2026-12-11 later (Training Studio redesign S62, branch `feature/training-studio`, local only)

- Owner order: "ein 10.000 Mal besseres Design" for the Studio. Direction written as S62 and
  [`training-studio/design-direction.md`](training-studio/design-direction.md): photos lead every Studio page,
  Training's orange is the one colour to press, kinds keep their colours for data, figures as label over value,
  durations under 90 min in minutes, labelled hour lines on the season band, plan bar takes the name on scroll.
- Commits (DX23876, "Analysis migration required: no", Android-follow-up trailer; no plan logic changed):
  the redesign commit and the finish-review commit after it (`git log -2`).
- Checked: NOOPiOS simulator build (Xcode 27.2, not the pinned 26.6), photographed light, dark and at
  accessibility extra large on demo data (plan, audit, forecast, profile, guided, Training tab, your week; start
  sheet, builder goals, week, body, strategy, reveal, session sheet by tapping); i18n gate, doc lint and Tools
  Python tests pass. Photos are in the untracked `artifacts/design-*` folders (never commit them).
- Second pass (same day, one more commit): the audit, forecast and profile pages open on an edge-to-edge photo
  under a clear bar (`studioPhotoPage`, no empty bar above the photo); the Training tab's plan card is flat (photo
  edge to edge, season, today) with "Your week" and offers as cards of their own beside it, buttons in orange;
  the reveal line no longer repeats weeks and sessions ("Your way to %@, fitted to the time you have.", nine
  languages); the season band's hour words stand at the band's visible edge at every text size; "Where and how"
  picks the place on three picture tiles; the completion screen shows the workout's own minutes when its recap
  has no player (it read "0 min" after a logged workout) and its save button grows with large text; the audit's
  week title stays on one line. Demo pages `--demo-studio completion|strength` added (DEBUG only).
  Scores after the pass: Wo und wie 33, Plan Check 33, Ausblick 32, Profil 32, Deine Woche 32, Aktive Karte 33,
  completion 32, strength editor 32 (all others unchanged at 32 to 35).
- Not checked: `Tools/local-tests.sh`, a real iPhone, VoiceOver, Today's mark on the board (the demo plan starts
  after today), the back button on the photo pages when pushed (the demo opens them as a root page).
- Open design points: Android has none of S62 yet (follow-up debt); the forecast axis says Fresh / Normal / Tired
  in words only (by the plain-language rule); the profile's empty state is text heavy; "Your week" at zero done
  shows only the pale ring track; the band's top hour word can sit on the curve's peak.

## Checkpoint 2026-12-11 late (Training Studio round 2 close-out, branch `feature/training-studio`, local only)

- Fixed since the night checkpoint (all commits as DX23876, "Analysis migration required: no", no recipe bump):
  - `06b94c1d5` a balance step-up keeps the weeks behind the wearer.
  - `ff467fe0d` swim bars at swim speed (`StudioDuration.drawnSwimSeconds`, the profile's swim test or a typical
    1.0 m/s); the profile page reads the plan's effective profile and shows the stated cycling power (W) and swim
    threshold (/100 m) as the wearer's own values.
  - `3f4c728f1` strength logger (owner order via the watch session): Not now and a swipe down after a logged plan
    routine mark its row done; a strength session of today starts from its plan-page sheet; two strength sessions
    on one day each start their own routine (`StudioMaterialize.routine(of:planId:week:among:)`). Decision S61:
    the sheet's start covers today's sessions only.
  - `7a6b79b3f` the three new strings in all nine languages.
  - `f13b2e004` (real data) a key session squeezed below its warm-up and cool-down turns easy instead of one cold
    block at threshold (a 13-minute "threshold ride" failed its own easy-share audit every build week).
  - `35b323f1c` (real data) goal lifts and the profile page find the wearer's 1RM: the athlete model keys lifts by
    `ExerciseIdentity` key, goals by catalogue id, so strength outlooks never had a current value and the profile
    printed internal keys. `AthleteProfile.oneRepMax(ofExercise:catalog:)`, `ExerciseIdentity.exercise(forKey:in:)`.
- Real-data check: the iPhone was not reachable, so the standing copy of 2026-12-10 (Datagrave, `merged2`) ran
  through a scratch core harness (athlete model, five goal setups, validator and audit; harness and copy deleted,
  nothing tracked). Open findings, not fixed: the long session is not placed on the day with the most room and can
  be shorter than an easy one (rides, swims; changing it moves persona goldens); a two-swim week lands at 67 to
  69 % easy against the 70 % floor because the long swim's main set is steady by design (S58); the profile can
  read "129 % of a planned session" when sessions run long; experience reads "beginner" from strength days only;
  one imported lift ("Leg Press (Machine)") has a key no catalogue entry carries and is left off the profile page.
- Checked: `Tools/local-tests.sh` passed on `35b323f1c` (all packages, macOS StrandTests, iOS NOOPiOSTests on the
  "NOOP Goals Demo" simulator, both Android flavours; Xcode 27.2, not the pinned 26.6); NOOPiOS simulator, macOS
  Strand and NOOPWatch builds; StrandAnalytics 3809, StrandTraining 642, StrandCore 1097 tests; Tools Python 746;
  i18n gate and doc lint pass. Not checked: a real iPhone or strap, the new strength start and Not now by tapping in
  the simulator, the profile page with real data on screen.
- `404e5e390` replaced the real lift value in two 1RM tests with a neutral one (test only); `Tools/local-tests.sh`
  has not run on that tree, so it runs again before any push.
- Decisions S35 to S61 approved by the owner on 2026-12-11 ("Ich nicke alles ab"). The one open owner question:
  should critical power and the swim threshold learn from recorded workouts, or stay on stated values only?

## Checkpoint 2026-12-11 night (Training Studio round 2 rest, branch `feature/training-studio`, local only)

- Built since the evening (decisions S47 to S60): review fixes (S47); P2 measured reasons and "Plan it in the
  Studio" (S48); P3 one target weight, weight picture, low-energy rule and food week (S49, S50); P5 the strength
  logger ends on the completion screen (S51); P6 the coach's weekly review of a followed plan (S52); P8 beginner
  steps from the catalogue generator (S53); P7 slices 4 and 5, match days, seasons, more sports and what each
  sport leans on (S54, S55), balance levels with a step-up (S56), slice 1 rides on a stated critical power (S57),
  slice 2 pool swims with drills and a stated swim test (S58); the redesign of the session sheet, both editors,
  the guided session and the athlete profile ("big photos, bold", S60).
- Open: P7 slice 3 (triathlon and duathlon) moves to round 3 (S59); slice 1a/1b (recording power, the Health
  power read, fitting CP) and fitting CSS from recorded swims wait for the owner; home strength plans stay thin
  because most catalogue exercises carry no movement pattern (the hiker persona was moved to a gym for it).
- Also changed outside the Studio pages in this round: the coach (`AICoach.swift` weekly review of a followed
  Studio plan and its plan outline in the context, `CoachStudioTools.swift`, a new switch "Weekly Training Studio
  review" in `CoachSettingsView`, its key `coach.studioWeeklyReview` carried in `CoachBackup`); the strength
  logger's end sheet (`ActiveSessionPresentation`, iOS only, opens the Studio completion screen for a Studio
  routine); the one goal weight (`WeightGoalSource` in StrandCore, used by `WeightTrackerPreparation`, which now
  also adopts a Studio target weight); the low-energy rule `TrainingSafety.lowEnergy` in StrandAnalytics, read by
  `TrainingGuidanceReader`; the exercise catalogue (`build_exercise_catalog.py`, `contentVersion` 5: bar work
  needs the bar, beginner steps); the watch's guided session model.
- New personas: footballSeason, climber, hiker, riderPower, swimmer. Every round-2 commit carries an Android
  follow-up.
- Left open from the review (nits): a balance step-up also rewrites past weeks; the profile bar draws swim bars
  by running pace; the stated critical power and swim threshold are not yet shown on the profile page; the golfer
  persona's short strength sessions predate the round.
- Last commit `712a9002e`; working tree clean apart from the untracked `artifacts/` and a strap log, never
  committed. Second check by the main session on 2026-12-12: commits all as DX23876 without AI trailer, each
  with "Analysis migration required"; StrandTraining 638 and Tools Python 746 green again, i18n gate and doc lint
  pass. StrandAnalytics tests were not rerun after the new `TrainingSafety.lowEnergy`.
- Checked: NOOPiOS built for the iPhone simulator under Xcode 27.2 (not the pinned Xcode 26.6); plan, guided
  session and profile pages opened in the demo simulator; `swift test` StrandTraining (638) and StrandCore (1096)
  green; `swift build` NoopCoreJNI; Tools Python tests (746) green; `i18n_audit.py --ci origin/main` and
  `doc_comment_lint.py` pass. Not checked: `Tools/local-tests.sh`, the macOS Strand build, the watch app build,
  Android, a real strap or iPhone.

## Checkpoint 2026-12-11 evening (Training Studio round 2, branch `feature/training-studio`, local only)

- Built since the afternoon, in the order of the round-2 plan: P0 rest (lighter-week offer S35, reminders and the
  solver meter S36 and S38), P4 strength for experienced lifters (S37, S39, S40), the persona bank findings (S41),
  P1 participation (S42), P2 AgeLess answers, levers and reasons (S43), P3 first part (S44), P5 quick start, reveal
  and "Tell me more", P6 app signals and P8 exercise names (S45), P7 slice 6 age and balance from 65 (S46).
  Last commits: `d23be4f24` (core), `1c9bfe760` (review fixes), `a127cbbfe` (iOS screens, strings).
- What was still spec here is built in the night checkpoint above, except P7 slice 3 (round 3).
- Review over `09b3ba258..HEAD` (high): fixed a render loop that froze the app on the quick start (a throwaway
  `ProfileStore()` in a view body writes UserDefaults; `ProfileStore.persistedAge` reads without writing), a
  doubled add-dose session id, a mobility goal losing its stretches beside balance, English exercise names in the
  session sheet and strength editor, the add-dose limits' age key, three counted strings without singular forms.
  Left open (nits): balance squeezes strength on 30-minute days, a journal "yesterday" entry can fire two
  mornings, motive history is shared across plans; pre-existing: home without equipment still gets barbells.
- Checked: StrandTraining 603 tests and the reruns after the fixes, StrandCore 1088, `swift build` in NoopCoreJNI,
  Tools Python 743 OK, `i18n_audit.py --ci` PASS, `doc_comment_lint` clean, the NOOPiOS build for the simulator,
  quick start through to the first week on demo data. Compiled under Xcode 27.2, not the pinned Xcode.
  Not checked: `Tools/local-tests.sh`, the macOS `Strand` build (shared `Profile.swift`, exercise library files),
  Android (follow-ups on every Studio commit), a real strap, a full photo round of every changed page.

## Checkpoint 2026-12-11 afternoon (Training Studio, branch `feature/training-studio`, local only)

- Built after the morning: the nutrition card in the builder (S32), "Your week" with the weekly question (S33) and
  a design round over the Studio pages (S34): the suggested way first with "Compare three ways" under it, the
  athlete profile in sentences, warm rest days on the board, a ring for timed steps of a guided session, session
  cards without the coloured stripe, the audit title inline. Agent decisions for the owner to check are in
  `decisions.md` (S32 to S34) and the round-2 plan.
- DEBUG photo hooks: `--demo-studio plan|audit|forecast|profile|guided|builder` opens a Studio page,
  `--demo-your-week` shows "Your week" on any day.
- Checked: StrandTraining (all tests), StrandCore eating tests, `swift build` in NoopCoreJNI, Tools Python 740 OK,
  `i18n_audit.py --ci` PASS, `doc_comment_lint` clean, the NOOPiOS build for the simulator, every Studio page
  photographed light, dark and at a large text size on demo data. Compiled under Xcode 27.2, not the pinned Xcode.
  Not checked: `Tools/local-tests.sh`, Android (follow-ups on every Studio commit), the athlete-profile sentences
  with real data (the demo has no own values), a real strap.

## Checkpoint 2026-12-11 morning (Training Studio round 2, branch `feature/training-studio`, local only)

- Plan of the round: `docs/fork/training-studio/round-2-plan.md` (sections A to E from five spec agents, the order
  table says what is built and what stays spec, the agent's own decisions are listed there for the owner to check).
- Committed overnight on top of `09b3ba258` (ten commits, nothing pushed, nothing merged): fixed hard sessions and
  played sport days anchor key days in solver, validator and audit (S24, S25); a guided session saves a manual
  workout, its effort, its feeling and marks its planned row done (S25, S30); BodyCare marks reach the morning offer;
  the engine version in every plan and a persona bank of eight wearers with golden plans (S27); the solver trims
  region sets by the validator's own limit (S27); an upper-body day before a match instead of no strength (S28);
  Studio days reach the diet plan without gaps (S29, `weeksAhead` 4); the screen after a guided session with goal
  lines, what comes next, effort and feeling, and warmer words for phases and pages (S30); what a plan does to
  AgeLess in the strategy grid and on the plan page (S31).
- WhoopStore migration added: **v118** `studio-feedback` (table `studioFeedback`, iOS only in the schema oracle).
  The next Studio migration takes v119.
- Code review (high) over `09b3ba258..HEAD`: seven findings, six fixed in `dcdf9f359`, one needed no change.
- Checked: StrandTraining 520, StrandCore 1073, WhoopStore 1078, StrandAnalytics 3809 tests; `swift build` in NoopCoreJNI; Tools Python
  tests; `i18n_audit.py --ci` PASS; `doc_comment_lint` clean; the NOOPiOS build for the simulator; the plan page with
  the AgeLess line and the warm phase names seen in the simulator on demo data. Compiled under Xcode 27.2, not under
  the pinned Xcode. Not checked: `Tools/local-tests.sh`, Android (every Studio commit carries an Android-follow-up),
  the guided session with a real strap pulse.
- Not reached tonight, still spec: nutrition card in the builder, "Your week" with the weekly question, the
  lighter-week bridge, and everything marked spec in the order table.
- Persona findings still open: the hybrid plan gets one strength day; beginner strength sessions are short with one
  set; low coverage reads harsh; the solver does not read age yet (P7).

## Checkpoint 2026-12-10 evening (Training Studio, branch `feature/training-studio`)

- Plan: `docs/fork/training-studio/` (science.md, ui-brief.md, photo-prompts.md), decisions S1 to S16 in
  `decisions.md`. Owner approved the plan 2026-12-10; ships in 13.1.
- Core committed and tested (StrandTraining 499 tests): types and constants, session regulation and guided
  scripts, GuidedPlayer, validator and audit, living plan and scheduler, solver and periodisation (agreement
  test: solver plans need no validator repair), simulation and block review (StrandCore), the daily athlete model
  (v117 `athleteProfile`, new AI-40 rebuild step `athleteModel`; Analysis migration required: yes, no bump),
  StudioPlanSync wired into both platforms' guidance refresh.
- iOS pages in `StrandiOS/Forge/Studio/` (entry card in "Your plans", builder path, plan page with
  season band and board, session editors, strategies, forecast, audit, athlete profile, draft review, guided
  session), coach tools and the watch view committed earlier. Late round (S22): design pass with photo goal
  tiles, the start sheet (coach, build, proven systems, import), the proven-systems catalog (`StudioSystems`,
  12 systems, tested), import from photo or PDF as text to the coach, device calendar busy times, morning offer
  and last week's review on the plan card, health and food section in the builder. Checked in the simulator in
  light, dark and the largest text sizes; compiled under Xcode 27.2, not under the pinned Xcode.
- Night round (S23, owner wishes relayed from the Apple Watch session): strength as a one-time offer
  (`addsStrength`), running and cycling as equal tiles that may mix, sport goals ask their played days (fixed
  sessions), a fixed-sessions editor on the week card, the forecast's daily line only before an event, the
  missing `CoachStudioTools.swift` link in `NoopCoreJNI` restored. Checked in the simulator (run, ride and
  football on two days, strategies, fixed sessions); compiled under Xcode 27.2, not under the pinned Xcode.
- Next Studio round, from the outside review (S24), in this order:
  1. Trust: a version of the solver rules in the plan document so a rebuild after an update never changes a
     running plan silently; a frozen persona bank (beginner, hybrid, cyclist, footballer, over 60, little time)
     of hand-checked plans as a regression test; solver run time measured for older iPhones.
  2. Strength: exercise swap and browsing in the Studio with a reason per exercise (`ExerciseSwap` exists);
     supersets for short sessions (`supersetGroup` is never set); a weight step per equipment; push and pull
     balance; a training style (machines, free weights, bodyweight, mixed); accessory rotation between blocks;
     more than one strength goal or a focus region without a muscle goal.
  3. Team sport: match-day logic (the day before easy, the day after recovery), pre-season, season and break
     phases, athletics (jumps, sprints, changes of direction); specific support for climbing, combat sports,
     golf and hiking; balance and fall prevention for older wearers.
  4. Endurance: a power measure for cycling (CP or FTP), swim threshold pace and technique sessions,
     triathlon and duathlon with brick sessions instead of the two-sports conflict.
  5. Use: a first plan after three or four questions, refined later; reminders of planned sessions;
     explanations without a coach key; exercise names and beginner instructions checked in nine languages.
- Open: owner's word that iOS is final, then Android 1:1 in one pass (`com.noop.ui.forge.studio`); the calendar
  and the import on a real iPhone; `Tools/local-tests.sh` before the push.
- WhoopStore migrations held by this branch: v115 `training-plan`, v116, v117 `athlete-profile`. Any further
  Studio migration takes the next free number from v118 and is noted here; `feature/strapless-devices`
  renumbers its `v115-apple-watch-device-id` behind these when it merges main (agreed 2026-12-10).
- Android oracle copy `android/app/src/test/resources/schema_oracle.json` is stale since v116 and no test reads
  it (SchemaOracleTest.kt is gone); left untouched.

Taken ahead of `feature/strapless-devices` (local; its Apple Watch work waits for a test on the owner's
iPhone) on `feature/cycle-rise-and-oura-gen`, 2026-12-10: the parts that do not depend on the watch.

- Oura sources round two (2026-12-10): open_ring, oura-ring4-ble and open_oura read by fact-only readers;
  findings in `docs/OURA_PROTOCOL.md` §11. The Ring 4 IBI layout NOOP uses is confirmed. open_oura is MIT
  now: its hardware-family table replaced the "`_NN` is the generation" rule (`ORE_06` is a Ring 4), Swift
  and Kotlin, tests green. Not built from it yet: Ring 5 extended history, `16 01 02` fast interval, 0x1F
  pushes, the official app's per-category subscribes. ringverse, relue and a search for new repos were not
  read (that reader was stopped).
- Oura algorithms beside NOOP's (2026-12-10): open_oura's ported R-R cleaner, nightly skin temperature
  and baseline run on the owner's nights, `docs/fork/research/oura-algorithms-comparison.md`. HRV agrees
  within about 1 ms, no change. Skin temperature: on 122 nights neither method is more reliable (about 0.2
  between night halves and with the heart for both), Oura's swings twice as wide, NOOP keeps its mean.
  Charge, body signal and illness handle single nights fine; the cycle rise does not: on the owner's noise
  with a cycle added, the first-single-night rule is more than two days early in 53 to 73 % of cycles and
  finds a rise in 68 of 69 cycles without one. "Three over six" is early in 4 to 7 %.
- Built (owner's yes): `CycleShiftRule` in StrandAnalytics is the one rise resolver for iOS and Android, cycle
  length only from logged starts, rides on AI-40 (computed on read, no rebuild step). Open: without a logged
  period the engine's phase word still comes from single-night edges. Harness outside the repo.

## Checkpoint 2026-12-10 afternoon (torn backups)

- On `fix/backup-interrupted` (from `origin/main` `ea355aefd`), committed locally, not pushed: a folder backup is
  written as `<name>.noopbak.partial`, read back, then renamed; leftovers are removed on the next run (core, iOS,
  Android). iOS runs the daily catch-up only in the foreground. Package tests and `compileFullDebugKotlin` pass;
  the app targets are not compiled yet and `Tools/local-tests.sh` has not run.
- Cause found for the owner's missing nights (12-07 to 12-10): another NOOP-family app on the same iPhone took
  the strap's banked records first. No code change for that.

`feature/system-alarm` (2026-12-10, local commits, not pushed): see "Strap alarm follows the phone alarm" below.

## Strap alarm follows the phone alarm (`feature/system-alarm`, 2026-12-10, local)

- Setting "Use the phone's alarm" on the strap alarm, both platforms, default off. Decisions in the core
  (`StrandAnalytics/PhoneAlarmFollow`, tested; Android through `alarm.follow.plan` / `alarm.follow.remember`):
  the phone alarm replaces the own schedule (kept for when the setting is off); no phone alarm means the strap
  stays quiet, no fallback to the schedule; the strap buzzes at the phone alarm's time (no lead, no window);
  alarms more than a week out are not armed.
- Android: `SystemAlarmFollower` reads `AlarmManager.getNextAlarmClock` (broadcast receiver, screen open, switch
  on); NOOP's own phone wake (`SmartAlarmScheduler.setAlarmClock`) is recognised by its show intent and never
  followed; the core keeps the wearer's later alarm when NOOP's own is next. Re-arms the strap only while the
  app's view model lives; otherwise at the next bond (same as every strap-alarm change before).
- iOS: apps cannot read Clock alarms, so App Intents "Set Strap Alarm" (time) and "Clear Strap Alarm" take the
  time from a personal Shortcuts automation; "Set Strap Alarm" also turns the setting on (setting up the
  automation is the choice to follow); the Alarms screen has the switch and plain setup steps. Following
  the phone alarm cancels the backup notification (the phone rings itself). Mac: no setting.
- One resolver: `NextStrapAlarm.resolve` (arming, Alarms screen, Today line) and `AppViewModel.strapAlarmPlan`
  (arming, strap card). The source "from your phone alarm" is stated once (iOS: the hero's date line).
- Owner left the open choices to the agent (2026-12-10): no phone alarm keeps the strap quiet, same moment as
  the phone, Shortcuts turn the setting on, AlarmKit not built for now (the phone alarm already rings).
- Not built, possible later: AlarmKit (iOS 26+) backup ring at the strap alarm time. Needs an
  `NSAlarmKitUsageDescription` in `project.yml`, an authorization request, `AlarmManager.shared.schedule` with a
  fixed schedule replaced on every `applySmartAlarm`, and cancel on disarm; all behind `if #available(iOS 26, *)`.
- Unverified: everything on a real strap; the Android broadcast and the own-alarm filter on a device; the
  Shortcuts recipe (the "Get All Alarms" step) on a real iPhone.

## Checkpoint 2026-12-10 morning (the "left as is" differences closed)

- On `merge/prs-2026-12-09`, one commit on top of `9dd3c687f`; pushed after `Tools/local-tests.sh` passes.
- Both platforms now capture from one demo account: iOS starts with `--demo-data` (the shared `DemoDataset`,
  food demo added), which Android's demo seeds too; `--demo-seed` (the iOS-only Apple seeder) is no longer the
  capture default. Capture starts skip the morning journal sheet; `page-strap` opens the redesign's Strap page.
- Android now follows iOS on: the Strap page (battery and recording moved there from the hub; no blurb, no
  device row; steps moved to Devices and data sources), the Test Centre's maintenance rows inline, the muscle
  map's round flip button, and the Training tab (one "Your week" card with planned dashed rings, the embedded
  "Enough this week?" opening a new Weekly goal sheet for the own goal, no yesterday card in the advice, one
  strength plan card as iOS's `ForgeStrengthPlanCard`).
- Left as is, by platform: keep-screen-on (iOS) and keep-connected (Android) on the Strap page; Android's extra
  "Diagnostic tools" link in the Test Centre (Android-only logging).
- Still not on main: `feature/sleep-trend-picker` (sleep fix, strap warning).

### `feature/strapless-devices`

- 2026-12-16, second round (13.1.1 merged in, `519dc912a`): the plan of the morning, built and tested in the
  packages with synthetic data; nothing pushed.
  - Any wearable in Health or Health Connect, not only an Apple Watch (`5e28f975f`): a picker of the writers
    found (watch, ring, band), the readings carry the writer's name. Watch-only days take the watch's own
    calories instead of the strap model; this bumped the recipe to **AI-41** (one rebuild for every wearer,
    the first since 13.1.0's AI-40). Further analysis changes on this branch ride on AI-41.
  - Breathing, biofeedback and the Health page read the watch's live heart rate (`ba9d7e6da`).
  - Lab switch "Estimate Effort between watch readings" (`dd15eb284`, default off): a heart-rate model
    (Kalman smoother driven by the watch's five-minute steps and energy, fitted per day, expected Effort
    over its uncertainty) fills gaps of 90 s to 30 min. Synthetic tests only; it stays a Lab switch until
    the paired strap and watch days confirm it. Never feeds Charge or the illness warning.
  - Hour-by-hour stress for a watch, marked "estimated" (`c9d529623`, `37adaf164`): six readings spread over
    40 minutes score an hour, walking hours are masked from the watch's steps; strap days unchanged.
    Android stores a Health Connect wearable's steps and energy as movement buckets for it.
  - Checks: StrandAnalytics 3912, StrandCore 1314, WhoopStore 1120 green; NoopCoreJNI builds,
    `compileFullDebugKotlin` passes, Tools 770 green, i18n gate and doc lint pass. NOOPiOS (simulator) and
    Strand (macOS) compiled under Xcode 27.2, not under the pinned Xcode; not run on a device yet.
  - Design pass (unslop, polish mode, `ec7fde1bb`): the About Apple Watch page lost its self-praise copy, its
    uppercase section title and its per-status icon colours; the stress empty state and hourly note name the
    wearable read through Apple Health instead of always "Apple Watch" (Android says "wearable"). Judged from
    the code: the simulator was not available (access not granted), so no photos yet. NOOPiOS compiled under
    Xcode 27.2, Android resources compile, Tools 770 green, i18n gate passes.
  - Still open: the measurement on the owner's paired days (Health history import, Lab "Score the watch
    alongside", database pull, `Tools/device_agreement.py`), an iOS and Android photo round,
    `Tools/local-tests.sh`, the setup hint for irregular-rhythm notifications, CMSensorRecorder (needs a real
    watch).
- 2026-12-16: `origin/main` (`12709699c`) merged in, so the branch carries every commit of main. The watch's registry move is now `v122-apple-watch-device-id`, behind main's v115 to v121. The watch alarm follows "Use the phone's alarm" like the strap alarm (`WatchSessionBridge`).
- After the merge: WhoopStore (1118) and StrandCore green, NoopCoreJNI builds, i18n gate and doc-comment lint
  pass. Two core tests only failed in the small hours and now pass at any hour (`f6bf7aa08` from main, `d2eaed2f9`
  from this branch). Not run since the merge: StrandAnalytics, `Tools/local-tests.sh`.
- Open before the push: 13.1.0 shipped AI-40 on 2026-12-14, and this branch's analysis changes (Effort's
  cadence rule, the watch's day ownership, a watch workout's recorded energy) still ride on AI-40. A store that
  already ran AI-40 does not rebuild for them. Only watch wearers are affected; a bump to AI-41 would rebuild every
  strap wearer's history too. Owner to decide.
- Next (plan of 2026-12-16, owner's yes): a Debug build on the owner's iPhone with the Lab switch "Score the
  watch alongside", a database pull and `Tools/device_agreement.py` to measure the watch against the strap on real
  paired days; then other trackers through Health and Health Connect, Apple's calories on watch-only days, the
  watch's live heart rate in the remaining readers, Effort between readings from movement (a heart-rate model with
  uncertainty, calibrated on the paired days) and a rough hourly stress, each marked as estimated and never fed
  into Charge or the illness warning.
`feature/strapless-devices` (worktree `.claude/worktrees/strapless`, target fork, not pushed): NOOP
without a strap, Apple Watch first. Decisions in [`decisions.md`](decisions.md) under 2026-12-09.

- Done and tested in the packages: the watch's readings as streams under `apple-watch` (`HealthStreamMapping`),
  nights with stage spans, Effort's cadence rule, the registry move (GRDB v115), the watch's day ownership, the
  parallel pass into `apple-watch-noop`, `AppleWatchAvailability`, `Tools/device_agreement.py`.
- Done, compiled for the iOS simulator under the local Xcode (not the pinned one), not yet run: the iOS reader
  (`StrandiOS/Health/HealthWatchStreams.swift`), the simulator seed (`--health-seed`), the Health probe line
  (Test Centre, Sources), the Lab switch "Score the watch alongside", no write-back while the watch is active,
  the Apple Watch settings row greyed out with its reason (`AppleWatchAvailabilityReader`), "Apple Watch" as the
  label of the watch's own rows.
- Done since: setup asks "What do you wear?" (Apple Watch skips Bluetooth and the scan, gets an Apple Health
  step); after a device change, days the strap holds nothing for show the watch's own scores in every chart
  (`MetricResolver.deviceFallbackSources`, labelled "Apple Watch"). The watch alarm (stage 9): the phone sends
  the next wake time while the watch is the active device, the watch app schedules a smart-alarm session
  (`NOOPWatch/WatchSmartAlarm.swift`, background mode `alarm`). Compiled only; needs a real watch.
- Android (stage 8): the Health Connect import hands a watch's own readings to the core
  (`CoreHealthPlatform`, core op `healthPlatform.ingest`), stored under `health-connect-watch`. The core registers
  that watch and makes it active on a strapless install (same rule as the Apple Watch); the source coordinator
  opens no Bluetooth link for it. Without a strap the Settings hub hides the strap row and Strap Actions on both
  platforms.
- HRV from heartbeat series: where the watch stores beat-to-beat series, the night's HRV is RMSSD computed from
  them (`HealthStreamMapping.rmssd`, the strap's cleaning, at least 30 contiguous differences); SDNN only as the
  fallback, never mixed within a night.
- Simulator round 2026-12-10 (fresh install, `--health-seed`, signed build): setup with "Apple Watch" runs 13
  steps, Health connects, the watch becomes the active device (Settings hub shows no strap row and no Strap
  Actions). Today shows Recovery 70 and Sleep 78 from the watch's nights; Recovery's breakdown uses the watch's
  HRV, resting HR and breathing with 14 days of history; Sleep shows the watch's night with heart rate and
  stages. The eight differences of that round were fixed in one pass on 2026-12-10: setup texts name
  strap or watch (welcome, "What NOOP does", a fifth expectation "A watch works too", watch choice says the
  scores come close, not the same), the notifications step promises a watch notification instead of a
  strap buzz, Settings opens with "Set up your device", the watch-app row reads "NOOP on Apple Watch",
  row lists and the sleep pages name "Apple Watch" (core `ScoreProvenance.healthPlatformName`, Kotlin
  names Health Connect), and the seed gets a midday walk. Effort 0 was the seed, not the scoring: its
  daytime pulse never left 60 to 95, below half the heart-rate reserve where Edwards zones start, so a
  strap with the same pulse scores 0 as well; workout days scored 21 to 55. The Explorer's readings table
  names a computed day by its stored input provenance (`WhoopStore.scoreInputSources`, one read per series),
  since the analysis pass writes the watch's scores under `my-whoop-noop` too; a strap day keeps
  "On-device". Checked in the simulator on 2026-12-10: all eight on screen, rest days now 8 to 14 Effort.
  Android's readings table does not read provenance yet.
- Oura in setup (2026-12-10): the device step offers "Oura ring (Beta)"; its step explains the takeover and opens
  the existing Oura flow in the Devices wizard. Checked in the simulator (German): choice, ring step, takeover
  sheet. Gadgetbridge's Ring 4 draft was read through a separate fact-only description and compared with
  NOOP's decoder (`docs/OURA_PROTOCOL.md` §10): no decoder changed, seven Ring 4 candidates listed.
- Oura sources round two (2026-12-10): open_ring, oura-ring4-ble and open_oura read by fact-only readers;
  findings in `docs/OURA_PROTOCOL.md` §11. The Ring 4 IBI layout NOOP uses is confirmed. open_oura is MIT
  now: its hardware-family table replaced the "`_NN` is the generation" rule (`ORE_06` is a Ring 4), Swift
  and Kotlin, tests green. Not built from it yet: Ring 5 extended history, `16 01 02` fast interval, 0x1F
  pushes, the official app's per-category subscribes. ringverse, relue and a search for new repos were not
  read (that reader was stopped).
- Oura algorithms beside NOOP's (2026-12-10): open_oura's ported R-R cleaner, nightly skin temperature
  and baseline run on 58 of the owner's nights, `docs/fork/research/oura-algorithms-comparison.md`. HRV
  agrees within about 1 ms, no change. Skin temperature: on 122 nights neither method is more reliable
  (about 0.2 between night halves and with the heart for both), Oura's swings twice as wide, NOOP keeps its
  mean. Charge, body signal and illness handle single nights fine; the cycle rise does not: on the owner's
  noise with a cycle added, today's first-single-night rule is more than two days early in 53 to 73 % of
  cycles and finds a rise in 68 of 69 cycles without one. "Three over six" is early in 4 to 7 %. Built on this
  branch (`40f6aea05`, owner's yes): `CycleShiftRule` in StrandAnalytics is the one rise resolver for iOS and
  Android, cycle length only from logged starts, rides on AI-40 (computed on read, no rebuild step). Package
  tests green (StrandAnalytics 3825, NoopCoreJNI 653); app targets not built under Xcode yet. Open: without a
  logged period the engine's phase word still comes from single-night edges. Harness outside the repo.
- Watch parity round one (2026-12-10, plan "Strapless, letzte Etappe", three agents, no builds): for a watch
  wearer the strap-only rows are hidden and strap copy names the watch (`33b201f1a`: alerts, alarm as a plain
  watch alarm, breathing, Test Centre, stress hour view and advanced card, settings search, steps source,
  sleep settings for a strap, coach, goals, diet and scale copy, the Apple Watch page, the Today strap tile).
  Live heart rate from the watch on demand (`7c498184b`): one resolver in the core
  (`LiveHeartRateResolver`), `LiveHeartRateHub` on the phone, the watch streams about once a second while
  Live, a cardio workout or a Live Session asks, else the latest Health reading with its age; DEBUG
  `--demo-watch-hr strap|session|recent`. Watch workout energy is the recorded figure (`d295d5fc1`, AI-40,
  existing energyHistory step). Core for Android: Health Connect skin temperature (baseline plus deltas,
  `f77e70ff7`; the read waits for connect-client 1.1.0, pinned alpha07 lacks the record) and
  `ScoreProvenance.readingsSources` for the readings table. Package tests green (StrandAnalytics 3829,
  StrandCore 1057), NoopCoreJNI builds, Tools tests green except the i18n gate (new strings untranslated).
- iOS checkpoint (2026-12-10): simulator build compiled under the local Xcode, photos of the Live page in the
  watch-session and latest-Health states, Stress with the hour-view note, Settings without strap rows. The
  photo round found a crash: `HKSource.default()` ends an app built without the HealthKit entitlement on the
  first latest-Health query; the query now checks `HealthKitBridge.hasHealthKitEntitlement` (`8d06efbff`).
  The Settings section reads "Devices" for a watch wearer.
- Round two (2026-12-10): Android follows iOS for a Health Connect watch (`94f92201e`): onboarding device
  step (strap, watch, Oura), gating and copy through one predicate (`watchActive()`), the readings table with
  each day's source; goal reasons name the watch on both platforms. Translations of the new Apple strings in
  nine languages (`f62fbf6d8`). Emulator round (Android 15, watch made active in the registry by hand, since
  the watch only registers once Health Connect delivers data): device step, watch step and Settings checked;
  fixed the launch Bluetooth prompt, the Battery & Recording row and the watch step's default categories
  (`c083eca7d`). Seen, not fixed: the strain-target help and the reports channel still say "after your strap
  syncs" on both platforms; the rhythm picture (beat to beat) is offered to a watch wearer; Today's first
  composition on the emulator took long enough for one ANR (main thread composing, recovered).
- Review of the whole branch (2026-12-10), all fixed: a gap in a watch workout's heart rate was priced a
  second time (`4e193eef8`); the watch saved the session the phone asked for, a duplicate in Health
  (`4a393e453`, now always discarded); the phone never asked the watch again once its session ended
  (`73ce61091`, asks after 30 s of silence); the watch chosen in setup only became the device after the first
  Health import (`be57b5f95`, `HealthPlatformIngest.chooseInSetup` on both platforms); the wrist's recap was
  wiped by a phone request, Android's watch step stored its scope on view, strap and ring shared an icon
  (`7e29a9729`); strap copy and the rhythm picture for a watch wearer (`70a1a154e`). Not reproduced: the
  emulator ANR on Today's first composition (pre-existing, needs a trace). The first full run of
  `Tools/local-tests.sh` passed the packages and macOS; the iOS leg stopped on "test runner hung before
  establishing connection" with no test failing.
- Not built: the Health Connect skin-temperature read (library bump). Readers still strap-only: classic `TodayView` badge, macOS menu bar, onboarding,
  workout logger (breathing, biofeedback, `HealthView` and watch-only energy done 2026-12-16).
- Open: an Android emulator round, live heart rate on a real watch, Oura with a real ring, the watch alarm on a real
  watch, the first comparison on the owner's data (needs a debug build on the iPhone and a database pull),
  `Tools/local-tests.sh`. Push and merge need the owner's yes.
- Before this branch lands (2026-12-10): `feature/training-studio` registers `v115-training-plan`, `v116` and `v117`;
  this branch's `v115-apple-watch-device-id` moves behind them when `origin/main` is merged in (reported to that
  session; it keeps its numbers). `origin/main` already carries this branch's cycle rule, Oura generation and
  research notes (`bb431e1c9`, taken ahead), so their commits come back as duplicates in that merge.
  Owner's plan for the push: merge main, mark the Apple Watch "Beta" in setup, a debug build on the iPhone for a
  day or two on real data, then the push.

## Checkpoint 2026-12-09 evening (PRs and iOS/Android parity)

- `origin/main` at `407d56d4c`, pushed from `merge/prs-2026-12-09` after `Tools/local-tests.sh` passed on the
  tree (`95ccefccf`). App-target Swift compiled under Xcode 27.2 only, not the pinned 26.6.
- In it: PRs #102 to #107 (@magnetarQ) and #95 (@vkashyap13) merged with their authors' commits and credited;
  issues #97, #98, #81, #100, #101, #108 answered in code (not commented on GitHub); journal and Test Centre
  stutter fixes; Training arrange (#96) on both platforms.
- Screen comparison (screen-review, Journal, Settings hub, Test Centre, Training, de ru pl zh): Android now
  follows iOS (owner rule: iOS is always the model). Fixed: Android demo journal lacked meals and strength (seed
  wrote one week of meals and left journal sources to the next pass), whole minutes and two-line details in the
  journal, Training order/arrange/muscles/sliders header, the extra "How NOOP calculates" hub row.
- Left as is: data-only differences between the long-running iOS simulator and a fresh Android demo (week
  totals, plan names, the yesterday rating card, the catalogue-news hint); the muscle map's front/back control
  differs in style (Android segmented, iOS flip button); platform-only Settings rows (Siri on iOS, battery and
  recording on Android); the Test Centre's diagnostics rows are grouped differently.
- Still not on main: `feature/sleep-trend-picker` (sleep fix, strap warning).

## Checkpoint 2026-12-09

- `origin/main` at `e71862871`. GitHub runs on that commit: Android CI, Source Hygiene, i18n Coverage and Tools
  Python CI passed; Core Linux passed on `d5722699b` (the last commit touched Android files only).
  `Tools/local-tests.sh` passed on the pushed tree. App-target Swift is compiled under the local Xcode only, not
  the pinned one; `app-build.yml` was not dispatched (owner rule 2026-12-01).
- The first push carried a `Main-CI: overridden` trailer with the owner's yes: main was red from the 2026-12-07
  platform-parity failure, which this push repaired.
- The repository is now `DX23876/noop_forge` on GitHub (the old name redirects). Query runs with
  `gh run list -R DX23876/noop_forge --commit <full sha>`.
- Branch cleanup: 33 finished local branches and the `coach-chat` worktree are gone (screens moved to the
  untracked `artifacts/`). Still on GitHub: 17 finished remote branches only the owner can delete.
- Disk: 6.8 GB free, under the 15 GB build floor. Free space before the next build.
- Sections below that say "not pushed" or "local" describe work that is on `main` now; their open points stand.

## Nightly store compaction (agent branch `worktree-agent-a3f9e5dfa5db8f986`, local, not pushed)

- Core: `StoreCompaction` (WhoopStore) runs a VACUUM when the free pages are at least 15 % of the file and
  200 MiB, with twice the live data plus 256 MiB free on the volume, `temp_store = FILE` for the run (MEMORY
  would hold the whole compacted store in RAM), refusing an unindexed rowid table with gaps (VACUUM renumbers
  those), and truncating the WAL afterwards. `StoreContentDigest` gives per-table counts and hashes.
- Triggers: iOS `StoreCompactionBackgroundScheduler` (BGProcessingTask, external power, `.storecompact`),
  Android `StoreCompactionWorker` (charging, idle, storage not low; ops `storage.compact`,
  `storage.compactStop`). Both uncompiled: no Xcode or Gradle build ran on this branch.
- Real data (2026-11-28 store copy): 5.35 GB, 5.58 GB after the migrations (566 s), 2.58 GB after the
  compaction (135 s); every table's rows and hash identical (rowids too), integrity and quick check ok; backup
  round trip in `BackupRoundTripBenchTests`.

## Packages for 13.1

| Package | What | State |
|---|---|---|
| 0 | Save unsaved work, free disk space | done 2026-12-06 |
| R | Working rules, model choice, platform parity gate, autonomy table, this file | done 2026-12-06 |
| 1 | Merge the open fixes (live heart-rate banner, Android 45 s re-ask, crash report and Health Connect brake, large heap, sibling-app backup import, Apple Health steps and disconnect, Imperial units check, whole-day heart card check) and review PR #92 | done 2026-12-06 (PR #92 merged with rome6's commit) |
| 2 | Core findings from the 2026-11-30 search (confirmed, plausible with real effect, all import crashes); #84 answered as a proposal instead | done 2026-12-06: a, b and c merged (40 fixes, migration v98); #14 sleep window reclip landed later with its Kotlin twin and oracle, plus the 4.0 NaN gravity and the 2^53 bridge integers |
| 3 | iOS redesign finish: Journal, You page strap runtime, heart duplicates, Apple Health page | done on iOS 2026-12-06 except the ten You page pictures (owner delivers); Trends, Goals, Today and Yesterday gaps are Android-side, see package 4 |
| T | App copy since 13.0.0 plus `COPY_GUIDE.md` | done 2026-12-06: guide, plural gate green, copy fixes, journal strings in nine languages |
| C1 | iOS simulator build on real data, photo round | done 2026-12-06 on the 11-28 store: You page tiles opened nothing, Trends lead line disagreed, Apple Health decimals and German zip wording, vitals headline hyphenation; all fixed (98482df5d), second look in C2 |
| 4 | Android to the same state: journal head, Health Connect disconnect, You page ring and runtime, Trends summary through the core (JNI), Goals series tiles, week columns and period detail, Yesterday sheet, Today caption and glass; route extra and `Tools/parity_shots.sh`, one comparison round | open |
| C2 | Second photo round on both platforms | open |
| B | Backups prove themselves: fingerprint in the manifest, whole-file read-back with one retry, restore refuses a damaged file early (core, both platforms). The one Backup page with the checked list, Check thoroughly, the weekly re-check and the bell after two failures ships in 13.1 too (owner, 2026-12-08) | core done 2026-12-08; page built on both platforms 2026-12-08: StrandCore 846 tests and Android `compileFullDebugKotlin` pass, Tools tests and the i18n gate pass; the iOS app is NOT compiled yet (13.9 GB free, under the 15 GB floor) and no photo round yet |
| 5 | GitHub answers (drafts, posted on the owner's yes), suggestions, Inbox app idea | open |
| D | Documentation layout | open |
| C3 | `Tools/local-tests.sh`, gates, release notes, push, CI | open |
| O | Onboarding, help centre and the coach's app guide, kept current by a test, a commit gate and an agent skill ([`ONBOARDING_PLAN.md`](ONBOARDING_PLAN.md)) | plan written and all 16 decisions taken 2026-12-08 (`decisions.md`); nothing built; next O1; OpenAI question (D11) for the owner to send; not part of 13.1 unless the owner says so |

## Since the last checkpoint (2026-12-07)

- Today's tiles share one kit on both platforms (`ForgeTileKit`); Momentum is a stack of cards with a check
  mark, swiped away to hide, no fold-out. Photographed on iOS only; the Android photo round is still open.
- The Apple Watch app (`claude/great-hypatia-84o579`) is merged with its build fixes (`e6bcb02eb`).
- The Updates inbox lists only detected activities that still wait for an answer, each with an X for "not
  training" (core rule `ActivitySuggestions.inbox`, both platforms).
- On the owner's iPhone: Debug 13.1.0 (335) from `e6bcb02eb`, WITHOUT the watch app. Xcode has no signed-in
  account, so no profile exists for the watch targets; the owner signs in under Xcode › Settings › Accounts,
  then the device build includes the watch. The two profiles that exist expire 2026-12-13.
- Not merged on purpose: `feature/training-load-instruments` (colours rejected). Worktrees `core-fix-a`, `-b`,
  `-c` belong to package 2's sessions; check before removing them.
- Open owner question: should Momentum messages land in the inbox when the Momentum tile is not on Today?
- Coach chat modernisation (`docs/fork/COACH_CHAT_PLAN.md`, look A1 to A8, functions B1 to B14, six
  settings pages) is committed locally on `feature/coach-chat` (worktree `.claude/worktrees/coach-chat`), not
  pushed. Checked: iOS simulator photo round with a local stand-in provider, macOS and Android compile,
  `CoachChatFeaturesTests`, Tools tests, i18n gate. Not checked: the Android photo round (no APK, the disk had
  under 15 GB free), voice messages and photos against a real provider, `Tools/local-tests.sh`.

## Optimisation day 2026-12-08 (merged into `feature/ui-night-polish`, not pushed)

Owner's call: spend the day on everyday value, agents on separate branches, test-driven from the afternoon on.
- Speed (`feature/opt-speed`): zone coaching republishes only on change; the stress check-in write rule
  (`ThrottledPersistence`, StrandCore) on iOS and a Kotlin mirror on Android; the app locale built once.
- Store (`feature/opt-dbsize`, owner yes for 13.1): `ppgHrSample`, `v18AuxSample`, `sleepStateSample`,
  `stepSample` WITHOUT ROWID (migrations v100 to v103, only when the disk has room, `rawStreamCounter`
  trigger replaces `MAX(rowid)`). About 0.9 GB on the owner's store, but the file shrinks only after a VACUUM.
- Store part two (`feature/opt-dbsize2`, not merged): the eight push-paged raw streams WITHOUT ROWID too
  (v104 to v111, same room rule), the self-hosted push pages by a key sweep over the new `rawStreamBucket`
  insert log (`RawPushCursor`, WhoopStore) with saved rowid cursors carried over; Android push mirrors it,
  not compiled yet. About 1.2 GB more on the owner's store after a VACUUM (estimate from a 7-day copy).
- Coach (`feature/opt-coach`): `get_data_overview` answers "what do you know about me"; session ratings, muscle
  feel and joint-pain reports are readable. Gap list in `COACH.md`.
- Workout (`feature/opt-workout`): the live workout snapshot is a header plus append-only log
  (`ActiveWorkoutJournal`) instead of a growing UserDefaults blob. Android follow-up in progress.
- Stress (`feature/opt-stress`, rides on AI-40): hourly stress as additional heart rate, daily score divided by
  its correlated spread, one lens for screen, widget and coach. Not validated (no reference).
- Code-health report `docs/fork/code-health/2026-12-08.md`; item 1 fixed (first in `Tools/local_tests_scope.py`, since 2026-12-09 covered by `Tools/local_tests_select.py`).
- Afternoon, test-driven: backups copy the store with `VACUUM INTO` (about 21 % smaller); Android's live
  workout on the core journal and its daily stress through `stress.daily` (iPhone `StressModel` reads the same
  `StressMath.daily`); watch entries acked only after they are stored (`WatchWriteIntake`); AgeLess reads its
  newest week where only that is shown (`ageless.latest` on Android too); one core sequence logs a food cart
  (`FoodCartLog`, owner decisions in `decisions.md`); Forge Today reads each kind once per load; Android Trends
  reads `TrendWindow` through `trends.window.*`; `Tools/core_op_names.py` guards every op Kotlin calls; the
  illness signal ignores an absolute skin temperature.
- Checked 2026-12-08 15:00 on the merged tree: NOOPiOS Debug build for the simulator succeeded (local Xcode, not
  the pinned one); Android `compileFullDebugKotlin testFullDebugUnitTest` BUILD SUCCESSFUL; Tools tests and the
  op-name guard green. Not checked: StrandTests, the macOS build, anything on a device, the full real store.
- Not merged on purpose: `feature/opt-dbsize2` (the other eight raw tables WITHOUT ROWID plus a new push cursor;
  about 2.5 GB instead of 3.7 GB after a VACUUM). Its Kotlin push code is uncompiled and duplicates core logic;
  proposed for the next version, owner to decide.
- Open owner questions: Android heart tiles "Steady" like iOS; the 10 s crash-loss window of a live workout.
- Evening: seven Opus reviews (`code-review` skill, read-only) over every branch, then test-driven repairs:
  the coach's "what do you know about me" matches whole words and opens the inventory only then (non-tool
  context too); mood, hydration, caffeine and alcohol series follow the Logs grant, food series the Food
  grant (`CoachLocalSourceAccess`); Android joint-pain reports reach the core; Android's coach keeps the
  configured host settings (stress lens, sex, energy, hydration) across fresh-data turns; watch drinks are
  added in one statement (`WhoopStore.addToMetricSeries`) and once per write id, caffeine once per id;
  Android's personal stress lens is kept across processes (`StressLensCache.PrefsDisk`); an open that migrated
  truncates its WAL; `local-tests.sh` runs NoopCoreJNI's tests for core-linked files; the op-name guard checks
  the workout journal's names. A final review over the repairs and the seams between branches found nothing
  blocking. Reports in the session scratchpad only.
- Measured on a copy of the owner's 5.3 GB store (M1 Pro): the first open after the update migrates for 70.7 s
  and the file grows to 5.85 GB (freed pages stay as free list); a VACUUM would take it to 3.66 GB (169 s).
  The open is async (`await WhoopStore(path:)`), so no launch watchdog; a phone may take longer. Nothing in
  the app runs a VACUUM: whether to offer one is an owner question.
- `feature/opt-dbsize2` review: not shippable as is (a restore can make the push skip old rows; rows behind a
  running sweep can wait long; the Kotlin cursor is an uncompiled copy of the core). Stays for the next version.
- Further open owner questions: cycle series visible to the coach's long-history tools whatever the
  cycle-sharing choice (fix proposed); a VACUUM to shrink the store after the update; Android quick-add water
  still reads then writes (core `addToMetricSeries` exists, op missing).

## Strength planner (merged into `feature/ui-night-polish` 2026-12-08, not pushed)

- "Build a plan" is a guided card flow (goal, week, place, body, health, eating) that grows a live week
  board: levers rebuild the plan, a swap pins an exercise, sore spots get gentler exercises, wanted regions get
  more work. Logic in `StrandTraining` (`PlanIntake`, `PlanDraft`, `PlanRequest.focus/spare`), Android through
  `plans.intake`, `plans.build`, `plans.swapOptions`, `plans.weekShape`, `plans.boardTexts`.
- 2026-12-08: photographed on iOS (demo seed) and Android (emulator, empty store, German) side by side; the
  difference list (week strip, equal tiles, compact yes/no, weekday heads, muscle pictures, lever icons,
  plural line, figure turns to the back) fixed in one pass. Screens in the untracked `artifacts/planner-shots/`.
- 2026-12-08: `Tools/local-tests.sh` was red on six StrandTests that main had left behind (score rename,
  SpO2 caption, inbox only waiting spans, Momentum symbol). 1e7962c52 catches them up and fixes two real
  readouts: the readiness word said "Sleep" (own key `readiness.rest` now, Android string too) and training
  advice shared the running symbol with training suggestions.
- 2026-12-08: design round on both platforms. Every card, goal, place and eating goal has its own colour; a
  glowing symbol beside "Step n of m", large rounded titles, tiles with a check, sliding tracks for days, minutes and
  the figure's side, a round back button and a coloured Next capsule. The board opens with a plan card (goal,
  what it leans towards or spares, the week's muscles front and back, the training days); day columns and reason
  pills are coloured. Photographed on iOS (demo seed) and Android (emulator, German), `artifacts/planner-shots/*-v2-*`.
- 2026-12-08: the gap list was settled in three rounds (decisions and build plan in the git-ignored
  `backlog/plans/kraftplaner-*-2026-12-08.md`); the planner ships in 13.1 and merges into `feature/ui-night-polish`.
  Core round done, 0b4f31595 to 88d40baa2: one exercise under two ids is one, the safety layer and `BodyCare` in the
  builder, programmes on the board, A/B turns (`TrainingRotation`), "Adjust" saves over a plan (`PlanBoardMemory`,
  `replaceTrainingPlan`), "Lighter week?" (`LighterWeekOffer`), test week (`TestWeekCheck`), strength days around
  the run plan (`PlanRequest.endurance`, moved weekdays), skip reasons for every plan (`PlannedWeek.skipMark`), last
  time on the board, week start order, and the coach tool `propose_strength_plan` (`PlanCoachBrief`). Every core
  door for Android is in `CorePlans`. Package tests and Tools tests green.
- 2026-12-08: iOS and Android rounds done (00f682cd2): plan page cards (Adjust, lighter week, test week, still
  hurts), the checks in the Updates inbox, the skip menu with reasons, the coach entry on the first card (iOS).
  Photo round on both platforms (iOS demo seed, Android emulator), one difference list fixed in 57276f9d6 and
  b617bc6e8: sessions without a day stand on the board, a nameless plan shows its goal, rest days say "Rest day",
  the volume band is green again, "Time a session" was mistranslated in nine languages as an instruction, the
  Android save capsules and swap symbol follow the iPhone. Screens in `artifacts/planner-shots/v3-*`.
- Merged into `feature/ui-night-polish` (32be4b866); `Tools/local-tests.sh` the first run failed only on the coach tool census pin (39 → 40 for `propose_strength_plan`), fixed in a9862bc60 and merged as 091d6cdf5; the run on the final tree follows this entry.
- Android follow-up debt: the coach entry and the coach's critique cards (the Android coach has no tool use).
- Android gap from before the planner (package 4): the Training tab's "Your plans" section with "New plan" and the
  plan chooser (iOS ea1a67665); Android reaches the planner through Tools › Plans.
- Not checked: the planner on real data (pulled store) and the eating goal write with a stored weight.
- Checked: every other `String(localized: "Rest")` names the sleep score, where "Sleep" is meant.
- Analysis migration required: no.

## Messages page (2026-12-08, `feature/message-inbox`, not pushed)

- Plan: `backlog/plans/NACHRICHTENSEITE_PLAN.md` (owner chose A, then B, then C; at most 3 notifications a day,
  urgent ones once a day per kind outside the three, information never as a notification).
- Step A is built on `feature/message-inbox` (worktree `.claude/worktrees/coach-chat`), local commit only:
  one message list in the core (`AppMessages.swift`, ops `messages.*`), the strap battery alerts on both
  platforms through it and the shared day budget (`appMessage`, `urgentMessage`), words without the brand and
  with the figure, "fully charged" on the page only, a Messages section on the bell page of both apps.
  B1 is built too (`MissingNightRule`, `MissingNightRead`, op `messages.nightCheck`): two hours past the usual
  wake time with no night, one urgent "last night is missing" a day; two or more nights in a row, one "strap not
  worn?" for the whole gap; both withdrawn once a night arrives. Asked from the stale-battery wakes, the return
  to the app (iOS) and the Today refresh (Android); never in a demo. Not yet checked against a real strap log
  (plan assumption 3). B2 is built too (`BodySignalRule`, read by `AppModel.applyBodySignals` and by the
  `health.illness` op for Android): a resting heart rate above the usual on 3 of the last 4 nights or a skin
  temperature above it on the last 2, one at a time with a shared 7-day pause, silent while the illness heads-up
  is raised, in the second half of a known cycle and without a trusted baseline; only while the illness watch is
  on. The illness heads-up itself now goes through the list as an urgent message (own channel and "not a
  diagnosis" note kept). B3 is built too (`SleepDebtRule`, `SleepDebtRead`, op `messages.sleepDebtCheck`):
  the Sleep tab's own debt estimate grown on 3 nights in a row, by 30 min or more, to 1:30 h or more, the newest
  night today or yesterday; one message per run, leading to the Sleep tab, withdrawn when the run ends; a
  notification at most once a week, held for 20:00. Asked with the missing-night check. B4 is built too, page
  notes only and never a notification: a long-term waypoint passed (`GoalEventPlan.pageMarks`, its own ledger
  `messages.goalMarks`, so it lands whether or not goal notifications are on; Android op `messages.goalMarks`),
  a run of recorded days reaching 7, 14, 30, 60 or 100 (`DayStreakRule`, `DayStreakRead`, op
  `messages.streakCheck`, counted as the goals page counts its streak) and a new best recorded split after a
  workout (iPhone only: Android has no personal-best computation yet). The inactivity and smart alarm notes, goal events and goal waypoints all land on the page now
  (Android too), grouped as new, this week and older, each marked App or Coach, with a notification switch per topic.
  B5 is built: the weekly review on the first day of the week (`WeekRecapRule`, `WeekRecapRead`, op
  `messages.weekRecap`), sleep, Charge and steps against the week before, on the page and as a 09:00 notification only
  when the wearer switches it on. C is built (`Strand/AI/CoachMessages.swift`, shared with Android, ops
  `coach.messages.compose`, `.open`, `.answer`): at most one coach message a day and five a week, worded by the cheap
  model from an evidence pack and dropped when a figure does not check out (`ForgeNoteFigures`). A question about an
  injury mentioned five to ten days ago (once per fact), a journal pattern newly clear over 90 days ("went together"),
  a smaller plan after a setback (the only coach message that may notify, with Adjust plan and Not now). Tapping one
  opens a new chat that starts with it and what it rests on; a thumbs down says "comes too often" (longer gap, twice
  mutes the kind) or "not right" (sets the fact aside in memory, the pattern never returns). Not checked on real data
  or a device; no model call was made in a test. The coach chat restyle sits on `feature/coach-chat` (iOS only,
  Android follow-up).

## Photo round fix pass (2026-12-08 evening, `feature/message-inbox`, local commit only)

- Findings list of the photo round on both platforms (iOS simulator with a local stand-in coach provider, Android
  emulator) collected first, then fixed in one pass. Fixed: the bell list did not scroll (press feedback removed
  from its rows), coach settings subpages did not follow a provider switch and were system blue, a custom model
  was lost on switching providers, the planner's "Tell the coach about you" showed for providers without tools and
  appended to an old chat, the followed strength plan was missing from the tool-less coach context, a wake-time
  caution for a night ten days old, stale stress values shown as "this morning" (now dated), "1 Getränke" (core
  `Entry.unitNameOne`, both platforms), English weekday letters on the water page, an empty workout reached the
  rating sheet before its refusal, "ueber" spellings in the what-do-you-know question, two gears in the Training
  header (Training and Food get a sliders button), Android inbox header and times in English, Android tile
  hyphenation, 82 formal ("Sie") German strings in du form, dashes and "Tarif" in German copy, the demo journal's
  late-caffeine link (the seed test failed since the multiple-comparison fix).
- Debug only: `--coach-openai-base http://127.0.0.1:<port>/v1` sends the OpenAI provider to a loopback stand-in,
  so the coach's tool path can be tested in the simulator.
- Left open: the first food add waits for the coach's nutrient fill (a redesign, it also writes to Apple Health),
  Android journal list changing after the first answer (A8, recheck on the emulator), planner time vs board
  minutes, plan week dashed days, Health week rings without data, Android planner and Training layout parity.

## Recheck and coach run (2026-12-08 late, `feature/message-inbox`, local commits 3bdf828ab, 3b2389780 and one more)

- Rechecked on the iOS simulator after one build, then a second build for what the recheck found:
  bell scroll, coach subpages, provider model memory, planner coach gating and new chat, empty
  workout, headers, weekday letters, drink unit, stress dates and the stale-reading sentence all
  confirmed fixed.
- Coach driven through a local stand-in (DEBUG `--coach-openai-base` on loopback, test key only):
  `propose_strength_plan` fills the planner cards (goal, days, minutes, place, knee); food log and
  strength history values match the screens and the store. Fixed from this run: e1RM first/latest per
  session, empty trailing days in the context, "no planned days" beside a weekday programme, chat
  evidence labels and two German dashes.
- Android on the emulator: inbox header and relative times German, Du tile hyphenation, "1 Getränk",
  journal list stays put (A8 gone). Fixed after the APK, compiled only: water page subtitle,
  "Last 7 days", "Today", the sip line ("Schluck"), "Tagebuch" instead of "Journal".
- Open for the next round: Android Du small tiles without subtitles and without the sleep need and
  bedtime cards; Android provider and key live on the chat's setup card, not on "Anbieter und
  Modell"; Android stress sentence for an older reading (follow-up); "Kopf und Stress" shows a stale
  stress value without a date; 355 German catalogue values with dashes; F25, F29, F37, F38, F42, F43,
  F46, A2, A4 to A11 from the photo round list. Android coach not run through the stand-in.
- Nothing pushed.

## Android open points (2026-12-09, `feature/message-inbox`, local)

- You page: the small tiles carry iOS's subtitles; sleep need and bedtime sit under the head with their source
  (`WindDownStore.hasLearnedSleepNeed`, `SmartAlarmStore.hasSetWakeTime`); the bedtime opens Alarms.
- Coach: the Connection page opens the provider setup card on a tap, so provider and key can be changed there as on
  iOS's "Provider and model".
- Training: "Your plans" as on iOS: today's strength routine, the followed strength plan, walking and running, "New
  plan" with "Which plan?" (strength, walking, running), "Week" to the schedule, and "Plan today with the coach"
  under the plans while nothing is left today. The builder opened from there closes on back.
- Stress: the ten explanation sentences were English in every language; they now come from resources with the iOS
  translations, and an older reading says it is the last one, not today's.
- Food: "Protein", "Kürzlich" and "Eigene" as on iOS. "Aus: keine Option ..." without the dash.
- Coach on Android, run through the local stand-in (Custom provider at 10.0.2.2): without consent only the general
  note goes out; with consent profile, "no wearable data" and the training plan. The Custom provider sends no tools on
  either platform, by design. Fixed: the provider row scrolls ("Custom" was cut off), its overlines are translated, an
  untitled programme without weekdays no longer reads "the programme's weekdays above", and typing lifts the chat
  sheet to full height.
- Still open on Android: at half height the chat's composer sits below the screen (a first fix padded it to the
  visible edge and made the app stop responding, so it was taken out); the Alarms page is the classic screen with
  English sentences; "Voice input" label, the coach intro's dashes and the stale "data access is off" banner right
  after switching it on; the strength plan card is a plain row where iOS has today's routine, start and muscles.
- Found to be data or settings, not code: the planner's step count (the cards depend on known equipment, health
  answers and an eating plan), the golden buttons on iOS (the simulator's colour profile), the missing sleep-debt
  message on the emulator (its own database) and "3 unread" (messages plus updates).

## Stress v2 (proposal, not part of 13.1)

- [`STRESS_PLAN.md`](STRESS_PLAN.md) (German): findings on today's stress (day-relative default reads 57 % of
  waking hours high, motion gate misses slow walking, eleven double readouts, Android dashboards show Effort as
  Stress), the evidence, a 5-minute core scorer with recovery states, the page design and packages P0 to P4.
  Mockup: [`design/mockup-stress.html`](design/mockup-stress.html).
- [`Tools/StressBench`](../../Tools/StressBench/README.md) measures today's scorer and the candidate on two PhysioNet
  datasets (data git-ignored, `fetch.sh`). Nothing in the app or the core changed.
- Branch `claude/practical-allen-32lq19`. Waits on the owner's decisions D1 to D7 (plan §8); P0 needs none of
  them and no recipe bump.

## Translations and test coverage (on `main` since 2026-12-09)

- [`I18N_CI_PLAN.md`](I18N_CI_PLAN.md) (German), §0 has the implementation state. Branch
  `claude/practical-allen-32lq19`, commits `6d85e1b` to `b6f4831`. Owner decisions E1 to E7
  taken as recommended, except E2 (score names stay English by default) and E3 (the Android screens job starts
  dispatch-only).
- Now in place: a test inventory gate (`Tools/test_inventory.py`, [`TEST_MATRIX.md`](TEST_MATRIX.md)); `NoopCoreJNI`
  in the package matrix; `local-tests.sh` runs dependents and the iOS tests; `pre-push` refuses a push to `main`
  while CI is missing, running or red, and a skip needs a `Local-tests: skipped (<reason>)` or
  `Main-CI: overridden (<reason>)` trailer; the core packages run on Linux (`core-linux.yml`, 8151 tests, 0
  failures); the i18n gate checks every key in every offered language, the core included; the backlog is 0;
  Android lint checks translations in CI; debug Android builds offer the pseudo-locale `en-XA`; 140 pages have
  route IDs for the scrolling capture, the screen text scan and `/screen-review`.
- Fixed on the way: on Android the goal settings (limits, rest days, motivation, step goal) were written to the
  core's UserDefaults while the goal code reads the goal image, so they did nothing. Introduced 2026-12-06
  (`29f0d5c`), never released; fixed in `b6f4831`. The goal keys now live in the image only; earlier values move there once.
  Still open (older): Android Momentum takes the step goal from the daily step goal action only, while Apple's also
  reads the Settings step goal.
- Not verified here: every Apple build and test, `NOOPiOSUITests` (never compiled), an APK with the Swift core,
  emulator and devices, the new workflows on GitHub. Before `main`: one `Tools/local-tests.sh` run on the Mac (the
  stamp format changed, an old stamp no longer counts).
- Owner to-dos: review the German translations; the Watch and complications name the scores
  "Ladung/Anstrengung/Ruhe" against E2; the score-name switch works in German only.

## Checked and not checked

- Not checkable here: anything on a real strap (live heart rate, reconnects, alarms) and on Android
  devices. The owner has no Android device; testers confirm.
- `Tools/test_singular_blind_strings.py` and `i18n_audit --ci origin/main` green (2ead81d36).
- Parity debt (`check_platform_parity.py --debt --since origin/main`): Health Connect disconnect, You page ring
  and runtime, journal head. Closed in package 4.
- App-target Swift is compiled locally only (newer Xcode than the workflows pin), see `AGENT_RULES.md`.

## Open decisions for the owner

- Imported rows already read wrong (decimal comma, kJ energy, day-first dates) stay wrong until the file is
  imported again; there is no repair.
- A rep or rest range in a program sheet is stored as its lower bound; the upper bound or the middle is a
  one-line change.
- The volume summary counts a per-implement dumbbell weight once. Kept: a set stores the weight per implement
  but not how many implements were used, so doubling would be wrong for every one-arm movement.
- Re-importing a lift program clears secondary muscles set by hand, as it already overwrites the primary.
- After an Android restore every history ack is held until the app restarts, as on iOS.
- Diet plans already moved to the v10 energy model are not repaired by the burn model fix; a typed average heart
  rate that an earlier rescore overwrote is lost.
- The strength and cardio week summaries, muscle stimulus and the training history always start the week on
  Monday, while the plan, the weekly tonnes and the activity grid follow the week-start setting. Following the
  setting everywhere touches about fifteen places, the week navigation included.

## 2026-12-12: Android follow-ups on feature/gedaechtnis-coach (unpushed)

Closed on Android: b51fb4e04f (goal period page), 8c7d0b5b0f, 00f682cd29, 32be4b8662 (planner coach),
dcf71654ae (Studio review switch), 3bdf828abd (header sliders, stress date, new chat per page question),
39cab00403 (best split note) and f1199459a6, the readouts round: sleep debt page, steady bedtime, wear
calendar, data basis lines (51135c7e3, 2d30e464e), Compare runs, shared days, day shift and verdict words
(76ef637b3, core op `compare.read`), the Your data page (d96d54a19, `coach.yourData` over DataExits) and one
strap battery status for the battery page, the strap pill and the hub row (9d06e08bf, `battery.status`).
VitalReadout and SleepNeedGap were already on Android. `check_platform_parity.py --debt` reports no open
follow-ups. Passed on this tree: Tools Python tests (757), i18n gate, doc lint, `swift test` for the new core
tests, `compileFullDebugKotlin`. Full `Tools/local-tests.sh` stopped at the owner's wish and not run on
this tree; it must pass before the push.

PR #121 (rome6) merged and reworded: the switch reads "No by default" with a line saying what it does, and an
empty day counts as no only on a day the wearer answered something in the journal (0c7586747, rides on AI-40).
PR #120 reviewed, waiting for the owner's yes.

Photo round 2026-12-13 (iPhone simulator beside the Android demo emulator), fixed in 094d99da9: Compare and
Stress in the phone's language, the sleep debt chart's curve, marks and dates, the calendar's weekday labels
and title, the Your data routes, and a `battery` start route. Rephotographed and matching: Compare, Stress,
the strap battery page, the sleep debt page. Larger gaps left for their own rounds: the Android Trends page
(iPhone: Charge/Effort/Rest chips, weekly averages, "More values" list, metric explorer; Android: daily points,
English weekly digest sentences, PDF card), the Settings hub (intro, search, row subtitles), the Sleep tab's weekly sleep goal card and
"Edit sleep stages" link, and English text on the Android Alarms page. The stress page is rebuilt in the new design (75a89816c) and
matches the iPhone except the page picture beside the title, which iOS shows on about 30 pages
(`.pagePicture`, `CoachPicture`) and Android on none.

Gap round 2026-12-13 (all at once, one APK, one iPhone build): Trends rebuilt as on the iPhone (1ae5daf7d: score
chips, weekly averages from 90 days through the core op `trends.window.weekly`, heart tiles, "More values" with
before and now from `CoreTrendsChange`, week by day, metric explorer and the PDF report behind "More"; 2fb06121a:
range pills and the change card's wash and meaning), the Settings hub (bfaeb98db, group titles as written in
2fb06121a), deleted sleeps behind "Edit sleep periods" (f54211b62), the Alarms page translated (5cb553702) and
headed by the next strap wake with its countdown (2fb06121a), Compare's overlay and scatter (00b81bb19) and its
metrics card, page pictures beside the titles of eleven hosted pages (a4f1ff892), What works as coach cards in the
wearer's language. Checked: core `swift test` for the touched suites, `compileFullDebugKotlin`, the i18n gate, the
doc lint, the Tools Python tests (757, after d360699e2), the NOOPiOS simulator build (Xcode 27.2, not the pinned
26.6), the demo APK. Left as is: the stress chart's colour gradient, the iPhone's avatar on the profile row.

Screen comparison round 2026-12-13 (two read passes over the code, then an emulator photo per changed page): the
walking and running plan on Android has its settings (days, race, end; the core's `ladder.make` keeps start and
stage while the kind stays) and shows its days once the guidance read wrote them; setup buttons and texts as on
the iPhone; training settings in the iPhone's order; past workout with a duration stepper; History grouped by week
with totals; "Done before" in the exercise library (core op `training.doneBefore`, one row per lift, on the iPhone
too); Analysis as four tiles with "Fitness & progress" as its own page; "Bring in history" and a segmented step
source in Devices and data sources. Checked: core `swift build` and the touched tests, `compileDemoDebugKotlin`,
the demo APK on the emulator, the i18n gate, the Tools tests (757), the doc lint. Known gap: Android's "Fitness &
progress" has neither the iPhone's progress section for chosen lifts and sports nor its VO2max card.

Owner's findings after that round, fixed on Android: worked muscles were still drawn graphite (rows, routine
figures, muscle map, exercise page) where the iPhone draws them in the Training orange since 2026-12-05; a metric
tile without a value or a line was shorter than its neighbour. Checked with emulator photos.

13.1.0 release preparation is complete on this branch (notes, What's new in both apps, version and build 335).
Open before publishing: the full local run on this tree, then the owner's yes for the push and the release.
