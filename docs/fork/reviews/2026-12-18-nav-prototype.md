# Code review of feature/nav-prototype (2026-12-18)

Range 5d1edc787..fcaae8512, 206 commits, about 38,000 lines of code without catalogs. Six read-only reviewers by area
(intervals.icu, conversation and notifications, core computation, Apple apps, Android, data safety); the lead checked the
items marked [checked] in the code. Nothing was built or run for this review. Nothing fixed yet.

## High
1. [checked] iOS undo-bar delete lost on leave: ForgeFoodModel.deleteWithUndo and JournalBookModel.removeIntakeWithUndo
   capture the model weakly in `commit`; ForgeUndoBarHost.onDisappear commits in a later Task, the model is gone, commit
   returns false, the entry stays. Found by two reviewers. Fix: capture repo and ids, not the model (as ForgeFastingModel).
2. [checked] RestoreSafetyNet.restoreLanded promotes a copy left by an earlier failed restore when a later restore runs
   without a copy; "Undo restore" then puts back data from before the first attempt. Fix: clear the record when a restore
   fails, and before every copy-less restore.

## Medium
3. [checked] Android CoreConversation `ask` ignores fireDay/fireAt: a message held overnight is judged against tonight's
   budget and dropped. iOS asks with the fire time.
4. [checked] Android ConversationGate.morningVoicesOn does not drop voices the dial silences (iOS filters with mayPlan):
   a dial-silenced morning letter still makes the other morning voices yield; Android sends no morning notification.
5. [checked] AICoach+ForgeNotes announceLatestNote asks .coachNote without moment .afterWorkout: the note and the rating
   question both go out after a workout.
6. [checked] Coach "Not helpful" clause is empty after a relaunch until send()/rate(); seeded notes ignore it.
7. Seven training voices share one fatigue topic; three swiped rating prompts rest Android plan reminders for a week.
8. iOS VoiceGate.mayPlan uses empty entries, so "Rarer" never applies to reminders planned ahead on iOS.
9. [checked] Android conversation ops answer noStore in a cold background process; ConversationGate defaults to speak=true,
   so the dial, a pause and switches are ignored (wind-down, studio reminders, rating swipe-away).
10. Android onboarding restore restarts at once; ProfileStore/PuffinExperiment apply() writes can be lost.
11. [checked] Widgets label today's Charge and Rest "Yesterday" from 00:00 to 04:00 (ScoreFreshness.kind uses the
    calendar day of now). iOS and Android.
12. [checked] Sleep tab tonight card shifts the 4 h twice (tonightAnchor + bedtime) between 04:00 and 08:00: wrong weekday.
13. [checked] Fasting Live Activity: follow() adopts an ended activity; a 16 h fast loses its Live Activity after ~8 h.
14. Restored tab stack shows Effort/Rest figures carried in the route from the night before; a restored .foodAdd reopens.
15. Coach receipt Undo re-inserts the replaced journal answer even after the wearer changed it.
16. Readable export misses Forge workouts and sets, lift and Hevy tables, fasting windows, recipes and meals, session
    ratings, though the page promises every kind of record.
17. Gym next weight: Android hands the core the kg step when the unit preference is unset on an imperial phone;
    plate pairs and per-kind steps are not passed from Android.
18. [checked] intervals.icu upload ledger keyed with the sport: relabelling an uploaded workout uploads it again.
19. intervals.icu uploads not single-flight on Apple: auto upload after save and a tap on "Send" can both post.
20. intervals.icu: Android never posts the three-day failure notice to the inbox.

## Low
21. [checked] Readable export counts only "wake", so imported/Oura nights show 0 awake minutes.
22. Water between 00:00 and 04:00: watch writes, the watch bundle and the Mac TodayView use the calendar day; Android Health
    Connect water too. The phone uses the 4:00 day.
23. Undo bar (both platforms): a failed earlier write cancels the next pending delete's bar and timer.
24. Weigh-in waiting on the undo bar still shows in chart, trend and latest weight.
25. "Read today's letter" never offered between 00:00 and 04:00 (calendar key vs logical key).
26. Android rating and jet-lag channels keep the importance of their first post.
27. Android may offer "Undo restore" for an empty store on first install.
28. intervals.icu download and upload windows look back only 2 days by start date.
29. intervals.icu "Last sent" also moves on runs that sent nothing.
30. intervals.icu query values with "+" are not escaped.
31. Android: activities downloaded from intervals.icu have no "Remove import".
32. Conversation ledger: read-decide-write not atomic; budget counts timed tasks and cards; a same-id repost skips a pause;
    Book.prune never called.

## Open questions only a real account answers
- Does intervals.icu accept a duplicate file, and does GET /activity/{id}/file accept `Accept: application/json`?

## Found sound
Secrets (intervals.icu key nowhere in backup, export or log), full erase on both platforms, migrations v125 to v127
additive with oracle, JNI op names and JSON keys on every new op, jet lag, fasting arithmetic, year review, 4:00 day for
stored food and water rows, no AnalysisRecipe bump needed, no dangling route after the Health Monitor removal, no macOS
compile traps found.
