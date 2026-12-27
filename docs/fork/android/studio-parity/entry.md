# Entry group: the Studio inside "Your plans"

iOS: `StrandiOS/Forge/Studio/StudioActiveCard.swift` and the Studio parts of `StrandiOS/Forge/ForgeTrainingFlagship.swift`,
`StrandiOS/App/StrandiOSApp.swift`, `Strand/App/ActiveSessionPresentation.swift` and `Strand/Screens/CoachSettingsView.swift`.
Android: `ui/forge/studio/ForgeStudioEntry.kt`, `ui/forge/ForgeTrainingFlagship.kt`, `ui/forge/ForgeTraining.kt`.
Core: `CoreStudioEntry.swift` (`studio.entry.*`, the start sheet's ops in `CoreStudioStart.swift` first).
The start sheet, the draft review, the demo pages and the calendar are their own inventory (`start.md`).

## StudioActiveCard

| iOS | Android | Status |
|---|---|---|
| Card order: plan card, "Your week", the lighter-week offer, the morning offer, the answer offers, each a card of its own | same order in `StudioActiveCard` | done |
| `.onAppear { selected = current ?? 0 }` | `selected` starts at `current ?: 0` | done |
| `.task(id: plan.id, updatedAt, today)`: `loadWeekBehind`, `loadLighterWeek`, `loadFeedback`, `loadAppSignals` | `studio.entry.activeCard {refresh: true}` runs the four loads, keyed on the tab's reload | done |
| Reads "Your week" again at 17:00 the same day while the tab stays open | `LaunchedEffect` waits until 17:00 + 1 s, then reads again | done |
| Header: goal photo (first goal's `StudioGoalText.photo`, else `goalPhoto_fitness`), black gradient 0.3 to 1 at 0.75, title (title2 rounded bold, two lines), week line (footnote semibold), chevron in a 32 pt circle at 20 % white, 200 pt high | same, words from the core (`title`, `weekLine`) | done |
| Week line: "Week n of N · phase" or "Starts <day>" | core `weekLine` | done |
| Header opens `StudioPlanView` with `onStartRoutineFromSheet` | overlay `StudioPlanView(plan, onClose, onStartRoutine)`; the routine id goes to the tab's start | done |
| `StudioSeasonBand(compact: true)` with current week, event week, selection | `StudioSeasonBand(weeks, currentWeek, eventWeek, selected, onSelectedChange, compact = true)` | done (plan group draws it) |
| Nothing today: calendar symbol in the training accent and the next line ("First: ...", "Nothing today. Next: ...", "Nothing planned today.") | core `nextLine`, same symbol and tint | done |
| Today's rows: `StudioSessionCard(compact)` and a 44 pt play button in the session's kind tint | same; label "Start <title>" from the core | done |
| Endurance starts the guided session (full screen) with the plan's effective profile and live heart rate | overlay `StudioGuidedSessionView(script = {session, planId, profile}, heartRate)`; the session group records the finish | done |
| Strength starts this session's own routine of this week (`StudioMaterialize.routine(of:planId:week:among:)`), no start when it is missing | core sends `routineId` (`StudioMaterialize.routineId`); the tab starts that routine (`CoreTraining.startDraft`) | done |
| "Not feeling it? Pick another one this week:" with up to two choices, each `StudioSessionCard(compact)` and the turn-back symbol, label "Do <title> today instead", one tap takes the offer | core `choices` (`studio.todayChoices`), tap runs `studio.entry.take` | done |
| "Your week" card (`StudioYourWeekCard`) with answer, take, keep, smaller week and close | `StudioYourWeekCard(week, ...)` over `studio.entry.weekAnswer`, `take`/`keep` with `thenCloseWeek`, `weekClose` | done (session group draws it) |
| Lighter-week offer: take or keep through `answerLighter` | `studio.entry.lighter {take}` | done |
| Morning offer (`morningOffer(for:advice:illness:)`) with the session it replaces | core `offers` kind `morning`, `before` from today's first unchanged session; advice from the guidance | done |
| Answer offers (`answerOffers(for:)`) | core `offers` kind `answer` | done |

## ForgeTrainingFlagship (Studio parts)

| iOS | Android | Status |
|---|---|---|
| `studio.load` and `loadAgeLess(age, sex)` on every tab load | `CoreStudio.load` (`studio.load` with age and sex) keyed on reload, today and hold | done |
| `StudioActiveCard` first under "Your plans" while a plan is followed | same | done |
| Draft rows: symbol tile (sparkles for coach or imported, else doc.text) in the training tint, title, origin line, chevron; tap opens `StudioDraftReview` | `StudioDraftRows` over `studio.entry.drafts`, overlay `StudioDraftReview` | done |
| Strength card hides the programme that carries a Studio plan's routines (`StudioPlanSync.isCarrier`) | `CorePlans.Plan.isStudioCarrier` from the core | done |
| Today's routine card only while no Studio plan is followed (`!todayRoutines.isEmpty && studio.active == nil`) | `strengthToday` drawn only while no Studio plan is active | done |
| New plan: `StudioStartSheet(hasCoach, offerWalk, offerRun)`; with training stopped only `ForgeNewPlanSheet` with strength | same split | done |
| `openPicked`: compose, quick, system to the builder; coach and import as the coach prompts; strength, walk, run | same `when`, texts in `StudioCoachTexts` from the catalogue | done |
| `StudioBuilderView(system, quick, onFinished: reload)` as a sheet | overlay `StudioBuilderView(onFinished, onClose, system, quick)` | done (builder group draws it) |
| A new walk, run or strength plan lives beside the followed Studio plan (it no longer rests it, 2026-12-21) | nothing to call | done |
| DEBUG `StudioDemoPage.requested` opens a demo page | see `start.md` (demo pages) | start group |

## Outside the Training tab

| iOS | Android | Status |
|---|---|---|
| `StrandiOSApp` foreground: `StudioReminderScheduler.replan` | the session group's Android scheduler, called on app foreground | integration after the session group |
| `ActiveSessionPresentation`: `StudioLoggedCompletionGate` before the workout summary of a Studio routine | the session group's `StudioLoggedCompletionGate`, placed before Android's workout summary | integration after the session group |
| Coach settings "Weekly Training Studio review" switch (`StudioCoachReview.settingKey`), shown with proactive messages at normal | **gap**: Android's coach has no proactive weekly review at all (no producer of `origin == weeklyReview`), so the switch would change nothing. It is listed as a follow-up with the Android coach's weekly review, not drawn as a switch without effect. | follow-up |
