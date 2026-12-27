# Repository publish audit (2026-12-17)

Code-health report 2026-12-17, item 6: `Repository` (`Strand/Data/Repository.swift`) is an `ObservableObject`
with 18 `@Published` properties that about 230 views observe. No Instruments session was possible, so this
is a reading of the code: which published values change during a sync, an offload and a rescore, how often,
and what was changed. It is not a measurement.

## Who observes

- 230 declarations of `@EnvironmentObject` / `@ObservedObject` with type `Repository` (grep;
  `Tools/code_health.py` counts 234 with its own pattern): `Strand/Screens` 131 (Goals and Journal
  included), `StrandiOS/Forge` 91 (Food and Studio included), `Strand/Liquid` 3, `StrandiOS/App` 2,
  `Strand/MenuBar`, `Strand/Data` and `Strand/App` 1 each. None uses `@ObservedObject`.
- Only views that are on screen hold a subscription, so a send reaches the mounted ones, not all 230.
- Every `@Published` assignment sends `objectWillChange`, even when the value is equal. SwiftUI marks each
  subscribed view dirty and renders once per run-loop turn, so several sends in one synchronous batch cost
  one render but one subscriber pass each.
- Combine sinks on single properties: `repo.$days` (`AppModel`: illness, Effort target, habitual bedtime,
  wind-down need), `repo.$readinessLoadContext` (Training Load alert), `repo.$refreshSeq`
  (`ActivitySuggestionCenter`, iOS widget and watch publish while active), `repo.$hydrationSeq` (watch),
  `repo.$energyPresentationRevision` (iOS widget publish, debounced 1 s).

## What a sync writes

An offload arrives in slices. `live.$lastSyncedAt` is debounced 2 s (#755), so one finished offload runs
`refreshAfterCompletedBackfill` once. From there:

1. `analyzeRecent(skipIfUnchanged: true)` scores the days the offload touched. When it persisted a day (or
   healed sessions) it calls `repo.refresh(days: 120)`: one publish (below). The pass end bumps
   `analysisRevision` (`passFinishedSink`): 1 send.
2. The refresh publish schedules `refreshReadinessLoadContext` (guarded with `!=` already) and its
   `refreshTrainingGuidance`, which assigns `trainingGuidance` unconditionally: 1 send per publish.
   `scheduleSessionTitlesRefresh` is guarded already.
3. `refreshWhoopEnergyModelAfterOffload` bumps `energyPresentationRevision` when it wrote a window: 1 send.

A rescore (the 15-minute tick, a recipe rebuild, a manual reanalysis) takes the same path from step 1.
Imports, the Apple Health sync and a saved workout call `refresh()` directly.

### The top writer: the refresh publish

`performRefresh` merges off the main actor and skips the publish when nothing changed (FIX 3). When anything
changed, it used to assign all of `importedSleep`, `days`, `chargeBaselines`, `restTraits`, `sleeps`,
`vitalRows`, `freshness`, `loaded` and then `refreshSeq += 1`: 9 sends per publish, whatever moved. By reading the
merge, an offload that brings a new night likely moves `days`, `vitalRows` (built from the same rows),
`sleeps`, `freshness` and often `chargeBaselines`, and a rescore that only updates a stored score moves `days`
and `vitalRows` (unmeasured).

| Writer | Sends per event | Events per offload or rescore | Guarded before |
|---|---|---|---|
| refresh publish | 9 | 1 per refresh that changed something | only the whole-publish skip |
| `trainingGuidance` | 1 | 1 per publish | no (`Snapshot` is not `Equatable`) |
| `analysisRevision` | 1 | 1 per analysis pass | it is a bump |
| `energyPresentationRevision` | 1, or 2 on a scheduled re-price that wrote | 1 per offload, more after workout or body edits | it is a bump |
| `readinessLoadContext`, `sessionTitles` | 0 or 1 | 1 per publish | yes |

## What changed (behaviour-identical)

1. **Refresh publish assigns only the caches that moved.** Each cache is compared once and only a changed one
   is assigned; `loaded` is set only while false. `days` is still assigned on every publish, because the
   `repo.$days` sink re-runs checks that read the clock (`evaluateIllness` compares with `repo.today`,
   `evaluateStrainTarget` with today's date, `refreshHabitualMidsleep` is throttled by the hour); skipping an
   equal `days` would change when they run. `refreshSeq` still bumps once, so every observing view still
   re-renders and every `.task(id:)` keyed on it still restarts exactly as before.
   - Saves per publish: 6 sends when only `days` and `vitalRows` moved (3 instead of 9), 3 or 4 for an offload
     that brings a night (5 or 6 instead of 9). `loaded` counts among the saved sends: it went out on every publish before.
   - Cost: the equality checks for all seven caches now run on every publish with a change, where before they
     stopped at the first difference (`days` usually). They ran in full already on every publish that changed
     nothing. `sleeps` (session rows with their stage JSON) is the largest of them.
2. **A scheduled energy re-price bumps `energyPresentationRevision` once.** `runScheduledEnergyRefresh` bumped
   after `refreshWhoopEnergyModel`, which had bumped already when it wrote a window. It now bumps only when
   no bump went out since the pass began. Saves 1 send, one restart of the energy readers
   (`LiquidTodayView`, `TrendsDashboardView`, `WorkoutsView` `.task(id:)`) and one rate-cache clear per
   re-price that wrote. The widget publish on this signal was debounced already. The revision is only
   compared, never shown.

## Left alone, and why

- `days` on an equal value: see above. Making the `$days` sink compare the rows itself, and run its
  clock-dependent checks from their own timer, would allow the guard; that is a behaviour change.
- `trainingGuidance`: assigned after every publish. `TrainingGuidanceReader.Snapshot` is not `Equatable`
  and holds about a dozen nested types; making them `Equatable` is a separate change.
- Demoting caches to plain properties: every cache is assigned only in the batch that also bumps
  `refreshSeq`, so `vitalRows` (read only through `vitalMetricRows`) and the others could stop being
  `@Published` without a missed render. With the guard above the gain is one send per changed cache; not
  worth the risk to previews, which set `days` and `sleeps` directly.
- `sleepPresentationRevision`, `hydrationSeq`, `cycleTrackingSeq`, `workoutAnnotationRevision`: bumped by
  wearer actions or once per fill, not in sync loops.

## What needs a device measurement

1. SwiftUI instrument during a real offload and a rescore: body evaluations per publish, and whether the cost
   is in the sends or in what `refreshSeq` restarts (every Today, Forge and dashboard `.task(id:)` reload).
   The second is likely the larger and is not touched here.
2. Main-thread time of the full cache comparison in `performRefresh` (above all `sleeps`) against the sends
   it saves, with os_signpost around the publish block.
3. How often `refresh()` publishes during a long offload plus the analysis tail, and how often
   `trainingGuidance` is rebuilt; whether a guard on it pays for making `Snapshot` `Equatable`.
4. The `repo.$days` sink: its work per publish (`evaluateIllness`, `evaluateStrainTarget`), which now carries
   most of what remains per publish besides the render.
