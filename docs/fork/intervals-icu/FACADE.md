# intervals.icu facade for the app shells

What the iPhone/Mac shell and the Android shell call. All logic is in the shared core
(`Packages/StrandCore/Sources/StrandCore/IntervalsICU/`); Android reaches it through the `intervalsICU.*` ops
(`Packages/NoopCoreJNI/Sources/NoopCore/CoreIntervalsICU.swift`). Feature plan: [PLAN.md](PLAN.md).

## What the shells keep

| What | Apple | Android |
|---|---|---|
| API key | Keychain, never in a backup or log | the encrypted store the Hevy key uses; passed as `key` |
| Settings (`IntervalsICUSettings`, athlete id, switches, modes) | UserDefaults `intervalsICU.settings` (`IntervalsICUSettings.load` / `save(to:)`) | JSON in SharedPreferences, passed as `settings`, written back from `intervalsICU.settings.write` |
| Status (`IntervalsICUStatus`, per direction) | UserDefaults `intervalsICU.status` (`load` / `save(to:)`), saved again after every call that returns it | JSON in SharedPreferences, passed as `status`, stored again from every answer that carries `status` |
| Plan cache directory | the app's Caches directory, passed as `planCacheDirectory` | none: the core uses `$HOME/IntervalsICU` |

Status per direction (`wellness`, `upload`, `download`, `plan`): `lastSuccessAt`, `lastAttemptAt` (unix s),
`lastError` (an `IntervalsICUError` raw value: `notConnected`, `unauthorized`, `rateLimited`, `network`, `decode`,
`server`), `failingSince`, `lastCount`, and for `upload`/`download` `lastSkipped` and `lastFailed` (reason → count).
`IntervalsICUStatus.needsInbox(_:now:)` is true after three days of failing.

The core itself keeps, in the database: the ledger `intervals_icu_link` and two cursors
(`intervalsICU:uploadLastRun`, `intervalsICU:activitiesLastRun`); in the cache directory: `intervals-icu-plan.json`.
`IntervalsICUSync.forget` removes all of them.

## Swift (Apple shell)

```swift
let sync = IntervalsICUSync.standard(
    transport: IntervalsICUURLSessionTransport(credentials: credentials), credentials: credentials,
    reader: reader, settings: .load(), status: .load(),
    planCacheDirectory: cachesURL,              // or `planCache: IntervalsICUPlanCache`
    zones: currentZoneSet,                      // HRZoneSet? the wearer's zones
    track: { row in routeTrack(for: row) },     // route + pauses kept outside the store; default none
    suppressedSleepWakeDays: deletedWakeDays)   // optional: stepsSource, calendar, clock
// after every call below: IntervalsICUStatus.saveChanges(await sync.statusChanges)  (merged by direction)
```

| Call | Result | Notes |
|---|---|---|
| `testConnection()` | `IntervalsICUAthlete` (id, name) | throws `IntervalsICUError` |
| `previewWellness(days:pounds:)` | `[IntervalsICUWellnessPreview.Day]` (day, items key/value) | button mode's preview |
| `sendWellness(days:skipUnchanged:)` | `WellnessResult` (sentDays, unchangedDays, emptyDays) | throws |
| `wellnessLedger()` | `[IntervalsICULinkRow]` | "What was sent"; fields via `IntervalsICUWellnessLedger.fields(fromPayloadHash:)` |
| `run(_ direction:, automatic:)` | `Int?` count; nil when off, wellness, or automatic against the button | throws; `lastSummaries[direction]` holds the upload/download summary |
| `automaticRun(now:)` | `AutomaticRunResult` (wellness, counts, errors, stoppedBy by direction raw value) | call once after the daily analysis (`DailyAnalysis`); never throws |
| `uploadWorkout(id:)` | `.sent(remoteID:)`, `.alreadySent`, `.refused(Refusal)` | the per-workout button; throws on key, back-off or a file intervals.icu turns down |
| `workoutUploadState(id:)` | `.sent(at:remoteID:)`, `.notSent`, `.unavailable(Refusal)` | `unavailable` hides the button |
| `IntervalsICUSync.forget(store:planCache:)` | | disconnect; the shell also deletes the key and calls `IntervalsICUStatus.reset()` |

Workout id: `IntervalsICUWorkoutExport.stableID(for: WorkoutRow)`; the upload ledger is matched on its
`sessionKey` (source and start, without the sport), so a relabelled workout stays sent. One upload of a workout at a
time per process (`IntervalsICUUploadFlight`; `isInFlight`/`waitUntilLanded` for the button's "Sending"). `Refusal`: `notFound`, `fromIntervals`,
`noTimeWindow`, `noData`, `alreadySent`, `disabled`. After a workout is saved the shell calls
`run(.upload, automatic: true)` (does nothing unless upload is on and automatic).

Plan in the interval start sheet:

- `IntervalLibrary.all(store:planCache:zones:today:)`: today's guided intervals.icu templates first, then built-ins,
  then own. Template id `icu.<event id>` (`IntervalsICUPlannedWorkout.isPlanTemplateID`); `save` refuses it.
- `IntervalLibrary.template(id:store:planCache:zones:)` resolves an `icu.` id from the kept plan.
- `IntervalsICUPlan.cachedPlan(cache:today:zones:)` lists every planned workout with `template` or
  `notGuidedReason` (`noSteps`, `powerTargets`, `paceTargets`, `heartRateUnresolved`, `noHeartRateZones`,
  `nestedRepeats`, `repeatShape`, `openEnded`, `tooLong`, `sport`, `unreadable`).
- `sync.planCache` or `IntervalsICUPlanCache.shared(directory:)` is the same instance the plan run writes.

Apple callers of `IntervalLibrary` still to pass `planCache`/`zones` (UI wave): `Strand/Screens/IntervalTemplateViews.swift`
(`own`, `studioToday`, `save`, `delete`, `adoptLegacy`; the start sheet builds its list from `IntervalTemplate.builtIns`
plus `own`, not `all`), `Strand/App/AppModel.swift:1654` (`recordLaps`, unaffected).

## JNI ops (Android shell)

Common arguments: `athleteId`, `key`, `settings`, `status`, `now` (tests), `maxHR` and `zoneBpmEdges` (six bpm edges)
for the plan. Every answer that carries `status` also carries `touched` (the directions the op recorded); Kotlin
stores those directions of it and keeps the others. Errors: `{"error": code, "status": {...}}` with an
`IntervalsICUError` raw value, `busy` (another send in flight), `unknownDirection`, `unknownWorkout`.

| Op | Arguments | Answer |
|---|---|---|
| `intervalsICU.settings.read` | | normalized settings |
| `intervalsICU.settings.write` | `athleteId`, or `direction` + `enabled`/`mode` (`automatic`, `onButton`), or `field` + `on`, or `sendsPlannedSessions` | normalized settings to store |
| `intervalsICU.calendar.preview` | common arguments, `populationMaxHR` | `rows` (`id`, `day`, `name`, `minutes`, `stepsMissing`), `removing`, `unchanged`, `empty`, `left` (entries still there), or `error` |
| `intervalsICU.calendar.send` / `.clear` | common arguments, `populationMaxHR`, `planOutStatus` | `ran`, `sent`, `removed`, `planOutStatus` to store, or `error` |
| `intervalsICU.status.read` | | `{status, inbox: [direction]}` |
| `intervalsICU.test` | | `{ok, athleteId, name}` |
| `intervalsICU.preview` | `days` or `count`, `pounds` | `{days: [{day, items: [{key, value}]}]}` |
| `intervalsICU.sendWellness` | `days` or `count` | `{result: {sentDays, unchangedDays, emptyDays}, status}` |
| `intervalsICU.run` | `direction` (`wellness`, `upload`, `download`, `plan`), `automatic`; wellness also `days`/`count` | `{count (null when it did not run), summary: {uploaded, imported, skipped: {reason: n}, failed: {reason: n}} or null, result (wellness), status}` |
| `intervalsICU.automaticRun` | `suppressedWakeDays` | `{ran, result (wellness), counts, errors, stoppedBy, status}`; `error: "unauthorized"` too when a wrong key stopped it. Call after the core's daily analysis run |
| `intervalsICU.uploadWorkout` | `workoutId`, or `source` + `startTs` + `sport` of the row | `{workoutId, outcome: sent/alreadySent/refused, remoteId, reason, status}` |
| `intervalsICU.workoutState` | as above | `{workoutId, state: sent/notSent/unavailable, sentAt, remoteId, reason}` |
| `intervalsICU.plan` | `maxHR`, `zoneBpmEdges` | `{fetchedAt, items: [{id, day, name, sport, description, plannedSeconds, guided, reason}], lastDownload: {at, imported, skipped: {reason: n}, failed: {reason: n}}}`; reads the kept plan, `run` with `plan` fetches it |
| `intervalsICU.ledger` | | `{days: [{day, sentAt, fields}]}` |
| `intervalsICU.forget` | | `{ok}`; Kotlin clears key, settings and status |
| `intervals.list` | now also `maxHR`, `zoneBpmEdges` | templates with today's intervals.icu plan first after Studio's session; each template carries `intervalsICU: bool` |
| `intervals.phases` | `id` (an `icu.` id too), `maxHR`, `zoneBpmEdges` | unchanged |

Skip reasons in summaries: upload `notFound`, `fromIntervals`, `noTimeWindow`, `noData`, `alreadySent`; download
`ownUpload`, `strava`, `alreadyLinked`, `manual`, `hevy`, `noFile`. Download failures: `network`, `server`,
`decode`, `tooLarge`, `noActivity`, `storeFailed`.

Android routes are not passed to an upload yet (`track` is none in the JNI): a workout goes up with its strap heart
rate, distance and averages, without GPS.
